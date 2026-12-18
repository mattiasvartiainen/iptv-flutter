import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/services/catalog/catalog_hash.dart';
import 'package:iptv_flutter/services/catalog/catalog_importer.dart';
import 'package:iptv_flutter/services/catalog/catalog_query.dart';
import 'package:iptv_flutter/services/catalog/catalog_search_indexer.dart';
import 'package:iptv_flutter/services/catalog/sqlite_catalog_query_service.dart';
import 'package:iptv_flutter/services/catalog/sqlite_catalog_repository.dart';
import 'package:iptv_flutter/services/catalog/user_library_repository.dart';
import 'package:iptv_flutter/services/storage/database_adapter.dart';

import '../../support/catalog_http_test_server.dart';
import '../../support/database_adapter.dart';

const String _alphaUrl = 'https://stream.test/alpha.m3u8';
const String _betaUrl = 'https://stream.test/beta.m3u8';

const String _playlist =
    '''#EXTM3U
#EXTINF:-1 group-title="News",Alpha News
$_alphaUrl
#EXTINF:-1 group-title="News",Beta News
$_betaUrl
''';

void main() {
  late SqfliteDatabaseAdapter adapter;
  late CatalogHttpTestServer server;
  late CatalogImporter importer;
  late SqliteUserLibraryRepository library;
  final alphaKey = hash64(_alphaUrl);
  final betaKey = hash64(_betaUrl);

  setUp(() async {
    adapter = createTestDatabaseAdapter(
      fileName:
          'iptv_test_user_library_${DateTime.now().microsecondsSinceEpoch}.sqlite',
    );
    addTearDown(adapter.close);
    server = await CatalogHttpTestServer.start(
      responses: {
        '/playlist.m3u': _playlist,
        '/recent.m3u': '''$_playlist
#EXTINF:-1 group-title="Movies",First movie
https://stream.test/movie/first.mp4
#EXTINF:-1 group-title="Movies",Second movie
https://stream.test/movie/second.mp4
#EXTINF:-1 group-title="Series",Show S01 E01
https://stream.test/series/one.mp4
#EXTINF:-1 group-title="Series",Show S02 E01
https://stream.test/series/two.mp4
#EXTINF:-1 group-title="Series",Other Show S01 E01
https://stream.test/series/other.mp4
#EXTINF:-1 group-title="Hidden",Hidden Show S01 E01
https://stream.test/series/hidden.mp4
#EXTINF:-1 group-title="Series",Marked Show S01 E01
https://stream.test/series/marked-one.mp4
#EXTINF:-1 group-title="Series",Marked Show S01 E02 [XXX]
https://stream.test/series/marked-two.mp4
''',
        '/without-alpha.m3u':
            '#EXTM3U\n#EXTINF:-1 group-title="News",Beta News\n$_betaUrl\n',
      },
    );
    addTearDown(server.close);
    importer = CatalogImporter(databaseAdapter: adapter);
    await importer.importPlaylist(
      playlistId: 'library',
      playlistUrl: server.url('/playlist.m3u'),
    );
    library = SqliteUserLibraryRepository(databaseAdapter: adapter);
  });

  test('favorites are idempotent, per profile, and removable', () async {
    final query = SqliteCatalogQueryService(
      databaseAdapter: adapter,
      searchIndexer: SqliteCatalogSearchIndexer(databaseAdapter: adapter),
    );
    final db = await adapter.database;
    final rows = await db.query(
      'items',
      columns: ['id'],
      where: 'item_key = ?',
      whereArgs: [alphaKey],
    );
    final item = await query.itemById(rows.single['id'].toString());
    expect(item?.catalogPlaylistId, 'library');
    expect(item?.catalogItemKey, alphaKey);
    expect(
      await library.isFavorite(playlistId: 'library', itemKey: alphaKey),
      isFalse,
    );
    await library.setFavorite(
      playlistId: 'library',
      itemKey: alphaKey,
      favorite: true,
    );
    await library.setFavorite(
      playlistId: 'library',
      itemKey: alphaKey,
      favorite: true,
    );

    expect(
      (await library.favoriteItems(playlistId: 'library')).map((i) => i.title),
      ['Alpha News'],
    );
    expect(
      await library.favoriteItems(playlistId: 'library', profileId: 'other'),
      isEmpty,
    );
    expect(
      await library.isFavorite(playlistId: 'library', itemKey: alphaKey),
      isTrue,
    );
    expect(
      await library.isFavorite(playlistId: 'other', itemKey: alphaKey),
      isFalse,
    );
    expect(
      await library.isFavorite(
        playlistId: 'library',
        itemKey: alphaKey,
        profileId: 'other',
      ),
      isFalse,
    );
    await adapter.close();
    expect(
      await library.isFavorite(playlistId: 'library', itemKey: alphaKey),
      isTrue,
    );

    await library.setFavorite(
      playlistId: 'library',
      itemKey: alphaKey,
      favorite: false,
    );
    expect(await library.favoriteItems(playlistId: 'library'), isEmpty);
    expect(
      await library.isFavorite(playlistId: 'library', itemKey: alphaKey),
      isFalse,
    );
  });

  test('playback progress is replaced per item', () async {
    expect(
      await library.playbackProgress(playlistId: 'library', itemKey: alphaKey),
      isNull,
    );

    await library.savePlaybackProgress(
      playlistId: 'library',
      itemKey: alphaKey,
      positionMs: 1000,
      durationMs: 9000,
    );
    await library.savePlaybackProgress(
      playlistId: 'library',
      itemKey: alphaKey,
      positionMs: 4000,
    );

    final progress = await library.playbackProgress(
      playlistId: 'library',
      itemKey: alphaKey,
    );
    expect(progress?.itemKey, alphaKey);
    expect(progress?.positionMs, 4000);
    expect(progress?.durationMs, isNull);
  });

  test('recently watched lists each item once, newest first', () async {
    await library.recordWatchHistory(
      playlistId: 'library',
      itemKey: alphaKey,
      completed: false,
    );
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await library.recordWatchHistory(
      playlistId: 'library',
      itemKey: betaKey,
      completed: true,
    );
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await library.recordWatchHistory(
      playlistId: 'library',
      itemKey: alphaKey,
      completed: true,
      positionMs: 500,
    );

    expect(
      (await library.recentlyWatchedItems(
        playlistId: 'library',
      )).map((item) => item.title),
      ['Alpha News', 'Beta News'],
    );
  });

  test(
    'Home Recent survives recreation and filters before applying its limit',
    () async {
      await library.recordWatchHistory(
        playlistId: 'library',
        itemKey: alphaKey,
        completed: false,
      );
      await library.recordWatchHistory(
        playlistId: 'library',
        itemKey: betaKey,
        completed: false,
      );
      await library.recordWatchHistory(
        playlistId: 'library',
        itemKey: alphaKey,
        completed: false,
      );
      final db = await adapter.database;
      final query = SqliteCatalogRepository(
        databaseAdapter: adapter,
        autoStartSearchIndexWorker: false,
      );
      List<String> titles(CatalogPage<RecentEntry> page) => page.items
          .map((entry) => (entry as RecentMediaEntry).item.title)
          .toList();
      expect(
        titles(await query.recentPage('library', kind: CatalogGroupKind.live)),
        ['Alpha News', 'Beta News'],
      );
      expect(
        (await query.recentPage(
          'library',
          kind: CatalogGroupKind.live,
          profileId: 'other',
        )).items,
        isEmpty,
      );
      expect(
        (await query.recentPage('other', kind: CatalogGroupKind.live)).items,
        isEmpty,
      );
      await db.rawUpdate('UPDATE items SET title = ? WHERE item_key = ?', [
        'Alpha [XXX]',
        alphaKey,
      ]);
      expect(
        titles(
          await query.recentPage(
            'library',
            kind: CatalogGroupKind.live,
            limit: 1,
          ),
        ),
        ['Beta News'],
      );
      await adapter.close();
      final restored = SqliteCatalogRepository(
        databaseAdapter: adapter,
        autoStartSearchIndexWorker: false,
      );
      expect(
        titles(
          await restored.recentPage('library', kind: CatalogGroupKind.live),
        ),
        ['Beta News'],
      );
      final reopened = await adapter.database;
      await reopened.insert('hidden_groups_v8', {
        'profile_id': 'default',
        'playlist_id': 'library',
        'kind': 1,
        'group_title': 'News',
      });
      expect(
        (await restored.recentPage(
          'library',
          kind: CatalogGroupKind.live,
        )).items,
        isEmpty,
      );
    },
  );

  test(
    'Recent pages by kind and date, aggregating visible episodes per series',
    () async {
      await importer.importPlaylist(
        playlistId: 'library',
        playlistUrl: server.url('/recent.m3u'),
      );
      final db = await adapter.database;
      final rows = await db.query('items', orderBy: 'ord');
      for (final row in rows) {
        await library.recordWatchHistory(
          playlistId: 'library',
          itemKey: row['item_key']! as int,
          completed: false,
        );
      }
      await db.update('watch_history_v8', {'watched_at': 1000});
      final firstEpisode = rows.firstWhere(
        (row) => row['title'] == 'Show S01 E01',
      );
      await db.update(
        'watch_history_v8',
        {'watched_at': 5000},
        where: 'item_key = ?',
        whereArgs: [firstEpisode['item_key']],
      );
      await db.insert('hidden_groups_v8', {
        'profile_id': 'default',
        'playlist_id': 'library',
        'kind': 3,
        'group_title': 'Hidden',
      });
      final query = SqliteCatalogRepository(
        databaseAdapter: adapter,
        autoStartSearchIndexWorker: false,
      );
      final series = await query.recentPage(
        'library',
        kind: CatalogGroupKind.series,
        limit: 1,
      );
      expect(series.total, 2);
      expect(series.hasMore, isTrue);
      final first = series.items.single as RecentSeriesEntry;
      expect(first.series.title, 'Show');
      expect(first.series.episodeCount, 2);
      expect(first.watchedAt.millisecondsSinceEpoch, 5000);
      final next = await query.recentPage(
        'library',
        kind: CatalogGroupKind.series,
        offset: series.nextOffset,
        limit: 1,
      );
      expect(
        (next.items.single as RecentSeriesEntry).series.title,
        'Other Show',
      );
      expect(next.hasMore, isFalse);
      final movies = await query.recentPage(
        'library',
        kind: CatalogGroupKind.movie,
        limit: 1,
      );
      expect(movies.total, 2);
      expect(
        (movies.items.single as RecentMediaEntry).item.title,
        'Second movie',
      );
      final live = await query.recentPage(
        'library',
        kind: CatalogGroupKind.live,
      );
      expect(live.total, 2);
      final item = await query.itemById(firstEpisode['id'].toString());
      expect(item?.isEpisode, isTrue);
      expect(item?.isMovie, isFalse);
      expect(
        await library.playbackProgress(
          playlistId: 'library',
          itemKey: firstEpisode['item_key']! as int,
        ),
        isNull,
      );
    },
  );

  test(
    'Recent-series stays bounded with a large catalog and sparse history',
    () async {
      final db = await adapter.database;
      final group = await db.insert('groups', {
        'playlist_id': 'library',
        'kind': 3,
        'title': 'Series',
        'sort_title': 'series',
        'ord': 1,
        'item_count': 10000,
      });
      await db.rawInsert(
        '''
WITH RECURSIVE numbers(n) AS (
  VALUES(1) UNION ALL SELECT n + 1 FROM numbers WHERE n < 1000
)
INSERT INTO series_v8 (
  series_key, playlist_id, group_id, title, sort_title,
  season_count, episode_count, ord
)
SELECT n, 'library', ?, 'Show ' || n, 'show ' || n, 1, 10, n
FROM numbers
''',
        [group],
      );
      await db.rawInsert(
        '''
WITH RECURSIVE episodes(n) AS (
  VALUES(1) UNION ALL SELECT n + 1 FROM episodes WHERE n < 10
)
INSERT INTO items (
  playlist_id, item_key, content_hash, ord, kind, group_id, title,
  sort_title, stream_url, series_key, season_number, episode_number
)
SELECT 'library', 100000 + s.series_key * 10 + e.n, 0,
  s.series_key * 10 + e.n, 3, ?, s.title || ' S01 E' || e.n,
  s.sort_title || ' s01 e' || e.n, 'https://stream.test/episode',
  s.series_key, 1, e.n
FROM series_v8 s CROSS JOIN episodes e
WHERE s.playlist_id = 'library'
''',
        [group],
      );
      final query = SqliteCatalogQueryService(
        databaseAdapter: adapter,
        searchIndexer: SqliteCatalogSearchIndexer(
          databaseAdapter: adapter,
          autoStartWorker: false,
        ),
      );
      final timer = Stopwatch()..start();
      final empty = await query.recentPage(
        'library',
        kind: CatalogGroupKind.series,
        limit: 3,
      );
      expect(empty.items, isEmpty);
      expect(timer.elapsed, lessThan(const Duration(seconds: 2)));
      await library.recordWatchHistory(
        playlistId: 'library',
        itemKey: 100011,
        completed: false,
      );
      timer.reset();
      final watched = await query.recentPage(
        'library',
        kind: CatalogGroupKind.series,
        limit: 3,
      );
      expect(watched.total, 1);
      expect((watched.items.single as RecentSeriesEntry).series.id, '1');
      expect(timer.elapsed, lessThan(const Duration(seconds: 2)));
    },
  );

  test('user rows are keyed by item and survive the item leaving the '
      'catalog', () async {
    await library.setFavorite(
      playlistId: 'library',
      itemKey: alphaKey,
      favorite: true,
    );

    await importer.importPlaylist(
      playlistId: 'library',
      playlistUrl: server.url('/without-alpha.m3u'),
    );
    expect(await library.favoriteItems(playlistId: 'library'), isEmpty);

    await importer.importPlaylist(
      playlistId: 'library',
      playlistUrl: server.url('/playlist.m3u'),
    );
    expect(
      (await library.favoriteItems(playlistId: 'library')).map((i) => i.title),
      ['Alpha News'],
    );
  });
}
