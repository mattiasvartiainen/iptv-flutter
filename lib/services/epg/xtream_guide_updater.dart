import 'dart:async';
import 'dart:io';

import 'package:xml/xml_events.dart';

import '../logging/app_logger.dart';
import '../security/url_redaction.dart';
import '../settings/settings_repository.dart';
import '../storage/storage_contracts.dart';
import '../xtream/xtream_authentication.dart';
import 'guide_update.dart';

class XtreamGuideUpdater extends GuideUpdater {
  XtreamGuideUpdater({
    required DatabaseAdapter database,
    required SettingsRepository settings,
    required XtreamCredentialResolver resolveCredentials,
    AppLogger logger = const DebugAppLogger(),
    Future<XtreamAuthResponse> Function(Uri)? request,
  }) : _database = database,
       _settings = settings,
       _resolveCredentials = resolveCredentials,
       _logger = logger,
       _request = request;

  final DatabaseAdapter _database;
  final SettingsRepository _settings;
  final XtreamCredentialResolver _resolveCredentials;
  final AppLogger _logger;
  final Future<XtreamAuthResponse> Function(Uri)? _request;
  final _states = <String, GuideUpdateState>{};
  final _running = <String, Future<void>>{};
  final _clients = <HttpClient>{};
  bool _disposed = false;
  bool _closed = false;

  @override
  GuideUpdateState? stateFor(String playlistId) => _states[playlistId];

  void _emit(String id, GuideUpdateState state) {
    if (_disposed) return;
    _states[id] = state;
    notifyListeners();
  }

  @override
  Future<void> update(String playlistId) {
    if (_closed || _disposed) {
      return Future.error(StateError('TV guide updater is shut down.'));
    }
    final existing = _running[playlistId];
    if (existing != null) return existing;
    final operation = _update(playlistId);
    _running[playlistId] = operation;
    return operation.whenComplete(() => _running.remove(playlistId));
  }

