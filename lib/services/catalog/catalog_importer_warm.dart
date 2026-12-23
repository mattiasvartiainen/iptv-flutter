part of 'catalog_importer.dart';

extension _CatalogImporterWarm on CatalogImporter {
  Future<CatalogImportResult> _importWarm({
    required String playlistId,
    required String playlistUrl,
    required int itemCount,
    required CatalogImportReporter reporter,
    int? sectionKind,
    int? connectionRevision,
  }) => _telemetry.measure(
    'playlist.import.warm',
    () => _importWarmBody(
      playlistId: playlistId,
      playlistUrl: playlistUrl,
      itemCount: itemCount,
      reporter: reporter,
      sectionKind: sectionKind,
      connectionRevision: connectionRevision,
    ),
    attributes: {
      'import.path': 'warm',
      'sourceKind': sourceKindForImportUrl(playlistUrl),
    },
  );

  Future<CatalogImportResult> _importWarmBody({
    required String playlistId,
    required String playlistUrl,
    required int itemCount,
    required CatalogImportReporter reporter,
    int? sectionKind,
    int? connectionRevision,
  }) async {
    final db = await _databaseAdapter.database;
    if (connectionRevision != null) {
      await _checkXtreamSource(db, playlistId, connectionRevision);
    }
    final progressSection = switch (sectionKind) {
      1 => CatalogImportSection.live,
      2 => CatalogImportSection.movies,
      3 => CatalogImportSection.series,
      _ => null,
    };
    final totalStopwatch = Stopwatch()..start();
    final sourceId = strongStableId('playlist-source', playlistUrl);
    final validators = await db.rawQuery(
      '''
SELECT source_etag FROM playlists p
WHERE p.id = ? AND p.validator_source_id = ?
  AND p.validator_version = ? AND p.validator_item_count = ?
  AND p.validator_source_revision = p.source_revision
  AND NOT EXISTS (SELECT 1 FROM xtream_series_sources x WHERE x.playlist_id = p.id)
  AND (SELECT state FROM import_sessions
       WHERE playlist_id = p.id ORDER BY id DESC LIMIT 1) IN ('done', 'unchanged')
''',
      [playlistId, sourceId, CatalogImporter._validatorVersion, itemCount],
    );
    final candidate = validators.isEmpty
        ? null
        : validators.single['source_etag'] as String?;
    final etag =
        sectionKind == null &&
            candidate != null &&
            candidate.length <= 512 &&
            CatalogImporter._strongEtag.hasMatch(candidate)
        ? candidate
        : null;
    final sessionId = await db.insert('import_sessions', {
      'playlist_id': playlistId,
      'started_at': DateTime.now().toUtc().millisecondsSinceEpoch,
      'state': 'running',
      'tier': 'row_diff',
    });
    reporter.attachSession(sessionId);

    var bytesReceived = 0;
    int? bytesTotal;
    var parsedItems = 0;
    var rejectedItems = 0;
    var newCount = 0;
    var changedCount = 0;
    var movedCount = 0;
    final parsedRows = <CatalogImportRow>[];
    CatalogImportWorkerHandle? worker;

    try {
      worker = await CatalogImportWorker.start(
        telemetry: _telemetry,
        playlistId: playlistId,
        playlistUrl: playlistUrl,
        ifNoneMatch: etag,
        sendAllRows: true,
        selectRows: (batch) async =>
            List<int>.generate(batch.itemKeys.length, (index) => index),
        onRows: (_, rows) async {
          if (rows.isEmpty) return;
          parsedRows.addAll(rows);
        },
        onHeaders: (headers) {
          bytesTotal = headers.contentLength;
        },
        onProgress: (received, total, parsed) {
          bytesReceived = received;
          bytesTotal = total ?? bytesTotal;
          parsedItems = parsed;
          reporter.emit(
            CatalogImportProgress(
              phase: CatalogImportPhase.downloading,
              startedAt: reporter.startedAt,
              current: received,
              total: bytesTotal,
              parsedItems: parsed,
              currentOperation: 'downloading',
              section: progressSection,
            ),
          );
          reporter.emit(
            CatalogImportProgress(
              phase: CatalogImportPhase.parsing,
              startedAt: reporter.startedAt,
              current: parsed,
              parsedItems: parsed,
              currentOperation: 'parsing',
              section: progressSection,
            ),
          );
        },
      );
      reporter.onCancel(worker.cancel);
      final result = await worker.done;
      bytesReceived = result.bytesReceived;
      bytesTotal = result.headers.contentLength;
      parsedItems = result.itemsParsed;
      rejectedItems = result.itemsRejected;
      if (reporter.isCancelled) throw const CatalogImportCancelledException();
      if (result.headers.statusCode == 304) {
        return await _finishUnchanged(
          playlistId: playlistId,
          sessionId: sessionId,
          sourceId: sourceId,
          etag: etag!,
          itemCount: itemCount,
          reporter: reporter,
          totalStopwatch: totalStopwatch,
        );
      }
      _validateImportedPlaylist(result, parsedRows.length);
      if (sectionKind != null) {
        parsedRows.removeWhere(
          (row) => _warmItemKindValue(row.itemKind) != sectionKind,
        );
        if (parsedRows.isEmpty) {
          throw const FormatException('Playlist fallback section is empty.');
        }
        final conflictingItems = await db.rawQuery(
          'SELECT item_key, kind FROM items WHERE playlist_id = ? AND kind <> ?',
          [playlistId, sectionKind],
        );
        final otherKeys = {
          for (final item in conflictingItems) item['item_key']! as int,
        };
        if (parsedRows.any((row) => otherKeys.contains(row.itemKey))) {
          throw const FormatException('Conflicting playlist item identity.');
        }
      }

      final existingItems = await _loadWarmItemIndex(db, playlistId);
      final mappedSeries = await db.rawQuery(
        'SELECT EXISTS(SELECT 1 FROM xtream_series_sources WHERE playlist_id = ?) AS present',
        [playlistId],
      );
      final restoreM3uSeries =
          (sectionKind == null || sectionKind == 3) &&
          mappedSeries.single['present'] == 1;
      final changedRows = <CatalogImportRow>[];
      await _telemetry.measure('playlist.import.diff.memory', () async {
        for (var index = 0; index < parsedRows.length; index++) {
          if (index > 0 && index % 10000 == 0) {
            reporter.emit(
              CatalogImportProgress(
                phase: CatalogImportPhase.importing,
                startedAt: reporter.startedAt,
                current: index,
                total: parsedRows.length,
                parsedItems: parsedItems,
                stagedItems: changedRows.length,
                currentOperation: 'diffing_rows',
                section: progressSection,
              ),
            );
            if (reporter.isCancelled) {
              throw const CatalogImportCancelledException();
            }
            await Future<void>.delayed(Duration.zero);
            if (reporter.isCancelled) {
              throw const CatalogImportCancelledException();
            }
          }
          final row = parsedRows[index];
          final previous = existingItems[row.itemKey];
          if (previous == null) {
            newCount++;
            changedRows.add(row);
          } else if (previous.$1 != row.contentHash) {
            changedCount++;
            changedRows.add(row);
          } else if (previous.$2 != row.ordinal) {
            movedCount++;
          }
          if (restoreM3uSeries &&
              row.itemKind == CatalogItemKind.episode &&
              previous != null &&
              previous.$1 == row.contentHash) {
            changedRows.add(row);
          }
        }
      }, attributes: const {'import.path': 'warm'});

      reporter.emit(
        CatalogImportProgress(
          phase: CatalogImportPhase.importing,
          startedAt: reporter.startedAt,
          current: parsedItems,
          total: parsedItems,
          parsedItems: parsedItems,
          stagedItems: changedRows.length,
          acceptedItems: parsedItems - result.itemsRejected,
          rejectedItems: result.itemsRejected,
          currentOperation: 'finalizing_diff',
          section: progressSection,
        ),
      );
      if (reporter.isCancelled) throw const CatalogImportCancelledException();
      final reconciliation = await _databaseAdapter.transaction((txn) async {
        if (connectionRevision != null) {
          await _checkXtreamSource(txn, playlistId, connectionRevision);
        }
        await _telemetry.measure(
          'db.import.stage',
          () => _stageWarmImport(
            txn,
            importId: sessionId,
            rows: parsedRows,
            changedRows: changedRows,
            existingItems: existingItems,
            isCancelled: () => reporter.isCancelled,
            onProgress: (stagedSeenRows) {
              if (stagedSeenRows % 1500 != 0 &&
                  stagedSeenRows != parsedRows.length) {
                return;
              }
              reporter.emit(
                CatalogImportProgress(
                  phase: CatalogImportPhase.importing,
                  startedAt: reporter.startedAt,
                  current: stagedSeenRows,
                  total: parsedRows.length,
                  parsedItems: parsedItems,
                  stagedItems: changedRows.length,
                  acceptedItems: parsedRows.length - result.itemsRejected,
                  rejectedItems: result.itemsRejected,
                  currentOperation: 'staging_rows',
                  section: progressSection,
                ),
              );
            },
          ),
          attributes: const {'db.system': 'sqlite', 'import.path': 'warm'},
        );
        if (reporter.isCancelled) {
          throw const CatalogImportCancelledException();
        }
        reporter.emit(
          CatalogImportProgress(
            phase: CatalogImportPhase.importing,
            startedAt: reporter.startedAt,
            currentOperation: 'finalizing',
            section: progressSection,
          ),
        );
        final reconciliation = await _telemetry.measure(
          'db.import.finalize',
          () => _finalizeWarmImport(
            txn,
            playlistId: playlistId,
            playlistUrl: playlistUrl,
            sessionId: sessionId,
            result: result,
            newCount: newCount,
            changedCount: changedCount,
            movedCount: movedCount,
            totalStopwatch: totalStopwatch,
            sectionKind: sectionKind,
          ),
          attributes: const {'db.system': 'sqlite', 'import.path': 'warm'},
        );
        if (reporter.isCancelled) {
          throw const CatalogImportCancelledException();
        }
        return reconciliation;
      });
      _telemetry.event(
        'playlist.import.counts',
        attributes: {
          'playlistId': playlistId,
          'importSessionId': sessionId,
          'importPath': 'warm',
          'sourceKind': sourceKindForImportUrl(playlistUrl),
          'new': newCount,
          'changed': changedCount,
          'moved': movedCount,
          'removed': reconciliation.removedCount,
          'rejected': result.itemsRejected,
          'bytes': result.bytesReceived,
          'accepted': reconciliation.itemCount,
          'parsed': result.itemsParsed,
          'bodyHash': result.bodyHash,
          'elapsedMs': totalStopwatch.elapsedMilliseconds,
        },
      );
      reporter.emit(
        CatalogImportProgress(
          phase: CatalogImportPhase.indexing,
          startedAt: reporter.startedAt,
          current: parsedItems - result.itemsRejected,
          total: parsedItems - result.itemsRejected,
          indexedItems: newCount + changedCount,
          currentOperation: 'indexed',
          section: progressSection,
        ),
      );
      return CatalogImportResult(
        playlistId: playlistId,
        importSessionId: sessionId,
        itemCount: reconciliation.itemCount,
        groupCount: reconciliation.groupCount,
        rejectedCount: result.itemsRejected,
        bodyHash: result.bodyHash,
        newCount: newCount,
        changedCount: changedCount,
        movedCount: movedCount,
        removedCount: reconciliation.removedCount,
      );
    } catch (error) {
      await worker?.cancel();
      await _telemetry.measure(
        'db.import.cleanup',
        () => _cleanupWarmImport(
          db,
          sessionId: sessionId,
          error: error,
          bytesReceived: bytesReceived,
          bytesTotal: bytesTotal,
          parsedItems: parsedItems,
          rejectedItems: rejectedItems,
          newCount: newCount,
          changedCount: changedCount,
          movedCount: movedCount,
        ),
        attributes: const {'db.system': 'sqlite', 'import.path': 'warm'},
      );
      rethrow;
    }
  }

