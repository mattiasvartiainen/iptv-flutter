import 'dart:async';

import 'package:sqflite_common/sqlite_api.dart';

import '../../models/content_item.dart';
import '../logging/app_logger.dart';
import '../security/url_redaction.dart';
import '../storage/storage_contracts.dart';
import '../xtream/xtream_api_client.dart';
import '../xtream/xtream_authentication.dart';
import '../xtream/xtream_stream_identity.dart';
import 'catalog_classifier.dart';
import 'catalog_hash.dart';
import 'catalog_import_coordinator.dart';
import 'catalog_import_protocol.dart' show CatalogImportCancelledException;
import 'catalog_importer.dart';
import 'catalog_normalizer.dart';
import 'catalog_query.dart';
import 'catalog_search_indexer.dart';

class XtreamEpisodeLoader {
  XtreamEpisodeLoader({
    required DatabaseAdapter databaseAdapter,
    required CatalogImportCoordinator coordinator,
    required CatalogSearchIndexer searchIndexer,
    required XtreamApiClient client,
    AppLogger logger = const DebugAppLogger(),
  }) : _databaseAdapter = databaseAdapter,
       _coordinator = coordinator,
       _searchIndexer = searchIndexer,
       _client = client,
       _logger = logger;

  final DatabaseAdapter _databaseAdapter;
  final CatalogImportCoordinator _coordinator;
  final CatalogSearchIndexer _searchIndexer;
  final XtreamApiClient _client;
  final AppLogger _logger;

  Future<void> ensureEpisodes(int seriesKey) async {
    final db = await _databaseAdapter.database;
    final rows = await _binding(db, seriesKey);
    if (rows.isEmpty) return;
    final initial = rows.single;
    final playlistId = initial['playlist_id']! as String;
    final cached = (initial['episode_count']! as num).toInt();
    if (initial['needs_refresh'] == 0 && cached > 0) return;
    try {
      await _searchIndexer.whilePaused(
        playlistId,
        () => _coordinator.run<void>(
          playlistId: playlistId,
          operationKey: 'xtream-episodes:$seriesKey',
          operation: (reporter) => _load(
            playlistId: playlistId,
            seriesKey: seriesKey,
            reporter: reporter,
          ),
        ),
      );
      _searchIndexer.scheduleIndexing(playlistId);
    } on CatalogImportConflictException {
      if (cached == 0) rethrow;
      _logger.warning(
        'xtream_episode_refresh_deferred',
        context: {'playlistId': playlistId},
      );
    } on XtreamCatalogImportException catch (error) {
      if (cached == 0) rethrow;
      _logger.warning(
        'xtream_episode_refresh_failed',
        context: {'playlistId': playlistId, 'failure': error.failure.name},
      );
    } on FormatException catch (error) {
      if (cached == 0) rethrow;
      _logger.warning(
        'xtream_episode_refresh_failed',
        context: {
          'playlistId': playlistId,
          'error': redactSensitiveText(error.toString()),
        },
      );
    }
  }

  Future<List<Map<String, Object?>>> _binding(
    DatabaseExecutor db,
    int seriesKey,
  ) => db.rawQuery(
    '''
SELECT x.playlist_id, x.provider_series_id, x.source_revision, x.needs_refresh,
       x.membership_verified, s.title, s.group_id, g.title AS group_title,
       p.source_revision AS current_revision, p.source_api_enabled,
       p.source_verification, p.enabled,
       (SELECT COUNT(*) FROM items i WHERE i.playlist_id = s.playlist_id
        AND i.series_key = s.series_key AND i.kind = 3) AS episode_count
FROM xtream_series_sources x JOIN series_v8 s ON s.series_key = x.series_key
JOIN groups g ON g.id = s.group_id JOIN playlists p ON p.id = x.playlist_id
WHERE x.series_key = ? AND s.playlist_id = x.playlist_id
''',
    [seriesKey],
  );