  Future<void> _update(String playlistId) async {
    HttpClient? http;
    var databaseReady = false;
    try {
      final db = await _database.database;
      databaseReady = true;
      _checkOpen();
      _emit(
        playlistId,
        const GuideUpdateState(phase: GuideUpdatePhase.downloading),
      );
      final playlist = await _settings.getPlaylist(playlistId);
      if (playlist == null ||
          playlist.sourceKind != PlaylistSourceKind.xtream ||
          !playlist.enabled) {
        throw const FormatException(
          'TV guide requires an enabled Xtream source.',
        );
      }
      final revision = playlist.connectionRevision;
      final credentials = await _resolveCredentials(playlistId, revision);
      _checkOpen();
      if (credentials == null || !credentials.confirmed) {
        throw const FormatException(
          'Verify the Xtream source before updating the TV guide.',
        );
      }
      final endpoint = credentials.endpoint;
      final url = endpoint.replace(
        pathSegments: [
          ...endpoint.pathSegments.take(endpoint.pathSegments.length - 1),
          'xmltv.php',
        ],
        queryParameters: {
          'username': credentials.username,
          'password': credentials.password,
        },
      );
      final XtreamAuthResponse response;
      if (_request case final request?) {
        response = await request(url).timeout(const Duration(seconds: 30));
      } else {
        http = HttpClient()..connectionTimeout = const Duration(seconds: 10);
        _clients.add(http);
        final request = await http
            .getUrl(url)
            .timeout(const Duration(seconds: 30));
        request.followRedirects = false;
        request.headers.set(
          HttpHeaders.acceptHeader,
          'application/xml, text/xml',
        );
        final result = await request.close().timeout(
          const Duration(seconds: 30),
        );
        response = XtreamAuthResponse(
          statusCode: result.statusCode,
          body: result,
          contentLength: result.contentLength < 0 ? null : result.contentLength,
        );
      }
      _checkOpen();
      if (response.statusCode != 200) {
        throw HttpException(
          'TV guide request failed: HTTP ${response.statusCode}.',
        );
      }
      await db.delete(
        'epg_staging',
        where: 'playlist_id = ?',
        whereArgs: [playlistId],
      );
      var received = 0;
      var count = 0;
      var rootSeen = false;
      var insideProgramme = false;
      String? channel;
      DateTime? start;
      DateTime? end;
      String? field;
      final title = StringBuffer();
      final description = StringBuffer();
      final rows = <List<Object?>>[];
      var lastProgress = DateTime.fromMillisecondsSinceEpoch(0);

      Future<void> flush() async {
        if (rows.isEmpty) return;
        _checkOpen();
        await _database.transaction((txn) async {
          for (var offset = 0; offset < rows.length; offset += 100) {
            final chunk = rows.skip(offset).take(100).toList();
            await txn.rawInsert(
              'INSERT INTO epg_staging(playlist_id, source_revision, channel_id, starts_at, ends_at, title, description) VALUES '
              '${List.filled(chunk.length, '(?, ?, ?, ?, ?, ?, ?)').join(', ')}',
              [
                for (final row in chunk) ...[playlistId, revision, ...row],
              ],
            );
          }
        });
        rows.clear();
        _emit(
          playlistId,
          GuideUpdateState(phase: GuideUpdatePhase.importing, current: count),
        );
        await Future<void>.delayed(Duration.zero);
      }

      final bytes = response.body.timeout(const Duration(seconds: 30)).map((
        chunk,
      ) {
        _checkOpen();
        received += chunk.length;
        if (received > 256 * 1024 * 1024) {
          throw const FormatException('TV guide is too large.');
        }
        final now = DateTime.now();
        if (now.difference(lastProgress) >= const Duration(milliseconds: 200)) {
          lastProgress = now;
          _emit(
            playlistId,
            GuideUpdateState(
              phase: GuideUpdatePhase.downloading,
              current: received,
              total: response.contentLength,
            ),
          );
        }
        return chunk;
      });
      await for (final events in bytes.toXmlEvents(
        validateDocument: true,
        validateNesting: true,
        validateAttributes: true,
      )) {
        for (final event in events) {
          if (event is XmlStartElementEvent) {
            if (!rootSeen) {
              if (event.name != 'tv') {
                throw const FormatException('Invalid TV guide document.');
              }
              rootSeen = true;
            }
            if (event.name == 'programme') {
              if (insideProgramme || event.isSelfClosing) {
                throw const FormatException('Invalid TV guide programme.');
              }
              insideProgramme = true;
              channel = event.getAttribute('channel')?.trim().toLowerCase();
              start = _parseTime(event.getAttribute('start'));
              end = _parseTime(event.getAttribute('stop'));
              title.clear();
              description.clear();
            } else if (insideProgramme &&
                (event.name == 'title' || event.name == 'desc') &&
                !event.isSelfClosing) {
              field = event.name;
            }
          } else if (event is XmlTextEvent || event is XmlCDATAEvent) {
            final value = event is XmlTextEvent
                ? event.value
                : (event as XmlCDATAEvent).value;
            if (field == 'title') {
              if (title.length + value.length > 4096) {
                throw const FormatException('TV guide title is too long.');
              }
              title.write(value);
            }
            if (field == 'desc') {
              if (description.length + value.length > 16384) {
                throw const FormatException(
                  'TV guide description is too long.',
                );
              }
              description.write(value);
            }
          } else if (event is XmlEndElementEvent) {
            if (event.name == field) field = null;
            if (event.name == 'programme') {
              if (!insideProgramme ||
                  channel == null ||
                  channel.isEmpty ||
                  start == null ||
                  end == null ||
                  !end.isAfter(start) ||
                  title.toString().trim().isEmpty) {
                throw const FormatException('Invalid TV guide programme.');
              }
              count++;
              if (count > 2000000) {
                throw const FormatException(
                  'TV guide has too many programmes.',
                );
              }
              rows.add([
                channel,
                start.millisecondsSinceEpoch,
                end.millisecondsSinceEpoch,
                redactSensitiveText(title.toString().trim()),
                description.isEmpty
                    ? null
                    : redactSensitiveText(description.toString().trim()),
              ]);
              insideProgramme = false;
              if (rows.length >= 250) await flush();
            }
          }
        }
      }
      if (!rootSeen || count == 0) {
        throw const FormatException('TV guide is empty.');
      }
      await flush();
      final current = await _resolveCredentials(playlistId, revision);
      _checkOpen();
      if (current == null ||
          !current.confirmed ||
          current.endpoint != credentials.endpoint ||
          current.username != credentials.username ||
          current.password != credentials.password) {
        throw const FormatException(
          'Playlist source changed during guide update.',
        );
      }
      await _database.transaction((txn) async {
        _checkOpen();
        final source = await txn.query(
          'playlists',
          columns: ['id'],
          where:
              "id = ? AND source_revision = ? AND enabled = 1 AND source_api_enabled = 1 AND source_verification = 'verified'",
          whereArgs: [playlistId, revision],
        );
        if (source.isEmpty) {
          throw const FormatException(
            'Playlist source changed during guide update.',
          );
        }
        _checkOpen();
        await txn.delete(
          'epg_programmes',
          where: 'playlist_id = ?',
          whereArgs: [playlistId],
        );
        await txn.rawInsert(
          '''
INSERT INTO epg_programmes(playlist_id, source_revision, channel_id, starts_at, ends_at, title, description)
SELECT playlist_id, source_revision, channel_id, starts_at, ends_at, title, description
FROM epg_staging WHERE playlist_id = ?
''',
          [playlistId],
        );
        await txn.delete(
          'epg_staging',
          where: 'playlist_id = ?',
          whereArgs: [playlistId],
        );
        _checkOpen();
      });
      _emit(
        playlistId,
        GuideUpdateState(phase: GuideUpdatePhase.completed, current: count),
      );
    } on Exception catch (error) {
      if (databaseReady) {
        try {
          final db = await _database.database;
          await db.delete(
            'epg_staging',
            where: 'playlist_id = ?',
            whereArgs: [playlistId],
          );
        } on Exception catch (cleanupError) {
          _logger.warning(
            'tv_guide_staging_cleanup_failed',
            context: {
              'playlistId': playlistId,
              'errorType': cleanupError.runtimeType.toString(),
            },
          );
        }
      }
      if (error is! _GuideShutdownException) {
        _logger.warning(
          'tv_guide_update_failed',
          context: {
            'playlistId': playlistId,
            'errorType': error.runtimeType.toString(),
          },
        );
        _emit(
          playlistId,
          const GuideUpdateState(phase: GuideUpdatePhase.failed),
        );
      }
    } finally {
      http?.close(force: true);
      _clients.remove(http);
    }
  }