  Future<CatalogImportResult> _finishUnchanged({
    required String playlistId,
    required int sessionId,
    required String sourceId,
    required String etag,
    required int itemCount,
    required CatalogImportReporter reporter,
    required Stopwatch totalStopwatch,
  }) async {
    reporter.emit(
      CatalogImportProgress(
        phase: CatalogImportPhase.importing,
        startedAt: reporter.startedAt,
        currentOperation: 'finalizing',
      ),
    );
    return _databaseAdapter.transaction((txn) async {
      final rows = await txn.rawQuery(
        '''
SELECT p.source_content_hash,
       (SELECT COUNT(*) FROM items WHERE playlist_id = p.id) AS item_count,
       (SELECT COUNT(*) FROM groups WHERE playlist_id = p.id) AS group_count
FROM playlists p
WHERE p.id = ? AND p.validator_source_id = ? AND p.source_etag = ?
  AND p.validator_version = ? AND p.validator_item_count = ?
  AND p.validator_source_revision = p.source_revision
  AND (SELECT MAX(id) FROM import_sessions WHERE playlist_id = p.id) = ?
  AND NOT EXISTS (SELECT 1 FROM xtream_series_sources x WHERE x.playlist_id = p.id)
  AND NOT EXISTS (SELECT 1 FROM import_sessions
                  WHERE playlist_id = p.id AND id <> ?
                    AND state IN ('running', 'reconciling'))
''',
        [
          playlistId,
          sourceId,
          etag,
          CatalogImporter._validatorVersion,
          itemCount,
          sessionId,
          sessionId,
        ],
      );
      if (rows.isEmpty || rows.single['item_count'] != itemCount) {
        throw const FormatException(
          'Playlist changed during the refresh. Retry.',
        );
      }
      if (reporter.isCancelled) throw const CatalogImportCancelledException();
      final now = DateTime.now().toUtc().millisecondsSinceEpoch;
      await txn.update(
        'import_sessions',
        {
          'state': 'unchanged',
          'finished_at': now,
          'items_new': 0,
          'items_changed': 0,
          'items_moved': 0,
          'items_removed': 0,
          'stage_timings': jsonEncode({
            'total': totalStopwatch.elapsedMilliseconds,
          }),
        },
        where: 'id = ?',
        whereArgs: [sessionId],
      );
      await txn.update(
        'playlists',
        {'last_checked_at': now},
        where: 'id = ?',
        whereArgs: [playlistId],
      );
      if (reporter.isCancelled) throw const CatalogImportCancelledException();
      return CatalogImportResult(
        playlistId: playlistId,
        importSessionId: sessionId,
        itemCount: itemCount,
        groupCount: (rows.single['group_count'] as num).toInt(),
        rejectedCount: 0,
        bodyHash: (rows.single['source_content_hash'] as int?) ?? 0,
      );
    });
  }

