import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/services/xtream/xtream_api_client.dart';
import 'package:iptv_flutter/services/xtream/xtream_authentication.dart';
import 'package:iptv_flutter/services/xtream/xtream_catalog_source.dart';

void main() {
  test(
    'fetches each section from its categories and entries endpoints',
    () async {
      for (final section in XtreamCatalogSection.values) {
        final requests = <Uri>[];
        final client = _client(requests, {
          section.categoriesAction: [
            {'category_id': '4', 'category_name': 'Drama'},
          ],
          section.entriesAction: [
            {
              section.idField: 12,
              'name': 'Example',
              'category_id': '4',
              section.artworkField: 'https://images.example/example.png',
              'container_extension': 'mkv',
            },
          ],
        });

        final result = await client.getCatalogSection(
          playlistId: 'p',
          connectionRevision: 7,
          section: section,
          cancellation: XtreamCancellation(),
        );

        expect(result.failure, isNull);
        expect(requests.map((uri) => uri.queryParameters['action']), [
          section.categoriesAction,
          section.entriesAction,
        ]);
        expect(requests.every((uri) => uri.host == 'provider.example'), isTrue);
        expect(result.categories.single.id, '4');
        expect(result.entries.single.id, '12');
        expect(result.entries.single.categoryId, '4');
        expect(result.entries.single.artworkUrl, contains('example.png'));
      }
    },
  );

  test(
    'rejects malformed, duplicate and empty entries without partial results',
    () async {
      for (final payload in <Object>[
        [
          {'stream_id': 1, 'name': 'Good'},
          {'stream_id': 2},
        ],
        [
          {'stream_id': 1, 'name': 'First'},
          {'stream_id': 1, 'name': 'Duplicate'},
        ],
        <Object>[],
        {
          'user_info': {'auth': 0},
        },
      ]) {
        final requests = <Uri>[];
        final client = _client(requests, {
          'get_live_categories': <Object>[],
          'get_live_streams': payload,
        });
        final result = await client.getCatalogSection(
          playlistId: 'p',
          connectionRevision: 1,
          section: XtreamCatalogSection.live,
          cancellation: XtreamCancellation(),
        );
        expect(
          result.failure,
          payload is Map
              ? XtreamAuthFailure.denied
              : XtreamAuthFailure.malformedResponse,
        );
        expect(result.entries, isEmpty);
        expect(result.categories, isEmpty);
      }
    },
  );

  test(
    'supports section lists larger than metadata JSON node limits',
    () async {
      final requests = <Uri>[];
      final client = _client(requests, {
        'get_vod_categories': <Object>[],
        'get_vod_streams': [
          for (var i = 1; i <= 15000; i++)
            {'stream_id': i, 'name': 'Movie $i', 'category_id': '0'},
        ],
      });
      final result = await client.getCatalogSection(
        playlistId: 'p',
        connectionRevision: 1,
        section: XtreamCatalogSection.movies,
        cancellation: XtreamCancellation(),
      );
      expect(result.failure, isNull);
      expect(result.entries, hasLength(15000));
      expect(result.entries.last.id, '15000');
    },
  );

  test('rejects entries referencing missing categories', () async {
    final result =
        await _client([], {
          'get_live_categories': [
            {'category_id': '4', 'category_name': 'News'},
          ],
          'get_live_streams': [
            {'stream_id': 1, 'name': 'Channel', 'category_id': '5'},
          ],
        }).getCatalogSection(
          playlistId: 'p',
          connectionRevision: 1,
          section: XtreamCatalogSection.live,
          cancellation: XtreamCancellation(),
        );
    expect(result.failure, XtreamAuthFailure.malformedResponse);
    expect(result.categories, isEmpty);
    expect(result.entries, isEmpty);
  });

  test('discards a section when the response body is interrupted', () async {
    final requests = <Uri>[];
    final result =
        await _client(
          requests,
          {'get_live_categories': <Object>[], 'get_live_streams': <Object>[]},
          bodies: {'get_live_streams': _interruptedResponse()},
        ).getCatalogSection(
          playlistId: 'p',
          connectionRevision: 1,
          section: XtreamCatalogSection.live,
          cancellation: XtreamCancellation(),
        );
    expect(result.failure, XtreamAuthFailure.network);
    expect(result.entries, isEmpty);
    expect(result.categories, isEmpty);
  });

  test(
    'does not expose a section after partial or redirected responses',
    () async {
      for (final (status, failure) in [
        (206, XtreamAuthFailure.network),
        (302, XtreamAuthFailure.redirectRejected),
      ]) {
        final result =
            await _client(
              [],
              {
                'get_live_categories': [
                  {'category_id': '4', 'category_name': 'News'},
                ],
                'get_live_streams': <Object>[],
              },
              statuses: {'get_live_streams': status},
            ).getCatalogSection(
              playlistId: 'p',
              connectionRevision: 1,
              section: XtreamCatalogSection.live,
              cancellation: XtreamCancellation(),
            );
        expect(result.failure, failure);
        expect(result.statusCode, status);
        expect(result.categories, isEmpty);
        expect(result.entries, isEmpty);
      }
    },
  );

  test('stops after cancellation and rejects oversized sections', () async {
    final operation = XtreamCancellation();
    final requests = <Uri>[];
    final client = _client(requests, {
      'get_live_categories': <Object>[],
    }, onClose: operation.cancel);
    final cancelled = await client.getCatalogSection(
      playlistId: 'p',
      connectionRevision: 1,
      section: XtreamCatalogSection.live,
      cancellation: operation,
    );
    expect(cancelled.failure, XtreamAuthFailure.cancelled);
    expect(requests, hasLength(1));

    final tooLarge =
        await _client([], {
          'get_live_categories': [
            {'category_id': '1', 'category_name': 'A long category'},
          ],
        }).getCatalogSection(
          playlistId: 'p',
          connectionRevision: 1,
          section: XtreamCatalogSection.live,
          cancellation: XtreamCancellation(),
          byteLimit: 5,
        );
    expect(tooLarge.failure, XtreamAuthFailure.responseTooLarge);
    expect(tooLarge.entries, isEmpty);
  });

  test(
    'fetches and validates catalog episodes for the requested show',
    () async {
      final requests = <Uri>[];
      final result =
          await _client(requests, {
            'get_series_info': {
              'info': {'name': 'Example', 'series_id': '12'},
              'episodes': {
                '1': [
                  {
                    'id': '31',
                    'episode_num': 2,
                    'season': 1,
                    'title': 'Second episode',
                    'container_extension': 'mkv',
                  },
                ],
                '2': [
                  {
                    'id': 42,
                    'episode_num': '1',
                    'title': 'Another season',
                    'container_extension': 'mp4',
                  },
                ],
              },
            },
          }).getCatalogEpisodes(
            playlistId: 'p',
            connectionRevision: 7,
            seriesId: '12',
            seriesTitle: 'Example',
            cancellation: XtreamCancellation(),
          );
      expect(result.failure, isNull);
      expect(requests.single.queryParameters['series_id'], '12');
      expect(result.episodes.map((episode) => episode.id), ['31', '42']);
      expect(result.episodes.map((episode) => episode.seasonNumber), [1, 2]);
      expect(result.episodes.first.episodeNumber, 2);
      expect(result.episodes.first.containerExtension, 'mkv');
    },
  );

  test('rejects invalid episode responses without partial results', () async {
    final validEpisode = {
      'id': '31',
      'episode_num': 1,
      'season': 1,
      'title': 'First',
      'container_extension': 'mkv',
    };
    for (final payload in <Object>[
      {
        'info': {'name': 'Different'},
        'episodes': {
          '1': [validEpisode],
        },
      },
      {
        'info': {'name': 'Example', 'series_id': 99},
        'episodes': {
          '1': [validEpisode],
        },
      },
      {
        'series_id': 99,
        'info': {'name': 'Example', 'series_id': 12},
        'episodes': {
          '1': [validEpisode],
        },
      },
      {
        'info': {'name': 'Example'},
        'episodes': <String, Object>{},
      },
      {
        'info': {'name': 'Example'},
        'episodes': {
          '1': [validEpisode, validEpisode],
        },
      },
      {
        'info': {'name': 'Example'},
        'episodes': {
          '2': [validEpisode],
        },
      },
      {
        'info': {'name': 'Example'},
        'episodes': {
          '1': [
            {...validEpisode, 'container_extension': '../mkv'},
          ],
        },
      },
      {
        'user_info': {'auth': 0},
      },
    ]) {
      final result = await _client([], {'get_series_info': payload})
          .getCatalogEpisodes(
            playlistId: 'p',
            connectionRevision: 1,
            seriesId: '12',
            seriesTitle: 'Example',
            cancellation: XtreamCancellation(),
          );
      expect(
        result.failure,
        payload is Map && payload.containsKey('user_info')
            ? XtreamAuthFailure.denied
            : XtreamAuthFailure.malformedResponse,
      );
      expect(result.episodes, isEmpty);
    }
  });

  test(
    'episode request reports network and size failures without data',
    () async {
      final response = <String, Object>{
        'get_series_info': {
          'info': {'name': 'Example'},
          'episodes': {
            '1': [
              {
                'id': 31,
                'episode_num': 1,
                'title': 'First',
                'container_extension': 'mkv',
              },
            ],
          },
        },
      };
      final unavailable =
          await _client(
            [],
            response,
            statuses: {'get_series_info': 503},
          ).getCatalogEpisodes(
            playlistId: 'p',
            connectionRevision: 1,
            seriesId: '12',
            seriesTitle: 'Example',
            cancellation: XtreamCancellation(),
          );
      expect(unavailable.failure, XtreamAuthFailure.serverUnavailable);
      expect(unavailable.episodes, isEmpty);

      final oversized = await _client([], response).getCatalogEpisodes(
        playlistId: 'p',
        connectionRevision: 1,
        seriesId: '12',
        seriesTitle: 'Example',
        cancellation: XtreamCancellation(),
        byteLimit: 10,
      );
      expect(oversized.failure, XtreamAuthFailure.responseTooLarge);
      expect(oversized.episodes, isEmpty);
    },
  );
}

