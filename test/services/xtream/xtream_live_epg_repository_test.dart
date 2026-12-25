import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/models/content_item.dart';
import 'package:iptv_flutter/services/catalog/catalog_query.dart';
import 'package:iptv_flutter/services/catalog/catalog_query_service.dart';
import 'package:iptv_flutter/services/epg/live_epg_repository.dart';
import 'package:iptv_flutter/services/settings/settings_repository.dart';
import 'package:iptv_flutter/services/sources/source_contracts.dart';
import 'package:iptv_flutter/services/sources/source_verification_record.dart';
import 'package:iptv_flutter/services/storage/database_adapter.dart';
import 'package:iptv_flutter/services/storage/secure_storage_service.dart';
import 'package:iptv_flutter/services/xtream/stored_xtream_credentials.dart';
import 'package:iptv_flutter/services/xtream/xtream_api_client.dart';
import 'package:iptv_flutter/services/xtream/xtream_authentication.dart';
import 'package:iptv_flutter/services/xtream/xtream_live_epg_repository.dart';

import '../../support/database_adapter.dart';

void main() {
  late SqfliteDatabaseAdapter adapter;
  late SqliteSettingsRepository settings;
  late _Transport transport;
  late XtreamLiveEpgRepository repository;
  late InMemoryCatalogQueryService catalog;
  const playlistId = 'epg-test-playlist';
  final now = DateTime.utc(2026, 12, 16, 21);

  setUp(() async {
    adapter = createTestDatabaseAdapter(
      fileName: 'xtream_epg_${DateTime.now().microsecondsSinceEpoch}.sqlite',
    );
    settings = SqliteSettingsRepository(
      databaseAdapter: adapter,
      secretStore: _Secrets(),
    );
    await settings.upsertPlaylist(_xtreamPlaylist(playlistId));

    final start = DateTime.utc(2026, 12, 16, 20).millisecondsSinceEpoch ~/ 1000;
    transport = _Transport({
      'epg_listings': [
        {
          'title': base64.encode(utf8.encode('Current show')),
          'start_timestamp': '$start',
          'stop_timestamp': '${start + 7200}',
        },
        {
          'title': base64.encode(utf8.encode('Next show')),
          'start_timestamp': '${start + 7200}',
          'stop_timestamp': '${start + 10800}',
        },
      ],
    });
    final item = _channel(playlistId);
    catalog = InMemoryCatalogQueryService(playlistId, [item]);
    final credentials = StoredXtreamCredentials(settings);
    repository = XtreamLiveEpgRepository(
      settings: settings,
      catalog: catalog,
      resolveCredentials: credentials.resolve,
      client: XtreamApiClient(
        resolveCredentials: credentials.resolve,
        createTransport: () => transport,
      ),
      now: () => now,
    );
  });

  tearDown(() async {
    final path = (await adapter.database).path;
    await adapter.close();
    await testDatabaseFactory.deleteDatabase(path);
  });

  XtreamLiveEpgRepository createRepository() {
    final credentials = StoredXtreamCredentials(settings);
    return XtreamLiveEpgRepository(
      settings: settings,
      catalog: catalog,
      resolveCredentials: credentials.resolve,
      client: XtreamApiClient(
        resolveCredentials: credentials.resolve,
        createTransport: () => transport,
      ),
      now: () => now,
    );
  }

  test('automatic import selects only the verified Xtream source', () async {
    final credentials = StoredXtreamCredentials(settings);
    final stored = (await settings.getPlaylist(playlistId))!;
    final url = stored.sourceConfig!.resolvedUrl;
    expect(
      await credentials.importRevision(playlistId, url),
      stored.connectionRevision,
    );
    await expectLater(
      credentials.importRevision(playlistId, '$url&changed=1'),
      throwsA(isA<FormatException>()),
    );
    await settings.upsertPlaylist(
      PlaylistSourceConfig.url(
        playlistId: playlistId,
        name: 'URL playlist',
        url: url,
      ),
    );
    expect(await credentials.importRevision(playlistId, url), isNull);
  });

  test('URL imports require verified standard Xtream playlist options', () async {
    final credentials = StoredXtreamCredentials(settings);
    final cases = [
      (
        query: 'type=m3u_plus&output=ts',
        enabled: true,
        verified: true,
        api: true,
        selected: true,
      ),
      (
        query: 'type=m3u&output=m3u8',
        enabled: true,
        verified: true,
        api: true,
        selected: true,
      ),
      (
        query: 'type=m3u_plus&output=ts&category=1',
        enabled: true,
        verified: true,
        api: true,
        selected: false,
      ),
      (
        query: 'type=m3u_plus&output=ts&output=m3u8',
        enabled: true,
        verified: true,
        api: true,
        selected: false,
      ),
      (
        query: 'type=m3u_plus&output=hls',
        enabled: true,
        verified: true,
        api: true,
        selected: false,
      ),
      (
        query: 'type=custom&output=ts',
        enabled: true,
        verified: true,
        api: true,
        selected: false,
      ),
      (
        query: 'type=m3u_plus',
        enabled: true,
        verified: true,
        api: true,
        selected: false,
      ),
      (
        query: 'type=m3u_plus&output=ts',
        enabled: false,
        verified: true,
        api: true,
        selected: false,
      ),
      (
        query: 'type=m3u_plus&output=ts',
        enabled: true,
        verified: false,
        api: true,
        selected: false,
      ),
      (
        query: 'type=m3u_plus&output=ts',
        enabled: true,
        verified: true,
        api: false,
        selected: false,
      ),
    ];
    for (var index = 0; index < cases.length; index++) {
      final item = cases[index];
      final id = 'url-$index';
      final url =
          'https://provider.test/get.php?username=user&password=pass&${item.query}';
      final saved = await settings.upsertPlaylist(
        PlaylistSourceConfig.url(
          playlistId: id,
          name: 'URL playlist',
          url: url,
          enabled: item.enabled,
          verificationRecord: SourceVerificationRecord(
            verification: item.verified
                ? SourceVerificationState.verified
                : SourceVerificationState.unchecked,
            accountState: SourceAccountState.active,
            checkedAt: DateTime.utc(2026),
            apiEnabled: item.api,
          ),
        ),
      );
      expect(
        await credentials.importRevision(id, url),
        item.selected ? saved.connectionRevision : null,
        reason: 'URL case $index',
      );
    }
  });

  test(
    'loads now/next by verified live stream id and caches the result',
    () async {
      final channel = _summary(playlistId);
      final first = await repository.loadNowNext([channel]);
      final second = await repository.loadNowNext([channel]);

      expect(first.isAvailable, isTrue);
      expect(first.hasFailures, isFalse);
      expect(first.schedules[channel.id]?.current?.title, 'Current show');
      expect(first.schedules[channel.id]?.next?.title, 'Next show');
      expect(first.schedules[channel.id]?.programmes, hasLength(2));
      expect(second.schedules[channel.id]?.current?.title, 'Current show');
      expect(transport.uris, hasLength(1));
      expect(
        transport.uris.single.queryParameters['action'],
        'get_simple_data_table',
      );
      expect(transport.uris.single.queryParameters['stream_id'], '42');
      expect(transport.closed, isTrue);
    },
  );

  test(
    'does not request EPG for a stream URL outside the verified account',
    () async {
      catalog = InMemoryCatalogQueryService(playlistId, [
        _channel(
          playlistId,
          streamUrl:
              'https://provider.test/base/live/another-account/fixture-password/42.ts',
        ),
      ]);
      repository = createRepository();

      final result = await repository.loadNowNext([_summary(playlistId)]);

      expect(result.isAvailable, isFalse);
      expect(result.hasFailures, isTrue);
      expect(transport.uris, isEmpty);
    },
  );

  test('loads EPG for legacy live URLs without a live path segment', () async {
    catalog = InMemoryCatalogQueryService(playlistId, [
      _channel(
        playlistId,
        streamUrl:
            'https://provider.test/base/fixture-account/fixture-password/42',
      ),
    ]);
    repository = createRepository();

    final result = await repository.loadNowNext([_summary(playlistId)]);

    expect(result.schedules['svt1']?.current?.title, 'Current show');
    expect(transport.uris.single.queryParameters['stream_id'], '42');
  });

  test('retry requests the provider again after a failure', () async {
    transport.statusCode = 503;
    final first = await repository.loadNowNext([_summary(playlistId)]);
    transport.statusCode = 200;
    final retried = await repository.loadNowNext([_summary(playlistId)]);

    expect(first.hasFailures, isTrue);
    expect(first.failure, LiveEpgFailure.serverUnavailable);
    expect(retried.schedules['svt1']?.current?.title, 'Current show');
    expect(transport.uris, hasLength(2));
  });

  for (final (status, failure) in [
    (401, LiveEpgFailure.denied),
    (429, LiveEpgFailure.rateLimited),
    (404, LiveEpgFailure.unavailable),
  ]) {
    test('preserves EPG failure reason for HTTP $status', () async {
      transport.statusCode = status;
      final result = await repository.loadNowNext([_summary(playlistId)]);
      expect(result.hasFailures, isTrue);
      expect(result.failure, failure);
      expect(result.schedules, isEmpty);
    });
  }

  test('falls back to short EPG when the full guide is unsupported', () async {
    transport.unsupportedTimeline = true;
    final result = await repository.loadNowNext([_summary(playlistId)]);

    expect(result.schedules['svt1']?.programmes, hasLength(2));
    expect(transport.uris.map((uri) => uri.queryParameters['action']), [
      'get_simple_data_table',
      'get_short_epg',
    ]);
  });

  test(
    'keeps current programmes when the guide has many older entries',
    () async {
      final start =
          now.subtract(const Duration(hours: 12)).millisecondsSinceEpoch ~/
          1000;
      transport = _Transport({
        'epg_listings': [
          for (var index = 0; index < 800; index++)
            {
              'title': base64.encode(utf8.encode('Programme $index')),
              'start_timestamp': '${start + index * 60}',
              'stop_timestamp': '${start + (index + 1) * 60}',
            },
        ],
      });
      repository = createRepository();

      final result = await repository.loadNowNext([_summary(playlistId)]);

      expect(result.schedules['svt1']?.current?.title, 'Programme 720');
      expect(result.schedules['svt1']?.programmes, hasLength(512));
    },
  );

  test('does not request EPG for an ordinary M3U source', () async {
    await settings.upsertPlaylist(
      PlaylistSourceConfig.url(
        playlistId: playlistId,
        name: 'M3U',
        url: 'https://fixture.test/playlist.m3u',
      ),
    );

    final result = await repository.loadNowNext([_summary(playlistId)]);

    expect(result.isAvailable, isFalse);
    expect(transport.uris, isEmpty);
  });
}

