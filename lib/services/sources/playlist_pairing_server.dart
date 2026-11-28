import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../settings/settings_repository.dart';

abstract interface class PlaylistPairingService {
  Future<PlaylistPairingSession> start();
  Future<void> close();
}

class PlaylistPairingSession {
  const PlaylistPairingSession({
    required this.addresses,
    required this.submission,
  });

  final List<Uri> addresses;
  final Future<PlaylistSourceConfig?> submission;
}

class LocalPlaylistPairingServer implements PlaylistPairingService {
  LocalPlaylistPairingServer({
    InternetAddress? bindAddress,
    Future<List<InternetAddress>> Function()? addressProvider,
    this.lifetime = const Duration(minutes: 5),
  }) : _bindAddress = bindAddress ?? InternetAddress.anyIPv4,
       _addressProvider = addressProvider ?? _privateIpv4Addresses;

  static const _maxRequestBytes = 8192;
  static const _page = '''<!doctype html>
<html lang="en"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="referrer" content="no-referrer"><title>Connect playlist</title>
<style>
body{font:16px system-ui,sans-serif;max-width:34rem;margin:2rem auto;padding:0 1rem;color:#17221e;background:#f4f7f5}
main{background:white;padding:1.5rem;border:1px solid #d5dfda;border-radius:8px}
h1{font-size:1.5rem}label{display:block;font-weight:600;margin-top:1rem}
input,select,button{box-sizing:border-box;width:100%;font:inherit;padding:.75rem;margin-top:.35rem}
button{margin-top:1.4rem;background:#176b50;color:white;border:0;border-radius:5px;font-weight:700}
.note{color:#4d5c55;line-height:1.5}fieldset{border:0;padding:0;margin:0}
</style><main><h1>Connect a playlist</h1>
<p class="note">Enter your playlist details. Your phone must be on the same local network as the TV. The details are sent directly to the TV and are not included in this QR code.</p>
<form method="post">
<label>Playlist name<input name="name" maxlength="80" autocomplete="organization" required></label>
<label>Source type<select name="kind"><option value="url">M3U URL</option><option value="xtream">Xtream Codes</option></select></label>
<fieldset><label>M3U playlist URL<input name="url" type="url" maxlength="4096" autocomplete="url"></label></fieldset>
<fieldset><label>Xtream server URL<input name="server" type="url" maxlength="2048"></label>
<label>Username<input name="username" maxlength="256" autocomplete="username"></label>
<label>Password<input name="password" type="password" maxlength="512" autocomplete="new-password"></label></fieldset>
<button type="submit">Send to TV</button></form></main></html>''';

  static const _successPage =
      '''<!doctype html><html lang="en"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Sent</title><body style="font:18px system-ui,sans-serif;max-width:32rem;margin:3rem auto;padding:1rem"><h1>Sent to TV</h1><p>Confirm the playlist on your TV. You can close this page.</p></body></html>''';
  static const _invalidPage =
      '''<!doctype html><html lang="en"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Check details</title><body style="font:18px system-ui,sans-serif;max-width:32rem;margin:3rem auto;padding:1rem"><h1>Check the details</h1><p>Return to the previous page, check the required fields, and try again.</p></body></html>''';

  final InternetAddress _bindAddress;
  final Future<List<InternetAddress>> Function() _addressProvider;
  final Duration lifetime;
  HttpServer? _server;
  Timer? _expiry;
  Completer<PlaylistSourceConfig?>? _submission;
  String? _token;
  bool _consumed = false;

  @override
  Future<PlaylistPairingSession> start() async {
    await close();
    final addresses = await _addressProvider();
    if (addresses.isEmpty) {
      throw StateError('No private IPv4 network address is available.');
    }

    final server = await HttpServer.bind(_bindAddress, 0, shared: false);
    _server = server;
    _token = _createToken();
    _consumed = false;
    _submission = Completer<PlaylistSourceConfig?>();
    server.listen((request) => unawaited(_handle(request)));
    _expiry = Timer(lifetime, _expire);

    return PlaylistPairingSession(
      addresses: addresses
          .map(
            (address) => Uri(
              scheme: 'http',
              host: address.address,
              port: server.port,
              pathSegments: ['pair', _token!],
            ),
          )
          .toList(growable: false),
      submission: _submission!.future,
    );
  }

