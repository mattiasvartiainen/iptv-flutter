import 'dart:convert';
import 'dart:isolate';

import '../epg/live_epg_repository.dart';
import '../metadata/movie_metadata.dart';
import '../security/url_redaction.dart';
import 'bounded_xtream_json.dart';
import 'xtream_authentication.dart';

class XtreamShortEpgResult {
  const XtreamShortEpgResult({
    this.programmes = const [],
    this.failure,
    this.statusCode,
  });

  final List<LiveEpgProgram> programmes;
  final MetadataFailure? failure;
  final int? statusCode;
}

XtreamShortEpgResult decodeXtreamShortEpg(
  (List<int>, String, XtreamCredentials) request,
) {
  final (bytes, streamId, credentials) = request;
  final payload = decodeBoundedXtreamJson(bytes);
  if (payload is Map<String, dynamic>) {
    final user = payload['user_info'];
    if (user is Map && (user['auth'] == 0 || user['auth'] == '0')) {
      return const XtreamShortEpgResult(failure: MetadataFailure.denied);
    }
  }

  final listings = switch (payload) {
    Map<String, dynamic> map => map['epg_listings'],
    List<dynamic> list => list,
    _ => null,
  };
  if (listings is! List) {
    return const XtreamShortEpgResult(failure: MetadataFailure.malformed);
  }

  final programmes = <LiveEpgProgram>[];
  for (final listing in listings) {
    if (listing is! Map<String, dynamic>) continue;
    final title = _epgText(listing['title'], credentials);
    final startsAt = _epgDateTime(listing['start_timestamp'], listing['start']);
    final endsAt = _epgDateTime(listing['stop_timestamp'], listing['end']);
    if (title == null ||
        startsAt == null ||
        endsAt == null ||
        !endsAt.isAfter(startsAt)) {
      continue;
    }
    programmes.add(
      LiveEpgProgram(
        title: title,
        startsAt: startsAt,
        endsAt: endsAt,
        description: _epgText(listing['description'], credentials),
      ),
    );
  }
  programmes.sort((a, b) => a.startsAt.compareTo(b.startsAt));
  return XtreamShortEpgResult(programmes: List.unmodifiable(programmes));
}

XtreamShortEpgResult decodeTransferredXtreamShortEpg(
  (TransferableTypedData, String, XtreamCredentials) request,
) => decodeXtreamShortEpg((
  request.$1.materialize().asUint8List(),
  request.$2,
  request.$3,
));

String? _epgText(Object? value, XtreamCredentials credentials) {
  if (value is! String || value.length > 4096) return null;
  final raw = value.trim();
  if (raw.isEmpty) return null;

  var text = raw;
  try {
    final decoded = utf8.decode(base64.decode(base64.normalize(raw)));
    if (decoded.isNotEmpty &&
        decoded.runes.every(
          (rune) => rune == 9 || rune == 10 || rune == 13 || rune >= 0x20,
        )) {
      text = decoded.trim();
    }
  } on FormatException {
    // Some Xtream-compatible providers return plain text instead.
  }

  text = redactSensitiveText(text);
  final secrets = {
    credentials.username,
    credentials.password,
    credentials.username.trim(),
    credentials.password.trim(),
  };
  for (final secret in secrets.where((secret) => secret.isNotEmpty)) {
    text = text.replaceAll(secret, '[redacted]');
    text = text.replaceAll(Uri.encodeComponent(secret), '[redacted]');
  }
  if (text.isEmpty) return null;
  return text.length <= 512 ? text : text.substring(0, 512);
}

DateTime? _epgDateTime(Object? timestamp, Object? formatted) {
  final seconds = int.tryParse('$timestamp');
  if (seconds != null) {
    if (seconds <= 0 || seconds > 4102444800) return null;
    return DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
  }
  if (formatted is! String || formatted.length > 64) return null;
  final value = formatted.trim().replaceFirst(' ', 'T');
  return DateTime.tryParse(value)?.toUtc();
}
