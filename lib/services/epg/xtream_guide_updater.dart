import 'dart:async';
import 'dart:io';

import 'package:xml/xml.dart' show XmlException, XmlFormatException;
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
    var stage = 'open_database';
    int? statusCode;
    var received = 0;
    var count = 0;
    var encountered = 0;
    var rejected = 0;
    final rejectionReasons = <String, int>{};

    void rejectProgramme(String reason) {
      rejected++;
      rejectionReasons.update(reason, (count) => count + 1, ifAbsent: () => 1);
    }

    try {
      final db = await _database.database;
      databaseReady = true;
      _checkOpen();
      stage = 'check_source';
      _emit(
        playlistId,
        const GuideUpdateState(phase: GuideUpdatePhase.downloading),
      );
      final playlist = await _settings.getPlaylist(playlistId);
      if (playlist == null ||
          playlist.sourceKind != PlaylistSourceKind.xtream ||
          !playlist.enabled) {
        throw const _GuideFailure(
          'TV guide requires an enabled Xtream source.',
        );
      }
      final revision = playlist.connectionRevision;
      final credentials = await _resolveCredentials(playlistId, revision);
      _checkOpen();
      if (credentials == null || !credentials.confirmed) {
        throw const _GuideFailure(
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
      stage = 'request_xmltv';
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
      statusCode = response.statusCode;
      if (statusCode != 200) {
        throw _GuideFailure('The XMLTV endpoint returned HTTP $statusCode.');
      }
      stage = 'prepare_staging';
      await db.delete(
        'epg_staging',
        where: 'playlist_id = ?',
        whereArgs: [playlistId],
      );
      var rootSeen = false;
      var insideProgramme = false;
      var nestedProgrammeDepth = 0;
      String? channel;
      DateTime? start;
      DateTime? end;
      String? field;
      String? programmeError;
      final title = StringBuffer();
      final description = StringBuffer();
      final rows = <List<Object?>>[];
      var lastProgress = DateTime.fromMillisecondsSinceEpoch(0);

      Future<void> flush() async {
        if (rows.isEmpty) return;
        _checkOpen();
        stage = 'stage_programmes';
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
        stage = 'read_xmltv';
      }

      stage = 'read_xmltv';
      final bytes = response.body.timeout(const Duration(seconds: 30)).map((
        chunk,
      ) {
        _checkOpen();
        received += chunk.length;
        if (received > 256 * 1024 * 1024) {
          throw const _GuideFailure('XMLTV exceeded the 256 MiB input limit.');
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
                throw const _GuideFailure('Expected a <tv> XML root element.');
              }
              rootSeen = true;
            }
            if (event.name == 'programme') {
              if (++encountered > 2000000) {
                throw const _GuideFailure(
                  'XMLTV exceeded the limit of 2,000,000 programmes.',
                );
              }
              if (insideProgramme) {
                programmeError = 'Programme contains a nested <programme>.';
                rejectProgramme(
                  'Programme is nested inside another programme.',
                );
                if (!event.isSelfClosing) nestedProgrammeDepth++;
                continue;
              }
              if (event.isSelfClosing) {
                rejectProgramme('Programme is empty.');
                continue;
              }
              insideProgramme = true;
              programmeError = null;
              field = null;
              channel = event.getAttribute('channel')?.trim().toLowerCase();
              start = _parseTime(event.getAttribute('start'));
              end = _parseTime(event.getAttribute('stop'));
              title.clear();
              description.clear();
            } else if (insideProgramme &&
                programmeError == null &&
                (event.name == 'title' || event.name == 'desc') &&
                !event.isSelfClosing) {
              field = event.name;
            }
          } else if (event is XmlTextEvent || event is XmlCDATAEvent) {
            if (programmeError != null || field == null) continue;
            final value = event is XmlTextEvent
                ? event.value
                : (event as XmlCDATAEvent).value;
            if (field == 'title') {
              if (title.length + value.length > 4096) {
                programmeError = 'Programme title exceeds 4,096 characters.';
                continue;
              }
              title.write(value);
            }
            if (field == 'desc') {
              if (description.length + value.length > 16384) {
                programmeError =
                    'Programme description exceeds 16,384 characters.';
                continue;
              }
              description.write(value);
            }
          } else if (event is XmlEndElementEvent) {
            if (event.name == field) field = null;
            if (event.name == 'programme') {
              if (nestedProgrammeDepth > 0) {
                nestedProgrammeDepth--;
                continue;
              }
              insideProgramme = false;
              field = null;
              if (programmeError != null) {
                rejectProgramme(programmeError);
              } else if (channel == null || channel.isEmpty) {
                rejectProgramme('Programme is missing its channel ID.');
              } else if (start == null || end == null) {
                rejectProgramme(
                  'Programme has a missing or invalid ${start == null ? 'start' : 'stop'} timestamp.',
                );
              } else if (!end.isAfter(start)) {
                rejectProgramme('Programme stop must be after start.');
              } else if (title.toString().trim().isEmpty) {
                rejectProgramme('Programme is missing a title.');
              } else {
                count++;
                rows.add([
                  channel,
                  start.millisecondsSinceEpoch,
                  end.millisecondsSinceEpoch,
                  redactSensitiveText(title.toString().trim()),
                  description.isEmpty
                      ? null
                      : redactSensitiveText(description.toString().trim()),
                ]);
                if (rows.length >= 250) await flush();
              }
            }
          }
        }
      }
      if (!rootSeen || count == 0) {
        throw _GuideFailure(
          rejected == 0
              ? 'XMLTV contains no programmes.'
              : 'XMLTV contains no valid programmes.',
        );
      }
      await flush();
      stage = 'recheck_source';
      final current = await _resolveCredentials(playlistId, revision);
      _checkOpen();
      if (current == null ||
          !current.confirmed ||
          current.endpoint != credentials.endpoint ||
          current.username != credentials.username ||
          current.password != credentials.password) {
        throw const _GuideFailure(
          'Playlist source changed during guide update.',
        );
      }
      stage = 'publish_guide';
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
          throw const _GuideFailure(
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
              'guide.exception_type': cleanupError.runtimeType.toString(),
              'guide.stage': 'cleanup_staging',
              'guide.failure_reason': 'Could not clear temporary guide rows.',
            },
          );
        }
      }
      if (error is! _GuideShutdownException) {
        _logger.warning(
          'tv_guide_update_failed',
          context: {
            'playlistId': playlistId,
            'guide.exception_type': error.runtimeType.toString(),
            'guide.stage': stage,
            'guide.failure_reason': _guideFailureReason(error, stage),
            'bytesReceived': received,
            'parsedItems': count,
            'rejectedItems': rejected,
            'statusCode': ?statusCode,
            if (error is XmlFormatException)
              'guide.xml_offset': ?error.position,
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
      for (final entry in rejectionReasons.entries) {
        _logger.error(
          'tv_guide_programmes_skipped',
          context: {
            'playlistId': playlistId,
            'guide.stage': 'read_xmltv',
            'guide.failure_reason': entry.key,
            'rejectedItems': entry.value,
          },
        );
      }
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

class _GuideFailure extends FormatException {
  const _GuideFailure(super.message);
}

String _guideFailureReason(Exception error, String stage) {
  // Dependency exceptions can contain URLs, XML, or database bind values.
  if (error is _GuideFailure) return error.message;
  if (error is TimeoutException) {
    if (stage == 'read_xmltv') {
      return 'Timed out waiting for the next XMLTV response chunk.';
    }
    if (stage == 'request_xmltv') {
      return 'Timed out opening the XMLTV connection or waiting for response headers.';
    }
  }
  if (error is HandshakeException) return 'The XMLTV TLS handshake failed.';
  if (error is SocketException) return 'The XMLTV network connection failed.';
  if (error is HttpException) return 'The XMLTV HTTP exchange failed.';
  if (error is XmlException) {
    return 'The XML parser rejected the XMLTV document.';
  }
  if (stage == 'read_xmltv' && error is FormatException) {
    return 'The XMLTV response could not be decoded.';
  }
  return switch (stage) {
    'open_database' => 'Could not open the guide database.',
    'check_source' ||
    'recheck_source' => 'Could not read or verify the playlist source.',
    'request_xmltv' => 'Could not request the XMLTV document.',
    'prepare_staging' => 'Could not clear the staging rows before importing.',
    'stage_programmes' => 'Could not write the programme batch to staging.',
    'publish_guide' => 'Could not commit the new guide to the database.',
    _ => 'Could not read the XMLTV document.',
  };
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
