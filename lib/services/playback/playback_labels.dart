String safePlaybackLabel(
  String? value, {
  String? username,
  String? password,
  int maxLength = 160,
}) {
  if (value == null) return '';
  var text = value.replaceAll(
    RegExp(r'''(?:https?|rtsp|rtmp)://[^\s<>"']+''', caseSensitive: false),
    '[source]',
  );
  for (final secret in [username, password]) {
    if (secret != null && secret.isNotEmpty) {
      text = text.replaceAll(secret, '[redacted]');
    }
  }
  return text.length > maxLength ? '${text.substring(0, maxLength)}...' : text;
}
