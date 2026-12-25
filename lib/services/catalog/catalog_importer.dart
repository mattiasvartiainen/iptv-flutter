import 'dart:async';
import 'dart:convert';

import 'package:sqflite_common/sqlite_api.dart';

import '../../models/content_item.dart';
import '../logging/app_logger.dart';
import '../metadata/content_metadata.dart' show safeArtworkUrl;
import '../security/url_redaction.dart';
import '../storage/storage_contracts.dart';
import '../telemetry/app_telemetry.dart';
import '../xtream/xtream_api_client.dart';
import '../xtream/xtream_authentication.dart';
import '../xtream/xtream_catalog_source.dart';
import '../xtream/xtream_stream_identity.dart';
import '../xtream/xtream_vod_metadata.dart';
import 'catalog_classifier.dart';
import 'catalog_hash.dart';
import 'catalog_import_coordinator.dart';
import 'catalog_import_progress.dart';
import 'catalog_import_protocol.dart' hide CatalogImportProgressCallback;
import 'catalog_import_worker.dart';
import 'catalog_normalizer.dart';
import 'catalog_query.dart';
import 'id_identity.dart';

part 'catalog_importer_warm.dart';
part 'catalog_importer_xtream.dart';
part 'catalog_importer_xtream_series.dart';

class CatalogImportResult {
  const CatalogImportResult({
    required this.playlistId,
    required this.importSessionId,
    required this.itemCount,
    required this.groupCount,
    required this.rejectedCount,
    required this.bodyHash,
    this.newCount = 0,
    this.changedCount = 0,
    this.movedCount = 0,
    this.removedCount = 0,
  });

  final String playlistId;
  final int importSessionId;
  final int itemCount;
  final int groupCount;
  final int rejectedCount;
  final int bodyHash;
  final int newCount;
  final int changedCount;
  final int movedCount;
  final int removedCount;
}

class XtreamPlaylistImportResult {
  const XtreamPlaylistImportResult({
    required this.apiFailures,
    required this.failedSections,
  });

  final Map<XtreamCatalogSection, Object> apiFailures;
  final Map<XtreamCatalogSection, Object> failedSections;
}

class CatalogImporter {
  CatalogImporter({
    required DatabaseAdapter databaseAdapter,
    CatalogImportCoordinator? coordinator,
    AppTelemetry telemetry = const NoopAppTelemetry(),
    AppLogger localSeriesCollisionLogger = const DebugAppLogger(),
  }) : _databaseAdapter = databaseAdapter,
       _telemetry = telemetry,
       _localSeriesCollisionLogger = localSeriesCollisionLogger,
       _coordinator =
           coordinator ?? CatalogImportCoordinator(telemetry: telemetry);

  final AppTelemetry _telemetry;
  final AppLogger _localSeriesCollisionLogger;
  final DatabaseAdapter _databaseAdapter;
  final CatalogImportCoordinator _coordinator;
  // Bump when parsing, identity, classification or request representation changes.
  static const _validatorVersion = 1;
  static final _strongEtag = RegExp(r'^"[\x21\x23-\x7e]*"$');

  Future<void> cancel(String playlistId) => _coordinator.cancel(playlistId);

