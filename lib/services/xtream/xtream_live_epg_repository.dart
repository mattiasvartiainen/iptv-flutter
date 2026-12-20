import 'dart:async';
import 'dart:collection';

import '../catalog/catalog_query.dart';
import '../catalog/catalog_query_service.dart';
import '../epg/live_epg_repository.dart';
import '../metadata/movie_metadata.dart';
import '../settings/settings_repository.dart';
import 'xtream_api_client.dart';
import 'xtream_authentication.dart';
import 'xtream_epg.dart';
import 'xtream_stream_identity.dart';

class XtreamLiveEpgRepository implements LiveEpgRepository {
  XtreamLiveEpgRepository({
    required SettingsRepository settings,
    required StableCatalogItemLookup catalog,
    required XtreamCredentialResolver resolveCredentials,
    required XtreamApiClient client,
    DateTime Function()? now,
  }) : _settings = settings,
       _catalog = catalog,
       _resolveCredentials = resolveCredentials,
       _client = client,
       _now = now ?? DateTime.now;

  static const _maxConcurrentRequests = 4;
  static const _maxCachedStreams = 256;
  static const _successCacheDuration = Duration(minutes: 5);

  final SettingsRepository _settings;
  final StableCatalogItemLookup _catalog;
  final XtreamCredentialResolver _resolveCredentials;
  final XtreamApiClient _client;
  final DateTime Function() _now;
  final Map<(String, int, String), _CachedEpg> _cache = {};
  final Map<(String, int, String), Future<XtreamShortEpgResult>> _inFlight = {};
  final Queue<Completer<void>> _waitingRequests = Queue();
  int _activeRequests = 0;

  @override
  Future<LiveEpgGroupResult> loadNowNext(
    List<CatalogItemSummary> channels,
  ) async {
    final playlistId = channels.firstOrNull?.playlistId;
    if (channels.isEmpty ||
        playlistId == null ||
        channels.any((channel) => channel.playlistId != playlistId)) {
      return LiveEpgGroupResult(schedules: const {}, isAvailable: false);
    }

    final playlist = await _settings.getPlaylist(playlistId);
    if (playlist == null || !playlist.enabled) {
      return LiveEpgGroupResult(schedules: const {}, isAvailable: false);
    }
    final revision = playlist.connectionRevision;
    final credentials = await _resolveCredentials(playlistId, revision);
    if (credentials == null || !credentials.confirmed) {
      return LiveEpgGroupResult(
        schedules: const {},
        isAvailable: false,
        failure: playlist.verificationRecord?.apiEnabled == true
            ? LiveEpgFailure.unverified
            : null,
      );
    }

    final schedules = <String, LiveEpgNowNext>{};
    final seen = <String>{};
    var nextIndex = 0;
    var requestsStarted = 0;
    var failures = 0;
    LiveEpgFailure? failure;
    final now = _now().toUtc();

    Future<void> worker() async {
      while (true) {
        final index = nextIndex++;
        if (index >= channels.length) return;
        final channel = channels[index];
        if (!seen.add(channel.id)) continue;
        if (channel.kind != CatalogItemKind.live || channel.itemKey == null) {
          failures++;
          continue;
        }

        final item = await _catalog.itemByKey(playlistId, channel.itemKey!);
        if (item == null ||
            item.catalogPlaylistId != playlistId ||
            item.catalogItemKey != channel.itemKey) {
          failures++;
          continue;
        }
        final streamId = xtreamStreamId(
          item.streamUrl,
          credentials,
          kind: 'live',
        );
        if (streamId == null) {
          failures++;
          failure ??= LiveEpgFailure.sourceMismatch;
          continue;
        }

        requestsStarted++;
        final response = await _loadStream(playlistId, revision, streamId);
        if (response.failure != null) {
          failures++;
          failure ??= response.statusCode != null && response.statusCode! >= 500
              ? LiveEpgFailure.serverUnavailable
              : switch (response.failure!) {
                  MetadataFailure.timeout => LiveEpgFailure.timeout,
                  MetadataFailure.denied => LiveEpgFailure.denied,
                  MetadataFailure.rateLimited => LiveEpgFailure.rateLimited,
                  MetadataFailure.unsupported => LiveEpgFailure.unavailable,
                  MetadataFailure.malformed ||
                  MetadataFailure.tooLarge => LiveEpgFailure.malformed,
                  MetadataFailure.unverified => LiveEpgFailure.unverified,
                  _ => LiveEpgFailure.network,
                };
          continue;
        }
        final schedule = _selectNowNext(response.programmes, now);
        if (schedule != null) schedules[channel.id] = schedule;
      }
    }

    final workerCount = channels.length < _maxConcurrentRequests
        ? channels.length
        : _maxConcurrentRequests;
    await Future.wait(List.generate(workerCount, (_) => worker()));
    return LiveEpgGroupResult(
      schedules: schedules,
      isAvailable: requestsStarted > 0,
      hasFailures: failures > 0,
      failure: failure,
    );
  }

