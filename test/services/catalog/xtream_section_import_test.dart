import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/services/catalog/catalog_hash.dart';
import 'package:iptv_flutter/services/catalog/catalog_import_coordinator.dart';
import 'package:iptv_flutter/services/catalog/catalog_import_protocol.dart'
    show CatalogImportCancelledException;
import 'package:iptv_flutter/services/catalog/catalog_importer.dart';
import 'package:iptv_flutter/services/catalog/catalog_repository.dart';
import 'package:iptv_flutter/services/catalog/catalog_search_indexer.dart';
import 'package:iptv_flutter/services/catalog/catalog_sync_service.dart';
import 'package:iptv_flutter/services/catalog/sqlite_catalog_query_service.dart';
import 'package:iptv_flutter/services/catalog/xtream_episode_loader.dart';
import 'package:iptv_flutter/services/logging/app_logger.dart';
import 'package:iptv_flutter/services/settings/settings_repository.dart';
import 'package:iptv_flutter/services/sources/source_contracts.dart';
import 'package:iptv_flutter/services/sources/source_verification_record.dart';
import 'package:iptv_flutter/services/storage/database_adapter.dart';
import 'package:iptv_flutter/services/telemetry/app_telemetry.dart';
import 'package:iptv_flutter/services/telemetry/otlp_app_telemetry.dart';
import 'package:iptv_flutter/services/telemetry/telemetry_config.dart';
import 'package:iptv_flutter/services/xtream/stored_xtream_credentials.dart';
import 'package:iptv_flutter/services/xtream/xtream_api_client.dart';
import 'package:iptv_flutter/services/xtream/xtream_authentication.dart';
import 'package:iptv_flutter/services/xtream/xtream_catalog_source.dart';
import 'package:sqflite_common/sqlite_api.dart' show DatabaseException;

import '../../support/database_adapter.dart';

const _playlistId = 'xtream-section';
const _playlist = '''#EXTM3U
#EXTINF:-1 group-title="News",Alpha
https://provider.test/live/user/pass/11.ts
#EXTINF:-1 group-title="News",Removed channel
https://provider.test/live/user/pass/12.ts
#EXTINF:-1 group-title="News",External channel
https://other.test/channel.m3u8
#EXTINF:-1 group-title="Movies",Old movie
https://provider.test/movie/user/pass/22.mp4
#EXTINF:-1 group-title="Drama",Example S01E01
https://provider.test/series/user/pass/33.mkv
''';

final _credentials = XtreamCredentials(
  endpoint: Uri.parse('https://provider.test/player_api.php'),
  username: 'user',
  password: 'pass',
  confirmed: true,
);