  Future<Map<int, (int, int)>> _loadWarmItemIndex(
    DatabaseExecutor db,
    String playlistId,
  ) => _telemetry.measure('db.import.snapshot', () async {
    final rows = await db.rawQuery(
      'SELECT item_key, content_hash, ord FROM items WHERE playlist_id = ?',
      [playlistId],
    );
    return {
      for (final row in rows)
        row['item_key']! as int: (
          row['content_hash']! as int,
          row['ord']! as int,
        ),
    };
  }, attributes: const {'db.system': 'sqlite', 'import.path': 'warm'});

  Future<void> _stageWarmImport(
    DatabaseExecutor txn, {
    required int importId,
    required List<CatalogImportRow> rows,
    required List<CatalogImportRow> changedRows,
    required Map<int, (int, int)> existingItems,
    required bool Function() isCancelled,
    required void Function(int stagedSeenRows) onProgress,
  }) async {
    var stagedSeenRows = 0;
    for (final chunk in _warmChunks(rows, 300)) {
      if (isCancelled()) throw const CatalogImportCancelledException();
      final values = <Object?>[];
      final placeholders = List.filled(chunk.length, '(?, ?, ?)');
      for (final row in chunk) {
        final previous = existingItems[row.itemKey];
        final movedOrdinal =
            previous != null &&
                previous.$1 == row.contentHash &&
                previous.$2 != row.ordinal
            ? row.ordinal
            : null;
        values
          ..add(importId)
          ..add(row.itemKey)
          ..add(movedOrdinal);
      }
      await txn.rawInsert(
        'INSERT INTO import_seen(import_id, item_key, new_ord) '
        'VALUES ${placeholders.join(', ')}',
        values,
      );
      stagedSeenRows += chunk.length;
      onProgress(stagedSeenRows);
    }

    const columns = 19;
    for (final chunk in _warmChunks(changedRows, 50)) {
      if (isCancelled()) throw const CatalogImportCancelledException();
      final placeholders = List.filled(
        chunk.length,
        '(${List.filled(columns, '?').join(', ')})',
      );
      final values = <Object?>[];
      for (final row in chunk) {
        values
          ..add(importId)
          ..add(row.itemKey)
          ..add(row.contentHash)
          ..add(row.ordinal)
          ..add(_warmItemKindValue(row.itemKind))
          ..add(_warmGroupKindValue(row.groupKind))
          ..add(row.groupTitle)
          ..add(row.title)
          ..add(CatalogNormalizer.normalizeText(row.title))
          ..add(row.streamUrl)
          ..add(row.logoUrl)
          ..add(row.metadata['tvg-id'])
          ..add(row.metadata['tvg-name'])
          ..add(row.metadata['tvg-chno'])
          ..add(row.metadata['xui-id'])
          ..add(row.seriesKey)
          ..add(row.seriesTitle)
          ..add(row.seasonNumber)
          ..add(row.episodeNumber);
      }
      await txn.rawInsert(
        'INSERT INTO import_rows '
        '(import_id, item_key, content_hash, ord, kind, group_kind, group_title, '
        'title, sort_title, stream_url, logo_url, tvg_id, tvg_name, tvg_chno, '
        'xui_id, series_key, series_title, season_number, episode_number) '
        'VALUES ${placeholders.join(', ')}',
        values,
      );
    }
  }