ContentItem _channel(
  String playlistId, {
  String streamUrl =
      'https://provider.test/base/live/fixture-account/fixture-password/42.ts',
}) => ContentItem(
  id: 'svt1',
  title: 'SVT1 FHD',
  type: ContentType.live,
  streamUrl: streamUrl,
  group: 'Sweden',
  catalogPlaylistId: playlistId,
  catalogItemKey: 42,
);

CatalogItemSummary _summary(String playlistId) => CatalogItemSummary(
  id: 'svt1',
  title: 'SVT1 FHD',
  sortTitle: 'svt1 fhd',
  kind: CatalogItemKind.live,
  playlistId: playlistId,
  itemKey: 42,
);

PlaylistSourceConfig _xtreamPlaylist(String playlistId) =>
    PlaylistSourceConfig.xtream(
      playlistId: playlistId,
      name: 'Fixture',
      server: 'https://provider.test/base',
      username: 'fixture-account',
      password: 'fixture-password',
      verificationRecord: SourceVerificationRecord(
        verification: SourceVerificationState.verified,
        accountState: SourceAccountState.active,
        checkedAt: DateTime.utc(2026, 12, 16),
        apiEnabled: true,
      ),
    );

class _Secrets implements PlaylistSecretStore {
  final values = <String, String>{};

  @override
  Future<void> write({required String key, required String value}) async {
    values[key] = value;
  }

  @override
  Future<String?> read({required String key}) async => values[key];

  @override
  Future<void> delete({required String key}) async {
    values.remove(key);
  }
}

class _Transport implements XtreamAuthTransport {
  _Transport(this.payload);

  final Object payload;
  final uris = <Uri>[];
  bool closed = false;
  int statusCode = 200;
  bool unsupportedTimeline = false;

  @override
  Future<XtreamAuthResponse> get(Uri authenticatedUri) async {
    uris.add(authenticatedUri);
    return XtreamAuthResponse(
      statusCode:
          unsupportedTimeline &&
              authenticatedUri.queryParameters['action'] ==
                  'get_simple_data_table'
          ? 404
          : statusCode,
      body: Stream.value(utf8.encode(jsonEncode(payload))),
    );
  }

  @override
  void close() {
    closed = true;
  }
}
