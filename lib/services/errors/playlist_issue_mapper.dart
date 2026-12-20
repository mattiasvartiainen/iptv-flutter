import '../catalog/catalog_import_worker.dart';
import '../security/url_redaction.dart';
import 'app_issue.dart';

AppIssue playlistHttpIssue(int status) => AppIssue(
  kind: switch (status) {
    401 || 403 => AppIssueKind.authorizationFailure,
    404 || 410 => AppIssueKind.invalidUrl,
    511 => AppIssueKind.networkAuthenticationRequired,
    _ => AppIssueKind.unknown,
  },
  source: AppIssueSource.playlistImport,
  title: switch (status) {
    401 || 403 => 'Access denied',
    404 || 410 => 'Playlist address not found',
    429 => 'Too many requests',
    511 => 'Network sign-in may be required',
    >= 500 => 'Playlist server unavailable',
    >= 300 && < 400 => 'Playlist address redirected',
    _ => 'Playlist request failed',
  },
  message: switch (status) {
    401 || 403 =>
      'The playlist server rejected the request. Check your account details in Settings.',
    404 || 410 =>
      'The server could not find this playlist. Check the playlist address in Settings.',
    429 =>
      'The provider is receiving too many requests. Wait a moment and retry.',
    511 =>
      'The playlist request was blocked (HTTP 511). Check whether your '
          'device\'s internet connection requires sign-in. If other services '
          'work, contact your playlist provider.',
    >= 500 =>
      'The playlist server is temporarily unavailable. Try again later.',
    >= 300 && < 400 =>
      'The server redirected the request. Check the current playlist address in Settings.',
    _ => 'The playlist server could not complete the request. Try again.',
  },
);

AppIssue playlistIssueFor(
  Object error, {
  AppIssueSource source = AppIssueSource.playlistImport,
}) {
  if (error is AppIssueException) return error.issue;
  final isImport = source == AppIssueSource.playlistImport;
  if (isImport && error is CatalogImportWorkerException) {
    final status = error.diagnostics['http.response.status_code'];
    if (error.errorType == 'HttpException' && status is int) {
      return playlistHttpIssue(status);
    }
    final kind = switch (error.errorType) {
      'TimeoutException' => AppIssueKind.timeout,
      'SocketException' => AppIssueKind.networkUnavailable,
      'HandshakeException' => AppIssueKind.networkUnavailable,
      'HttpException' when status == 511 =>
        AppIssueKind.networkAuthenticationRequired,
      'HttpException' when status == 401 || status == 403 =>
        AppIssueKind.authorizationFailure,
      _ => AppIssueKind.unknown,
    };
    return AppIssue(
      kind: kind,
      source: source,
      title: switch (kind) {
        AppIssueKind.timeout => 'Playlist request timed out',
        AppIssueKind.networkUnavailable => 'Network unavailable',
        AppIssueKind.networkAuthenticationRequired =>
          'Network sign-in may be required',
        AppIssueKind.authorizationFailure => 'Access denied',
        _ => 'Import failed',
      },
      message: switch (kind) {
        AppIssueKind.timeout => 'The playlist server took too long to respond.',
        AppIssueKind.networkUnavailable =>
          error.errorType == 'HandshakeException'
              ? 'Could not establish a secure connection to the playlist server. Check the address and your device clock.'
              : 'Could not connect to the playlist server.',
        AppIssueKind.networkAuthenticationRequired =>
          'The playlist request was blocked (HTTP 511). Check whether your '
              'device\'s internet connection requires sign-in. If other services '
              'work, contact your playlist provider.',
        AppIssueKind.authorizationFailure =>
          'The playlist server rejected the request.',
        _ => 'Could not load that playlist. Try again.',
      },
    );
  }
  final invalidFormat = isImport && error is FormatException;
  return AppIssue(
    kind: invalidFormat
        ? AppIssueKind.playlistFormatInvalid
        : AppIssueKind.unknown,
    source: source,
    title: invalidFormat ? 'Playlist format invalid' : 'Import failed',
    message: invalidFormat
        ? 'The playlist could not be parsed.'
        : 'Could not load that playlist. Try again.',
    details: isImport ? redactSensitiveText(error.toString()) : null,
  );
}
