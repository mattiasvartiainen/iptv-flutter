import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/services/catalog/catalog_query.dart';
import 'package:iptv_flutter/services/catalog/catalog_repository.dart';
import 'package:iptv_flutter/services/catalog/catalog_search_indexer.dart';
import 'package:iptv_flutter/services/storage/database_adapter.dart';

import '../../support/catalog_http_test_server.dart';
import '../../support/catalog_services.dart';
import '../../support/database_adapter.dart';

const String _playlist = '''#EXTM3U
#EXTINF:-1 group-title="News",Alpha News
https://stream.test/alpha.m3u8
#EXTINF:-1 group-title="News",Beta News
https://stream.test/beta.m3u8
''';

void main() {
  late SqfliteDatabaseAdapter adapter;
  late CatalogHttpTestServer server;

  setUp(() async {
    adapter = createTestDatabaseAdapter(
      fileName:
          'iptv_test_sync_${DateTime.now().microsecondsSinceEpoch}.sqlite',
    );
    addTearDown(adapter.close);
    server = await CatalogHttpTestServer.start(
      responses: {'/playlist.m3u': _playlist, '/empty.m3u': '#EXTM3U\n'},
    );
    addTearDown(server.close);
  });

  test('cacheOnly returns the cached count without fetching', () async {
    final indexer = _RecordingSearchIndexer();
    final sync = createCatalogSyncService(adapter, searchIndexer: indexer);

    final result = await sync.load(
      playlistId: 'cache-only',
      playlistUrl: server.url('/playlist.m3u'),
      policy: CatalogLoadPolicy.cacheOnly,
    );

    expect(result.playlistId, 'cache-only');
    expect(result.itemCount, 0);
    expect(server.requestCount, 0);
    expect(indexer.events, isEmpty);
  });

  test(
    'failed automatic refresh returns cached items with an explicit warning',
    () async {
      final sync = createCatalogSyncService(adapter);
      await sync.load(
        playlistId: 'cached-failure',
        playlistUrl: server.url('/playlist.m3u'),
        policy: CatalogLoadPolicy.networkOnly,
      );
      server.responses.remove('/playlist.m3u');
      final result = await sync.load(
        playlistId: 'cached-failure',
        playlistUrl: server.url('/playlist.m3u'),
        policy: CatalogLoadPolicy.cacheFirst,
      );
      expect(result.itemCount, 2);
      expect(result.warning?.title, 'Playlist address not found');
      expect(server.requestCount, 2);
      final cached = await sync.load(
        playlistId: 'cached-failure',
        playlistUrl: server.url('/playlist.m3u'),
        policy: CatalogLoadPolicy.cacheOnly,
      );
      expect(cached.itemCount, 2);
    },
  );

  test('imports while indexing is paused, then schedules indexing', () async {
    final indexer = _RecordingSearchIndexer(
      onPaused: () => 'requests=${server.requestCount}',
    );
    final sync = createCatalogSyncService(adapter, searchIndexer: indexer);

    final result = await sync.load(
      playlistId: 'paused-import',
      playlistUrl: server.url('/playlist.m3u'),
      policy: CatalogLoadPolicy.networkOnly,
    );

    expect(result.itemCount, 2);
    expect(indexer.events, [
      'pause:paused-import',
      'release:paused-import:requests=1',
      'schedule:paused-import',
    ]);
  });

  test('a failed import releases the pause without scheduling', () async {
    final indexer = _RecordingSearchIndexer();
    final sync = createCatalogSyncService(adapter, searchIndexer: indexer);

    await expectLater(
      sync.load(
        playlistId: 'failed-import',
        playlistUrl: server.url('/empty.m3u'),
        policy: CatalogLoadPolicy.networkOnly,
      ),
      throwsA(isA<Exception>()),
    );

    expect(indexer.events, ['pause:failed-import', 'release:failed-import:']);
  });

  test(
    'refresh repairs cached titles from the quoted-comma parsing bug',
    () async {
      const titles = ['Patrik 1,5 (2008) [SE]', '[SE] Patrik 1,5 (2008)'];
      server.responses['/movies.m3u'] = [
        '#EXTM3U',
        for (var index = 0; index < titles.length; index++) ...[
          '#EXTINF:-1 tvg-name="${titles[index]}" '
              'tvg-logo="https://cdn.test/poster.jpg" '
              'group-title="Sweden (VOD)",${titles[index]}',
          'https://stream.test/movie-$index.mp4',
        ],
      ].join('\n');
      final sync = createCatalogSyncService(adapter);
      Future<CatalogLoadResult> refresh() => sync.load(
        playlistId: 'movies',
        playlistUrl: server.url('/movies.m3u'),
        policy: CatalogLoadPolicy.networkOnly,
      );
      expect((await refresh()).itemCount, 2);
      final db = await adapter.database;
      Future<List<Map<String, Object?>>> readTitles() => db.rawQuery(
        'SELECT title FROM items WHERE playlist_id = ? ORDER BY ord',
        ['movies'],
      );
      expect((await readTitles()).map((row) => row['title']), titles);

      await db.update(
        'items',
        {
          'title': '5 (2008) [SE]" tvg-logo="https://cdn.test/poster.jpg"',
          'content_hash': 0,
        },
        where: 'playlist_id = ?',
        whereArgs: ['movies'],
      );
      expect((await refresh()).itemCount, 2);

      expect((await readTitles()).map((row) => row['title']), titles);
      expect(server.requestCount, 2);
    },
  );

  test('cacheFirst reuses a cached catalog with no refresh due', () async {
    final indexer = _RecordingSearchIndexer();
    final sync = createCatalogSyncService(adapter, searchIndexer: indexer);
    await sync.load(
      playlistId: 'cache-first',
      playlistUrl: server.url('/playlist.m3u'),
      policy: CatalogLoadPolicy.networkOnly,
    );
    final db = await adapter.database;
    await db.insert('playlists', {
      'id': 'cache-first',
      'name': 'Cache first',
      'secure_storage_key': 'cache-first',
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });

    await db.insert('playlist_settings', {
      'playlist_id': 'cache-first',
      'refresh_enabled': 1,
      'refresh_mode': 'weekly',
      'refresh_interval_hours': 168,
      'next_refresh_at': DateTime.now()
          .toUtc()
          .add(const Duration(days: 1))
          .toIso8601String(),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });
    indexer.events.clear();

    final result = await sync.load(
      playlistId: 'cache-first',
      playlistUrl: server.url('/playlist.m3u'),
    );

    expect(result.itemCount, 2);
    expect(server.requestCount, 1);
    expect(indexer.events, isEmpty);
    await db.update(
      'playlist_settings',
      {
        'next_refresh_at': DateTime.now()
            .toUtc()
            .subtract(const Duration(minutes: 1))
            .toIso8601String(),
      },
      where: 'playlist_id = ?',
      whereArgs: ['cache-first'],
    );
    await sync.load(
      playlistId: 'cache-first',
      playlistUrl: server.url('/playlist.m3u'),
      policy: CatalogLoadPolicy.cacheFirst,
    );
    expect(server.requestCount, 2);
  });

  test(
    'startup refresh runs once per playlist and retries after failure',
    () async {
      final db = await adapter.database;
      for (final id in ['active', 'other']) {
        await db.insert('playlists', {
          'id': id,
          'name': id,
          'secure_storage_key': id,
          'created_at': DateTime.utc(2026).toIso8601String(),
          'updated_at': DateTime.utc(2026).toIso8601String(),
        });
        await db.insert('playlist_settings', {
          'playlist_id': id,
          'refresh_enabled': 1,
          'refresh_mode': 'on_startup',
          'refresh_interval_hours': 0,
          'updated_at': DateTime.utc(2026).toIso8601String(),
        });
      }
      final seed = createCatalogSyncService(adapter);
      for (final id in ['active', 'other']) {
        await seed.load(
          playlistId: id,
          playlistUrl: server.url('/playlist.m3u'),
          policy: CatalogLoadPolicy.networkOnly,
        );
      }
      expect(server.requestCount, 2);
      final sync = createCatalogSyncService(adapter);
      Future<CatalogLoadResult> load(
        String id, {
        CatalogLoadPolicy policy = CatalogLoadPolicy.cacheFirst,
      }) => sync.load(
        playlistId: id,
        playlistUrl: server.url('/playlist.m3u'),
        policy: policy,
      );
      await load('active', policy: CatalogLoadPolicy.cacheOnly);
      expect(server.requestCount, 2);
      await load('active');
      expect(server.requestCount, 3);
      expect(
        (await db.query(
          'playlist_settings',
          where: 'playlist_id = ?',
          whereArgs: ['active'],
        )).single['next_refresh_at'],
        isNull,
      );
      await load('active');
      expect(server.requestCount, 3);
      await load('other');
      expect(server.requestCount, 4);
      await db.update(
        'playlists',
        {'source_revision': 1},
        where: 'id = ?',
        whereArgs: ['active'],
      );
      await load('active');
      expect(server.requestCount, 5);

      final restarted = createCatalogSyncService(adapter);
      server.responses.remove('/playlist.m3u');
      final failed = await restarted.load(
        playlistId: 'active',
        playlistUrl: server.url('/playlist.m3u'),
      );
      expect(failed.itemCount, 2);
      expect(failed.warning, isNotNull);
      server.responses['/playlist.m3u'] = _playlist;
      final retry = await restarted.load(
        playlistId: 'active',
        playlistUrl: server.url('/playlist.m3u'),
      );
      expect(retry.itemCount, 2);
      expect(retry.warning, isNull);
      expect(server.requestCount, 7);
    },
  );
}

class _RecordingSearchIndexer implements CatalogSearchIndexer {
  _RecordingSearchIndexer({this.onPaused});

  final String Function()? onPaused;
  final List<String> events = [];

  @override
  Future<T> whilePaused<T>(
    String playlistId,
    Future<T> Function() action,
  ) async {
    events.add('pause:$playlistId');
    try {
      return await action();
    } finally {
      events.add('release:$playlistId:${onPaused?.call() ?? ''}');
    }
  }

  @override
  void scheduleIndexing(String playlistId) =>
      events.add('schedule:$playlistId');

  @override
  Future<void> resumePendingIndexing() async {}

  @override
  Future<int> processQueue({String? playlistId, int batchSize = 0}) async => 0;

  @override
  Future<CatalogSearchIndexStatus> status(String playlistId) async =>
      const CatalogSearchIndexStatus(
        totalItems: 0,
        indexedItems: 0,
        pendingItems: 0,
      );
}