void main() {
  late SqfliteDatabaseAdapter adapter;
  late CatalogImporter importer;
  late CatalogImportCoordinator coordinator;
  late CatalogSyncService sync;
  late SqliteCatalogSearchIndexer indexer;
  late HttpServer server;
  late String playlistUrl;
  late _TransportFactory transport;
  late int playlistStatus;
  Future<void> Function()? onPlaylistRequest;

  setUp(() async {
    adapter = createTestDatabaseAdapter(
      fileName:
          'xtream_section_${DateTime.now().microsecondsSinceEpoch}.sqlite',
    );
    coordinator = CatalogImportCoordinator();
    importer = CatalogImporter(
      databaseAdapter: adapter,
      coordinator: coordinator,
    );
    indexer = SqliteCatalogSearchIndexer(
      databaseAdapter: adapter,
      autoStartWorker: false,
    );
    sync = CatalogSyncService(
      databaseAdapter: adapter,
      importer: importer,
      searchIndexer: indexer,
    );
    final db = await adapter.database;
    await db.insert('playlists', {
      'id': _playlistId,
      'name': 'Test',
      'secure_storage_key': 'test',
      'created_at': '2026-01-01',
      'updated_at': '2026-01-01',
      'source_revision': 1,
      'source_api_enabled': 1,
      'source_verification': 'verified',
    });
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    playlistStatus = 200;
    onPlaylistRequest = null;
    server.listen((request) async {
      await onPlaylistRequest?.call();
      request.response.statusCode = playlistStatus;
      request.response.write(_playlist);
      await request.response.close();
    });
    playlistUrl = 'http://127.0.0.1:${server.port}/playlist.m3u';
    await importer.importPlaylist(
      playlistId: _playlistId,
      playlistUrl: playlistUrl,
    );
    transport = _TransportFactory();
  });

  tearDown(() async {
    await server.close(force: true);
    await adapter.close();
  });

  Future<XtreamCredentials?> resolve(String playlistId, int revision) async =>
      _credentials;

  Future<XtreamSectionImportResult> importSection(
    XtreamCatalogSection section, {
    void Function(CatalogImportProgress)? onProgress,
  }) => sync.importXtreamSection(
    playlistId: _playlistId,
    connectionRevision: 1,
    section: section,
    client: XtreamApiClient(
      resolveCredentials: resolve,
      createTransport: transport.create,
    ),
    liveOutputFormat: 'ts',
    onProgress: onProgress,
  );

  CatalogSyncService automaticSync({
    AppLogger logger = const DebugAppLogger(),
    AppLogger? localSeriesCollisionLogger,
  }) => CatalogSyncService(
    databaseAdapter: adapter,
    importer: localSeriesCollisionLogger == null
        ? importer
        : CatalogImporter(
            databaseAdapter: adapter,
            coordinator: coordinator,
            localSeriesCollisionLogger: localSeriesCollisionLogger,
          ),
    searchIndexer: indexer,
    xtreamClient: XtreamApiClient(
      resolveCredentials: resolve,
      createTransport: transport.create,
    ),
    resolveXtreamImportRevision: (_, _) async => 1,
    logger: logger,
  );

  Future<({CatalogSyncService sync, String url})> automaticUrlSync({
    String extraQuery = '',
  }) async {
    final settings = SqliteSettingsRepository(databaseAdapter: adapter);
    final url =
        'http://127.0.0.1:${server.port}/get.php?username=user&password=pass&type=m3u_plus&output=ts$extraQuery';
    await settings.upsertPlaylist(
      PlaylistSourceConfig.url(
        playlistId: _playlistId,
        name: 'Test',
        url: url,
        verificationRecord: SourceVerificationRecord(
          verification: SourceVerificationState.verified,
          accountState: SourceAccountState.active,
          checkedAt: DateTime.utc(2026),
          connectionRevision: 2,
          apiEnabled: true,
        ),
      ),
    );
    final credentials = StoredXtreamCredentials(settings);
    return (
      url: url,
      sync: CatalogSyncService(
        databaseAdapter: adapter,
        importer: importer,
        searchIndexer: indexer,
        xtreamClient: XtreamApiClient(
          resolveCredentials: credentials.resolve,
          createTransport: transport.create,
        ),
        resolveXtreamImportRevision: credentials.importRevision,
      ),
    );
  }

  Future<void> addSummary() async {
    final db = await adapter.database;
    final group = (await db.query('groups', where: "title = 'Drama'")).single;
    await db.insert('series_v8', {
      'series_key': 999,
      'playlist_id': _playlistId,
      'group_id': group['id'],
      'title': 'Summary only',
      'sort_title': 'summary only',
      'ord': 1,
    });
    await db.insert('xtream_series_sources', {
      'playlist_id': _playlistId,
      'provider_series_id': '123',
      'series_key': 999,
      'source_revision': 1,
    });
  }

  test('automatically imports all Xtream sections in one operation', () async {
    playlistStatus = 503;
    final events = <CatalogImportProgress>[];
    final result = await automaticSync().load(
      playlistId: _playlistId,
      playlistUrl: playlistUrl,
      policy: CatalogLoadPolicy.networkOnly,
      onProgress: events.add,
    );
    final db = await adapter.database;
    expect(result.warning, isNull);
    expect(
      events
          .where((event) => event.phase == CatalogImportPhase.importing)
          .map((event) => event.section)
          .toSet(),
      containsAll(CatalogImportSection.values.take(3)),
    );
    expect(events.where((event) => event.isTerminal), hasLength(1));
    expect(events.last.phase, CatalogImportPhase.completed);
    expect(
      (await db.query('items', where: "title = 'New movie'")),
      hasLength(1),
    );
    expect(
      (await db.query(
        'items',
        where: "title = 'New channel'",
      )).single['stream_url'],
      endsWith('/44.m3u8'),
    );
    expect(await db.query('xtream_series_sources'), hasLength(2));
  });

  test(
    'verified standard Xtream URL imports sections with its live format',
    () async {
      final source = await automaticUrlSync();
      playlistStatus = 503;
      final events = <CatalogImportProgress>[];
      final actions = <String>[];
      transport.onRequest = (action) async => actions.add(action);
      final result = await source.sync.load(
        playlistId: _playlistId,
        playlistUrl: source.url,
        policy: CatalogLoadPolicy.networkOnly,
        onProgress: events.add,
      );
      expect(result.warning, isNull);
      expect(actions, [
        'get_live_categories',
        'get_live_streams',
        'get_vod_categories',
        'get_vod_streams',
        'get_series_categories',
        'get_series',
      ]);
      expect(
        events
            .where((event) => event.phase == CatalogImportPhase.importing)
            .map((event) => event.section)
            .toSet(),
        containsAll([
          CatalogImportSection.live,
          CatalogImportSection.movies,
          CatalogImportSection.series,
        ]),
      );
      final db = await adapter.database;
      expect(
        (await db.query(
          'items',
          where: "title = 'New channel'",
        )).single['stream_url'],
        endsWith('/44.ts'),
      );
      expect(await db.query('xtream_series_sources'), hasLength(2));
    },
  );

  test(
    'verified Xtream URL with custom parameters retains M3U import',
    () async {
      final source = await automaticUrlSync(extraQuery: '&custom=filter');
      final actions = <String>[];
      transport.onRequest = (action) async => actions.add(action);
      final events = <CatalogImportProgress>[];
      await source.sync.load(
        playlistId: _playlistId,
        playlistUrl: source.url,
        policy: CatalogLoadPolicy.networkOnly,
        onProgress: events.add,
      );
      expect(actions, isEmpty);
      expect(
        events.any(
          (event) =>
              event.phase == CatalogImportPhase.parsing &&
              event.section == null,
        ),
        isTrue,
      );
      expect(
        await (await adapter.database).query('xtream_series_sources'),
        isEmpty,
      );
    },
  );

  test('movie fallback does not overwrite successful API sections', () async {
    transport.statuses['get_vod_streams'] = 503;
    final result = await automaticSync().load(
      playlistId: _playlistId,
      playlistUrl: playlistUrl,
      policy: CatalogLoadPolicy.networkOnly,
    );
    final db = await adapter.database;
    expect(result.warning?.title, 'Compatibility import used');
    expect(
      await db.query('items', where: "title = 'New channel'"),
      hasLength(1),
    );
    expect(await db.query('items', where: "title = 'Old movie'"), hasLength(1));
    expect(await db.query('xtream_series_sources'), hasLength(2));
  });

  test(
    'series fallback preserves successful live and movie sections',
    () async {
      transport.statuses['get_series'] = 503;
      final result = await automaticSync().load(
        playlistId: _playlistId,
        playlistUrl: playlistUrl,
        policy: CatalogLoadPolicy.networkOnly,
      );
      final db = await adapter.database;
      expect(result.warning?.title, 'Compatibility import used');
      expect(
        await db.query('items', where: "title = 'New channel'"),
        hasLength(1),
      );
      expect(
        await db.query('items', where: "title = 'New movie'"),
        hasLength(1),
      );
      expect((await db.query('series_v8')).single['title'], 'Example');
      expect(await db.query('xtream_series_sources'), isEmpty);
    },
  );

  test(
    'replaces a contested M3U series with two stable Xtream entries',
    () async {
      final db = await adapter.database;
      final original = (await db.query('series_v8')).single;
      final episode = (await db.query('items', where: 'kind = 3')).single;
      await db.insert('watch_history_v8', {
        'profile_id': 'default',
        'playlist_id': _playlistId,
        'item_key': episode['item_key'],
        'watched_at': 1,
      });
      final history = await db.query('watch_history_v8');
      await indexer.processQueue(playlistId: _playlistId);
      var m3uRequests = 0;
      onPlaylistRequest = () async => m3uRequests++;
      final apiActions = <String>[];
      transport.onRequest = (action) async => apiActions.add(action);
      final entries = [
        {'series_id': 101, 'name': 'Example', 'category_id': '3'},
        {'series_id': 102, 'name': 'Example', 'category_id': '3'},
      ];
      transport.responses['get_series'] = entries;
      final localLogs = <String>[];
      final originalDebugPrint = debugPrint;
      debugPrint = (message, {wrapWidth}) {
        if (message != null) localLogs.add(message);
      };
      addTearDown(() => debugPrint = originalDebugPrint);

      final service = automaticSync();
      final result = await service.load(
        playlistId: _playlistId,
        playlistUrl: playlistUrl,
        policy: CatalogLoadPolicy.networkOnly,
      );
      expect(result.warning, isNull);
      expect(m3uRequests, 0);
      final collision = localLogs.singleWhere(
        (message) => message.startsWith('[WARN] xtream_series_key_collision '),
      );
      expect(collision, contains('firstSeriesId=101'));
      expect(collision, contains('secondSeriesId=102'));
      final summaries = await db.query('series_v8');
      expect(summaries.map((row) => row['title']), ['Example', 'Example']);
      expect(
        summaries.map((row) => row['series_key']),
        isNot(contains(original['series_key'])),
      );
      expect(await db.query('items', where: 'kind = 3'), isEmpty);
      expect(await db.query('watch_history_v8'), history);
      await indexer.processQueue(playlistId: _playlistId);
      expect(
        await db.rawQuery(
          "SELECT rowid FROM items_fts WHERE items_fts MATCH 'Example'",
        ),
        isEmpty,
      );

      Future<Map<Object?, Object?>> keysByProvider() async => {
        for (final row in await db.query('xtream_series_sources'))
          row['provider_series_id']: row['series_key'],
      };
      final keys = await keysByProvider();
      expect(keys.keys, unorderedEquals(['101', '102']));
      expect(keys.values.toSet(), hasLength(2));
      transport.responses['get_series'] = entries.reversed.toList();
      await importSection(XtreamCatalogSection.series);
      expect(await keysByProvider(), keys);
      expect(apiActions, isNot(contains('get_series_info')));

      final loader = XtreamEpisodeLoader(
        databaseAdapter: adapter,
        coordinator: coordinator,
        searchIndexer: indexer,
        client: XtreamApiClient(
          resolveCredentials: resolve,
          createTransport: transport.create,
        ),
      );
      final queries = SqliteCatalogQueryService(
        databaseAdapter: adapter,
        searchIndexer: indexer,
        ensureSeriesEpisodes: loader.ensureEpisodes,
      );
      final firstKey = keys['101'];
      final seasons = await queries.seasons('$firstKey');
      expect(seasons.single.episodeCount, 2);
      final loaded = await db.query('items', where: 'kind = 3');
      expect(loaded.map((row) => row['series_key']).toSet(), {firstKey});
      expect(
        loaded.map((row) => row['item_key']),
        contains(episode['item_key']),
      );
      expect(await db.query('watch_history_v8'), history);
    },
  );

  test(
    'rolls back both replacements if retiring the M3U series fails',
    () async {
      final db = await adapter.database;
      final summaries = await db.query('series_v8');
      final episodes = await db.query('items', where: 'kind = 3');
      final queue = await db.query('items_fts_queue');
      transport.responses['get_series'] = [
        {'series_id': 101, 'name': 'Example', 'category_id': '3'},
        {'series_id': 102, 'name': 'Example', 'category_id': '3'},
      ];
      await db.execute('''
CREATE TRIGGER reject_contested_series_delete BEFORE DELETE ON series_v8
BEGIN SELECT RAISE(ABORT, 'test retirement failure'); END
''');
      await expectLater(
        importSection(XtreamCatalogSection.series),
        throwsA(isA<DatabaseException>()),
      );
      expect(await db.query('series_v8'), summaries);
      expect(await db.query('items', where: 'kind = 3'), episodes);
      expect(await db.query('items_fts_queue'), queue);
      expect(await db.query('xtream_series_sources'), isEmpty);
    },
  );

  for (final (owner, expectedReason) in [
    (
      _playlistId,
      'A generated Xtream series key is already used by this playlist.',
    ),
    (
      'other-playlist',
      'An Xtream series key is already used by another playlist.',
    ),
  ]) {
    test(
      'Series fallback logs the specific conflict: $expectedReason',
      () async {
        final db = await adapter.database;
        final groupId = await db.insert('groups', {
          'playlist_id': owner,
          'kind': 3,
          'title': 'Other group',
          'sort_title': 'other group',
          'ord': 0,
        });
        const revision = 1;
        const providerId = 102;
        await db.insert('series_v8', {
          'series_key': hash64(
            '$_playlistId\u0000xtream-series\u0000$revision\u0000$providerId',
          ),
          'playlist_id': owner,
          'group_id': groupId,
          'title': 'Unrelated series',
          'sort_title': 'unrelated series',
          'ord': 0,
        });
        final telemetry = _SectionWarningTelemetry();
        final result =
            await automaticSync(
              logger: TelemetryAppLogger(const DebugAppLogger(), telemetry),
            ).load(
              playlistId: _playlistId,
              playlistUrl: playlistUrl,
              policy: CatalogLoadPolicy.networkOnly,
            );
        expect(result.warning?.title, 'Compatibility import used');
        expect(
          telemetry.warnings.single,
          containsPair('import.section', 'series'),
        );
        expect(
          telemetry.warnings.single,
          containsPair('import.failure_reason', expectedReason),
        );
        expect(await db.query('xtream_series_sources'), isEmpty);
      },
    );
  }

  test('logs both colliding series locally with credentials removed', () async {
    const suffix = ' pass https://private.test/show';
    final db = await adapter.database;
    await db.update('series_v8', {'title': 'Example$suffix'});
    transport.responses['get_series'] = [
      {'series_id': 101, 'name': 'Example$suffix', 'category_id': '3'},
      {'series_id': 102, 'name': 'EXAMPLE$suffix', 'category_id': '3'},
    ];
    final telemetry = _SectionWarningTelemetry();
    final local = _SeriesCollisionLogger();
    final result =
        await automaticSync(
          logger: TelemetryAppLogger(const DebugAppLogger(), telemetry),
          localSeriesCollisionLogger: local,
        ).load(
          playlistId: _playlistId,
          playlistUrl: playlistUrl,
          policy: CatalogLoadPolicy.networkOnly,
        );
    expect(result.warning, isNull);
    expect(local.collisions.single, {
      'firstSeriesId': '101',
      'firstTitle': 'Example [redacted] [redacted]',
      'secondSeriesId': '102',
      'secondTitle': 'EXAMPLE [redacted] [redacted]',
    });
    expect(telemetry.warningNames, isEmpty);
  });

  test('exports safe reasons for failed Series API and M3U fallback', () async {
    final collector = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final telemetry = OtlpAppTelemetry();
    final logs = <String>[];
    collector.listen((request) async {
      final body = await utf8.decoder.bind(request).join();
      if (request.uri.path == '/v1/logs') logs.add(body);
      request.response.headers.contentType = ContentType.json;
      request.response.write('{}');
      await request.response.close();
    });
    addTearDown(() async {
      await telemetry.close();
      await collector.close(force: true);
    });
    await telemetry.configure(
      TelemetryConfig(
        enabled: true,
        endpoint: 'http://127.0.0.1:${collector.port}',
        protocol: 'http/json',
      ),
    );
    transport.statuses['get_series'] = 429;
    playlistStatus = 503;
    await automaticSync(
      logger: TelemetryAppLogger(const DebugAppLogger(), telemetry),
    ).load(
      playlistId: _playlistId,
      playlistUrl: '$playlistUrl?password=fixture-secret',
      policy: CatalogLoadPolicy.networkOnly,
    );
    expect(await telemetry.flush(), isTrue);
    final payload = logs.join();
    expect(payload, isNot(contains('fixture-secret')));
    expect(payload, isNot(contains(playlistUrl)));
    final records = logs
        .expand(
          (body) =>
              (jsonDecode(body) as Map<String, dynamic>)['resourceLogs']
                  as List,
        )
        .cast<Map<String, dynamic>>()
        .expand(
          (resource) =>
              (resource['scopeLogs'] as List).cast<Map<String, dynamic>>(),
        )
        .expand(
          (scope) => (scope['logRecords'] as List).cast<Map<String, dynamic>>(),
        );
    Map<String, Object?> attributesFor(String event) {
      final record = records.singleWhere(
        (record) => (record['body'] as Map)['stringValue'] == event,
      );
      return {
        for (final attr
            in (record['attributes'] as List).cast<Map<String, dynamic>>())
          attr['key'] as String: (attr['value'] as Map).values.single,
      };
    }

    expect(
      attributesFor('xtream_section_import_failed'),
      containsPair('import.section', 'series'),
    );
    expect(
      attributesFor('xtream_section_import_failed'),
      containsPair('import.failure_reason', 'rateLimited'),
    );
    expect(
      attributesFor('xtream_section_import_failed'),
      containsPair('import.api_action', 'get_series'),
    );
    expect(
      attributesFor('xtream_section_import_failed')['statusCode'].toString(),
      '429',
    );
    expect(
      attributesFor('xtream_section_fallback_failed'),
      containsPair('import.section', 'series'),
    );
    expect(
      attributesFor('xtream_section_fallback_failed'),
      containsPair(
        'import.failure_reason',
        'The playlist HTTP request failed.',
      ),
    );
    expect(
      attributesFor('xtream_section_fallback_failed')['statusCode'].toString(),
      '503',
    );
  });

  test(
    'failed fallback retains old section and reports partial refresh',
    () async {
      transport.statuses['get_vod_streams'] = 503;
      playlistStatus = 503;
      final result = await automaticSync().load(
        playlistId: _playlistId,
        playlistUrl: playlistUrl,
        policy: CatalogLoadPolicy.networkOnly,
      );
      final db = await adapter.database;
      expect(result.warning?.title, 'Some sections could not be refreshed');
      expect(
        await db.query('items', where: "title = 'New channel'"),
        hasLength(1),
      );
      expect(
        await db.query('items', where: "title = 'Old movie'"),
        hasLength(1),
      );
      expect(await db.query('xtream_series_sources'), hasLength(2));
    },
  );

  test(
    'cancellation between sections does not start the next section',
    () async {
      final actions = <String>[];
      transport.onRequest = (action) async => actions.add(action);
      final service = automaticSync();
      final events = <CatalogImportProgress>[];
      await expectLater(
        service.load(
          playlistId: _playlistId,
          playlistUrl: playlistUrl,
          policy: CatalogLoadPolicy.networkOnly,
          onProgress: (progress) {
            events.add(progress);
            if (progress.section == CatalogImportSection.live &&
                progress.phase == CatalogImportPhase.indexing) {
              unawaited(service.cancelImport(_playlistId));
            }
          },
        ),
        throwsA(isA<CatalogImportCancelledException>()),
      );
      expect(actions, isNot(contains('get_vod_categories')));
      expect(events.last.phase, CatalogImportPhase.cancelled);
    },
  );

  test('source change prevents automatic fallback publication', () async {
    final db = await adapter.database;
    transport.statuses['get_vod_streams'] = 503;
    transport.onRequest = (action) async {
      if (action == 'get_vod_streams') {
        await db.update(
          'playlists',
          {'source_revision': 2},
          where: 'id = ?',
          whereArgs: [_playlistId],
        );
      }
    };
    await expectLater(
      automaticSync().load(
        playlistId: _playlistId,
        playlistUrl: playlistUrl,
        policy: CatalogLoadPolicy.networkOnly,
      ),
      throwsA(isA<FormatException>()),
    );
    expect(await db.query('items', where: "title = 'Old movie'"), hasLength(1));
  });

  test('cold automatic import publishes lazy series summaries', () async {
    final db = await adapter.database;
    await db.insert('playlists', {
      'id': 'cold',
      'name': 'Cold',
      'secure_storage_key': 'cold',
      'created_at': '2026-01-01',
      'updated_at': '2026-01-01',
      'source_revision': 1,
      'source_api_enabled': 1,
      'source_verification': 'verified',
    });
    final result = await automaticSync().load(
      playlistId: 'cold',
      playlistUrl: playlistUrl,
      policy: CatalogLoadPolicy.networkOnly,
    );
    expect(result.warning, isNull);
    expect(
      await db.query(
        'series_v8',
        where: 'playlist_id = ?',
        whereArgs: ['cold'],
      ),
      hasLength(2),
    );
    expect(
      await db.query(
        'items',
        where: 'playlist_id = ? AND kind = 3',
        whereArgs: ['cold'],
      ),
      isEmpty,
    );
  });

  test('cold import reports failure when API and M3U both fail', () async {
    final db = await adapter.database;
    await db.insert('playlists', {
      'id': 'cold-failure',
      'name': 'Cold failure',
      'secure_storage_key': 'cold-failure',
      'created_at': '2026-01-01',
      'updated_at': '2026-01-01',
      'source_revision': 1,
      'source_api_enabled': 1,
      'source_verification': 'verified',
    });
    for (final section in XtreamCatalogSection.values) {
      transport.statuses[section.categoriesAction] = 503;
    }
    playlistStatus = 503;
    await expectLater(
      automaticSync().load(
        playlistId: 'cold-failure',
        playlistUrl: playlistUrl,
        policy: CatalogLoadPolicy.networkOnly,
      ),
      throwsA(isA<Exception>()),
    );
    expect(
      await db.query(
        'items',
        where: 'playlist_id = ?',
        whereArgs: ['cold-failure'],
      ),
      isEmpty,
    );
  });

  test(
    'source change during M3U fallback rolls back the failed section',
    () async {
      final db = await adapter.database;
      transport.statuses['get_vod_streams'] = 503;
      final requested = Completer<void>();
      final release = Completer<void>();
      onPlaylistRequest = () async {
        requested.complete();
        await release.future;
      };
      final future = automaticSync().load(
        playlistId: _playlistId,
        playlistUrl: playlistUrl,
        policy: CatalogLoadPolicy.networkOnly,
      );
      final failure = expectLater(future, throwsA(isA<FormatException>()));
      await requested.future;
      await db.update(
        'playlists',
        {'source_revision': 2},
        where: 'id = ?',
        whereArgs: [_playlistId],
      );
      release.complete();
      await failure;
      expect(
        await db.query('items', where: "title = 'Old movie'"),
        hasLength(1),
      );
    },
  );

  test(
    'series fallback replaces mapped summaries without touching other sections',
    () async {
      await importSection(XtreamCatalogSection.series);
      transport.statuses['get_series'] = 503;
      final result = await automaticSync().load(
        playlistId: _playlistId,
        playlistUrl: playlistUrl,
        policy: CatalogLoadPolicy.networkOnly,
      );
      final db = await adapter.database;
      expect(result.warning?.title, 'Compatibility import used');
      expect((await db.query('series_v8')).single['title'], 'Example');
      expect(await db.query('xtream_series_sources'), isEmpty);
      expect(
        await db.query('items', where: "title = 'New movie'"),
        hasLength(1),
      );
      expect(
        await db.query('items', where: "title = 'New channel'"),
        hasLength(1),
      );
    },
  );

  test('non-Xtream selection retains the normal M3U import', () async {
    final actions = <String>[];
    transport.onRequest = (action) async => actions.add(action);
    final service = CatalogSyncService(
      databaseAdapter: adapter,
      importer: importer,
      searchIndexer: indexer,
      xtreamClient: XtreamApiClient(
        resolveCredentials: resolve,
        createTransport: transport.create,
      ),
      resolveXtreamImportRevision: (_, _) async => null,
    );
    final result = await service.load(
      playlistId: _playlistId,
      playlistUrl: playlistUrl,
      policy: CatalogLoadPolicy.networkOnly,
    );
    expect(result.warning, isNull);
    expect(actions, isEmpty);
    expect(result.itemCount, 5);
  });

  test('unchanged M3U refresh removes API-only summaries atomically', () async {
    final db = await adapter.database;
    final episode = (await db.query(
      'items',
      where: "title = 'Example S01E01'",
    )).single;
    await db.insert('favorites_v8', {
      'profile_id': 'default',
      'playlist_id': _playlistId,
      'item_key': episode['item_key'],
      'created_at': 1,
    });
    await addSummary();
    await sync.load(
      playlistId: _playlistId,
      playlistUrl: playlistUrl,
      policy: CatalogLoadPolicy.networkOnly,
    );
    expect((await db.query('series_v8')).single['title'], 'Example');
    expect(await db.query('xtream_series_sources'), isEmpty);
    final restored = (await db.query(
      'items',
      where: "title = 'Example S01E01'",
    )).single;
    expect(restored['item_key'], episode['item_key']);
    expect(restored['id'], episode['id']);
    expect(
      (await db.query('favorites_v8')).single['item_key'],
      episode['item_key'],
    );
  });

  test(
    'M3U fallback restores a catalog that contained only summaries',
    () async {
      final db = await adapter.database;
      await db.delete('items');
      await db.delete('series_v8');
      await addSummary();
      final result = await importer.importPlaylist(
        playlistId: _playlistId,
        playlistUrl: playlistUrl,
      );
      expect(result.itemCount, 5);
      expect((await db.query('series_v8')).single['title'], 'Example');
      expect(await db.query('xtream_series_sources'), isEmpty);
    },
  );

  test('fallback restores the M3U series key for unchanged episodes', () async {
    final db = await adapter.database;
    final originalSeries = (await db.query('series_v8')).single;
    final originalEpisode = (await db.query(
      'items',
      where: "title = 'Example S01E01'",
    )).single;
    await db.update(
      'series_v8',
      {'series_key': 999},
      where: 'series_key = ?',
      whereArgs: [originalSeries['series_key']],
    );
    await db.update(
      'items',
      {'series_key': 999},
      where: 'id = ?',
      whereArgs: [originalEpisode['id']],
    );
    await db.insert('xtream_series_sources', {
      'playlist_id': _playlistId,
      'provider_series_id': '123',
      'series_key': 999,
      'source_revision': 1,
    });
    await importer.importPlaylist(
      playlistId: _playlistId,
      playlistUrl: playlistUrl,
    );
    final restored = (await db.query(
      'items',
      where: 'id = ?',
      whereArgs: [originalEpisode['id']],
    )).single;
    expect(restored['series_key'], originalSeries['series_key']);
    expect(restored['item_key'], originalEpisode['item_key']);
    expect(
      (await db.query('series_v8')).single['series_key'],
      originalSeries['series_key'],
    );
  });

  test(
    'failed fallback transaction rolls back series and episode changes',
    () async {
      final db = await adapter.database;
      await addSummary();
      final beforeSeries = await db.query('series_v8', orderBy: 'series_key');
      final beforeItems = await db.query('items', orderBy: 'id');
      final beforeMappings = await db.query('xtream_series_sources');
      await db.execute('''
CREATE TRIGGER reject_summary_delete BEFORE DELETE ON series_v8
WHEN OLD.series_key = 999
BEGIN
  SELECT RAISE(FAIL, 'test failure');
END
''');
      await expectLater(
        importer.importPlaylist(
          playlistId: _playlistId,
          playlistUrl: playlistUrl,
        ),
        throwsA(isA<Exception>()),
      );
      expect(await db.query('series_v8', orderBy: 'series_key'), beforeSeries);
      expect(await db.query('items', orderBy: 'id'), beforeItems);
      expect(await db.query('xtream_series_sources'), beforeMappings);
    },
  );

  test('failed M3U fallback preserves a summary-only catalog', () async {
    final db = await adapter.database;
    await db.delete('items');
    await db.delete('series_v8');
    await addSummary();
    final before = await db.query('series_v8');
    final mappings = await db.query('xtream_series_sources');
    playlistStatus = 503;
    await expectLater(
      importer.importPlaylist(
        playlistId: _playlistId,
        playlistUrl: playlistUrl,
      ),
      throwsA(isA<Exception>()),
    );
    expect(await db.query('series_v8'), before);
    expect(await db.query('xtream_series_sources'), mappings);
    final cached = await sync.load(
      playlistId: _playlistId,
      playlistUrl: playlistUrl,
      policy: CatalogLoadPolicy.cacheFirst,
    );
    expect(cached.itemCount, 1);
    expect(cached.warning, isNotNull);
    expect(await db.query('series_v8'), before);
    expect(await db.query('xtream_series_sources'), mappings);
    await expectLater(
      importer.importCold(playlistId: _playlistId, playlistUrl: playlistUrl),
      throwsStateError,
    );
  });

  test(
    'publishes sections independently and preserves identity and series',
    () async {
      final db = await adapter.database;
      final indexer = SqliteCatalogSearchIndexer(
        databaseAdapter: adapter,
        autoStartWorker: false,
      );
      await indexer.processQueue(playlistId: _playlistId);
      final before = await db.query('items', where: "title = 'Alpha'");
      final originalKey = before.single['item_key'];
      final originalId = before.single['id'];
      await db.update(
        'playlists',
        {
          'source_etag': '"previous"',
          'validator_source_id': 'old',
          'validator_version': 1,
          'validator_item_count': 5,
          'validator_source_revision': 1,
        },
        where: 'id = ?',
        whereArgs: [_playlistId],
      );
      await db.insert('favorites_v8', {
        'profile_id': 'default',
        'playlist_id': _playlistId,
        'item_key': originalKey,
        'created_at': 1,
      });
      final progress = <CatalogImportProgress>[];
      final result = await importSection(
        XtreamCatalogSection.live,
        onProgress: progress.add,
      );

      final items = await db.query('items', orderBy: 'kind, ord');
      final updated = items.singleWhere(
        (item) => item['title'] == 'Alpha renamed',
      );
      expect(updated['id'], originalId);
      expect(updated['item_key'], originalKey);
      expect(
        updated['stream_url'],
        'https://provider.test/live/user/pass/11.ts',
      );
      expect(items.map((item) => item['title']), contains('External channel'));
      expect(items.map((item) => item['title']), contains('Old movie'));
      expect(items.map((item) => item['title']), contains('Example S01E01'));
      expect(
        items.singleWhere(
          (item) => item['title'] == 'New channel',
        )['stream_url'],
        'https://provider.test/live/user/pass/44.ts',
      );
      expect(
        items.map((item) => item['title']),
        isNot(contains('Removed channel')),
      );
      expect((await db.query('series_v8')).single['title'], 'Example');
      expect((await db.query('favorites_v8')).single['item_key'], originalKey);
      expect(result.removedCount, 1);
      expect(
        (await db.query(
          'playlists',
          where: 'id = ?',
          whereArgs: [_playlistId],
        )).single['validator_source_id'],
        isNull,
      );
      final session = (await db.query('import_sessions', orderBy: 'id')).last;
      expect(session['bytes_received'], greaterThan(0));
      expect(
        progress
            .where((event) => event.section == CatalogImportSection.live)
            .any((event) => event.current == 2 && event.total == 2),
        isTrue,
      );
      await indexer.processQueue(playlistId: _playlistId);
      expect(
        await db.rawQuery(
          "SELECT rowid FROM items_fts WHERE items_fts MATCH 'Removed'",
        ),
        isEmpty,
      );
      expect(
        await db.rawQuery(
          "SELECT rowid FROM items_fts WHERE items_fts MATCH 'renamed'",
        ),
        hasLength(1),
      );

      await importSection(XtreamCatalogSection.movies);
      final afterMovies = await db.query('items');
      expect(afterMovies.map((item) => item['title']), contains('New movie'));
      expect(
        afterMovies.map((item) => item['title']),
        contains('Alpha renamed'),
      );
      expect(
        afterMovies.map((item) => item['title']),
        contains('Example S01E01'),
      );
      await sync.load(
        playlistId: _playlistId,
        playlistUrl: playlistUrl,
        policy: CatalogLoadPolicy.networkOnly,
      );
      final restored = await db.query('items', where: "title = 'Alpha'");
      expect(restored.single['item_key'], originalKey);
      expect((await db.query('favorites_v8')).single['item_key'], originalKey);
    },
  );

  test(
    'failed section keeps the entire existing catalog and allows M3U fallback',
    () async {
      final db = await adapter.database;
      final before = await db.query('items', orderBy: 'id');
      transport.statuses['get_live_streams'] = 503;
      await expectLater(
        importSection(XtreamCatalogSection.live),
        throwsA(
          isA<XtreamCatalogImportException>().having(
            (error) => error.failure,
            'failure',
            XtreamAuthFailure.serverUnavailable,
          ),
        ),
      );
      expect(await db.query('items', orderBy: 'id'), before);
      expect((await db.query('series_v8')).single['title'], 'Example');
      expect(
        (await db.query('import_sessions', orderBy: 'id')).last['state'],
        'failed',
      );

      final fallback = await sync.load(
        playlistId: _playlistId,
        playlistUrl: playlistUrl,
        policy: CatalogLoadPolicy.networkOnly,
      );
      expect(fallback.itemCount, 5);
      expect(await db.query('items', orderBy: 'id'), before);
    },
  );

  test(
    'a failed movie section does not undo a published live section',
    () async {
      await importSection(XtreamCatalogSection.live);
      final db = await adapter.database;
      final before = await db.query('items', orderBy: 'id');
      transport.statuses['get_vod_streams'] = 503;
      await expectLater(
        importSection(XtreamCatalogSection.movies),
        throwsA(isA<XtreamCatalogImportException>()),
      );
      expect(await db.query('items', orderBy: 'id'), before);
      expect(before.map((item) => item['title']), contains('Alpha renamed'));
      expect(before.map((item) => item['title']), contains('Old movie'));
      expect(before.map((item) => item['title']), contains('Example S01E01'));
    },
  );

  test('cancellation during staging rolls back the section', () async {
    final db = await adapter.database;
    final before = await db.query('items', orderBy: 'id');
    await expectLater(
      importSection(
        XtreamCatalogSection.live,
        onProgress: (progress) {
          if (progress.currentOperation == 'staging_rows') {
            unawaited(importer.cancel(_playlistId));
          }
        },
      ),
      throwsA(isA<CatalogImportCancelledException>()),
    );
    expect(await db.query('items', orderBy: 'id'), before);
    expect(await db.query('import_seen'), isEmpty);
    expect(await db.query('import_rows'), isEmpty);
    expect(
      (await db.query('import_sessions', orderBy: 'id')).last['state'],
      'cancelled',
    );
  });

  test('source changes during download prevent publication', () async {
    final db = await adapter.database;
    final before = await db.query('items', orderBy: 'id');
    transport.onRequest = (action) async {
      if (action == 'get_live_streams') {
        await db.update(
          'playlists',
          {'source_revision': 2},
          where: 'id = ?',
          whereArgs: [_playlistId],
        );
      }
    };
    await expectLater(
      importSection(XtreamCatalogSection.live),
      throwsFormatException,
    );
    expect(await db.query('items', orderBy: 'id'), before);
  });

  test(
    'conflicting imports do not share results or unpause indexing',
    () async {
      final started = Completer<void>();
      final release = Completer<void>();
      addTearDown(() {
        if (!release.isCompleted) release.complete();
      });
      transport.onRequest = (action) async {
        if (action == 'get_live_categories') {
          started.complete();
          await release.future;
        }
      };
      final first = importSection(XtreamCatalogSection.live);
      await started.future;
      await expectLater(
        importSection(XtreamCatalogSection.movies),
        throwsStateError,
      );
      await expectLater(
        sync.load(
          playlistId: _playlistId,
          playlistUrl: playlistUrl,
          policy: CatalogLoadPolicy.networkOnly,
        ),
        throwsStateError,
      );
      expect(await indexer.processQueue(playlistId: _playlistId), 0);
      release.complete();
      await first;
      expect(
        await indexer.processQueue(playlistId: _playlistId),
        greaterThan(0),
      );
    },
  );

  test(
    'ambiguous existing provider identities do not remove variants',
    () async {
      final db = await adapter.database;
      final existing = (await db.query(
        'items',
        where: "title = 'Alpha'",
      )).single;
      const url = 'https://provider.test/live/user/pass/11.m3u8';
      final variant = Map<String, Object?>.from(existing)
        ..remove('id')
        ..['item_key'] = itemKey(url)
        ..['stream_url'] = url;
      await db.insert('items', variant);
      final before = await db.query('items', orderBy: 'id');
      await expectLater(
        importSection(XtreamCatalogSection.live),
        throwsFormatException,
      );
      expect(await db.query('items', orderBy: 'id'), before);
    },
  );

  test('database failure rolls back the section and search queue', () async {
    final db = await adapter.database;
    final before = await db.query('items', orderBy: 'id');
    final queue = await db.query('items_fts_queue', orderBy: 'item_id');
    await db.execute('''
CREATE TRIGGER reject_xtream_update BEFORE UPDATE ON items
WHEN NEW.title = 'Alpha renamed'
BEGIN
  SELECT RAISE(FAIL, 'test failure');
END
''');
    await expectLater(
      importSection(XtreamCatalogSection.live),
      throwsA(isA<Exception>()),
    );
    expect(await db.query('items', orderBy: 'id'), before);
    expect(await db.query('items_fts_queue', orderBy: 'item_id'), queue);
    expect(await db.query('import_seen'), isEmpty);
    expect(await db.query('import_rows'), isEmpty);
  });

  test('invalid movie format leaves movies and series unchanged', () async {
    final db = await adapter.database;
    final before = await db.query('items', orderBy: 'id');
    transport.responses['get_vod_streams'] = [
      {
        'stream_id': 22,
        'name': 'Bad',
        'category_id': '2',
        'container_extension': '../mkv',
      },
    ];
    await expectLater(
      importSection(XtreamCatalogSection.movies),
      throwsFormatException,
    );
    expect(await db.query('items', orderBy: 'id'), before);
  });

  test('provider names do not expose credential-bearing URLs', () async {
    const url = 'https://provider.test/get.php?username=user&password=pass';
    transport.responses['get_live_categories'] = [
      {'category_id': '1', 'category_name': 'News $url'},
    ];
    transport.responses['get_live_streams'] = [
      {'stream_id': 44, 'name': 'Channel $url', 'category_id': '1'},
    ];
    await importSection(XtreamCatalogSection.live);
    final db = await adapter.database;
    final item = (await db.query(
      'items',
      where: "title LIKE 'Channel %'",
    )).single;
    final group = (await db.query(
      'groups',
      where: 'id = ?',
      whereArgs: [item['group_id']],
    )).single;
    for (final text in [item['title']! as String, group['title']! as String]) {
      expect(text, isNot(contains('username=user')));
      expect(text, isNot(contains('password=pass')));
    }
  });

  test('publishes summaries without trusting a title-only M3U match', () async {
    final db = await adapter.database;
    final original = (await db.query('series_v8')).single;
    final episodes = await db.query('items', where: 'kind = 3');
    final progress = <CatalogImportProgress>[];
    await importSection(XtreamCatalogSection.series, onProgress: progress.add);
    final mappings = await db.query('xtream_series_sources');
    expect(mappings, hasLength(2));
    final existing = mappings.singleWhere(
      (row) => row['provider_series_id'] == '101',
    );
    expect(existing['series_key'], original['series_key']);
    expect(existing['membership_verified'], 0);
    final added = mappings.singleWhere(
      (row) => row['provider_series_id'] == '102',
    );
    expect(added['membership_verified'], 1);
    expect(await db.query('items', where: 'kind = 3'), episodes);
    expect(
      progress.any(
        (event) =>
            event.section == CatalogImportSection.series &&
            event.current == 2 &&
            event.total == 2,
      ),
      isTrue,
    );
    await sync.load(
      playlistId: _playlistId,
      playlistUrl: playlistUrl,
      policy: CatalogLoadPolicy.networkOnly,
    );
    expect((await db.query('series_v8')).single['title'], 'Example');
  });

  test(
    'refresh fills missing artwork for a provisional series binding',
    () async {
      const cover = 'https://images.test/example.jpg';
      final db = await adapter.database;
      final cachedEpisodes = await db.query('items', where: 'kind = 3');
      await importSection(XtreamCatalogSection.series);
      final actions = <String>[];
      transport.onRequest = (action) async => actions.add(action);
      transport.responses['get_series'] = [
        {
          'series_id': 101,
          'name': 'Example',
          'category_id': '3',
          'cover': cover,
        },
      ];
      await importSection(XtreamCatalogSection.series);

      final queries = SqliteCatalogQueryService(
        databaseAdapter: adapter,
        searchIndexer: indexer,
      );
      final series = (await queries.querySeries(_playlistId)).items.single;
      expect(series.artworkUrl, cover);
      final binding = (await db.query('xtream_series_sources')).single;
      expect(binding['membership_verified'], 0);
      expect(await db.query('items', where: 'kind = 3'), cachedEpisodes);
      expect(actions, isNot(contains('get_series_info')));

      transport.responses['get_series'] = [
        {
          'series_id': 101,
          'name': 'Example',
          'category_id': '3',
          'cover': 'https://images.test/different.jpg',
        },
      ];
      await importSection(XtreamCatalogSection.series);
      expect(
        (await queries.querySeries(_playlistId)).items.single.artworkUrl,
        cover,
      );
    },
  );

  test('failed series import leaves prior catalog untouched', () async {
    await importSection(XtreamCatalogSection.series);
    final db = await adapter.database;
    final before = await db.query('series_v8', orderBy: 'series_key');
    final mapping = await db.query(
      'xtream_series_sources',
      orderBy: 'provider_series_id',
    );
    transport.statuses['get_series'] = 503;
    await expectLater(
      importSection(XtreamCatalogSection.series),
      throwsA(isA<XtreamCatalogImportException>()),
    );
    expect(await db.query('series_v8', orderBy: 'series_key'), before);
    expect(
      await db.query('xtream_series_sources', orderBy: 'provider_series_id'),
      mapping,
    );
  });

  test(
    'opening a series validates membership and caches episodes for offline use',
    () async {
      final db = await adapter.database;
      final original = (await db.query(
        'items',
        where: "title = 'Example S01E01'",
      )).single;
      await importSection(XtreamCatalogSection.series);
      final binding = (await db.query(
        'xtream_series_sources',
        where: "provider_series_id = '101'",
      )).single;
      final loader = XtreamEpisodeLoader(
        databaseAdapter: adapter,
        coordinator: coordinator,
        searchIndexer: indexer,
        client: XtreamApiClient(
          resolveCredentials: resolve,
          createTransport: transport.create,
        ),
      );
      final queries = SqliteCatalogQueryService(
        databaseAdapter: adapter,
        searchIndexer: indexer,
        ensureSeriesEpisodes: loader.ensureEpisodes,
      );
      final seasons = await queries.seasons('${binding['series_key']}');
      expect(seasons.map((season) => season.episodeCount), [2]);
      final episodes = await queries.episodes(seasons.single.id);
      expect(episodes.total, 2);
      final retained = (await db.query(
        'items',
        where: 'id = ?',
        whereArgs: [original['id']],
      )).single;
      expect(retained['item_key'], original['item_key']);
      expect(
        (await db.query(
          'xtream_series_sources',
          where: "provider_series_id = '101'",
        )).single['membership_verified'],
        1,
      );
      await db.update('xtream_series_sources', {
        'needs_refresh': 1,
      }, where: "provider_series_id = '101'");
      transport.statuses['get_series_info'] = 503;
      expect(
        (await queries.seasons('${binding['series_key']}')).single.episodeCount,
        2,
      );
      expect((await db.query('items', where: 'kind = 3')), hasLength(2));
    },
  );

  test(
    'unverified same-title series never replaces unrelated cached episodes',
    () async {
      final db = await adapter.database;
      await importSection(XtreamCatalogSection.series);
      final binding = (await db.query(
        'xtream_series_sources',
        where: "provider_series_id = '101'",
      )).single;
      final before = await db.query('items', where: 'kind = 3');
      transport.responses['get_series_info'] = {
        'info': {'name': 'Example', 'series_id': '101'},
        'episodes': {
          '1': [
            {
              'id': '999',
              'episode_num': 1,
              'title': 'Different',
              'container_extension': 'mkv',
            },
          ],
        },
      };
      final loader = XtreamEpisodeLoader(
        databaseAdapter: adapter,
        coordinator: coordinator,
        searchIndexer: indexer,
        client: XtreamApiClient(
          resolveCredentials: resolve,
          createTransport: transport.create,
        ),
      );
      await loader.ensureEpisodes(binding['series_key']! as int);
      expect(await db.query('items', where: 'kind = 3'), before);
      expect(
        (await db.query(
          'xtream_series_sources',
          where: "provider_series_id = '101'",
        )).single['membership_verified'],
        0,
      );
    },
  );

  test('uncached episode failures surface without publishing rows', () async {
    final db = await adapter.database;
    await importSection(XtreamCatalogSection.series);
    final binding = (await db.query(
      'xtream_series_sources',
      where: "provider_series_id = '102'",
    )).single;
    transport.statuses['get_series_info'] = 503;
    final loader = XtreamEpisodeLoader(
      databaseAdapter: adapter,
      coordinator: coordinator,
      searchIndexer: indexer,
      client: XtreamApiClient(
        resolveCredentials: resolve,
        createTransport: transport.create,
      ),
    );
    await expectLater(
      loader.ensureEpisodes(binding['series_key']! as int),
      throwsA(isA<XtreamCatalogImportException>()),
    );
    expect(
      await db.query(
        'items',
        where: 'series_key = ?',
        whereArgs: [binding['series_key']],
      ),
      isEmpty,
    );
    expect(
      (await db.query(
        'xtream_series_sources',
        where: "provider_series_id = '102'",
      )).single['needs_refresh'],
      1,
    );
  });

  test('cached episodes remain available during another import', () async {
    final db = await adapter.database;
    await importSection(XtreamCatalogSection.series);
    final binding = (await db.query(
      'xtream_series_sources',
      where: "provider_series_id = '101'",
    )).single;
    final gate = Completer<void>();
    final started = Completer<void>();
    final running = coordinator.run<void>(
      playlistId: _playlistId,
      operationKey: 'other-import',
      operation: (_) async {
        started.complete();
        await gate.future;
      },
    );
    await started.future;
    final loader = XtreamEpisodeLoader(
      databaseAdapter: adapter,
      coordinator: coordinator,
      searchIndexer: indexer,
      client: XtreamApiClient(
        resolveCredentials: resolve,
        createTransport: transport.create,
      ),
    );
    try {
      await loader.ensureEpisodes(binding['series_key']! as int);
      expect(await db.query('items', where: 'kind = 3'), hasLength(1));
      final uncached = (await db.query(
        'xtream_series_sources',
        where: "provider_series_id = '102'",
      )).single;
      await expectLater(
        loader.ensureEpisodes(uncached['series_key']! as int),
        throwsA(isA<CatalogImportConflictException>()),
      );
    } finally {
      gate.complete();
      await running;
    }
  });

  test('episode write failure rolls back cached data and binding', () async {
    final db = await adapter.database;
    await importSection(XtreamCatalogSection.series);
    final binding = (await db.query(
      'xtream_series_sources',
      where: "provider_series_id = '101'",
    )).single;
    final before = await db.query('items', where: 'kind = 3');
    final beforeQueue = await db.query('items_fts_queue', orderBy: 'item_id');
    await db.execute('''
CREATE TRIGGER reject_episode_insert BEFORE INSERT ON items
WHEN NEW.xui_id = '34'
BEGIN
  SELECT RAISE(FAIL, 'test failure');
END
''');
    final loader = XtreamEpisodeLoader(
      databaseAdapter: adapter,
      coordinator: coordinator,
      searchIndexer: indexer,
      client: XtreamApiClient(
        resolveCredentials: resolve,
        createTransport: transport.create,
      ),
    );
    await expectLater(
      loader.ensureEpisodes(binding['series_key']! as int),
      throwsA(isA<Exception>()),
    );
    expect(await db.query('items', where: 'kind = 3'), before);
    expect(await db.query('items_fts_queue', orderBy: 'item_id'), beforeQueue);
    expect(
      (await db.query(
        'xtream_series_sources',
        where: "provider_series_id = '101'",
      )).single['membership_verified'],
      0,
    );
  });

  test('episode key collision within a series preserves cached rows', () async {
    final db = await adapter.database;
    await importSection(XtreamCatalogSection.series);
    final binding = (await db.query(
      'xtream_series_sources',
      where: "provider_series_id = '101'",
    )).single;
    await db.update('items', {
      'item_key': itemKey('https://provider.test/series/user/pass/34.mkv'),
    }, where: "title = 'Example S01E01'");
    final before = await db.query('items', where: 'kind = 3');
    final beforeQueue = await db.query('items_fts_queue', orderBy: 'item_id');
    final loader = XtreamEpisodeLoader(
      databaseAdapter: adapter,
      coordinator: coordinator,
      searchIndexer: indexer,
      client: XtreamApiClient(
        resolveCredentials: resolve,
        createTransport: transport.create,
      ),
    );
    await loader.ensureEpisodes(binding['series_key']! as int);
    expect(await db.query('items', where: 'kind = 3'), before);
    expect(await db.query('items_fts_queue', orderBy: 'item_id'), beforeQueue);
    expect(
      (await db.query(
        'xtream_series_sources',
        where: "provider_series_id = '101'",
      )).single['membership_verified'],
      0,
    );
  });
}