  @override
  Future<void> shutdown() async {
    _closed = true;
    _disposed = true;
    for (final client in _clients.toList()) {
      client.close(force: true);
    }
    await Future.wait(_running.values.toList());
  }

  @override
  void dispose() {
    _closed = true;
    _disposed = true;
    super.dispose();
  }

  void _checkOpen() {
    if (_closed || _disposed) throw const _GuideShutdownException();
  }
}

class _GuideShutdownException implements Exception {
  const _GuideShutdownException();
}

DateTime? _parseTime(String? raw) {
  if (raw == null) return null;
  final match = RegExp(
    r'^(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})?(?:\s+([+-])(\d{2})(\d{2}))?$',
  ).firstMatch(raw.trim());
  if (match == null) return null;
  final year = int.parse(match[1]!);
  final month = int.parse(match[2]!);
  final day = int.parse(match[3]!);
  final hour = int.parse(match[4]!);
  final minute = int.parse(match[5]!);
  final second = int.parse(match[6] ?? '0');
  final tzHour = int.parse(match[8] ?? '0');
  final tzMinute = int.parse(match[9] ?? '0');
  if (tzHour > 23 || tzMinute > 59) return null;
  final local = DateTime.utc(year, month, day, hour, minute, second);
  if (local.year != year ||
      local.month != month ||
      local.day != day ||
      local.hour != hour ||
      local.minute != minute ||
      local.second != second) {
    return null;
  }
  final offset = Duration(hours: tzHour, minutes: tzMinute);
  return match[7] == '+' ? local.subtract(offset) : local.add(offset);
}
