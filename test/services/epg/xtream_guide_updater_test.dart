import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/services/catalog/catalog_query.dart';
import 'package:iptv_flutter/services/epg/cached_guide_repository.dart';
import 'package:iptv_flutter/services/epg/guide_update.dart';
import 'package:iptv_flutter/services/epg/live_epg_repository.dart';
import 'package:iptv_flutter/services/epg/xtream_guide_updater.dart';
import 'package:iptv_flutter/services/logging/app_logger.dart';
import 'package:iptv_flutter/services/settings/settings_repository.dart';
import 'package:iptv_flutter/services/sources/source_contracts.dart';
import 'package:iptv_flutter/services/sources/source_verification_record.dart';
import 'package:iptv_flutter/services/storage/database_adapter.dart';
import 'package:iptv_flutter/services/storage/secure_storage_service.dart';
import 'package:iptv_flutter/services/telemetry/app_telemetry.dart';
import 'package:iptv_flutter/services/telemetry/otlp_app_telemetry.dart';
import 'package:iptv_flutter/services/telemetry/telemetry_config.dart';
import 'package:iptv_flutter/services/xtream/stored_xtream_credentials.dart';
import 'package:iptv_flutter/services/xtream/xtream_authentication.dart';

import '../../support/database_adapter.dart';

