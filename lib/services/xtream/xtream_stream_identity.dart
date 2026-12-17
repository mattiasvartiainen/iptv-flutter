import 'xtream_authentication.dart';

String? xtreamStreamId(
  String streamUrl,
  XtreamCredentials credentials, {
  required String kind,
}) {
  try {
    final stream = Uri.tryParse(streamUrl);
    final endpoint = credentials.endpoint;
    if (stream == null ||
        stream.scheme != endpoint.scheme ||
        stream.host != endpoint.host ||
        stream.port != endpoint.port ||
        stream.userInfo.isNotEmpty ||
        stream.hasQuery ||
        stream.hasFragment) {
      return null;
    }
    final base = endpoint.pathSegments
        .take(endpoint.pathSegments.length - 1)
        .toList();
    final parts = stream.pathSegments;
    final legacyLive = kind == 'live' && parts.length == base.length + 3;
    if (!legacyLive && parts.length != base.length + 4) return null;
    for (var index = 0; index < base.length; index++) {
      if (parts[index] != base[index]) return null;
    }
    final accountIndex = base.length + (legacyLive ? 0 : 1);
    if ((!legacyLive && parts[base.length] != kind) ||
        parts[accountIndex] != credentials.username ||
        parts[accountIndex + 1] != credentials.password) {
      return null;
    }
    final match = RegExp(
      r'^([1-9][0-9]{0,18})(?:\.[a-zA-Z0-9]{1,8})?$',
    ).firstMatch(parts.last);
    return match?.group(1);
  } on FormatException {
    return null;
  }
}
