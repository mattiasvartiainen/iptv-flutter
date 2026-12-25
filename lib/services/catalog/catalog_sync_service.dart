import 'package:sqflite_common/sqlite_api.dart';

import '../errors/app_issue.dart';
import '../errors/playlist_issue_mapper.dart';
import '../logging/app_logger.dart';
import '../security/url_redaction.dart';
import '../sources/xtream_source_detection.dart';
import '../storage/storage_contracts.dart';
import '../xtream/xtream_api_client.dart';
import '../xtream/xtream_catalog_source.dart';
import 'catalog_import_worker.dart';
import 'catalog_importer.dart';
import 'catalog_repository.dart';
import 'catalog_search_indexer.dart';
import 'id_identity.dart';

/// Decides when a playlist is imported and runs the v9 [CatalogImporter].
///
/// Concurrent loads for one playlist share a single import through the
/// importer's coordinator; search indexing is paused for the duration.
class CatalogSyncService implements CatalogRepository {
  CatalogSyncService({
    required DatabaseAdapter databaseAdapter,
    required CatalogImporter importer,
    required CatalogSearchIndexer searchIndexer,
    XtreamApiClient? xtreamClient,
    Future<int?> Function(String playlistId, String playlistUrl)?
    resolveXtreamImportRevision,
    AppLogger logger = const DebugAppLogger(),
  }) : _databaseAdapter = databaseAdapter,
       _importer = importer,
       _searchIndexer = searchIndexer,
       _xtreamClient = xtreamClient,
       _resolveXtreamImportRevision = resolveXtreamImportRevision,
       _logger = logger;

  final DatabaseAdapter _databaseAdapter;
  final CatalogImporter _importer;
  final CatalogSearchIndexer _searchIndexer;
  final XtreamApiClient? _xtreamClient;
  final Future<int?> Function(String playlistId, String playlistUrl)?
  _resolveXtreamImportRevision;
  final AppLogger _logger;
  final _refreshedThisSession = <String, int>{};

