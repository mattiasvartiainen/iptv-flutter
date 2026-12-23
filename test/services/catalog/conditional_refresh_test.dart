import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/services/catalog/catalog_importer.dart';
import 'package:iptv_flutter/services/catalog/catalog_repository.dart';
import 'package:iptv_flutter/services/storage/database_adapter.dart';

import '../../support/catalog_services.dart';
import '../../support/database_adapter.dart';

const _playlist =
    '#EXTM3U\n'
    '#EXTINF:-1,One\nhttps://stream.test/one\n'
    '#EXTINF:-1,Two\nhttps://stream.test/two\n';

void main() {
  late SqfliteDatabaseAdapter adapter;
  late _Server server;
  late CatalogImporter importer;

  setUp(() async {
    adapter = createTestDatabaseAdapter(
      fileName: 'conditional_${DateTime.now().microsecondsSinceEpoch}.sqlite',
    );
    final db = await adapter.database;
    await db.insert('playlists', {
      'id': 'playlist',
      'name': 'Playlist',
      'secure_storage_key': 'test-key',
      'created_at': '2026-01-01',
      'updated_at': '2026-01-01',
    });
    server = await _Server.start();
    importer = CatalogImporter(databaseAdapter: adapter);
  });

  tearDown(() async {
    await server.close();
    await adapter.close();
  });

  Future<CatalogImportResult> refresh([String path = '/playlist']) => importer
      .importPlaylist(playlistId: 'playlist', playlistUrl: server.url(path));

  test(
    '304 skips parsing and catalog changes after a successful cold import',
    () async {
      final first = await refresh();
      final db = await adapter.database;
      final items = await db.query('items', orderBy: 'ord');
      final groups = await db.query('groups', orderBy: 'ord');
      final ftsQueue = await db.query('items_fts_queue', orderBy: 'item_id');
      final result = await refresh();

      expect(server.requests, [('/playlist', null), ('/playlist', '"one"')]);
      expect(result.itemCount, first.itemCount);
      expect(result.bodyHash, first.bodyHash);
      expect(await db.query('items', orderBy: 'ord'), items);
      expect(await db.query('groups', orderBy: 'ord'), groups);
      expect(await db.query('items_fts_queue', orderBy: 'item_id'), ftsQueue);
      final session = (await db.query(
        'import_sessions',
        orderBy: 'id DESC',
        limit: 1,
      )).single;
      expect(session['state'], 'unchanged');
      expect(session['bytes_received'], 0);
      expect(session['items_parsed'], 0);
      expect(
        (await db.query('playlists')).single['last_checked_at'],
        isNotNull,
      );
    },
  );

  test('mapped API summaries prevent an M3U 304 shortcut', () async {
    await refresh();
    final db = await adapter.database;
    final group = await db.insert('groups', {
      'playlist_id': 'playlist',
      'kind': 3,
      'title': 'Series',
      'sort_title': 'series',
      'ord': 0,
    });
    await db.insert('series_v8', {
      'series_key': 999,
      'playlist_id': 'playlist',
      'group_id': group,
      'title': 'Summary',
      'sort_title': 'summary',
      'ord': 0,
    });
    await db.insert('xtream_series_sources', {
      'playlist_id': 'playlist',
      'provider_series_id': '123',
      'series_key': 999,
      'source_revision': 0,
    });
    await refresh();
    expect(server.requests.last.$2, isNull);
    expect(await db.query('series_v8'), isEmpty);
    expect(await db.query('xtream_series_sources'), isEmpty);
  });

  test(
    'changed body imports normally and failed import forces a full retry',
    () async {
      await refresh();
      server.etag = '"two"';
      server.body = _playlist.replaceFirst('One', 'Updated');
      expect((await refresh()).changedCount, 1);
      expect(server.requests.last.$2, '"one"');
      await refresh();
      expect(server.requests.last.$2, '"two"');

      final db = await adapter.database;
      final before = await db.query('items', orderBy: 'ord');
      server.etag = '"broken"';
      server.body += '#EXTINF:-1,Missing stream\n';
      await expectLater(refresh(), throwsFormatException);
      expect(await db.query('items', orderBy: 'ord'), before);
      expect((await db.query('playlists')).single['source_etag'], '"two"');
      server.etag = '"two"';
      server.body = _playlist.replaceFirst('One', 'Updated');
      await refresh();
      expect(server.requests.last.$2, isNull);
      await refresh();
      expect(server.requests.last.$2, '"two"');
    },
  );

  test(
    'changed source and unexpected 304 cannot reuse the old catalog',
    () async {
      await refresh();
      final db = await adapter.database;
      final before = await db.query('items', orderBy: 'ord');
      server.force304 = true;
      await expectLater(refresh('/different'), throwsA(isA<Exception>()));
      expect(server.requests.last, ('/different', null));
      expect(await db.query('items', orderBy: 'ord'), before);
      expect(
        (await db.query(
          'import_sessions',
          orderBy: 'id DESC',
          limit: 1,
        )).single['state'],
        'failed',
      );
    },
  );

  test(
    'weak validators and invalid catalog metadata require a full import',
    () async {
      server.etag = 'W/"weak"';
      await refresh();
      await refresh();
      expect(server.requests.last.$2, isNull);

      server.etag = '"strong"';
      await refresh();
      final db = await adapter.database;
      for (final values in [
        {'validator_version': 999},
        {'validator_item_count': 99},
        {'source_revision': 1},
      ]) {
        await db.update(
          'playlists',
          values,
          where: 'id = ?',
          whereArgs: ['playlist'],
        );
        await refresh();
        expect(server.requests.last.$2, isNull);
      }
      await refresh();
      expect(server.requests.last.$2, '"strong"');
    },
  );

  test(
    'conditional redirect retries without sending a validator to target',
    () async {
      await refresh();
      server.redirect = true;
      await refresh();
      expect(server.requests.skip(1).toList(), [
        ('/playlist', '"one"'),
        ('/playlist', null),
        ('/redirected', null),
      ]);
      server.requests.clear();
      await refresh();
      expect(server.requests, [('/playlist', null), ('/redirected', null)]);
    },
  );

  test(
    '304 after a concurrent source edit fails without changing the catalog',
    () async {
      await refresh();
      final db = await adapter.database;
      final before = await db.query('items', orderBy: 'ord');
      server.received = Completer<void>();
      server.release = Completer<void>();
      final pending = refresh();
      await server.received!.future;
      await db.update(
        'playlists',
        {'source_revision': 1},
        where: 'id = ?',
        whereArgs: ['playlist'],
      );
      server.release!.complete();
      await expectLater(pending, throwsFormatException);
      expect(await db.query('items', orderBy: 'ord'), before);
      expect(
        (await db.query(
          'import_sessions',
          orderBy: 'id DESC',
          limit: 1,
        )).single['state'],
        'failed',
      );
    },
  );

  test('manual refresh marks a validated 304 as successful', () async {
    final service = createCatalogSyncService(adapter);
    Future<void> load() async {
      await service.load(
        playlistId: 'playlist',
        playlistUrl: server.url('/playlist'),
        policy: CatalogLoadPolicy.networkOnly,
      );
    }

    await load();
    await load();
    final db = await adapter.database;
    expect(server.requests.last.$2, '"one"');
    final settings = (await db.query('playlist_settings')).single;
    expect(settings['last_refresh_status'], 'success');
    expect(settings['next_refresh_at'], isNotNull);
    expect(
      (await db.query(
        'import_sessions',
        orderBy: 'id DESC',
        limit: 1,
      )).single['state'],
      'unchanged',
    );
  });

  test('unexpected 304 after a redirect does not count as success', () async {
    await refresh();
    final db = await adapter.database;
    final before = await db.query('items', orderBy: 'ord');
    server.redirect = true;
    server.force304 = true;
    await expectLater(refresh(), throwsA(isA<Exception>()));
    expect(server.requests.last, ('/redirected', null));
    expect(await db.query('items', orderBy: 'ord'), before);
  });

  test('304 with a different response validator fails safely', () async {
    await refresh();
    final db = await adapter.database;
    final before = await db.query('items', orderBy: 'ord');
    server.returnedEtag = '"different"';
    await expectLater(refresh(), throwsFormatException);
    expect(await db.query('items', orderBy: 'ord'), before);
  });
}

