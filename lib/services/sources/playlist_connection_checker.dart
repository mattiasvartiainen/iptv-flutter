import 'dart:async';
import 'dart:io';

import '../catalog/catalog_http_config.dart';
import '../errors/app_issue.dart';
import '../errors/playlist_issue_mapper.dart';
import '../settings/settings_repository.dart';
import '../xtream/xtream_source_verifier.dart';
import 'source_contracts.dart';
import 'source_verifier.dart';

abstract interface class PlaylistConnectionChecker {
  Future<AppIssue?> check(PlaylistSourceConfig source);
}

class HttpPlaylistConnectionChecker implements PlaylistConnectionChecker {
  const HttpPlaylistConnectionChecker({
    this.timeout = const Duration(seconds: 8),
    this.verifier,
  });

  final Duration timeout;
  final SourceVerifier? verifier;

  @override
  Future<AppIssue?> check(PlaylistSourceConfig source) async {
    final client = HttpClient();
    try {
      if (source.verificationRecord?.apiEnabled == true) {
        final accountVerifier = verifier ?? XtreamSourceVerifier();
        final cancellation = XtreamCancellation();
        try {
          final result = await accountVerifier
              .verify(source, confirmed: true, cancellation: cancellation)
              .timeout(timeout);
          if ({
            SourceAccountState.expired,
            SourceAccountState.disabled,
            SourceAccountState.banned,
          }.contains(result.accountState)) {
            return AppIssue(
              kind: AppIssueKind.authorizationFailure,
              source: AppIssueSource.playlistImport,
              title: 'Playlist account unavailable',
              message: switch (result.accountState) {
                SourceAccountState.expired =>
                  'Your playlist account has expired. Contact your provider.',
                _ =>
                  'Your playlist account is disabled. Contact your provider.',
              },
            );
          }
          if (result.verification == SourceVerificationState.verified) {
            return null;
          }
          if (result.statusCode case final status? when status >= 400) {
            return playlistHttpIssue(status);
          }
          switch (result.failure) {
            case XtreamAuthFailure.denied:
              return playlistHttpIssue(401);
            case XtreamAuthFailure.rateLimited:
              return playlistHttpIssue(429);
            case XtreamAuthFailure.unsupported:
              return playlistHttpIssue(404);
            case XtreamAuthFailure.serverUnavailable:
              return playlistHttpIssue(503);
            case XtreamAuthFailure.timeout:
              throw TimeoutException('Connection check timed out.');
            case XtreamAuthFailure.network:
              throw const SocketException('Connection check failed.');
            default:
              return const AppIssue(
                kind: AppIssueKind.unknown,
                source: AppIssueSource.playlistImport,
                title: 'Playlist connection could not be verified',
                message:
                    'Check your playlist connection and account details in Settings.',
              );
          }
        } finally {
          cancellation.cancel();
        }
      }
      final uri = Uri.tryParse(source.resolvedUrl);
      if (uri == null ||
          !{'http', 'https'}.contains(uri.scheme) ||
          uri.host.isEmpty) {
        return const AppIssue(
          kind: AppIssueKind.invalidUrl,
          source: AppIssueSource.playlistImport,
          title: 'Invalid playlist address',
          message: 'Check the playlist address in Settings.',
        );
      }
      return await (() async {
        Future<HttpClientResponse> requestHeaders(String method) async {
          final request = await client.openUrl(method, uri);
          request.headers.set(
            HttpHeaders.acceptHeader,
            catalogHttpAcceptHeader,
          );
          request.headers.set(
            HttpHeaders.userAgentHeader,
            catalogHttpUserAgent,
          );
          return request.close();
        }

        var response = await requestHeaders('HEAD');
        if (response.statusCode == 405 || response.statusCode == 501) {
          await response.drain<void>();
          response = await requestHeaders('GET');
        }
        return response.statusCode >= 200 && response.statusCode < 300
            ? null
            : playlistHttpIssue(response.statusCode);
      })().timeout(timeout);
    } on TimeoutException {
      return const AppIssue(
        kind: AppIssueKind.timeout,
        source: AppIssueSource.playlistImport,
        title: 'Playlist request timed out',
        message: 'The playlist server took too long to respond. Try again.',
      );
    } on HandshakeException {
      return const AppIssue(
        kind: AppIssueKind.networkUnavailable,
        source: AppIssueSource.playlistImport,
        title: 'Secure connection failed',
        message: 'Check the playlist address and your device clock.',
      );
    } on SocketException {
      return const AppIssue(
        kind: AppIssueKind.networkUnavailable,
        source: AppIssueSource.playlistImport,
        title: 'Playlist server unreachable',
        message:
            'Could not connect to the playlist server. Check your connection and the address in Settings.',
      );
    } on HttpException {
      return const AppIssue(
        kind: AppIssueKind.networkUnavailable,
        source: AppIssueSource.playlistImport,
        title: 'Playlist connection failed',
        message: 'The server did not complete the request. Try again.',
      );
    } on FormatException {
      return const AppIssue(
        kind: AppIssueKind.invalidUrl,
        source: AppIssueSource.playlistImport,
        title: 'Invalid playlist address',
        message: 'Check the playlist address in Settings.',
      );
    } finally {
      client.close(force: true);
    }
  }
}