  Future<void> _load({
    required String playlistId,
    required int seriesKey,
    required CatalogImportReporter reporter,
  }) async {
    final db = await _databaseAdapter.database;
    final rows = await _binding(db, seriesKey);
    if (rows.isEmpty || rows.single['playlist_id'] != playlistId) {
      throw const FormatException('Series source changed during loading.');
    }
    final binding = rows.single;
    final revision = binding['source_revision']! as int;
    if (binding['current_revision'] != revision ||
        binding['source_api_enabled'] != 1 ||
        binding['source_verification'] != 'verified' ||
        binding['enabled'] != 1) {
      throw const FormatException('Series source is no longer verified.');
    }
    if (binding['needs_refresh'] == 0 && binding['episode_count'] != 0) return;
    final cancellation = XtreamCancellation();
    reporter.onCancel(cancellation.cancel);
    final credentials = await Future.any<XtreamCredentials?>([
      _client.resolveCredentials(playlistId, revision),
      cancellation.whenCancelled.then(
        (_) => throw const CatalogImportCancelledException(),
      ),
    ]);
    if (credentials == null || !credentials.confirmed) {
      throw const XtreamCatalogImportException(
        XtreamAuthFailure.missingCredentials,
      );
    }
    final response = await _client.getCatalogEpisodes(
      playlistId: playlistId,
      connectionRevision: revision,
      seriesId: binding['provider_series_id']! as String,
      seriesTitle: binding['title']! as String,
      cancellation: cancellation,
    );
    if (reporter.isCancelled ||
        response.failure == XtreamAuthFailure.cancelled) {
      throw const CatalogImportCancelledException();
    }
    if (response.failure != null) {
      throw XtreamCatalogImportException(response.failure!);
    }
    final currentCredentials = await Future.any<XtreamCredentials?>([
      _client.resolveCredentials(playlistId, revision),
      cancellation.whenCancelled.then(
        (_) => throw const CatalogImportCancelledException(),
      ),
    ]);
    if (currentCredentials == null ||
        !currentCredentials.confirmed ||
        currentCredentials.endpoint != credentials.endpoint ||
        currentCredentials.username != credentials.username ||
        currentCredentials.password != credentials.password) {
      throw const FormatException('Series source changed during loading.');
    }
    await _databaseAdapter.transaction((txn) async {
      final current = await _binding(txn, seriesKey);
      if (current.isEmpty ||
          current.single['playlist_id'] != playlistId ||
          current.single['provider_series_id'] !=
              binding['provider_series_id'] ||
          current.single['source_revision'] != revision ||
          current.single['current_revision'] != revision ||
          current.single['source_api_enabled'] != 1 ||
          current.single['source_verification'] != 'verified' ||
          current.single['enabled'] != 1 ||
          current.single['title'] != binding['title'] ||
          current.single['group_id'] != binding['group_id']) {
        throw const FormatException('Series source changed during loading.');
      }
      final oldRows = await txn.query(
        'items',
        where: 'playlist_id = ? AND series_key = ? AND kind = 3',
        whereArgs: [playlistId, seriesKey],
      );
      final previous = <String, Map<String, Object?>>{};
      for (final row in oldRows) {
        final id = xtreamStreamId(
          row['stream_url']! as String,
          credentials,
          kind: 'series',
        );
        if (id == null || previous.containsKey(id)) {
          throw const FormatException('Ambiguous existing episode identity.');
        }
        previous[id] = row;
      }
      final receivedIds = response.episodes
          .map((episode) => episode.id)
          .toSet();
      if (current.single['membership_verified'] != 1 &&
          !previous.keys.every(receivedIds.contains)) {
        throw const FormatException(
          'Existing episodes do not match this series.',
        );
      }
      final groupId = binding['group_id']! as int;
      final group = binding['group_title']! as String;
      final seriesTitle = binding['title']! as String;
      final now = DateTime.now().millisecondsSinceEpoch;
      for (var index = 0; index < response.episodes.length; index++) {
        if (reporter.isCancelled) throw const CatalogImportCancelledException();
        final episode = response.episodes[index];
        final old = previous[episode.id];
        final endpoint = credentials.endpoint;
        final url =
            old?['stream_url'] as String? ??
            endpoint
                .replace(
                  pathSegments: [
                    ...endpoint.pathSegments.take(
                      endpoint.pathSegments.length - 1,
                    ),
                    'series',
                    credentials.username,
                    credentials.password,
                    '${episode.id}.${episode.containerExtension}',
                  ],
                )
                .toString();
        final key = old?['item_key'] as int? ?? itemKey(url);
        final collision = await txn.query(
          'items',
          columns: ['series_key'],
          where: 'playlist_id = ? AND item_key = ?',
          whereArgs: [playlistId, key],
          limit: 1,
        );
        if (collision.isNotEmpty &&
            (old == null || collision.single['series_key'] != seriesKey)) {
          throw const FormatException('Conflicting episode identity.');
        }
        final season = episode.seasonNumber.toString().padLeft(2, '0');
        final number = episode.episodeNumber.toString().padLeft(2, '0');
        final title =
            '$seriesTitle S${season}E$number - ${redactSensitiveText(episode.title)}';
        final metadata = {'xui-id': episode.id};
        final item = ContentItem(
          id: '',
          title: title,
          type: ContentType.vod,
          streamUrl: url,
          group: group,
          metadata: metadata,
          isEpisode: true,
        );
        final hash = contentItemHash(
          item,
          CatalogClassification(
            itemKind: CatalogItemKind.episode,
            groupKind: CatalogGroupKind.series,
            reason: 'xtream_api',
            episodeMatch: SeriesEpisodeMatch(
              seriesTitle: seriesTitle,
              seasonNumber: episode.seasonNumber,
              episodeNumber: episode.episodeNumber,
            ),
          ),
        );
        if (old != null) {
          await _queue(
            txn,
            old['id']! as int,
            playlistId,
            'upsert',
            old['title']! as String,
            now,
          );
        }
        await txn.rawInsert(
          '''
INSERT INTO items(playlist_id, item_key, content_hash, ord, kind, group_id,
  title, sort_title, stream_url, xui_id, series_key, series_title,
  season_number, episode_number)
VALUES (?, ?, ?, ?, 3, ?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(playlist_id, item_key) DO UPDATE SET
  content_hash = excluded.content_hash, ord = excluded.ord, kind = excluded.kind,
  group_id = excluded.group_id, title = excluded.title, sort_title = excluded.sort_title,
  stream_url = excluded.stream_url, xui_id = excluded.xui_id,
  series_key = excluded.series_key, series_title = excluded.series_title,
  season_number = excluded.season_number, episode_number = excluded.episode_number
''',
          [
            playlistId,
            key,
            hash,
            index,
            groupId,
            title,
            CatalogNormalizer.normalizeText(title),
            url,
            episode.id,
            seriesKey,
            seriesTitle,
            episode.seasonNumber,
            episode.episodeNumber,
          ],
        );
        final stored = await txn.query(
          'items',
          columns: ['id'],
          where: 'playlist_id = ? AND item_key = ?',
          whereArgs: [playlistId, key],
        );
        await _queue(
          txn,
          stored.single['id']! as int,
          playlistId,
          'upsert',
          null,
          now,
        );
      }
      for (final entry in previous.entries) {
        if (receivedIds.contains(entry.key)) continue;
        final row = entry.value;
        await _queue(
          txn,
          row['id']! as int,
          playlistId,
          'delete',
          row['title']! as String,
          now,
        );
        await txn.delete('items', where: 'id = ?', whereArgs: [row['id']]);
      }
      await txn.update(
        'series_v8',
        {
          'episode_count': response.episodes.length,
          'season_count': response.episodes
              .map((e) => e.seasonNumber)
              .toSet()
              .length,
        },
        where: 'series_key = ?',
        whereArgs: [seriesKey],
      );
      await txn.update(
        'xtream_series_sources',
        {'needs_refresh': 0, 'membership_verified': 1},
        where: 'playlist_id = ? AND series_key = ?',
        whereArgs: [playlistId, seriesKey],
      );
      await txn.rawUpdate(
        '''
UPDATE groups SET item_count =
  (SELECT COUNT(*) FROM items i WHERE i.group_id = groups.id) +
  (SELECT COUNT(*) FROM series_v8 s WHERE s.group_id = groups.id AND NOT EXISTS
    (SELECT 1 FROM items i WHERE i.series_key = s.series_key))
WHERE id = ? AND playlist_id = ?
''',
        [groupId, playlistId],
      );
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
      if (reporter.isCancelled) throw const CatalogImportCancelledException();
    });
  }

  Future<void> _queue(
    DatabaseExecutor txn,
    int itemId,
    String playlistId,
    String operation,
    String? oldTitle,
    int now,
  ) async {
    await txn.rawInsert(
      '''
INSERT INTO items_fts_queue(item_id, playlist_id, operation, old_title, priority, queued_at)
VALUES (?, ?, ?, ?, 3, ?)
ON CONFLICT(item_id) DO UPDATE SET operation = excluded.operation,
  old_title = CASE WHEN items_fts_queue.operation = 'upsert' AND items_fts_queue.old_title IS NULL
    THEN NULL ELSE COALESCE(items_fts_queue.old_title, excluded.old_title) END,
  priority = excluded.priority, queued_at = excluded.queued_at
''',
      [itemId, playlistId, operation, oldTitle, now],
    );
  }
}