void main() {
  const id = 'guide-test';
  late SqfliteDatabaseAdapter adapter;
  late SqliteSettingsRepository settings;
  late StoredXtreamCredentials credentials;
  late XtreamGuideUpdater updater;
  late String xml;
  late int status;
  late int chunkSize;
  Uri? requested;
  Future<void> Function()? beforeBody;

  setUp(() async {
    adapter = createTestDatabaseAdapter(
      fileName: 'epg_guide_${DateTime.now().microsecondsSinceEpoch}.sqlite',
    );
    settings = SqliteSettingsRepository(
      databaseAdapter: adapter,
      secretStore: _Secrets(),
    );
    await settings.upsertPlaylist(
      PlaylistSourceConfig.xtream(
        playlistId: id,
        name: 'Test',
        server: 'https://provider.test/base',
        username: 'testuser',
        password: 'testpass',
        verificationRecord: SourceVerificationRecord(
          verification: SourceVerificationState.verified,
          accountState: SourceAccountState.active,
          checkedAt: DateTime.utc(2026, 12, 23),
          apiEnabled: true,
        ),
      ),
    );
    credentials = StoredXtreamCredentials(settings);
    xml = '''
<tv>
  <channel id="station"><display-name>Station</display-name></channel>
  <programme channel="station" start="20261223200000 +0100" stop="20261223210000 +0100">
    <title>News &amp; Weather</title><desc>Evening news</desc>
  </programme>
</tv>''';
    status = 200;
    chunkSize = 0;
    beforeBody = null;
    updater = XtreamGuideUpdater(
      database: adapter,
      settings: settings,
      resolveCredentials: credentials.resolve,
      request: (uri) async {
        requested = uri;
        await beforeBody?.call();
        final bytes = utf8.encode(xml);
        return XtreamAuthResponse(
          statusCode: status,
          body: chunkSize == 0
              ? Stream.value(bytes)
              : Stream.fromIterable([
                  for (var i = 0; i < bytes.length; i += chunkSize)
                    bytes.sublist(i, (i + chunkSize).clamp(0, bytes.length)),
                ]),
        );
      },
    );
  });

  tearDown(() async {
    await updater.shutdown();
    updater.dispose();
    final path = (await adapter.database).path;
    await adapter.close();
    await testDatabaseFactory.deleteDatabase(path);
  });

  test('imports guide and exposes cached programmes by channel ID', () async {
    final states = <GuideUpdatePhase>[];
    updater.addListener(() => states.add(updater.stateFor(id)!.phase));
    await updater.update(id);
    expect(requested!.path, '/base/xmltv.php');
    expect(requested!.queryParameters['username'], 'testuser');
    expect(
      states,
      containsAll([
        GuideUpdatePhase.downloading,
        GuideUpdatePhase.importing,
        GuideUpdatePhase.completed,
      ]),
    );
    final db = await adapter.database;
    expect(await db.query('epg_staging'), isEmpty);
    final fallback = _Fallback();
    final repository = CachedGuideRepository(
      database: adapter,
      fallback: fallback,
      now: () => DateTime.utc(2026, 12, 23, 19, 30),
    );
    final result = await repository.loadNowNext([_channel(id)]);
    expect(result.schedules['channel']?.current?.title, 'News & Weather');
    expect(
      result.schedules['channel']?.current?.startsAt,
      DateTime.utc(2026, 12, 23, 19),
    );
    expect(fallback.calls, 0);
  });

  test('failed or malformed update retains last good guide', () async {
    await updater.update(id);
    final db = await adapter.database;
    final before = await db.query('epg_programmes');
    xml = '<tv><programme channel="station" start="20261223200000 +0100">';
    await updater.update(id);
    expect(updater.stateFor(id)?.phase, GuideUpdatePhase.failed);
    expect(await db.query('epg_programmes'), before);
    expect(await db.query('epg_staging'), isEmpty);
    status = 503;
    await updater.update(id);
    expect(updater.stateFor(id)?.phase, GuideUpdatePhase.failed);
    expect(await db.query('epg_programmes'), before);
  });

  test('source change prevents stale guide publication and lookup', () async {
    await updater.update(id);
    final db = await adapter.database;
    final before = await db.query('epg_programmes');
    beforeBody = () async {
      await db.update(
        'playlists',
        {'source_revision': 10},
        where: 'id = ?',
        whereArgs: [id],
      );
    };
    await updater.update(id);
    expect(updater.stateFor(id)?.phase, GuideUpdatePhase.failed);
    expect(await db.query('epg_programmes'), before);
    final fallback = _Fallback();
    final repository = CachedGuideRepository(
      database: adapter,
      fallback: fallback,
      now: () => DateTime.utc(2026, 12, 23, 19, 30),
    );
    expect((await repository.loadNowNext([_channel(id)])).schedules, isEmpty);
    expect(fallback.calls, 1);
  });

  test(
    'exports specific guide failures without provider response text',
    () async {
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
      var failTransport = false;
      final monitored = XtreamGuideUpdater(
        database: adapter,
        settings: settings,
        resolveCredentials: credentials.resolve,
        logger: TelemetryAppLogger(const DebugAppLogger(), telemetry),
        request: (uri) async {
          if (failTransport) {
            throw HttpException('private transport detail', uri: uri);
          }
          return XtreamAuthResponse(
            statusCode: status,
            body: Stream.value(utf8.encode(xml)),
          );
        },
      );
      try {
        status = 503;
        await monitored.update(id);
        status = 200;
        xml = '''
<tv>
  <programme channel="station" start="202612231800" stop="202612231900"><title>Before</title></programme>
  <programme channel="private-channel" start="202612231900" stop="202612231900"><title>Private programme title</title></programme>
  <programme channel="private-channel" start="202612231900" stop="202612231800"><title>Private programme title</title></programme>
  <programme channel="private-channel"/>
  <programme channel="station" start="202612231800" stop="202612232000">
    <programme channel="station" start="202612231800" stop="202612232000"><title>Nested</title></programme>
    <title>Outer</title>
  </programme>
  <programme channel="station" start="202612231900" stop="202612232000"><title>After</title></programme>
</tv>''';
        await monitored.update(id);
        expect(monitored.stateFor(id)?.phase, GuideUpdatePhase.completed);
        final db = await adapter.database;
        final published = await db.query(
          'epg_programmes',
          orderBy: 'starts_at',
        );
        expect(published.map((row) => row['title']), ['Before', 'After']);
        xml =
            '<tv><programme channel="private-channel" start="202612231900">'
            '<title>Private programme title</title></programme></tv>';
        await monitored.update(id);
        expect(monitored.stateFor(id)?.phase, GuideUpdatePhase.failed);
        expect(
          await db.query('epg_programmes', orderBy: 'starts_at'),
          published,
        );
        failTransport = true;
        await monitored.update(id);
        expect(monitored.stateFor(id)?.phase, GuideUpdatePhase.failed);
        expect(await telemetry.flush(), isTrue);
        final payload = logs.join();
        for (final detail in [
          'tv_guide_update_failed',
          'guide.stage',
          'guide.exception_type',
          'guide.failure_reason',
          'statusCode',
          'request_xmltv',
          'read_xmltv',
          'The XMLTV endpoint returned HTTP 503.',
          'tv_guide_programmes_skipped',
          'Programme stop must be after start.',
          'Programme is empty.',
          'Programme contains a nested <programme>.',
          'Programme is nested inside another programme.',
          'XMLTV contains no valid programmes.',
          'Programme has a missing or invalid stop timestamp.',
          'HttpException',
          'The XMLTV HTTP exchange failed.',
        ]) {
          expect(payload, contains(detail));
        }
        final records = logs
            .expand(
              (body) => ((jsonDecode(body) as Map)['resourceLogs'] as List)
                  .cast<Map>(),
            )
            .expand((resource) => (resource['scopeLogs'] as List).cast<Map>())
            .expand((scope) => (scope['logRecords'] as List).cast<Map>());
        final timestampErrors =
            [
              for (final record in records)
                if ((record['body'] as Map)['stringValue'] ==
                    'tv_guide_programmes_skipped')
                  (
                    severity: record['severityNumber'],
                    attributes: {
                      for (final attr
                          in (record['attributes'] as List).cast<Map>())
                        attr['key']: (attr['value'] as Map).values.single,
                    },
                  ),
            ].where(
              (record) =>
                  record.attributes['guide.failure_reason'] ==
                  'Programme stop must be after start.',
            );
        final timestampError = timestampErrors.single;
        expect(timestampError.severity, 17);
        expect(timestampError.attributes['rejectedItems'].toString(), '2');
        for (final secret in [
          'testuser',
          'testpass',
          'provider.test',
          'private-channel',
          'Private programme title',
          'private transport detail',
        ]) {
          expect(payload, isNot(contains(secret)));
        }
      } finally {
        await monitored.shutdown();
        monitored.dispose();
      }
    },
  );

  test('simultaneous updates share one request', () async {
    final started = Completer<void>();
    final release = Completer<void>();
    var requests = 0;
    beforeBody = () async {
      requests++;
      started.complete();
      await release.future;
    };
    final first = updater.update(id);
    await started.future;
    final second = updater.update(id);
    release.complete();
    await Future.wait([first, second]);
    expect(requests, 1);
    expect(updater.stateFor(id)?.phase, GuideUpdatePhase.completed);
  });

  test(
    'malformed response after a staged batch keeps the published guide',
    () async {
      await updater.update(id);
      final db = await adapter.database;
      final before = await db.query('epg_programmes');
      final programme =
          '<programme channel="station" start="20261223200000 +0100" '
          'stop="20261223210000 +0100"><title>News</title></programme>';
      xml = '<tv>${List.filled(260, programme).join()}<programme>';
      await updater.update(id);
      expect(updater.stateFor(id)?.phase, GuideUpdatePhase.failed);
      expect(await db.query('epg_programmes'), before);
      expect(await db.query('epg_staging'), isEmpty);
    },
  );

  test('XML and UTF-8 chunk boundaries and UTC minute precision', () async {
    chunkSize = 1;
    xml =
        '<tv><programme channel="station" start="202612231900" '
        'stop="202612232000"><title>Nyheter å</title></programme></tv>';
    await updater.update(id);
    expect(updater.stateFor(id)?.phase, GuideUpdatePhase.completed);
    final db = await adapter.database;
    final row = (await db.query('epg_programmes')).single;
    expect(row['title'], 'Nyheter å');
    expect(
      row['starts_at'],
      DateTime.utc(2026, 12, 23, 19).millisecondsSinceEpoch,
    );
  });

  test(
    'shutdown waits for in-flight request and prevents publication',
    () async {
      await updater.update(id);
      final db = await adapter.database;
      final before = await db.query('epg_programmes');
      final started = Completer<void>();
      final release = Completer<void>();
      beforeBody = () async {
        started.complete();
        await release.future;
      };
      final operation = updater.update(id);
      await started.future;
      var stopped = false;
      final shutdown = updater.shutdown().then((_) => stopped = true);
      await Future<void>.delayed(Duration.zero);
      expect(stopped, isFalse);
      release.complete();
      await Future.wait([operation, shutdown]);
      expect(await db.query('epg_programmes'), before);
      expect(await db.query('epg_staging'), isEmpty);
      await expectLater(updater.update(id), throwsStateError);
    },
  );

  test('fallback exceptions do not hide cached schedules', () async {
    await updater.update(id);
    final repository = CachedGuideRepository(
      database: adapter,
      fallback: _ThrowingFallback(),
      now: () => DateTime.utc(2026, 12, 23, 19, 30),
    );
    final missing = CatalogItemSummary(
      id: 'missing',
      title: 'Missing',
      sortTitle: 'missing',
      kind: CatalogItemKind.live,
      playlistId: id,
      itemKey: 2,
    );
    final result = await repository.loadNowNext([_channel(id), missing]);
    expect(result.schedules['channel']?.current?.title, 'News & Weather');
    expect(result.hasFailures, isTrue);
    expect(result.failure, LiveEpgFailure.unavailable);
  });
}

CatalogItemSummary _channel(String playlistId) => CatalogItemSummary(
  id: 'channel',
  title: 'Station',
  sortTitle: 'station',
  kind: CatalogItemKind.live,
  playlistId: playlistId,
  itemKey: 1,
  tvgId: 'Station',
);

class _Fallback implements LiveEpgRepository {
  int calls = 0;

  @override
  Future<LiveEpgGroupResult> loadNowNext(
    List<CatalogItemSummary> channels,
  ) async {
    calls++;
    return LiveEpgGroupResult(schedules: const {}, isAvailable: false);
  }
}

class _ThrowingFallback implements LiveEpgRepository {
  @override
  Future<LiveEpgGroupResult> loadNowNext(List<CatalogItemSummary> channels) =>
      Future.error(Exception('unavailable'));
}

class _Secrets implements PlaylistSecretStore {
  final values = <String, String>{};

  @override
  Future<void> write({required String key, required String value}) async =>
      values[key] = value;
  @override
  Future<String?> read({required String key}) async => values[key];
  @override
  Future<void> delete({required String key}) async => values.remove(key);
}
