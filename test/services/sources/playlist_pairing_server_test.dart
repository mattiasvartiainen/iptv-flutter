import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/services/settings/settings_repository.dart';
import 'package:iptv_flutter/services/sources/playlist_pairing_server.dart';

void main() {
  late LocalPlaylistPairingServer pairing;
  late HttpClient client;

  setUp(() {
    pairing = LocalPlaylistPairingServer(
      bindAddress: InternetAddress.loopbackIPv4,
      addressProvider: () async => [InternetAddress.loopbackIPv4],
    );
    client = HttpClient();
  });

  tearDown(() async {
    client.close(force: true);
    await pairing.close();
  });

  test('accepts one URL source without echoing credentials', () async {
    final session = await pairing.start();
    final url = session.addresses.single;
    final page = await client.getUrl(url).then(_readResponse);
    expect(page.statusCode, HttpStatus.ok);
    expect(page.body, contains('name="url"'));
    expect(page.headers.value(HttpHeaders.cacheControlHeader), 'no-store');

    final request = await client.postUrl(url);
    request.headers.contentType = ContentType(
      'application',
      'x-www-form-urlencoded',
      charset: 'utf-8',
    );
    request.write(
      Uri(
        queryParameters: {
          'kind': 'url',
          'name': 'Living room',
          'url': 'https://provider.test/list.m3u?token=secret-value',
        },
      ).query,
    );
    final response = await request.close().then(_readResponseStream);
    final submitted = (await session.submission)!;

    expect(response.statusCode, HttpStatus.ok);
    expect(response.body, contains('Confirm the playlist on your TV'));
    expect(response.body, isNot(contains('secret-value')));
    expect(submitted.kind, PlaylistSourceKind.url);
    expect(submitted.name, 'Living room');
    expect(submitted.url, 'https://provider.test/list.m3u?token=secret-value');

    final repeated = await client.postUrl(url);
    repeated.headers.contentType = ContentType(
      'application',
      'x-www-form-urlencoded',
      charset: 'utf-8',
    );
    repeated.write('kind=url&name=Again&url=https%3A%2F%2Fexample.test');
    expect((await repeated.close()).statusCode, HttpStatus.gone);
  });

  test('accepts Xtream credentials only in the in-memory submission', () async {
    final session = await pairing.start();
    final request = await client.postUrl(session.addresses.single);
    request.headers.contentType = ContentType(
      'application',
      'x-www-form-urlencoded',
      charset: 'utf-8',
    );
    request.write(
      Uri(
        queryParameters: {
          'kind': 'xtream',
          'name': 'Provider',
          'server': 'https://provider.test:8443',
          'username': 'account-name',
          'password': 'account-password',
        },
      ).query,
    );
    final response = await request.close().then(_readResponseStream);
    final submitted = (await session.submission)!;

    expect(response.statusCode, HttpStatus.ok);
    expect(response.body, isNot(contains('account-password')));
    expect(submitted.kind, PlaylistSourceKind.xtream);
    expect(submitted.username, 'account-name');
    expect(submitted.password, 'account-password');
  });

  test(
    'rejects invalid source details without completing the session',
    () async {
      final session = await pairing.start();
      final request = await client.postUrl(session.addresses.single);
      request.headers.contentType = ContentType(
        'application',
        'x-www-form-urlencoded',
        charset: 'utf-8',
      );
      request.write('kind=url&name=Bad&url=file%3A%2F%2F%2Fetc%2Fpasswd');
      final response = await request.close().then(_readResponseStream);

      expect(response.statusCode, HttpStatus.badRequest);
      expect(response.body, contains('check the required fields'));
    },
  );

  test('does not expose pairing form for an invalid token', () async {
    final session = await pairing.start();
    final invalid = session.addresses.single.replace(
      pathSegments: ['pair', 'wrong-token'],
    );

    final response = await client.getUrl(invalid).then(_readResponse);

    expect(response.statusCode, HttpStatus.notFound);
    expect(response.body, isEmpty);
  });

  test('closing a pending session completes it without a submission', () async {
    final session = await pairing.start();

    await pairing.close();

    expect(await session.submission, isNull);
  });
}

Future<({int statusCode, String body, HttpHeaders headers})> _readResponse(
  HttpClientRequest request,
) async => _readResponseStream(await request.close());

Future<({int statusCode, String body, HttpHeaders headers})>
_readResponseStream(HttpClientResponse response) async => (
  statusCode: response.statusCode,
  body: await utf8.decoder.bind(response).join(),
  headers: response.headers,
);