  Future<XtreamPlaylistImportResult> importXtreamPlaylist({
    required String playlistId,
    required String playlistUrl,
    required int connectionRevision,
    required XtreamApiClient client,
    required String liveOutputFormat,
    CatalogImportProgressCallback? onProgress,
  }) {
    if (!const {'ts', 'm3u8'}.contains(liveOutputFormat)) {
      throw ArgumentError('A supported live output format is required.');
    }
    return _coordinator.run<XtreamPlaylistImportResult>(
      playlistId: playlistId,
      operationKey: 'xtream-playlist:$connectionRevision:$liveOutputFormat',
      onProgress: onProgress,
      operation: (reporter) async {
        final db = await _databaseAdapter.database;
        final apiFailures = <XtreamCatalogSection, Object>{};
        final failures = <XtreamCatalogSection, Object>{};
        for (final section in XtreamCatalogSection.values) {
          if (reporter.isCancelled) {
            throw const CatalogImportCancelledException();
          }
          await _checkXtreamSource(db, playlistId, connectionRevision);
          try {
            if (section == XtreamCatalogSection.series) {
              await _importXtreamSeries(
                playlistId: playlistId,
                connectionRevision: connectionRevision,
                client: client,
                reporter: reporter,
              );
            } else {
              await _importXtreamSection(
                playlistId: playlistId,
                connectionRevision: connectionRevision,
                section: section,
                client: client,
                liveOutputFormat: liveOutputFormat,
                reporter: reporter,
              );
            }
          } on XtreamCatalogImportException catch (error) {
            apiFailures[section] = error;
          } on FormatException catch (error) {
            apiFailures[section] = error;
          }
          if (!apiFailures.containsKey(section)) continue;
          if (reporter.isCancelled) {
            throw const CatalogImportCancelledException();
          }
          await _checkXtreamSource(db, playlistId, connectionRevision);
          try {
            await _importWarm(
              playlistId: playlistId,
              playlistUrl: playlistUrl,
              itemCount: 0,
              reporter: reporter,
              sectionKind: switch (section) {
                XtreamCatalogSection.live => 1,
                XtreamCatalogSection.movies => 2,
                XtreamCatalogSection.series => 3,
              },
              connectionRevision: connectionRevision,
            );
          } on CatalogImportWorkerException catch (error) {
            if (reporter.isCancelled) {
              throw const CatalogImportCancelledException();
            }
            failures[section] = error;
          } on FormatException catch (error) {
            await _checkXtreamSource(db, playlistId, connectionRevision);
            failures[section] = error;
          }
        }
        if (reporter.isCancelled) {
          throw const CatalogImportCancelledException();
        }
        return XtreamPlaylistImportResult(
          apiFailures: Map.unmodifiable(apiFailures),
          failedSections: Map.unmodifiable(failures),
        );
      },
    );
  }

  Future<XtreamSectionImportResult> importXtreamSection({
    required String playlistId,
    required int connectionRevision,
    required XtreamCatalogSection section,
    required XtreamApiClient client,
    String? liveOutputFormat,
    CatalogImportProgressCallback? onProgress,
  }) {
    if (section == XtreamCatalogSection.live &&
        !const {'ts', 'm3u8'}.contains(liveOutputFormat)) {
      throw ArgumentError('A supported live output format is required.');
    }
    return _coordinator.run<XtreamSectionImportResult>(
      playlistId: playlistId,
      operationKey:
          'xtream:${section.name}:$connectionRevision:$liveOutputFormat',
      onProgress: onProgress,
      operation: (reporter) => section == XtreamCatalogSection.series
          ? _importXtreamSeries(
              playlistId: playlistId,
              connectionRevision: connectionRevision,
              client: client,
              reporter: reporter,
            )
          : _importXtreamSection(
              playlistId: playlistId,
              connectionRevision: connectionRevision,
              section: section,
              client: client,
              liveOutputFormat: liveOutputFormat,
              reporter: reporter,
            ),
    );
  }

  Future<CatalogImportResult> importPlaylist({
    required String playlistId,
    required String playlistUrl,
    CatalogImportProgressCallback? onProgress,
  }) => _coordinator.run<CatalogImportResult>(
    playlistId: playlistId,
    onProgress: onProgress,
    operation: (reporter) => _importPlaylist(
      playlistId: playlistId,
      playlistUrl: playlistUrl,
      reporter: reporter,
    ),
  );

  Future<CatalogImportResult> _importPlaylist({
    required String playlistId,
    required String playlistUrl,
    required CatalogImportReporter reporter,
  }) async {
    final db = await _databaseAdapter.database;
    final rows = await db.rawQuery(
      'SELECT (SELECT COUNT(*) FROM items WHERE playlist_id = ?) AS total, '
      'EXISTS(SELECT 1 FROM series_v8 WHERE playlist_id = ?) AS has_series',
      [playlistId, playlistId],
    );
    final count = (rows.single['total'] as num).toInt();
    if (count == 0 && rows.single['has_series'] == 0) {
      return _importCold(
        playlistId: playlistId,
        playlistUrl: playlistUrl,
        reporter: reporter,
      );
    }
    return _importWarm(
      playlistId: playlistId,
      playlistUrl: playlistUrl,
      itemCount: count,
      reporter: reporter,
    );
  }

  Future<CatalogImportResult> importCold({
    required String playlistId,
    required String playlistUrl,
    CatalogImportProgressCallback? onProgress,
  }) => _coordinator.run<CatalogImportResult>(
    playlistId: playlistId,
    onProgress: onProgress,
    operation: (reporter) => _importCold(
      playlistId: playlistId,
      playlistUrl: playlistUrl,
      reporter: reporter,
    ),
  );

