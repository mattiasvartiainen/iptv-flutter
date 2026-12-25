part of 'catalog_importer.dart';

final class XtreamSeriesIdentityException extends FormatException {
  const XtreamSeriesIdentityException.ambiguousMatch()
    : super(
        'Multiple cached series match one Xtream series by title and group.',
      );

  const XtreamSeriesIdentityException.sharedKey()
    : super('Multiple Xtream series resolve to the same local series key.');

  const XtreamSeriesIdentityException.existingKey()
    : super('A generated Xtream series key is already used by this playlist.');

  const XtreamSeriesIdentityException.otherPlaylistKey()
    : super('An Xtream series key is already used by another playlist.');
}

String _safeCollisionId(String id, XtreamCredentials credentials) =>
    id == credentials.username || id == credentials.password
    ? '[redacted]'
    : id;

String _safeCollisionTitle(String title, XtreamCredentials credentials) {
  final secrets = {
    credentials.username,
    credentials.password,
    Uri.encodeComponent(credentials.username),
    Uri.encodeComponent(credentials.password),
    Uri.encodeQueryComponent(credentials.username),
    Uri.encodeQueryComponent(credentials.password),
  }..remove('');
  final redactions = RegExp(
    [
      r'(?:(?:https?|rtsp|rtmp)://|//)\S+',
      ...secrets.map(RegExp.escape),
    ].join('|'),
    caseSensitive: false,
  );
  final safe = title
      .replaceAll(redactions, '[redacted]')
      .replaceAll(RegExp(r'[\x00-\x1f\x7f-\x9f\u2028\u2029]'), ' ');
  return String.fromCharCodes(safe.runes.take(200));
}

extension _CatalogImporterXtreamSeries on CatalogImporter {
  void _logSeriesKeyCollision(
    (String, String) first,
    (String, String) second,
    XtreamCredentials credentials,
  ) {
    _localSeriesCollisionLogger.warning(
      'xtream_series_key_collision',
      context: {
        'firstSeriesId': _safeCollisionId(first.$1, credentials),
        'firstTitle': _safeCollisionTitle(first.$2, credentials),
        'secondSeriesId': _safeCollisionId(second.$1, credentials),
        'secondTitle': _safeCollisionTitle(second.$2, credentials),
      },
    );
  }