  @override
  Future<CatalogLoadResult> load({
    required String playlistUrl,
    String? playlistId,
    String? playlistName,
    CatalogLoadPolicy policy = CatalogLoadPolicy.cacheFirst,
    CatalogImportProgressCallback? onProgress,
  }) async {
    final resolvedPlaylistId =
        playlistId ?? await _resolvePlaylistId(playlistUrl);

    final db = await _databaseAdapter.database;
    final cachedItems = await _countItems(db, resolvedPlaylistId);
    if (policy == CatalogLoadPolicy.cacheOnly) {
      return CatalogLoadResult(
        playlistId: resolvedPlaylistId,
        itemCount: cachedItems,
      );
    }
    if (policy == CatalogLoadPolicy.cacheFirst && cachedItems > 0) {
      final refreshDue = await _isRefreshDue(
        db,
        playlistId: resolvedPlaylistId,
      );
      if (!refreshDue) {
        return CatalogLoadResult(
          playlistId: resolvedPlaylistId,
          itemCount: cachedItems,
        );
      }
    }
    await _ensurePlaylistRefreshSettings(db, resolvedPlaylistId);
    final sourceRevision = await _sourceRevision(db, resolvedPlaylistId);
    var startedXtreamImport = false;
    try {
      final imported = await _searchIndexer.whilePaused(
        resolvedPlaylistId,
        () async {
          final revision = await _resolveXtreamImportRevision?.call(
            resolvedPlaylistId,
            playlistUrl,
          );
          if (revision == null) {
            final result = await _importer.importPlaylist(
              playlistId: resolvedPlaylistId,
              playlistUrl: playlistUrl,
              onProgress: onProgress,
            );
            await _markRefreshSuccess(
              db,
              playlistId: resolvedPlaylistId,
              completedAt: DateTime.now().toUtc(),
            );
            if (sourceRevision != null) {
              _refreshedThisSession[resolvedPlaylistId] = sourceRevision;
            }
            return CatalogLoadResult(
              playlistId: result.playlistId,
              itemCount: result.itemCount,
            );
          }
          final client = _xtreamClient;
          if (client == null) {
            throw StateError('Xtream import client is not configured.');
          }
          startedXtreamImport = true;
          final result = await _importer.importXtreamPlaylist(
            playlistId: resolvedPlaylistId,
            playlistUrl: playlistUrl,
            connectionRevision: revision,
            client: client,
            liveOutputFormat:
                standardXtreamPlaylistOutput(playlistUrl) ?? 'm3u8',
            onProgress: onProgress,
          );
          final count = await _countItems(db, resolvedPlaylistId);
          for (final entry in result.apiFailures.entries) {
            _logger.warning(
              'xtream_section_import_failed',
              context: _sectionFailureContext(resolvedPlaylistId, entry),
            );
          }
          for (final entry in result.failedSections.entries) {
            _logger.warning(
              'xtream_section_fallback_failed',
              context: _sectionFailureContext(resolvedPlaylistId, entry),
            );
          }
          if (result.failedSections.isNotEmpty && count == 0) {
            throw result.failedSections.values.first;
          }
          if (result.failedSections.isEmpty) {
            await _markRefreshSuccess(
              db,
              playlistId: resolvedPlaylistId,
              completedAt: DateTime.now().toUtc(),
              connectionRevision: revision,
            );
            if (sourceRevision != null) {
              _refreshedThisSession[resolvedPlaylistId] = sourceRevision;
            }
          }
          final warning = result.failedSections.isNotEmpty
              ? const AppIssue(
                  kind: AppIssueKind.unknown,
                  source: AppIssueSource.playlistImport,
                  title: 'Some sections could not be refreshed',
                  message:
                      'Other sections remain available. Retry the playlist refresh.',
                )
              : result.apiFailures.isNotEmpty
              ? const AppIssue(
                  kind: AppIssueKind.unknown,
                  source: AppIssueSource.playlistImport,
                  title: 'Compatibility import used',
                  message:
                      'Some sections were imported from the playlist because the Xtream API import could not complete.',
                )
              : null;
          return CatalogLoadResult(
            playlistId: resolvedPlaylistId,
            itemCount: count,
            warning: warning,
          );
        },
      );
      _searchIndexer.scheduleIndexing(resolvedPlaylistId);
      return imported;
    } catch (error, stackTrace) {
      if (startedXtreamImport) {
        _searchIndexer.scheduleIndexing(resolvedPlaylistId);
      }
      if (policy != CatalogLoadPolicy.cacheFirst || cachedItems == 0) rethrow;
      if (error is! CatalogImportWorkerException && error is! FormatException) {
        rethrow;
      }
      final issue = playlistIssueFor(error);
      _logger.error(
        'playlist_automatic_refresh_failed',
        error: redactSensitiveText(error.toString()),
        stackTrace: StackTrace.fromString(
          redactSensitiveText(stackTrace.toString()),
        ),
        context: {'playlistId': resolvedPlaylistId, 'kind': issue.kind.name},
      );
      return CatalogLoadResult(
        playlistId: resolvedPlaylistId,
        itemCount: cachedItems,
        warning: issue,
      );
    }
  }

  Future<void> cancelImport(String playlistId) => _importer.cancel(playlistId);

  Map<String, Object?> _sectionFailureContext(
    String playlistId,
    MapEntry<XtreamCatalogSection, Object> entry,
  ) {
    final error = entry.value;
    return {
      'playlistId': playlistId,
      'import.section': entry.key.name,
      'import.failure_reason': switch (error) {
        XtreamCatalogImportException(:final failure) => failure.name,
        XtreamSeriesIdentityException(:final message) => message,
        FormatException(:final message) => switch (message) {
          'Playlist source changed during import.' ||
          'Invalid Xtream series category.' ||
          'Ambiguous existing Xtream stream identity.' ||
          'Invalid Xtream stream identity.' ||
          'Invalid Xtream section category.' ||
          'Invalid Xtream stream format.' ||
          'Conflicting Xtream stream identity.' ||
          'Xtream section is empty.' ||
          'Playlist fallback section is empty.' ||
          'Playlist contains invalid or incomplete entries.' ||
          'Playlist contains no playable entries.' ||
          'Conflicting playlist item identity.' => message,
          _ => 'Playlist data failed validation.',
        },
        CatalogImportWorkerException(:final errorType) => switch (errorType) {
          'HttpException' => 'The playlist HTTP request failed.',
          'TimeoutException' => 'The playlist request timed out.',
          'HandshakeException' => 'The playlist TLS negotiation failed.',
          'SocketException' => 'The playlist connection failed.',
          'FormatException' => 'The playlist response could not be parsed.',
          _ => 'The playlist worker could not complete the import.',
        },
        _ => 'The section import could not complete.',
      },
      if (error is XtreamCatalogImportException) ...{
        'import.api_action': error.failedAction,
        'statusCode': error.statusCode,
      },
      if (error is CatalogImportWorkerException)
        'statusCode': error.diagnostics['http.response.status_code'],
      'error': redactSensitiveText(error.toString()),
    };
  }