  Future<({int itemCount, int groupCount, int removedCount})>
  _finalizeWarmImport(
    DatabaseExecutor txn, {
    required String playlistId,
    required String playlistUrl,
    required int sessionId,
    required CatalogImportWorkerResult result,
    required int newCount,
    required int changedCount,
    required int movedCount,
    required Stopwatch totalStopwatch,
    int? sectionKind,
  }) async {
    final itemScope = sectionKind == null ? '' : ' AND i.kind = ?';
    final groupScope = sectionKind == null ? '' : ' AND kind = ?';
    final scopeArgs = <Object?>[?sectionKind];
    await txn.update(
      'import_sessions',
      {
        'state': 'reconciling',
        'items_parsed': result.itemsParsed,
        'items_rejected': result.itemsRejected,
        'items_new': newCount,
        'items_changed': changedCount,
        'items_moved': movedCount,
        'bytes_received': result.bytesReceived,
        'bytes_total': result.headers.contentLength,
      },
      where: 'id = ?',
      whereArgs: [sessionId],
    );

    final episodeChanges = sectionKind != null && sectionKind != 3
        ? const <Map<String, Object?>>[]
        : await txn.rawQuery(
            'SELECT EXISTS(SELECT 1 FROM import_rows WHERE import_id = ? AND kind = 3) '
            'OR EXISTS(SELECT 1 FROM items i WHERE i.playlist_id = ? AND i.kind = 3 '
            'AND NOT EXISTS(SELECT 1 FROM import_seen s WHERE s.import_id = ? AND s.item_key = i.item_key)) '
            'OR EXISTS(SELECT 1 FROM xtream_series_sources x WHERE x.playlist_id = ?) '
            'AS has_episode_changes',
            [sessionId, playlistId, sessionId, playlistId],
          );
    final rebuildSeries =
        episodeChanges.isNotEmpty &&
        (episodeChanges.single['has_episode_changes'] as int) == 1;
    final removedRows = result.itemsRejected == 0
        ? await txn.rawQuery(
            'SELECT COUNT(*) AS total FROM items i WHERE i.playlist_id = ? '
            'AND NOT EXISTS(SELECT 1 FROM import_seen s WHERE s.import_id = ? AND s.item_key = i.item_key)$itemScope',
            [playlistId, sessionId, ...scopeArgs],
          )
        : const <Map<String, Object?>>[];
    final removedCount = removedRows.isEmpty
        ? 0
        : (removedRows.single['total'] as num).toInt();

    await txn.rawInsert(
      '''
INSERT INTO groups(playlist_id, kind, title, sort_title, ord)
SELECT ?, group_kind, group_title, LOWER(TRIM(group_title)), MIN(ord)
FROM import_rows
WHERE import_id = ?
GROUP BY group_kind, group_title
ON CONFLICT(playlist_id, kind, title) DO UPDATE SET
  sort_title = excluded.sort_title,
  ord = excluded.ord
''',
      [playlistId, sessionId],
    );

    await txn.rawInsert(
      '''
INSERT INTO items_fts_queue(
  item_id, playlist_id, operation, old_title, priority, queued_at
)
SELECT i.id, i.playlist_id, 'upsert', i.title, r.kind, ?
FROM items i
JOIN import_rows r ON r.item_key = i.item_key AND r.import_id = ?
WHERE i.playlist_id = ?
ON CONFLICT(item_id) DO UPDATE SET
  operation = 'upsert',
  old_title = CASE
    WHEN items_fts_queue.operation = 'upsert'
      AND items_fts_queue.old_title IS NULL THEN NULL
    ELSE COALESCE(items_fts_queue.old_title, excluded.old_title)
  END,
  priority = excluded.priority,
  queued_at = excluded.queued_at
''',
      [DateTime.now().millisecondsSinceEpoch, sessionId, playlistId],
    );
    if (result.itemsRejected == 0) {
      await txn.rawInsert(
        '''
INSERT INTO items_fts_queue(
  item_id, playlist_id, operation, old_title, priority, queued_at
)
SELECT i.id, i.playlist_id, 'delete', i.title, i.kind, ?
FROM items i
WHERE i.playlist_id = ? AND NOT EXISTS(
  SELECT 1 FROM import_seen s WHERE s.import_id = ? AND s.item_key = i.item_key
)$itemScope
ON CONFLICT(item_id) DO UPDATE SET
  operation = 'delete',
  old_title = CASE
    WHEN items_fts_queue.operation = 'upsert'
      AND items_fts_queue.old_title IS NULL THEN NULL
    ELSE COALESCE(items_fts_queue.old_title, excluded.old_title)
  END,
  priority = excluded.priority,
  queued_at = excluded.queued_at
''',
        [
          DateTime.now().millisecondsSinceEpoch,
          playlistId,
          sessionId,
          ...scopeArgs,
        ],
      );
    }

    await txn.rawInsert(
      '''
INSERT INTO items(
  playlist_id, item_key, content_hash, ord, kind, group_id, title, sort_title,
  stream_url, logo_url, tvg_id, tvg_name, tvg_chno, xui_id, series_key,
  series_title, season_number, episode_number
)
SELECT ?, r.item_key, r.content_hash, r.ord, r.kind, g.id, r.title, r.sort_title,
  r.stream_url, r.logo_url, r.tvg_id, r.tvg_name, r.tvg_chno, r.xui_id,
  r.series_key, r.series_title, r.season_number, r.episode_number
FROM import_rows r
JOIN groups g ON g.playlist_id = ? AND g.kind = r.group_kind AND g.title = r.group_title
WHERE r.import_id = ?
ON CONFLICT(playlist_id, item_key) DO UPDATE SET
  content_hash = excluded.content_hash,
  ord = excluded.ord,
  kind = excluded.kind,
  group_id = excluded.group_id,
  title = excluded.title,
  sort_title = excluded.sort_title,
  stream_url = excluded.stream_url,
  logo_url = excluded.logo_url,
  tvg_id = excluded.tvg_id,
  tvg_name = excluded.tvg_name,
  tvg_chno = excluded.tvg_chno,
  xui_id = excluded.xui_id,
  series_key = excluded.series_key,
  series_title = excluded.series_title,
  season_number = excluded.season_number,
  episode_number = excluded.episode_number
''',
      [playlistId, playlistId, sessionId],
    );
    await txn.rawInsert(
      '''
INSERT INTO items_fts_queue(
  item_id, playlist_id, operation, old_title, priority, queued_at
)
SELECT i.id, i.playlist_id, 'upsert', NULL, i.kind, ?
FROM items i
JOIN import_rows r ON r.item_key = i.item_key AND r.import_id = ?
WHERE i.playlist_id = ?
ON CONFLICT(item_id) DO UPDATE SET
  operation = 'upsert',
  old_title = CASE
    WHEN items_fts_queue.operation = 'upsert'
      AND items_fts_queue.old_title IS NULL THEN NULL
    ELSE COALESCE(items_fts_queue.old_title, excluded.old_title)
  END,
  priority = excluded.priority,
  queued_at = excluded.queued_at
''',
      [DateTime.now().millisecondsSinceEpoch, sessionId, playlistId],
    );

    await txn.rawUpdate(
      '''
UPDATE items
SET ord = (
  SELECT s.new_ord FROM import_seen s
  WHERE s.import_id = ? AND s.item_key = items.item_key
)
WHERE playlist_id = ? AND item_key IN (
  SELECT item_key FROM import_seen WHERE import_id = ? AND new_ord IS NOT NULL
)
''',
      [sessionId, playlistId, sessionId],
    );

    if (result.itemsRejected == 0) {
      await txn.rawDelete(
        '''
DELETE FROM items WHERE playlist_id = ? AND NOT EXISTS (
  SELECT 1 FROM import_seen s WHERE s.import_id = ? AND s.item_key = items.item_key
)${sectionKind == null ? '' : ' AND kind = ?'}
''',
        [playlistId, sessionId, ...scopeArgs],
      );
    }

    await txn.rawUpdate(
      '''
UPDATE groups SET item_count = (
  SELECT COUNT(*) FROM items i WHERE i.group_id = groups.id
) WHERE playlist_id = ?$groupScope
''',
      [playlistId, ...scopeArgs],
    );
    await txn.rawUpdate(
      '''
UPDATE groups SET ord = (
  SELECT COALESCE(MIN(i.ord), groups.ord) FROM items i WHERE i.group_id = groups.id
) WHERE playlist_id = ?$groupScope
''',
      [playlistId, ...scopeArgs],
    );
    await txn.delete(
      'groups',
      where: 'playlist_id = ? AND item_count = 0$groupScope',
      whereArgs: [playlistId, ...scopeArgs],
    );

    if (rebuildSeries) {
      await txn.delete(
        'series_v8',
        where: 'playlist_id = ?',
        whereArgs: [playlistId],
      );
      await txn.rawInsert(
        '''
INSERT INTO series_v8(
  series_key, playlist_id, group_id, title, sort_title, artwork_url,
  season_count, episode_count, ord
)
SELECT series_key, playlist_id, group_id, MIN(series_title),
  LOWER(TRIM(MIN(series_title))), NULL,
  COUNT(DISTINCT season_number), COUNT(*), MIN(ord)
FROM items
WHERE playlist_id = ? AND kind = 3 AND series_key IS NOT NULL
GROUP BY series_key, playlist_id, group_id
''',
        [playlistId],
      );
    } else if (sectionKind == null && movedCount > 0) {
      await txn.rawUpdate(
        '''
UPDATE series_v8 SET ord = (
  SELECT MIN(i.ord) FROM items i WHERE i.series_key = series_v8.series_key
)
WHERE playlist_id = ? AND series_key IN (
  SELECT i.series_key FROM items i
  JOIN import_seen s ON s.item_key = i.item_key
  WHERE i.playlist_id = ? AND s.import_id = ? AND s.new_ord IS NOT NULL
    AND i.series_key IS NOT NULL
)
''',
        [playlistId, playlistId, sessionId],
      );
    }

    final counts = await txn.rawQuery(
      'SELECT (SELECT COUNT(*) FROM items WHERE playlist_id = ?) AS item_count, '
      '(SELECT COUNT(*) FROM groups WHERE playlist_id = ?) AS group_count',
      [playlistId, playlistId],
    );
    final itemCount = (counts.single['item_count'] as num).toInt();
    final groupCount = (counts.single['group_count'] as num).toInt();
    final finishedAt = DateTime.now().toUtc().millisecondsSinceEpoch;
    await txn.update(
      'import_sessions',
      {
        'state': 'done',
        'finished_at': finishedAt,
        'items_removed': removedCount,
        'stage_timings': jsonEncode({
          'total': totalStopwatch.elapsedMilliseconds,
        }),
      },
      where: 'id = ?',
      whereArgs: [sessionId],
    );
    if (sectionKind == null) {
      await _saveValidator(
        txn,
        playlistId: playlistId,
        playlistUrl: playlistUrl,
        itemCount: itemCount,
        result: result,
      );
      await txn.update(
        'playlists',
        {'last_checked_at': finishedAt, 'last_changed_at': finishedAt},
        where: 'id = ?',
        whereArgs: [playlistId],
      );
    } else {
      await txn.update(
        'playlists',
        {
          'validator_source_id': null,
          'validator_version': null,
          'validator_item_count': null,
          'validator_source_revision': null,
        },
        where: 'id = ?',
        whereArgs: [playlistId],
      );
    }
    await _telemetry.measure('db.import.cleanup', () async {
      await txn.delete(
        'import_rows',
        where: 'import_id = ?',
        whereArgs: [sessionId],
      );
      await txn.delete(
        'import_seen',
        where: 'import_id = ?',
        whereArgs: [sessionId],
      );
    }, attributes: const {'db.system': 'sqlite', 'import.path': 'warm'});
    return (
      itemCount: itemCount,
      groupCount: groupCount,
      removedCount: removedCount,
    );
  }