Stream<List<int>> _interruptedResponse() async* {
  yield utf8.encode('[{"stream_id":1,"name":"Channel"}');
  throw const HttpException('Interrupted');
}

XtreamApiClient _client(
  List<Uri> requests,
  Map<String, Object> responses, {
  void Function()? onClose,
  Map<String, int> statuses = const {},
  Map<String, Stream<List<int>>> bodies = const {},
}) => XtreamApiClient(
  resolveCredentials: (_, _) async => XtreamCredentials(
    endpoint: Uri.parse('https://provider.example/panel/player_api.php'),
    username: 'test user',
    password: 'test password',
    confirmed: true,
  ),
  createTransport: () =>
      _Transport(requests, responses, statuses, bodies, onClose),
);

class _Transport implements XtreamAuthTransport {
  _Transport(
    this.requests,
    this.responses,
    this.statuses,
    this.bodies,
    this.onClose,
  );

  final List<Uri> requests;
  final Map<String, Object> responses;
  final Map<String, int> statuses;
  final Map<String, Stream<List<int>>> bodies;
  final void Function()? onClose;

  @override
  Future<XtreamAuthResponse> get(Uri uri) async {
    requests.add(uri);
    final payload = responses[uri.queryParameters['action']];
    if (payload == null) throw StateError('Unexpected catalog action.');
    return XtreamAuthResponse(
      statusCode: statuses[uri.queryParameters['action']] ?? 200,
      body:
          bodies[uri.queryParameters['action']] ??
          Stream.value(utf8.encode(jsonEncode(payload))),
    );
  }

  @override
  void close() => onClose?.call();
}