class _Server {
  _Server(this.server) {
    server.listen(_respond);
  }

  static Future<_Server> start() async =>
      _Server(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer server;
  final requests = <(String, String?)>[];
  String body = _playlist;
  String etag = '"one"';
  String? returnedEtag;
  bool force304 = false;
  bool redirect = false;
  Completer<void>? received;
  Completer<void>? release;

  String url(String path) => 'http://127.0.0.1:${server.port}$path';

  Future<void> _respond(HttpRequest request) async {
    final condition = request.headers.value(HttpHeaders.ifNoneMatchHeader);
    requests.add((request.uri.path, condition));
    if (redirect && request.uri.path == '/playlist') {
      request.response.statusCode = HttpStatus.found;
      request.response.headers.set(HttpHeaders.locationHeader, '/redirected');
    } else if (force304 || condition == etag) {
      received?.complete();
      if (release != null) await release!.future;
      request.response.statusCode = HttpStatus.notModified;
      request.response.headers.set(
        HttpHeaders.etagHeader,
        returnedEtag ?? etag,
      );
    } else {
      request.response.headers.set(HttpHeaders.etagHeader, etag);
      final bytes = utf8.encode(body);
      request.response.contentLength = bytes.length;
      request.response.add(bytes);
    }
    await request.response.close();
  }

  Future<void> close() => server.close(force: true);
}