  Future<CatalogImportResult> _importCold({
    required String playlistId,
    required String playlistUrl,
    required CatalogImportReporter reporter,
  }) => _telemetry.measure(
    'playlist.import.cold',
    () => _importColdBody(
      playlistId: playlistId,
      playlistUrl: playlistUrl,
      reporter: reporter,
    ),
    attributes: {
      'import.path': 'cold',
      'sourceKind': sourceKindForImportUrl(playlistUrl),
    },
  );

  Future<CatalogImportResult> _importColdBody({
    required String playlistId,
    required String playlistUrl,
    required CatalogImportReporter reporter,
  }) async {
    final db = await _databaseAdapter.database;
    final existingRows = await db.rawQuery(
      'SELECT (SELECT COUNT(*) FROM items WHERE playlist_id = ?) AS total, '
      'EXISTS(SELECT 1 FROM series_v8 WHERE playlist_id = ?) AS has_series',
      [playlistId, playlistId],
    );
    final existingCount = (existingRows.single['total'] as num).toInt();
    if (existingCount != 0 || existingRows.single['has_series'] == 1) {
      throw StateError(
        'Cold catalog import requires an empty catalog; found $existingCount existing items or series.',
      );
    }

    final totalStopwatch = Stopwatch()..start();
    final sessionId = await db.insert('import_sessions', {
      'playlist_id': playlistId,
      'started_at': DateTime.now().toUtc().millisecondsSinceEpoch,
      'state': 'running',
      'tier': 'cold_import',
    });
    reporter.attachSession(sessionId);

    var bytesReceived = 0;
    int? bytesTotal;
    var parsedItems = 0;
    var acceptedItems = 0;
    var rejectedItems = 0;
    var lastProgressWrite = DateTime.fromMillisecondsSinceEpoch(0);
    CatalogImportWorkerHandle? worker;
    final parsedRows = <CatalogImportRow>[];

    Future<void> updateSessionProgress({bool force = false}) async {
      final now = DateTime.now();
      if (!force &&
          now.difference(lastProgressWrite) < const Duration(seconds: 1)) {
        return;
      }
      lastProgressWrite = now;
      await db.update(
        'import_sessions',
        {
          'bytes_received': bytesReceived,
          'bytes_total': bytesTotal,
          'items_parsed': parsedItems,
          'items_new': acceptedItems,
        },
        where: 'id = ? AND state IN (?, ?)',
        whereArgs: [sessionId, 'running', 'reconciling'],
      );
    }

    try {
      reporter.emit(
        CatalogImportProgress(
          phase: CatalogImportPhase.downloading,
          startedAt: reporter.startedAt,
          current: 0,
          currentOperation: 'downloading',
        ),
      );
      worker = await CatalogImportWorker.start(
        telemetry: _telemetry,
        playlistId: playlistId,
        playlistUrl: playlistUrl,
        sendAllRows: true,
        selectRows: (batch) async =>
            List<int>.generate(batch.itemKeys.length, (index) => index),
        onRows: (_, rows) async {
          if (rows.isEmpty) return;
          parsedRows.addAll(rows);
          acceptedItems += rows.length;
          reporter.emit(
            CatalogImportProgress(
              phase: CatalogImportPhase.importing,
              startedAt: reporter.startedAt,
              current: acceptedItems,
              parsedItems: parsedItems,
              stagedItems: acceptedItems,
              acceptedItems: acceptedItems,
              currentOperation: 'collecting_rows',
            ),
          );
          unawaited(updateSessionProgress());
        },
        onHeaders: (headers) {
          bytesTotal = headers.contentLength;
          reporter.emit(
            CatalogImportProgress(
              phase: CatalogImportPhase.downloading,
              startedAt: reporter.startedAt,
              current: 0,
              total: bytesTotal,
              currentOperation: 'response_headers',
            ),
          );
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
            ),
          );
          reporter.emit(
            CatalogImportProgress(
              phase: CatalogImportPhase.parsing,
              startedAt: reporter.startedAt,
              current: parsed,
              parsedItems: parsed,
              currentOperation: 'parsing',
            ),
          );
          unawaited(updateSessionProgress());
        },
      );
      reporter.onCancel(worker.cancel);
      final result = await worker.done;
      bytesReceived = result.bytesReceived;
      parsedItems = result.itemsParsed;
      bytesTotal = result.headers.contentLength;
      rejectedItems = result.itemsRejected;
      if (reporter.isCancelled) throw const CatalogImportCancelledException();
      _validateImportedPlaylist(result, acceptedItems);
      await updateSessionProgress(force: true);
      if (reporter.isCancelled) throw const CatalogImportCancelledException();