  Future<XtreamShortEpgResult> _loadStream(
    String playlistId,
    int revision,
    String streamId,
  ) async {
    final key = (playlistId, revision, streamId);
    final cached = _cache.remove(key);
    if (cached != null && cached.expiresAt.isAfter(_now())) {
      _cache[key] = cached;
      return cached.result;
    }

    final pending = _inFlight[key];
    if (pending != null) return pending;

    final request = _requestStream(playlistId, revision, streamId);
    _inFlight[key] = request;
    try {
      final result = await request;
      if (result.failure == null) {
        _cache[key] = _CachedEpg(
          result: result,
          expiresAt: _now().add(_successCacheDuration),
        );
        while (_cache.length > _maxCachedStreams) {
          _cache.remove(_cache.keys.first);
        }
      }
      return result;
    } finally {
      unawaited(_inFlight.remove(key));
    }
  }

  Future<XtreamShortEpgResult> _requestStream(
    String playlistId,
    int revision,
    String streamId,
  ) async {
    if (_activeRequests >= _maxConcurrentRequests) {
      final waiter = Completer<void>();
      _waitingRequests.addLast(waiter);
      await waiter.future;
    } else {
      _activeRequests++;
    }
    try {
      var result = await _client.getEpgTimeline(
        playlistId: playlistId,
        connectionRevision: revision,
        streamId: streamId,
        cancellation: XtreamCancellation(),
      );
      if (result.failure == MetadataFailure.unsupported ||
          result.failure == MetadataFailure.malformed ||
          result.failure == MetadataFailure.tooLarge ||
          (result.failure == null && result.programmes.isEmpty)) {
        result = await _client.getShortEpg(
          playlistId: playlistId,
          connectionRevision: revision,
          streamId: streamId,
          cancellation: XtreamCancellation(),
          limit: 20,
        );
      }
      if (result.failure != null) return result;
      final now = _now().toUtc();
      final start = now.subtract(const Duration(hours: 12));
      final end = now.add(const Duration(hours: 36));
      final programmes = result.programmes
          .where(
            (programme) =>
                programme.endsAt.isAfter(start) &&
                programme.startsAt.isBefore(end),
          )
          .toList();
      if (programmes.length > 512) {
        int distance(LiveEpgProgram programme) {
          if (programme.endsAt.isBefore(now)) {
            return now.difference(programme.endsAt).inMilliseconds;
          }
          if (programme.startsAt.isAfter(now)) {
            return programme.startsAt.difference(now).inMilliseconds;
          }
          return 0;
        }

        programmes.sort((a, b) => distance(a).compareTo(distance(b)));
        programmes.removeRange(512, programmes.length);
        programmes.sort((a, b) => a.startsAt.compareTo(b.startsAt));
      }
      return XtreamShortEpgResult(programmes: List.unmodifiable(programmes));
    } finally {
      if (_waitingRequests.isEmpty) {
        _activeRequests--;
      } else {
        _waitingRequests.removeFirst().complete();
      }
    }
  }

  LiveEpgNowNext? _selectNowNext(
    List<LiveEpgProgram> programmes,
    DateTime now,
  ) {
    final currentIndex = programmes.indexWhere(
      (programme) =>
          !programme.startsAt.isAfter(now) && programme.endsAt.isAfter(now),
    );
    final current = currentIndex < 0 ? null : programmes[currentIndex];
    final next = current == null
        ? programmes
              .where((programme) => programme.startsAt.isAfter(now))
              .firstOrNull
        : programmes
              .where(
                (programme) => !programme.startsAt.isBefore(current.endsAt),
              )
              .firstOrNull;
    if (programmes.isEmpty) return null;
    return LiveEpgNowNext(current: current, next: next, programmes: programmes);
  }
}

class _CachedEpg {
  const _CachedEpg({required this.result, required this.expiresAt});

  final XtreamShortEpgResult result;
  final DateTime expiresAt;
}