  Future<XtreamSectionImportResult> importXtreamSection({
    required String playlistId,
    required int connectionRevision,
    required XtreamCatalogSection section,
    required XtreamApiClient client,
    String? liveOutputFormat,
    CatalogImportProgressCallback? onProgress,
  }) async {
    final result = await _searchIndexer.whilePaused(
      playlistId,
      () => _importer.importXtreamSection(
        playlistId: playlistId,
        connectionRevision: connectionRevision,
        section: section,
        client: client,
        liveOutputFormat: liveOutputFormat,
        onProgress: onProgress,
      ),
    );
    _searchIndexer.scheduleIndexing(playlistId);
    return result;
  }

  /// Aborts sessions left `running`/`reconciling` by a previous process,
  /// discarding a partial cold catalog and any warm-refresh scratch rows.
  Future<void> recoverAbandonedImports() async {
    final db = await _databaseAdapter.database;
    final abandoned = await db.query(
      'import_sessions',
      columns: const ['id', 'playlist_id', 'tier'],
      where: 'state IN (?, ?)',
      whereArgs: ['running', 'reconciling'],
    );
    for (final session in abandoned) {
      final sessionId = session['id']! as int;
      final playlistId = session['playlist_id']! as String;
      final tier = session['tier'];
      final isColdImport = tier == 'cold_import';
      final isWarmImport = tier == 'row_diff';
      await _databaseAdapter.transaction((txn) async {
        if (isColdImport) {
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
        } else if (isWarmImport) {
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
        }
        await txn.update(
          'import_sessions',
          {
            'state': 'aborted',
            'finished_at': DateTime.now().toUtc().millisecondsSinceEpoch,
            'error': 'Import interrupted by application shutdown.',
          },
          where: 'id = ?',
          whereArgs: [sessionId],
        );
      });
    }
  }

  Future<int> _countItems(DatabaseExecutor db, String playlistId) async {
    final rows = await db.rawQuery(
      'SELECT (SELECT COUNT(*) FROM items WHERE playlist_id = ?) + '
      '(SELECT COUNT(*) FROM series_v8 s WHERE s.playlist_id = ? '
      'AND NOT EXISTS (SELECT 1 FROM items i WHERE i.series_key = s.series_key)) '
      'AS item_count',
      [playlistId, playlistId],
    );
    return (rows.single['item_count'] as num).toInt();
  }

  Future<bool> _isRefreshDue(
    DatabaseExecutor db, {
    required String playlistId,
  }) async {
    final rows = await db.query(
      'playlist_settings',
      columns: const ['refresh_enabled', 'refresh_mode', 'next_refresh_at'],
      where: 'playlist_id = ?',
      whereArgs: [playlistId],
      limit: 1,
    );
    if (rows.isEmpty) return true;

    final row = rows.first;
    final refreshEnabled = (row['refresh_enabled'] as int? ?? 1) == 1;
    if (!refreshEnabled) return false;

    final refreshMode = (row['refresh_mode'] as String?) ?? 'weekly';
    if (refreshMode == 'manual') return false;
    if (refreshMode == 'on_startup') {
      final revision = await _sourceRevision(db, playlistId);
      return revision == null || _refreshedThisSession[playlistId] != revision;
    }

    final nextRefreshRaw = row['next_refresh_at'] as String?;
    if (nextRefreshRaw == null || nextRefreshRaw.isEmpty) return true;

    final nextRefreshAt = DateTime.tryParse(nextRefreshRaw)?.toUtc();
    if (nextRefreshAt == null) return true;

    final now = DateTime.now().toUtc();
    return now.isAfter(nextRefreshAt) || now.isAtSameMomentAs(nextRefreshAt);
  }