  Future<void> _cleanupWarmImport(
    DatabaseExecutor db, {
    required int sessionId,
    required Object error,
    required int bytesReceived,
    required int? bytesTotal,
    required int parsedItems,
    required int rejectedItems,
    required int newCount,
    required int changedCount,
    required int movedCount,
  }) async {
    await _databaseAdapter.transaction((txn) async {
      await txn.delete(
        'import_rows',
        where: 'import_id = ?',
        whereArgs: [sessionId],
      );
      await txn.delete(
        'import_seen',
        where: 'import_id = ?',
        whereArgs: [sessionId],
      );
      await txn.update(
        'import_sessions',
        {
          'state': error is CatalogImportCancelledException
              ? 'cancelled'
              : 'failed',
          'finished_at': DateTime.now().toUtc().millisecondsSinceEpoch,
          'bytes_received': bytesReceived,
          'bytes_total': bytesTotal,
          'items_parsed': parsedItems,
          'items_rejected': rejectedItems,
          'items_new': newCount,
          'items_changed': changedCount,
          'items_moved': movedCount,
          'error': redactSensitiveText(error.toString()),
        },
        where: 'id = ?',
        whereArgs: [sessionId],
      );
    });
  }

  Iterable<List<T>> _warmChunks<T>(List<T> values, int size) sync* {
    for (var offset = 0; offset < values.length; offset += size) {
      final end = (offset + size).clamp(0, values.length);
      yield values.sublist(offset, end);
    }
  }

  int _warmItemKindValue(CatalogItemKind kind) => switch (kind) {
    CatalogItemKind.live => 1,
    CatalogItemKind.movie => 2,
    CatalogItemKind.episode => 3,
    CatalogItemKind.unknown => throw StateError('Unknown catalog item kind.'),
  };

  int _warmGroupKindValue(CatalogGroupKind kind) => switch (kind) {
    CatalogGroupKind.live => 1,
    CatalogGroupKind.movie => 2,
    CatalogGroupKind.series => 3,
  };
}