      reporter.emit(
        CatalogImportProgress(
          phase: CatalogImportPhase.importing,
          startedAt: reporter.startedAt,
          current: 0,
          total: acceptedItems,
          parsedItems: parsedItems,
          stagedItems: acceptedItems,
          acceptedItems: acceptedItems,
          rejectedItems: result.itemsRejected,
          currentOperation: 'bulk_writing',
        ),
      );
      var lastReportedWriteCount = 0;
      final groupCount = await _telemetry.measure(
        'db.import.bulk_load',
        () => _databaseAdapter.transaction((txn) async {
          await _insertColdRows(
            txn,
            playlistId: playlistId,
            rows: parsedRows,
            isCancelled: () => reporter.isCancelled,
            onProgress: (written) {
              if (written - lastReportedWriteCount < 1000 &&
                  written != acceptedItems) {
                return;
              }
              lastReportedWriteCount = written;
              reporter.emit(
                CatalogImportProgress(
                  phase: CatalogImportPhase.importing,
                  startedAt: reporter.startedAt,
                  current: written,
                  total: acceptedItems,
                  parsedItems: parsedItems,
                  stagedItems: acceptedItems,
                  acceptedItems: acceptedItems,
                  rejectedItems: result.itemsRejected,
                  currentOperation: 'bulk_writing',
                ),
              );
            },
          );
          if (reporter.isCancelled) {
            throw const CatalogImportCancelledException();
          }
          reporter.emit(
            CatalogImportProgress(
              phase: CatalogImportPhase.importing,
              startedAt: reporter.startedAt,
              currentOperation: 'finalizing',
            ),
          );
          final groupCount = await _telemetry.measure(
            'db.import.finalize',
            () => _finalizeColdImport(
              txn,
              playlistId: playlistId,
              playlistUrl: playlistUrl,
              sessionId: sessionId,
              acceptedItems: acceptedItems,
              result: result,
              totalStopwatch: totalStopwatch,
            ),
            attributes: const {'db.system': 'sqlite', 'import.path': 'cold'},
          );
          if (reporter.isCancelled) {
            throw const CatalogImportCancelledException();
          }
          return groupCount;
        }),
        attributes: const {'db.system': 'sqlite', 'import.path': 'cold'},
      );
      _telemetry.event(
        'playlist.import.counts',
        attributes: {
          'playlistId': playlistId,
          'importSessionId': sessionId,
          'importPath': 'cold',
          'sourceKind': sourceKindForImportUrl(playlistUrl),
          'new': acceptedItems,
          'changed': 0,
          'moved': 0,
          'removed': 0,
          'rejected': result.itemsRejected,
          'bytes': result.bytesReceived,
          'accepted': acceptedItems,
          'parsed': result.itemsParsed,
          'bodyHash': result.bodyHash,
          'elapsedMs': totalStopwatch.elapsedMilliseconds,
        },
      );
      reporter.emit(
        CatalogImportProgress(
          phase: CatalogImportPhase.indexing,
          startedAt: reporter.startedAt,
          current: 0,
          total: acceptedItems,
          indexedItems: 0,
          currentOperation: 'queued',
          message: 'Search indexing is queued.',
        ),
      );
      return CatalogImportResult(
        playlistId: playlistId,
        importSessionId: sessionId,
        itemCount: acceptedItems,
        groupCount: groupCount,
        rejectedCount: result.itemsRejected,
        bodyHash: result.bodyHash,
      );
    } catch (error) {
      await worker?.cancel();
      await _telemetry.measure(
        'db.import.cleanup',
        () => _cleanupFailedColdImport(
          db,
          playlistId: playlistId,
          sessionId: sessionId,
          error: error,
          bytesReceived: bytesReceived,
          bytesTotal: bytesTotal,
          parsedItems: parsedItems,
          acceptedItems: acceptedItems,
          rejectedItems: rejectedItems,
        ),
        attributes: const {'db.system': 'sqlite', 'import.path': 'cold'},
      );
      rethrow;
    }
  }

  Future<void> _insertColdRows(
    DatabaseExecutor txn, {
    required String playlistId,
    required List<CatalogImportRow> rows,
    required bool Function() isCancelled,
    required void Function(int written) onProgress,
  }) async {
    final groupKinds = <(int, String)>{};
    final firstOrdinalByGroup = <(int, String), int>{};
    for (final row in rows) {
      final group = (_groupKindValue(row.groupKind), row.groupTitle);
      groupKinds.add(group);
      firstOrdinalByGroup.putIfAbsent(group, () => row.ordinal);
    }

    for (final chunk in _chunks(groupKinds.toList(), 100)) {
      if (isCancelled()) throw const CatalogImportCancelledException();
      final values = <Object?>[];
      final placeholders = <String>[];
      for (final group in chunk) {
        placeholders.add('(?, ?, ?, ?, ?)');
        values
          ..add(playlistId)
          ..add(group.$1)
          ..add(group.$2)
          ..add(CatalogNormalizer.normalizeText(group.$2))
          ..add(firstOrdinalByGroup[group]);
      }
      await txn.rawInsert(
        'INSERT OR IGNORE INTO groups '
        '(playlist_id, kind, title, sort_title, ord) VALUES ${placeholders.join(', ')}',
        values,
      );
    }

    final groupIds = <(int, String), int>{};
    final groupList = groupKinds.toList(growable: false);
    for (final chunk in _chunks(groupList, 400)) {
      if (isCancelled()) throw const CatalogImportCancelledException();
      final predicates = List.filled(chunk.length, '(kind = ? AND title = ?)');
      final args = <Object?>[playlistId];
      for (final group in chunk) {
        args
          ..add(group.$1)
          ..add(group.$2);
      }
      final found = await txn.rawQuery(
        'SELECT id, kind, title FROM groups WHERE playlist_id = ? '
        'AND (${predicates.join(' OR ')})',
        args,
      );
      for (final row in found) {
        groupIds[(row['kind']! as int, row['title']! as String)] =
            row['id']! as int;
      }
    }

    var written = 0;
    for (final chunk in _chunks(rows, 50)) {
      if (isCancelled()) throw const CatalogImportCancelledException();
      final values = <Object?>[];
      final placeholders = <String>[];
      for (final row in chunk) {
        placeholders.add('(${List.filled(18, '?').join(', ')})');
        values
          ..add(playlistId)
          ..add(row.itemKey)
          ..add(row.contentHash)
          ..add(row.ordinal)
          ..add(_itemKindValue(row.itemKind))
          ..add(groupIds[(_groupKindValue(row.groupKind), row.groupTitle)])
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
        'INSERT INTO items '
        '(playlist_id, item_key, content_hash, ord, kind, group_id, title, '
        'sort_title, stream_url, logo_url, tvg_id, tvg_name, tvg_chno, xui_id, '
        'series_key, series_title, season_number, episode_number) '
        'VALUES ${placeholders.join(', ')}',
        values,
      );
      written += chunk.length;
      onProgress(written);
    }

    if (isCancelled()) throw const CatalogImportCancelledException();
    await txn.rawInsert(
      '''
INSERT INTO items_fts_queue(
  item_id, playlist_id, operation, old_title, priority, queued_at
)
SELECT id, playlist_id, 'upsert', NULL, kind, ?
FROM items WHERE playlist_id = ?
ON CONFLICT(item_id) DO UPDATE SET
  operation = 'upsert',
  priority = excluded.priority,
  queued_at = excluded.queued_at
''',
      [DateTime.now().millisecondsSinceEpoch, playlistId],
    );
  }

  Future<int> _finalizeColdImport(
    DatabaseExecutor txn, {
    required String playlistId,
    required String playlistUrl,
    required int sessionId,
    required int acceptedItems,
    required CatalogImportWorkerResult result,
    required Stopwatch totalStopwatch,
  }) async {
    await txn.update(
      'import_sessions',
      {
        'state': 'reconciling',
        'items_parsed': result.itemsParsed,
        'items_rejected': result.itemsRejected,
        'items_new': acceptedItems,
        'items_changed': 0,
        'items_moved': 0,
        'items_removed': 0,
        'bytes_received': result.bytesReceived,
        'bytes_total': result.headers.contentLength,
      },
      where: 'id = ?',
      whereArgs: [sessionId],
    );
    await txn.rawUpdate(
      '''
UPDATE groups
SET item_count = (
  SELECT COUNT(*) FROM items i WHERE i.group_id = groups.id
)
WHERE playlist_id = ?
''',
      [playlistId],
    );
    await txn.delete(
      'series_v8',
      where: 'playlist_id = ?',
      whereArgs: [playlistId],
    );
    await txn.rawInsert(
      '''
INSERT INTO series_v8 (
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
    final groups = await txn.rawQuery(
      'SELECT COUNT(*) AS group_count FROM groups WHERE playlist_id = ?',
      [playlistId],
    );
    final groupCount = (groups.single['group_count'] as num).toInt();
    await txn.update(
      'import_sessions',
      {
        'state': 'done',
        'finished_at': DateTime.now().toUtc().millisecondsSinceEpoch,
        'stage_timings': jsonEncode({
          'total': totalStopwatch.elapsedMilliseconds,
        }),
      },
      where: 'id = ?',
      whereArgs: [sessionId],
    );
    await _saveValidator(
      txn,
      playlistId: playlistId,
      playlistUrl: playlistUrl,
      itemCount: acceptedItems,
      result: result,
    );
    return groupCount;
  }

  Future<void> _saveValidator(
    DatabaseExecutor txn, {
    required String playlistId,
    required String playlistUrl,
    required int itemCount,
    required CatalogImportWorkerResult result,
  }) async {
    final etag = result.headers.etag;
    final usable =
        !result.headers.redirected &&
        etag != null &&
        etag.length <= 512 &&
        _strongEtag.hasMatch(etag);
    final rows = await txn.query(
      'playlists',
      columns: ['source_revision'],
      where: 'id = ?',
      whereArgs: [playlistId],
      limit: 1,
    );
    if (rows.isEmpty) return;
    await txn.update(
      'playlists',
      {
        'source_content_hash': result.bodyHash,
        'source_content_length': result.bytesReceived,
        'source_etag': usable ? etag : null,
        'source_last_modified': result.headers.lastModified,
        'validator_source_id': usable
            ? strongStableId('playlist-source', playlistUrl)
            : null,
        'validator_version': usable ? _validatorVersion : null,
        'validator_item_count': usable ? itemCount : null,
        'validator_source_revision': usable
            ? rows.single['source_revision']
            : null,
      },
      where: 'id = ?',
      whereArgs: [playlistId],
    );
  }

  Future<void> _cleanupFailedColdImport(
    DatabaseExecutor db, {
    required String playlistId,
    required int sessionId,
    required Object error,
    required int bytesReceived,
    required int? bytesTotal,
    required int parsedItems,
    required int acceptedItems,
    required int rejectedItems,
  }) async {
    await _databaseAdapter.transaction((txn) async {
      await txn.delete(
        'items_fts_queue',
        where: 'playlist_id = ?',
        whereArgs: [playlistId],
      );
      await txn.delete(
        'items',
        where: 'playlist_id = ?',
        whereArgs: [playlistId],
      );
      await txn.delete(
        'series_v8',
        where: 'playlist_id = ?',
        whereArgs: [playlistId],
      );
      await txn.delete(
        'groups',
        where: 'playlist_id = ?',
        whereArgs: [playlistId],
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
          'items_new': acceptedItems,
          'items_rejected': rejectedItems,
          'error': redactSensitiveText(error.toString()),
        },
        where: 'id = ?',
        whereArgs: [sessionId],
      );
    });
  }

  void _validateImportedPlaylist(
    CatalogImportWorkerResult result,
    int accepted,
  ) {
    if (result.itemsRejected > 0) {
      throw const FormatException(
        'Playlist contains invalid or incomplete entries.',
      );
    }
    if (accepted == 0) {
      throw const FormatException('Playlist contains no playable entries.');
    }
  }

  static int _itemKindValue(CatalogItemKind kind) => switch (kind) {
    CatalogItemKind.live => 1,
    CatalogItemKind.movie => 2,
    CatalogItemKind.episode => 3,
    CatalogItemKind.unknown => throw StateError('Unknown catalog item kind.'),
  };

  static int _groupKindValue(CatalogGroupKind kind) => switch (kind) {
    CatalogGroupKind.live => 1,
    CatalogGroupKind.movie => 2,
    CatalogGroupKind.series => 3,
  };

  static Iterable<List<T>> _chunks<T>(List<T> values, int size) sync* {
    for (var offset = 0; offset < values.length; offset += size) {
      final end = (offset + size).clamp(0, values.length);
      yield values.sublist(offset, end);
    }
  }
}

String sourceKindForImportUrl(String playlistUrl) {
  final path = Uri.tryParse(playlistUrl)?.path.toLowerCase() ?? '';
  return path.endsWith('/get.php') || path.endsWith('/player_api.php')
      ? 'xtream'
      : 'm3u';
}