  Future<int?> _sourceRevision(DatabaseExecutor db, String playlistId) async {
    final rows = await db.query(
      'playlists',
      columns: const ['source_revision'],
      where: 'id = ?',
      whereArgs: [playlistId],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.single['source_revision'] as int;
  }

  Future<void> _ensurePlaylistRefreshSettings(
    DatabaseExecutor db,
    String playlistId,
  ) async {
    final settingsRows = await db.query(
      'playlist_settings',
      columns: const ['playlist_id'],
      where: 'playlist_id = ?',
      whereArgs: [playlistId],
      limit: 1,
    );
    if (settingsRows.isNotEmpty) return;

    final playlistRows = await db.query(
      'playlists',
      columns: const ['id'],
      where: 'id = ?',
      whereArgs: [playlistId],
      limit: 1,
    );
    if (playlistRows.isEmpty) return;

    await db.insert('playlist_settings', {
      'playlist_id': playlistId,
      'refresh_enabled': 1,
      'refresh_mode': 'every_3_days',
      'refresh_interval_hours': 72,
      'last_refresh_at': null,
      'next_refresh_at': null,
      'last_refresh_status': null,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<void> _markRefreshSuccess(
    DatabaseExecutor db, {
    required String playlistId,
    required DateTime completedAt,
    int? connectionRevision,
  }) async {
    final completedIso = completedAt.toUtc().toIso8601String();
    final settingsRows = await db.query(
      'playlist_settings',
      columns: const [
        'refresh_interval_hours',
        'refresh_enabled',
        'refresh_mode',
      ],
      where: 'playlist_id = ?',
      whereArgs: [playlistId],
      limit: 1,
    );

    String? nextRefreshIso;
    if (settingsRows.isNotEmpty) {
      final row = settingsRows.first;
      final refreshEnabled = (row['refresh_enabled'] as int? ?? 1) == 1;
      if (refreshEnabled && row['refresh_mode'] != 'on_startup') {
        final intervalHours = row['refresh_interval_hours'] as int? ?? 168;
        nextRefreshIso = completedAt
            .toUtc()
            .add(Duration(hours: intervalHours))
            .toIso8601String();
      }
    }

    final updated = await db.update(
      'playlist_settings',
      {
        'last_refresh_at': completedIso,
        'next_refresh_at': nextRefreshIso,
        'last_refresh_status': 'success',
        'updated_at': completedIso,
      },
      where: connectionRevision == null
          ? 'playlist_id = ?'
          : 'playlist_id = ? AND EXISTS (SELECT 1 FROM playlists p '
                'WHERE p.id = playlist_settings.playlist_id AND p.source_revision = ? '
                "AND p.enabled = 1 AND p.source_api_enabled = 1 AND p.source_verification = 'verified')",
      whereArgs: [playlistId, ?connectionRevision],
    );
    if (connectionRevision != null && updated != 1) {
      throw const FormatException('Playlist source changed during import.');
    }
  }

  Future<String> _resolvePlaylistId(String playlistUrl) async {
    final strongId = strongStableId('playlist', playlistUrl);
    final legacyId = legacyStableId('id', 'playlist|$playlistUrl');
    final db = await _databaseAdapter.database;

    final strongRows = await db.query(
      'playlists',
      columns: const ['id'],
      where: 'id = ?',
      whereArgs: [strongId],
      limit: 1,
    );
    if (strongRows.isNotEmpty) return strongId;

    final legacyRows = await db.query(
      'playlists',
      columns: const ['id'],
      where: 'id = ?',
      whereArgs: [legacyId],
      limit: 1,
    );
    if (legacyRows.isNotEmpty) return legacyId;

    return strongId;
  }
}
