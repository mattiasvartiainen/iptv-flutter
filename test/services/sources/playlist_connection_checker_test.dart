import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/services/errors/app_issue.dart';
import 'package:iptv_flutter/services/settings/settings_repository.dart';
import 'package:iptv_flutter/services/sources/playlist_connection_checker.dart';
import 'package:iptv_flutter/services/sources/source_contracts.dart';
import 'package:iptv_flutter/services/sources/source_verification_record.dart';
import 'package:iptv_flutter/services/sources/source_verifier.dart';

void main() {
  test(
    'falls back from unsupported HEAD without waiting for the playlist body',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final requested = Completer<void>();
      server.listen((request) async {
        if (request.method == 'HEAD') {
          request.response.statusCode = 405;
          await request.response.close();
          return;
        }
        expect(request.method, 'GET');
        request.response.statusCode = 206;
        request.response.write('#');
        await request.response.flush();
        requested.complete();
      });
      final result = const HttpPlaylistConnectionChecker().check(
        PlaylistSourceConfig.url(
          name: 'Fixture',
          url: 'http://127.0.0.1:${server.port}/playlist.m3u',
        ),
      );
      await requested.future;
      expect(await result, isNull);
    },
  );

  for (final (response, expectedFailure) in [
    (
      const XtreamAuthResult(
        verification: SourceVerificationState.verified,
        accountState: SourceAccountState.active,
      ),
      null,
    ),
    (
      const XtreamAuthResult(
        verification: SourceVerificationState.invalidCredentials,
        failure: XtreamAuthFailure.denied,
      ),
      AppIssueKind.authorizationFailure,
    ),
    (
      const XtreamAuthResult(
        verification: SourceVerificationState.verified,
        accountState: SourceAccountState.expired,
      ),
      AppIssueKind.authorizationFailure,
    ),
  ]) {
    test(
      'checks the account API, not the full playlist: ${response.verification.name}/${response.accountState.name}',
      () async {
        final verifier = _Verifier(response);
        final issue = await HttpPlaylistConnectionChecker(verifier: verifier)
            .check(
              PlaylistSourceConfig.xtream(
                name: 'Fixture',
                server: 'https://fixture.invalid',
                username: 'fixture-user',
                password: 'fixture-password',
                verificationRecord: SourceVerificationRecord(
                  connectionRevision: 0,
                  apiEnabled: true,
                  verification: SourceVerificationState.verified,
                  accountState: SourceAccountState.active,
                  checkedAt: DateTime.now().toUtc(),
                ),
              ),
            );
        expect(issue?.kind, expectedFailure);
        expect(verifier.calls, 1);
        expect(issue?.message ?? '', isNot(contains('fixture-password')));
        if (response.accountState == SourceAccountState.expired) {
          expect(issue?.message, contains('expired'));
        }
      },
    );
  }

  test('reports a missing address safely and bounds a stalled check', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      if (request.uri.path == '/missing') {
        request.response.statusCode = 404;
        await request.response.close();
      }
    });
    const checker = HttpPlaylistConnectionChecker(
      timeout: Duration(milliseconds: 100),
    );
    final missing = await checker.check(
      PlaylistSourceConfig.url(
        name: 'Fixture',
        url: 'http://127.0.0.1:${server.port}/missing?password=private-pass',
      ),
    );
    expect(missing?.title, 'Playlist address not found');
    expect(missing?.message, isNot(contains('private-pass')));
    final stalled = await checker.check(
      PlaylistSourceConfig.url(
        name: 'Fixture',
        url: 'http://127.0.0.1:${server.port}/stall',
      ),
    );
    expect(stalled?.kind, AppIssueKind.timeout);
  });
}

class _Verifier implements SourceVerifier {
  _Verifier(this.result);

  final XtreamAuthResult result;
  int calls = 0;

  @override
  Future<XtreamAuthResult> verify(
    PlaylistSourceConfig config, {
    required bool confirmed,
    required XtreamCancellation cancellation,
  }) async {
    calls++;
    expect(confirmed, isTrue);
    return result;
  }
}
