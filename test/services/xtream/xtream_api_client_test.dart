import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/services/sources/source_contracts.dart';
import 'package:iptv_flutter/services/xtream/bounded_xtream_json.dart';
import 'package:iptv_flutter/services/xtream/xtream_api_client.dart';
import 'package:iptv_flutter/services/xtream/xtream_authentication.dart';

void main() {
  test('requests the full per-stream guide without truncating at 20', () async {
    final start = DateTime.utc(2026, 12, 16).millisecondsSinceEpoch ~/ 1000;
    final transport = _Transport({
      'epg_listings': [
        for (var index = 0; index < 30; index++)
          {
            'title': base64.encode(utf8.encode('Programme $index')),
            'start_timestamp': '${start + index * 1800}',
            'stop_timestamp': '${start + (index + 1) * 1800}',
          },
      ],
    });
    final result =
        await XtreamApiClient(
          resolveCredentials: (_, _) async => _credentials,
          createTransport: () => transport,
        ).getEpgTimeline(
          playlistId: 'p',
          connectionRevision: 1,
          streamId: '42',
          cancellation: XtreamCancellation(),
        );

    expect(transport.uri!.queryParameters['action'], 'get_simple_data_table');
    expect(transport.uri!.queryParameters['stream_id'], '42');
    expect(result.failure, isNull);
    expect(result.programmes, hasLength(30));
    expect(result.programmes.last.title, 'Programme 29');
  });

  test('requests short EPG and decodes current and upcoming listings', () async {
    final start = DateTime.utc(2026, 12, 16, 20).millisecondsSinceEpoch ~/ 1000;
    final transport = _Transport({
      'epg_listings': [
        {
          'title': base64.encode(utf8.encode('Fixture Now')),
          'description': base64.encode(
            utf8.encode(
              'Info ${_credentials.password} https://provider.example/live/user/password/1',
            ),
          ),
          'start_timestamp': '$start',
          'stop_timestamp': '${start + 3600}',
        },
        {
          'title': base64.encode(utf8.encode('Fixture Next')),
          'start_timestamp': '${start + 3600}',
          'stop_timestamp': '${start + 7200}',
        },
        {
          'title': base64.encode(utf8.encode(_credentials.password)),
          'start_timestamp': '${start + 7200}',
          'stop_timestamp': '${start + 10800}',
        },
      ],
    });
    final result =
        await XtreamApiClient(
          resolveCredentials: (_, _) async => _credentials,
          createTransport: () => transport,
        ).getShortEpg(
          playlistId: 'p',
          connectionRevision: 1,
          streamId: '42',
          cancellation: XtreamCancellation(),
          limit: 4,
        );

    expect(transport.uri!.queryParameters['action'], 'get_short_epg');
    expect(transport.uri!.queryParameters['stream_id'], '42');
    expect(transport.uri!.queryParameters['limit'], '4');
    expect(result.failure, isNull);
    expect(result.programmes.map((programme) => programme.title), [
      'Fixture Now',
      'Fixture Next',
      '[redacted]',
    ]);
    expect(result.programmes.first.startsAt, DateTime.utc(2026, 12, 16, 20));
    expect(result.programmes.first.description, contains('[redacted]'));
    expect(
      result.programmes.first.description,
      isNot(contains(_credentials.password)),
    );
    expect(
      result.programmes.first.description,
      isNot(contains('/user/password/')),
    );
    expect(transport.closed, isTrue);
  });

  test(
    'authentication rejects allocation-heavy JSON below byte limit and keeps malformed errors safe',
    () async {
      for (final (payload, failure) in [
        (
          List.filled(maxXtreamJsonNodes, 0),
          XtreamAuthFailure.responseTooLarge,
        ),
        (<Object>[], XtreamAuthFailure.malformedResponse),
        (
          {
            'user_info': {'auth': 'invalid'},
          },
          XtreamAuthFailure.malformedResponse,
        ),
      ]) {
        final transport = _Transport(payload);
        final result = await XtreamApiClient(
          resolveCredentials: (_, _) async => _credentials,
          createTransport: () => transport,
        ).authenticate(playlistId: 'p', connectionRevision: 1);
        expect(result.failure, failure);
        expect(transport.closed, isTrue);
      }
    },
  );
  test(
    'authenticates without returning account credentials or server override',
    () async {
      final transport = _Transport({
        'user_info': {
          'auth': '1',
          'status': 'Active',
          'username': 'echo',
          'password': 'echo',
          'allowed_output_formats': ['ts', 'm3u8', 'evil'],
        },
        'server_info': {'url': 'other.example'},
      });
      final client = XtreamApiClient(
        resolveCredentials: (_, _) async => _credentials,
        createTransport: () => transport,
      );
      final result = await client.authenticate(
        playlistId: 'p',
        connectionRevision: 1,
      );
      expect(result.verification, SourceVerificationState.verified);
      expect(result.accountState, SourceAccountState.active);
      expect(result.allowedOutputFormats, ['ts', 'm3u8']);
      expect(transport.uri!.host, 'provider.example');
      expect(transport.uri!.queryParameters, {
        'username': 'user +',
        'password': ' pass& ',
      });
      expect(transport.closed, isTrue);
    },
  );
}

final _credentials = XtreamCredentials(
  endpoint: Uri.parse('https://provider.example/panel/player_api.php'),
  username: 'user +',
  password: ' pass& ',
  confirmed: true,
);

class _Transport implements XtreamAuthTransport {
  _Transport(this.payload);
  final Object payload;
  Uri? uri;
  bool closed = false;
  @override
  Future<XtreamAuthResponse> get(Uri authenticatedUri) async {
    uri = authenticatedUri;
    return XtreamAuthResponse(
      statusCode: 200,
      body: Stream.value(utf8.encode(jsonEncode(payload))),
    );
  }

  @override
  void close() {
    closed = true;
  }
}