  Future<XtreamSectionImportResult> _importXtreamSeries({
    required String playlistId,
    required int connectionRevision,
    required XtreamApiClient client,
    required CatalogImportReporter reporter,
  }) async {
    final db = await _databaseAdapter.database;
    await _checkXtreamSource(db, playlistId, connectionRevision);
    final sessionId = await db.insert('import_sessions', {
      'playlist_id': playlistId,
      'started_at': DateTime.now().toUtc().millisecondsSinceEpoch,
      'state': 'running',
      'tier': 'row_diff',
    });
    reporter.attachSession(sessionId);
    final cancellation = XtreamCancellation();
    reporter.onCancel(cancellation.cancel);
    var parsed = 0;
    var bytesReceived = 0;
    try {
      reporter.emit(
        CatalogImportProgress(
          phase: CatalogImportPhase.downloading,
          startedAt: reporter.startedAt,
          section: CatalogImportSection.series,
        ),
      );
      final credentials = await Future.any<XtreamCredentials?>([
        client.resolveCredentials(playlistId, connectionRevision),
        cancellation.whenCancelled.then(
          (_) => throw const CatalogImportCancelledException(),
        ),
      ]);
      if (credentials == null || !credentials.confirmed) {
        throw const XtreamCatalogImportException(
          XtreamAuthFailure.missingCredentials,
        );
      }
      final response = await client.getCatalogSection(
        playlistId: playlistId,
        connectionRevision: connectionRevision,
        section: XtreamCatalogSection.series,
        cancellation: cancellation,
      );
      bytesReceived = response.bytesReceived;
      if (reporter.isCancelled ||
          response.failure == XtreamAuthFailure.cancelled) {
        throw const CatalogImportCancelledException();
      }
      if (response.failure != null) {
        throw XtreamCatalogImportException(
          response.failure!,
          failedAction: response.failedAction,
          statusCode: response.statusCode,
        );
      }
      final current = await Future.any<XtreamCredentials?>([
        client.resolveCredentials(playlistId, connectionRevision),
        cancellation.whenCancelled.then(
          (_) => throw const CatalogImportCancelledException(),
        ),
      ]);
      if (current == null ||
          !current.confirmed ||
          current.endpoint != credentials.endpoint ||
          current.username != credentials.username ||
          current.password != credentials.password) {
        throw const FormatException('Playlist source changed during import.');
      }
      final categories = {
        for (final category in response.categories) category.id: category.name,
      };
      final entries =
          <({String id, String title, String group, String? art})>[];
      for (final entry in response.entries) {
        if (reporter.isCancelled) throw const CatalogImportCancelledException();
        final group =
            categories[entry.categoryId] ??
            (entry.categoryId == null || entry.categoryId == '0'
                ? 'Uncategorized'
                : null);
        if (group == null ||
            group.trim().isEmpty ||
            entry.name.trim().isEmpty) {
          throw const FormatException('Invalid Xtream series category.');
        }
        entries.add((
          id: entry.id,
          title: redactSensitiveText(entry.name),
          group: CatalogNormalizer.canonicalGroup(redactSensitiveText(group)),
          art: entry.artworkUrl,
        ));
        parsed++;
        if (parsed % 1500 == 0 || parsed == response.entries.length) {
          reporter.emit(
            CatalogImportProgress(
              phase: CatalogImportPhase.importing,
              startedAt: reporter.startedAt,
              section: CatalogImportSection.series,
              current: parsed,
              total: response.entries.length,
              parsedItems: parsed,
              currentOperation: 'diffing_rows',
            ),
          );
          await Future<void>.delayed(Duration.zero);
        }
      }
      final result = await _databaseAdapter.transaction((txn) async {
        await _checkXtreamSource(txn, playlistId, connectionRevision);
        await txn.delete(
          'xtream_series_sources',
          where: 'playlist_id = ? AND source_revision <> ?',
          whereArgs: [playlistId, connectionRevision],
        );
        final existing = await txn.rawQuery(
          '''
SELECT s.series_key, s.title, s.group_id, s.artwork_url, s.ord,
       g.title AS group_title, x.provider_series_id, x.membership_verified
FROM series_v8 s JOIN groups g ON g.id = s.group_id
LEFT JOIN xtream_series_sources x
  ON x.playlist_id = s.playlist_id AND x.series_key = s.series_key
WHERE s.playlist_id = ?
''',
          [playlistId],
        );
        final byId = <String, Map<String, Object?>>{};
        final candidates = <(String, String), List<int>>{};
        final allKeys = <int>{};
        for (final row in existing) {
          final key = row['series_key']! as int;
          allKeys.add(key);
          final id = row['provider_series_id'] as String?;
          if (id != null) {
            byId[id] = row;
          } else {
            final identity = (
              CatalogNormalizer.normalizeText(row['group_title']! as String),
              CatalogNormalizer.normalizeText(row['title']! as String),
            );
            candidates.putIfAbsent(identity, () => []).add(key);
          }
        }
        final legacyMatches = <String, int>{};
        final firstClaim = <int, (String, String)>{};
        final contested = <int>{};
        if (candidates.isNotEmpty) {
          for (final entry in entries) {
            if (reporter.isCancelled) {
              throw const CatalogImportCancelledException();
            }
            if (byId.containsKey(entry.id)) continue;
            final matches =
                candidates[(
                  CatalogNormalizer.normalizeText(entry.group),
                  CatalogNormalizer.normalizeText(entry.title),
                )];
            if (matches == null) continue;
            if (matches.length > 1) {
              throw const XtreamSeriesIdentityException.ambiguousMatch();
            }
            final key = matches.single;
            legacyMatches[entry.id] = key;
            final first = firstClaim[key];
            if (first == null) {
              firstClaim[key] = (entry.id, entry.title);
            } else {
              contested.add(key);
              _logSeriesKeyCollision(first, (
                entry.id,
                entry.title,
              ), credentials);
            }
          }
        }
        final rows =
            <
              ({
                int key,
                String id,
                String title,
                String group,
                String? art,
                int ord,
                bool verified,
              })
            >[];
        final seen = <int>{};
        var newCount = 0;
        var changedCount = 0;
        var movedCount = 0;
        for (var index = 0; index < entries.length; index++) {
          final entry = entries[index];
          final previous = byId[entry.id];
          final candidate = legacyMatches[entry.id];
          final legacyKey = contested.contains(candidate) ? null : candidate;
          final key =
              previous?['series_key'] as int? ??
              legacyKey ??
              hash64(
                '$playlistId\u0000xtream-series\u0000$connectionRevision\u0000${entry.id}',
              );
          if (!seen.add(key)) {
            final first = rows.firstWhere((row) => row.key == key);
            _logSeriesKeyCollision(
              (first.id, first.title),
              (entry.id, entry.title),
              credentials,
            );
            throw const XtreamSeriesIdentityException.sharedKey();
          }

          if (previous == null && legacyKey == null && allKeys.contains(key)) {
            throw const XtreamSeriesIdentityException.existingKey();
          }
          final verified = previous == null
              ? legacyKey == null
              : previous['membership_verified'] == 1;
          if (!allKeys.contains(key)) {
            newCount++;
          } else if (previous != null &&
              (previous['title'] != entry.title ||
                  previous['group_title'] != entry.group ||
                  previous['artwork_url'] != entry.art)) {
            changedCount++;
          } else if (previous != null && previous['ord'] != index) {
            movedCount++;
          }
          rows.add((
            key: key,
            id: entry.id,
            title: entry.title,
            group: entry.group,
            art: entry.art,
            ord: index,
            verified: verified,
          ));
        }
        for (final chunk in _warmChunks(seen.toList(), 300)) {
          final conflicts = await txn.rawQuery(
            'SELECT series_key FROM series_v8 WHERE playlist_id <> ? '
            'AND series_key IN (${List.filled(chunk.length, '?').join(', ')})',
            [playlistId, ...chunk],
          );
          if (conflicts.isNotEmpty) {
            throw const XtreamSeriesIdentityException.otherPlaylistKey();
          }
        }
        final groupNames = rows
            .where((row) => row.verified)
            .map((row) => row.group)
            .toSet()
            .toList();
        for (final chunk in _warmChunks(groupNames, 100)) {
          if (reporter.isCancelled) {
            throw const CatalogImportCancelledException();
          }
          await txn.rawInsert(
            'INSERT OR IGNORE INTO groups(playlist_id, kind, title, sort_title, ord) VALUES '
            '${List.filled(chunk.length, '(?, 3, ?, ?, 0)').join(', ')}',
            [
              for (final group in chunk) ...[
                playlistId,
                group,
                CatalogNormalizer.normalizeText(group),
              ],
            ],
          );
        }
        final groupRows = await txn.query(
          'groups',
          columns: ['id', 'title'],
          where: 'playlist_id = ? AND kind = 3',
          whereArgs: [playlistId],
        );
        final groupIds = {
          for (final group in groupRows)
            group['title']! as String: group['id']! as int,
        };
        final verifiedRows = rows.where((row) => row.verified).toList();
        for (final chunk in _warmChunks(verifiedRows, 50)) {
          if (reporter.isCancelled) {
            throw const CatalogImportCancelledException();
          }
          await txn.rawInsert(
            'INSERT INTO series_v8(series_key, playlist_id, group_id, title, sort_title, artwork_url, ord) VALUES '
            '${List.filled(chunk.length, '(?, ?, ?, ?, ?, ?, ?)').join(', ')} '
            'ON CONFLICT(series_key) DO UPDATE SET group_id = excluded.group_id, '
            'title = excluded.title, sort_title = excluded.sort_title, '
            'artwork_url = excluded.artwork_url, ord = excluded.ord',
            [
              for (final row in chunk) ...[
                row.key,
                playlistId,
                groupIds[row.group],
                row.title,
                CatalogNormalizer.normalizeText(row.title),
                row.art,
                row.ord,
              ],
            ],
          );
        }
        final provisionalCovers = [
          for (final row in rows)
            if (!row.verified)
              if (safeArtworkUrl(row.art) case final String cover)
                (row.key, cover),
        ];
        for (final chunk in _warmChunks(provisionalCovers, 100)) {
          if (reporter.isCancelled) {
            throw const CatalogImportCancelledException();
          }
          changedCount += await txn.rawUpdate(
            '''
WITH covers(series_key, url) AS (VALUES ${List.filled(chunk.length, '(?, ?)').join(', ')})
UPDATE series_v8
SET artwork_url = (SELECT url FROM covers WHERE covers.series_key = series_v8.series_key)
WHERE playlist_id = ? AND series_key IN (SELECT series_key FROM covers)
  AND (artwork_url IS NULL OR trim(artwork_url) = '')
''',
            [
              ...chunk.expand((row) => [row.$1, row.$2]),
              playlistId,
            ],
          );
        }
        for (final chunk in _warmChunks(rows, 50)) {
          if (reporter.isCancelled) {
            throw const CatalogImportCancelledException();
          }
          await txn.rawInsert(
            'INSERT INTO xtream_series_sources(playlist_id, provider_series_id, series_key, source_revision, needs_refresh, membership_verified) VALUES '
            '${List.filled(chunk.length, '(?, ?, ?, ?, 1, ?)').join(', ')} '
            'ON CONFLICT(playlist_id, provider_series_id) DO UPDATE SET needs_refresh = 1',
            [
              for (final row in chunk) ...[
                playlistId,
                row.id,
                row.key,
                connectionRevision,
                row.verified ? 1 : 0,
              ],
            ],
          );
          await txn.rawInsert(
            'INSERT INTO import_seen(import_id, item_key) VALUES '
            '${List.filled(chunk.length, '(?, ?)').join(', ')}',
            [
              for (final row in chunk) ...[sessionId, row.key],
            ],
          );
        }
        if (reporter.isCancelled) throw const CatalogImportCancelledException();
        // Retire only the contested cache rows, not user data keyed by episode.
        for (final chunk in _warmChunks(contested.toList(), 300)) {
          if (reporter.isCancelled) {
            throw const CatalogImportCancelledException();
          }
          final keys = List.filled(chunk.length, '?').join(', ');
          final args = [playlistId, ...chunk];
          await txn.rawInsert(
            '''
INSERT INTO items_fts_queue(item_id, playlist_id, operation, old_title, priority, queued_at)
SELECT id, playlist_id, 'delete', title, kind, ?
FROM items WHERE playlist_id = ? AND kind = 3 AND series_key IN ($keys)
ON CONFLICT(item_id) DO UPDATE SET operation = 'delete',
  old_title = CASE WHEN items_fts_queue.operation = 'upsert' AND items_fts_queue.old_title IS NULL
    THEN NULL ELSE COALESCE(items_fts_queue.old_title, excluded.old_title) END,
  priority = excluded.priority, queued_at = excluded.queued_at
''',
            [DateTime.now().millisecondsSinceEpoch, ...args],
          );
          await txn.rawDelete(
            'DELETE FROM items WHERE playlist_id = ? AND kind = 3 AND series_key IN ($keys)',
            args,
          );
          await txn.rawDelete(
            'DELETE FROM series_v8 WHERE playlist_id = ? AND series_key IN ($keys)',
            args,
          );
        }
        final removedRows = await txn.rawQuery(
          '''
SELECT COUNT(*) AS n FROM xtream_series_sources x
WHERE x.playlist_id = ? AND NOT EXISTS
  (SELECT 1 FROM import_seen v WHERE v.import_id = ? AND v.item_key = x.series_key)
''',
          [playlistId, sessionId],
        );
        final removedCount =
            (removedRows.single['n']! as num).toInt() + contested.length;
        await txn.rawInsert(
          '''
INSERT INTO items_fts_queue(item_id, playlist_id, operation, old_title, priority, queued_at)
SELECT i.id, i.playlist_id, 'delete', i.title, i.kind, ?
FROM items i JOIN xtream_series_sources x ON x.series_key = i.series_key
  AND i.playlist_id = x.playlist_id
WHERE x.playlist_id = ? AND x.membership_verified = 1 AND NOT EXISTS
  (SELECT 1 FROM import_seen v WHERE v.import_id = ? AND v.item_key = x.series_key)
ON CONFLICT(item_id) DO UPDATE SET operation = 'delete',
  old_title = CASE WHEN items_fts_queue.operation = 'upsert' AND items_fts_queue.old_title IS NULL
    THEN NULL ELSE COALESCE(items_fts_queue.old_title, excluded.old_title) END,
  priority = excluded.priority, queued_at = excluded.queued_at
''',
          [DateTime.now().millisecondsSinceEpoch, playlistId, sessionId],
        );
        await txn.rawDelete(
          '''
DELETE FROM items WHERE playlist_id = ? AND series_key IN (
  SELECT x.series_key FROM xtream_series_sources x
  WHERE x.playlist_id = ? AND x.membership_verified = 1 AND NOT EXISTS
    (SELECT 1 FROM import_seen v WHERE v.import_id = ? AND v.item_key = x.series_key)
)
''',
          [playlistId, playlistId, sessionId],
        );
        await txn.rawDelete(
          '''
DELETE FROM series_v8 WHERE playlist_id = ? AND series_key IN (
  SELECT x.series_key FROM xtream_series_sources x
  WHERE x.playlist_id = ? AND x.membership_verified = 1 AND NOT EXISTS
    (SELECT 1 FROM import_seen v WHERE v.import_id = ? AND v.item_key = x.series_key)
)
''',
          [playlistId, playlistId, sessionId],
        );
        await txn.rawDelete(
          '''
DELETE FROM xtream_series_sources WHERE playlist_id = ? AND NOT EXISTS
  (SELECT 1 FROM import_seen v WHERE v.import_id = ? AND v.item_key = xtream_series_sources.series_key)
''',
          [playlistId, sessionId],
        );
        await txn.rawUpdate(
          '''
UPDATE items SET group_id = (SELECT s.group_id FROM series_v8 s WHERE s.series_key = items.series_key),
  series_title = (SELECT s.title FROM series_v8 s WHERE s.series_key = items.series_key)
WHERE playlist_id = ? AND kind = 3 AND series_key IN
  (SELECT x.series_key FROM xtream_series_sources x
   WHERE x.playlist_id = ? AND x.membership_verified = 1)
''',
          [playlistId, playlistId],
        );
        await txn.rawUpdate(
          '''
UPDATE groups SET item_count =
  (SELECT COUNT(*) FROM items i WHERE i.group_id = groups.id) +
  (SELECT COUNT(*) FROM series_v8 s WHERE s.group_id = groups.id AND NOT EXISTS
    (SELECT 1 FROM items i WHERE i.series_key = s.series_key))
WHERE playlist_id = ? AND kind = 3
''',
          [playlistId],
        );
        await txn.delete(
          'groups',
          where: 'playlist_id = ? AND kind = 3 AND item_count = 0',
          whereArgs: [playlistId],
        );
        final counts = (await txn.rawQuery(
          'SELECT (SELECT COUNT(*) FROM items WHERE playlist_id = ?) AS items, '
          '(SELECT COUNT(*) FROM groups WHERE playlist_id = ?) AS groups',
          [playlistId, playlistId],
        )).single;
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
        await txn.delete(
          'import_seen',
          where: 'import_id = ?',
          whereArgs: [sessionId],
        );
        await txn.update(
          'import_sessions',
          {
            'state': 'done',
            'finished_at': DateTime.now().toUtc().millisecondsSinceEpoch,
            'items_parsed': parsed,
            'items_new': newCount,
            'items_changed': changedCount,
            'items_moved': movedCount,
            'items_removed': removedCount,
            'bytes_received': bytesReceived,
          },
          where: 'id = ?',
          whereArgs: [sessionId],
        );
        if (reporter.isCancelled) throw const CatalogImportCancelledException();
        return XtreamSectionImportResult(
          playlistId: playlistId,
          importSessionId: sessionId,
          itemCount: (counts['items']! as num).toInt(),
          groupCount: (counts['groups']! as num).toInt(),
          newCount: newCount,
          changedCount: changedCount,
          movedCount: movedCount,
          removedCount: removedCount,
        );
      });
      return result;
    } catch (error) {
      await _cleanupWarmImport(
        db,
        sessionId: sessionId,
        error: error,
        bytesReceived: bytesReceived,
        bytesTotal: null,
        parsedItems: parsed,
        rejectedItems: 0,
        newCount: 0,
        changedCount: 0,
        movedCount: 0,
      );
      rethrow;
    }
  }
}