  @override
  Future<void> close() async {
    _expiry?.cancel();
    _expiry = null;
    final submission = _submission;
    if (submission != null && !submission.isCompleted) {
      submission.complete(null);
    }
    final server = _server;
    _server = null;
    await server?.close(force: true);
    _token = null;
    _submission = null;
    _consumed = false;
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    _setSafeHeaders(response);
    if (request.uri.pathSegments.length != 2 ||
        request.uri.pathSegments.first != 'pair' ||
        request.uri.pathSegments.last != _token) {
      response.statusCode = HttpStatus.notFound;
      await response.close();
      return;
    }

    if (request.method == 'GET') {
      response.statusCode = HttpStatus.ok;
      response.write(_consumed ? _successPage : _page);
      await response.close();
      return;
    }
    if (request.method != 'POST') {
      response.statusCode = HttpStatus.methodNotAllowed;
      response.headers.set(HttpHeaders.allowHeader, 'GET, POST');
      await response.close();
      return;
    }
    if (_consumed) {
      response.statusCode = HttpStatus.gone;
      await response.close();
      return;
    }

    try {
      final fields = await _readForm(request);
      final config = _parseConfig(fields);
      _consumed = true;
      _submission!.complete(config);
      response.statusCode = HttpStatus.ok;
      response.write(_successPage);
    } on FormatException {
      response.statusCode = HttpStatus.badRequest;
      response.write(_invalidPage);
    } on _RequestTooLarge {
      response.statusCode = HttpStatus.requestEntityTooLarge;
      response.write(_invalidPage);
    } catch (_) {
      response.statusCode = HttpStatus.internalServerError;
      response.write(_invalidPage);
    }
    await response.close();
  }

  Future<Map<String, String>> _readForm(HttpRequest request) async {
    if (request.headers.contentType?.mimeType !=
        'application/x-www-form-urlencoded') {
      throw const FormatException('Unsupported form encoding.');
    }
    if (request.contentLength > _maxRequestBytes) {
      throw const _RequestTooLarge();
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in request) {
      if (bytes.length + chunk.length > _maxRequestBytes) {
        throw const _RequestTooLarge();
      }
      bytes.add(chunk);
    }
    return Uri.splitQueryString(utf8.decode(bytes.takeBytes()));
  }

  PlaylistSourceConfig _parseConfig(Map<String, String> fields) {
    final name = fields['name']?.trim() ?? '';
    if (name.isEmpty || name.length > 80) {
      throw const FormatException('Invalid playlist name.');
    }
    switch (fields['kind']) {
      case 'url':
        final url = fields['url']?.trim() ?? '';
        final uri = Uri.tryParse(url);
        if (url.length > 4096 ||
            uri == null ||
            !const ['http', 'https'].contains(uri.scheme) ||
            uri.host.isEmpty) {
          throw const FormatException('Invalid playlist URL.');
        }
        return PlaylistSourceConfig.url(name: name, url: url);
      case 'xtream':
        final server = fields['server']?.trim() ?? '';
        final uri = Uri.tryParse(server);
        final username = fields['username']?.trim() ?? '';
        final password = fields['password'] ?? '';
        if (server.length > 2048 ||
            uri == null ||
            !const ['http', 'https'].contains(uri.scheme) ||
            uri.host.isEmpty ||
            username.isEmpty ||
            username.length > 256 ||
            password.isEmpty ||
            password.length > 512) {
          throw const FormatException('Invalid Xtream connection details.');
        }
        return PlaylistSourceConfig.xtream(
          name: name,
          server: server,
          username: username,
          password: password,
        );
      default:
        throw const FormatException('Invalid source type.');
    }
  }

  void _expire() {
    final submission = _submission;
    if (submission != null && !submission.isCompleted) {
      submission.completeError(TimeoutException('Pairing session expired.'));
    }
    unawaited(close());
  }

  static String _createToken() {
    final random = Random.secure();
    return base64Url
        .encode(List<int>.generate(32, (_) => random.nextInt(256)))
        .replaceAll('=', '');
  }

  static void _setSafeHeaders(HttpResponse response) {
    response.headers.contentType = ContentType.html;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    response.headers.set('X-Content-Type-Options', 'nosniff');
    response.headers.set('Referrer-Policy', 'no-referrer');
    response.headers.set(
      'Content-Security-Policy',
      "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'",
    );
  }

  static Future<List<InternetAddress>> _privateIpv4Addresses() async {
    final interfaces = await NetworkInterface.list(
      includeLoopback: false,
      type: InternetAddressType.IPv4,
    );
    return interfaces
        .expand((interface) => interface.addresses)
        .where(_isPrivateIpv4)
        .toList(growable: false);
  }

  static bool _isPrivateIpv4(InternetAddress address) {
    final bytes = address.rawAddress;
    if (address.type != InternetAddressType.IPv4 || bytes.length != 4) {
      return false;
    }
    return bytes[0] == 10 ||
        (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
        (bytes[0] == 192 && bytes[1] == 168) ||
        (bytes[0] == 100 && bytes[1] >= 64 && bytes[1] <= 127);
  }
}

class _RequestTooLarge implements Exception {
  const _RequestTooLarge();
}