class _SectionWarningTelemetry extends NoopAppTelemetry {
  final warnings = <Map<String, Object?>>[];
  final warningNames = <String>[];

  @override
  void event(String name, {Map<String, Object?> attributes = const {}}) {
    if (attributes['severity'] == 'warning') warningNames.add(name);
    if (name == 'xtream_section_import_failed') warnings.add(attributes);
  }
}

class _SeriesCollisionLogger extends DebugAppLogger {
  final collisions = <Map<String, Object?>>[];

  @override
  void warning(String message, {Map<String, Object?> context = const {}}) {
    if (message == 'xtream_series_key_collision') collisions.add(context);
  }
}

class _TransportFactory {
  final Map<String, Object> responses = {
    'get_live_categories': [
      {'category_id': '1', 'category_name': 'News'},
    ],
    'get_live_streams': [
      {'stream_id': 11, 'name': 'Alpha renamed', 'category_id': '1'},
      {'stream_id': 44, 'name': 'New channel', 'category_id': '1'},
    ],
    'get_vod_categories': [
      {'category_id': '2', 'category_name': 'Movies'},
    ],
    'get_vod_streams': [
      {
        'stream_id': 22,
        'name': 'New movie',
        'category_id': '2',
        'container_extension': 'mp4',
      },
    ],
    'get_series_categories': [
      {'category_id': '3', 'category_name': 'Drama'},
    ],
    'get_series': [
      {'series_id': 101, 'name': 'Example', 'category_id': '3'},
      {'series_id': 102, 'name': 'Another', 'category_id': '3'},
    ],
    'get_series_info': {
      'info': {'name': 'Example', 'series_id': '101'},
      'episodes': {
        '1': [
          {
            'id': '33',
            'episode_num': 1,
            'title': 'First',
            'container_extension': 'mkv',
          },
          {
            'id': '34',
            'episode_num': 2,
            'title': 'Second',
            'container_extension': 'mkv',
          },
        ],
      },
    },
  };
  final Map<String, int> statuses = {};
  Future<void> Function(String action)? onRequest;

  XtreamAuthTransport create() => _Transport(this);
}

class _Transport implements XtreamAuthTransport {
  _Transport(this.factory);
  final _TransportFactory factory;

  @override
  Future<XtreamAuthResponse> get(Uri uri) async {
    final action = uri.queryParameters['action']!;
    await factory.onRequest?.call(action);
    final payload = factory.responses[action];
    if (payload == null) throw StateError('Unexpected test request.');
    return XtreamAuthResponse(
      statusCode: factory.statuses[action] ?? 200,
      body: Stream.value(utf8.encode(jsonEncode(payload))),
    );
  }

  @override
  void close() {}
}
