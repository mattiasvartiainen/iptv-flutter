import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_route.dart';
import '../../app/navigation/navigation_controller.dart';
import '../../models/content_item.dart';
import '../../models/library_identity.dart';
import '../../services/catalog/catalog_query.dart';
import '../../services/catalog/favorite_repository.dart';
import '../../services/catalog/user_library_repository.dart';
import '../../services/logging/app_logger.dart';
import '../../services/playback/playback_contract.dart';
import '../../services/playback/playback_end_diagnostics.dart';
import '../../services/playback/playback_labels.dart';
import '../../services/playback/playback_progress_foundation.dart';
import '../../services/playback/playback_session.dart';
import '../../services/playback/subtitle_language.dart';
import '../../services/security/url_redaction.dart';
import '../../services/settings/app_preferences.dart';

typedef _FavoriteTarget = ({
  FavoriteRepository repository,
  String playlistId,
  String profileId,
  List<int> itemKeys,
});

class PlayerController extends ChangeNotifier {
  PlayerController({
    required PlaybackAdapter playbackAdapter,
    required this.navigationController,
    AppLogger logger = const DebugAppLogger(),
    this.favorites,
    this.userLibrary,
    this.onFavoriteChanged,
    this.onHistoryChanged,
    this.progressCoordinator,
    this.preferences,
    Duration Function()? progressElapsed,
  }) : playbackAdapter = PlaybackSession(playbackAdapter, logger: logger),
       _logger = logger,
       _progressElapsed = progressElapsed ?? _monotonicClock(),
       _playbackState = ValueNotifier<PlaybackState>(playbackAdapter.state) {
    _observedRoute = navigationController.currentRoute;
    navigationController.addListener(_handleNavigationChanged);
    _statesSubscription = this.playbackAdapter.states.listen(
      _handlePlaybackState,
    );
    _lifecycleListener = AppLifecycleListener(
      onStateChange: _handleLifecycleStateChanged,
    );
  }

  static const ContentItem playbackSpikeItem = ContentItem(
    id: 'playback-spike-live-hls',
    title: 'Playback Spike - Live HLS',
    type: ContentType.live,
    streamUrl: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8',
    group: 'Playback Spike',
    description:
        'Public HLS stream used to validate player integration before full catalog wiring.',
  );

  static Duration Function() _monotonicClock() {
    final clock = Stopwatch()..start();
    return () => clock.elapsed;
  }

  final PlaybackSession playbackAdapter;
  final NavigationController navigationController;
  final AppLogger _logger;
  final PlaybackEndDiagnostics? _diagnostics = PlaybackEndDiagnostics.instance;
  late final int? _diagnosticOwner = _diagnostics?.newOwner();
  final FavoriteRepository? favorites;
  final UserLibraryRepository? userLibrary;
  final PlaybackProgressCoordinator? progressCoordinator;
  final AppPreferences? preferences;
  SubtitlePreferences? _subtitles;
  bool _subtitleLoadReady = false;
  bool _subtitleManuallySelected = false;
  String? _subtitleRequestedId;
  Future<void> _subtitleSaveTail = Future<void>.value();
  final Duration Function() _progressElapsed;
  PlaybackProgressSession? _progress;
  int _progressSeeks = 0;
  LibraryIdentity? _libraryIdentity;
  LibraryIdentity? get libraryIdentity => _libraryIdentity;
  final void Function(String playlistId)? onFavoriteChanged;
  final void Function(String playlistId)? onHistoryChanged;
  bool _startHistoryRecorded = false;
  Future<void> _historyTail = Future<void>.value();
  bool? _favorite;
  bool _favoriteBusy = false;
  bool _favoriteLoading = false;
  String? _controlError;
  bool get canFavorite =>
      favorites != null &&
      _libraryIdentity != null &&
      _playbackState.value.item?.catalogPlaylistId ==
          _libraryIdentity?.playlistId &&
      _playbackState.value.item?.catalogItemKey == _libraryIdentity?.itemKey;
  bool get canFavoriteCatalogItems => !_disposed && favorites != null;
  bool? get favorite => _favorite;
  bool get favoriteBusy => _favoriteBusy || _favoriteLoading;
  String? get controlError => _controlError;
  int get playbackSession => _playbackLoadGeneration;
  final ValueNotifier<PlaybackState> _playbackState;
  late final AppLifecycleListener _lifecycleListener;
  late AppRoute _observedRoute;
  AppRoute? _inlinePlaybackRoute;
  late final StreamSubscription<PlaybackState> _statesSubscription;
  int _playbackLoadGeneration = 0;
  int? _backgroundedLoadGeneration;
  String? _backgroundedItemId;
  bool _isBackgrounded = false;
  bool _resumeVodOnForeground = false;
  bool _disposed = false;
  Future<void>? _disposeFuture;
  Object? _backHandlerOwner;
  bool Function()? _backRequestHandler;

  ValueListenable<PlaybackState> get playbackState => _playbackState;

  /// The completion of native cleanup after synchronous controller disposal.
  Future<void> get disposalComplete => _disposeFuture ?? Future<void>.value();

  PlaybackCapabilities get capabilities => playbackAdapter.capabilities;

  Widget? get videoView => _disposed ? null : playbackAdapter.buildVideoView();

  bool get isPlaybackRouteActive =>
      navigationController.currentRoute is PlayerRoute ||
      identical(navigationController.currentRoute, _inlinePlaybackRoute);

  void registerBackRequestHandler(Object owner, bool Function() handler) {
    _backHandlerOwner = owner;
    _backRequestHandler = handler;
  }

  void unregisterBackRequestHandler(Object owner) {
    if (!identical(_backHandlerOwner, owner)) return;
    _backHandlerOwner = null;
    _backRequestHandler = null;
  }

  bool handleBackRequest() => _backRequestHandler?.call() ?? false;

  Future<void> openPlayer(
    ContentItem item, {
    String profileId = 'default',
    Duration? resumePosition,
  }) {
    if (_disposed) return Future<void>.value();
    navigationController.push(PlayerRoute(item));
    return open(item, profileId: profileId, resumePosition: resumePosition);
  }

  Future<void> openPlaybackSpike() => openPlayer(playbackSpikeItem);

  Future<void> openInlineLive(
    ContentItem item, {
    String profileId = 'default',
  }) {
    if (_disposed) return Future<void>.value();
    final route = navigationController.currentRoute;
    if (route is! CatalogRoute ||
        route.kind != CatalogItemKind.live ||
        item.type != ContentType.live) {
      throw StateError('Inline Live playback requires the Live catalog route.');
    }
    if (identical(route, _inlinePlaybackRoute) &&
        _playbackState.value.item?.id == item.id &&
        const [
          PlaybackStatus.loading,
          PlaybackStatus.playing,
          PlaybackStatus.paused,
        ].contains(_playbackState.value.status)) {
      return Future<void>.value();
    }
    _inlinePlaybackRoute = route;
    return open(item, profileId: profileId);
  }

  Future<void> open(
    ContentItem item, {
    String profileId = 'default',
    Duration? resumePosition,
  }) async {
    if (_disposed) return;
    _finishProgress();
    final generation = ++_playbackLoadGeneration;
    _startHistoryRecorded = false;
    _subtitles = null;
    _subtitleLoadReady = false;
    _subtitleManuallySelected = false;
    _subtitleRequestedId = null;
    final playlistId = item.catalogPlaylistId;
    final itemKey = item.catalogItemKey;
    _libraryIdentity = playlistId == null || itemKey == null
        ? null
        : LibraryIdentity(
            playlistId: playlistId,
            profileId: profileId,
            itemKey: itemKey,
          );
    _progress = item.isMovie
        ? progressCoordinator?.begin(
            type: item.type,
            identity: _libraryIdentity,
            movie: true,
            previouslyStarted: resumePosition != null,
          )
        : null;
    _favorite = null;
    _favoriteBusy = false;
    _favoriteLoading = false;
    _controlError = null;
    notifyListeners();
    unawaited(_loadFavorite(item, generation));
    try {
      if (item.type == ContentType.vod && preferences != null) {
        try {
          await _subtitleSaveTail;
          final subtitles = await preferences!.subtitlePreferences();
          if (_disposed || generation != _playbackLoadGeneration) return;
          _subtitles = subtitles;
        } catch (error, stack) {
          if (_disposed || generation != _playbackLoadGeneration) return;
          _subtitles = const SubtitlePreferences(automatic: false);
          _controlFailure(
            'player_subtitle_preferences_load_failed',
            'Could not load subtitle settings. Subtitles will start off.',
            error,
            stack,
          );
        }
      }
      final progress = _progress;
      if (resumePosition != null) progress?.seekStarted();
      final loading = resumePosition == null
          ? playbackAdapter.load(item)
          : playbackAdapter.loadAtPosition(item, resumePosition);
      if (_isBackgrounded) await _stopPlayback();
      try {
        await loading;
      } finally {
        if (identical(progress, _progress)) progress?.seekFinished();
      }
      if (_disposed || generation != _playbackLoadGeneration) return;
      _subtitleLoadReady = true;
      _handlePlaybackState(playbackAdapter.state);
      final currentRoute = navigationController.currentRoute;
      final routeMatches = currentRoute is PlayerRoute
          ? currentRoute.item.id == item.id
          : identical(currentRoute, _inlinePlaybackRoute);
      if (!routeMatches) {
        await _stopPlayback();
      } else if (_isBackgrounded &&
          playbackAdapter.state.status == PlaybackStatus.playing) {
        if (item.type == ContentType.live) {
          await _stopPlayback();
        } else {
          await pause();
        }
      }
    } catch (error, stackTrace) {
      if (_disposed || generation != _playbackLoadGeneration) return;
      if (resumePosition != null) {
        _finishProgress();
        await _stopPlayback();
        if (_disposed || generation != _playbackLoadGeneration) return;
      } else if (error is UnsupportedError) {
        await _stopPlayback();
        if (_disposed || generation != _playbackLoadGeneration) return;
      }
      _recordFailure('playback_load_failed', error, stackTrace, item: item);
    }
  }

  Future<void> removeMovieProgress(
    ContentItem item, {
    String profileId = 'default',
  }) async {
    final coordinator = progressCoordinator;
    final playlistId = item.catalogPlaylistId;
    final itemKey = item.catalogItemKey;
    if (coordinator == null || playlistId == null || itemKey == null) {
      throw StateError('Movie progress is unavailable.');
    }
    if (_libraryIdentity?.playlistId == playlistId &&
        _libraryIdentity?.itemKey == itemKey &&
        _libraryIdentity?.profileId == profileId) {
      _finishProgress();
    }
    await coordinator.removeProgress(
      LibraryIdentity(
        playlistId: playlistId,
        profileId: profileId,
        itemKey: itemKey,
      ),
    );
  }

  Future<void> togglePlayPause() async {
    final diagnostics = _diagnostics;
    final owner = _diagnosticOwner;
    if (diagnostics != null && owner != null) {
      diagnostics.record(
        PlaybackEndTraceEvent.toggleActivated,
        owner: owner,
        generation: _playbackLoadGeneration,
        status: _playbackState.value.status,
        position: _playbackState.value.position,
        duration: _playbackState.value.duration,
      );
    }
    if (!capabilities.supportsPause) return;
    if (_playbackState.value.status == PlaybackStatus.playing) {
      await pause();
    } else {
      await play();
    }
  }

  Future<void> play() async {
    await _runCommand('playback_play_failed', playbackAdapter.play);
  }

  Future<void> pause() async {
    if (!capabilities.supportsPause) return;
    _checkpointProgress();
    await _runCommand('playback_pause_failed', playbackAdapter.pause);
  }

  Future<void> seekBy(Duration offset) async {
    if (!capabilities.supportsSeek) return;
    var target = _playbackState.value.position + offset;
    if (target < Duration.zero) target = Duration.zero;
    final duration = _playbackState.value.duration;
    if (duration != null && target > duration) target = duration;
    await _seek(target);
  }

  Future<void> seekTo(Duration target) async {
    if (!capabilities.supportsSeek) return;
    final duration = _playbackState.value.duration;
    if (target < Duration.zero) target = Duration.zero;
    if (duration != null && target > duration) target = duration;
    await _seek(target);
  }

  Future<void> _seek(Duration target) async {
    final progress = _progress;
    if (progress != null) {
      _progressSeeks++;
      progress.seekStarted();
    }
    try {
      await _runCommand(
        'playback_seek_failed',
        () => playbackAdapter.seek(target),
      );
    } finally {
      if (progress != null && identical(progress, _progress)) {
        _progressSeeks--;
        if (_progressSeeks == 0) progress.seekFinished();
      }
    }
  }

  Future<void> _loadFavorite(ContentItem item, int generation) async {
    final repository = favorites;
    final playlist = item.catalogPlaylistId;
    final key = item.catalogItemKey;
    if (repository == null || playlist == null || key == null) return;
    _favoriteLoading = true;
    notifyListeners();
    try {
      final value = await repository.isFavorite(
        playlistId: playlist,
        itemKey: key,
        profileId: _libraryIdentity?.profileId ?? 'default',
      );
      if (_disposed || generation != _playbackLoadGeneration) return;
      _favorite = value;
      notifyListeners();
    } catch (error, stack) {
      if (_disposed || generation != _playbackLoadGeneration) return;
      _controlFailure(
        'player_favorite_load_failed',
        'Could not load favourite status.',
        error,
        stack,
      );
    } finally {
      if (!_disposed && generation == _playbackLoadGeneration) {
        _favoriteLoading = false;
        notifyListeners();
      }
    }
  }

  Future<void> toggleFavorite() async {
    if (_disposed || !canFavorite || favoriteBusy) return;
    final item = _playbackState.value.item!;
    final identity = _libraryIdentity;
    final generation = _playbackLoadGeneration;
    _favoriteBusy = true;
    _controlError = null;
    notifyListeners();
    try {
      final current =
          _favorite ??
          await favorites!.isFavorite(
            playlistId: item.catalogPlaylistId!,
            itemKey: item.catalogItemKey!,
            profileId: identity?.profileId ?? 'default',
          );
      await favorites!.setFavorite(
        playlistId: item.catalogPlaylistId!,
        itemKey: item.catalogItemKey!,
        profileId: identity?.profileId ?? 'default',
        favorite: !current,
      );
      onFavoriteChanged?.call(item.catalogPlaylistId!);
      if (!_disposed && generation == _playbackLoadGeneration) {
        _favorite = !current;
      }
    } catch (error, stack) {
      if (!_disposed && generation == _playbackLoadGeneration) {
        _controlFailure(
          'player_favorite_save_failed',
          'Could not update favourites. Please try again.',
          error,
          stack,
        );
      }
    } finally {
      if (!_disposed && generation == _playbackLoadGeneration) {
        _favoriteBusy = false;
        notifyListeners();
      }
    }
  }

  Future<bool> areAllFavoriteItems(List<CatalogItemSummary> items) async {
    return _areAllFavorite(_favoriteTargetFor(items));
  }

  Future<bool> _areAllFavorite(_FavoriteTarget target) async {
    try {
      final states = await Future.wait(
        target.itemKeys.map(
          (itemKey) => target.repository.isFavorite(
            playlistId: target.playlistId,
            itemKey: itemKey,
            profileId: target.profileId,
          ),
        ),
      );
      return states.every((favorite) => favorite);
    } on Exception catch (error, stack) {
      _logFavoriteBatchFailure(
        'catalog_favorites_load_failed',
        error,
        stack,
        target.itemKeys.length,
      );
      rethrow;
    }
  }

  Future<bool> toggleFavoriteItems(List<CatalogItemSummary> items) async {
    final target = _favoriteTargetFor(items);
    final favorite = !(await _areAllFavorite(target));
    try {
      for (final itemKey in target.itemKeys) {
        await target.repository.setFavorite(
          playlistId: target.playlistId,
          itemKey: itemKey,
          profileId: target.profileId,
          favorite: favorite,
        );
      }
    } on Exception catch (error, stack) {
      _logFavoriteBatchFailure(
        'catalog_favorites_save_failed',
        error,
        stack,
        target.itemKeys.length,
      );
      onFavoriteChanged?.call(target.playlistId);
      rethrow;
    }
    onFavoriteChanged?.call(target.playlistId);
    return favorite;
  }

  _FavoriteTarget _favoriteTargetFor(List<CatalogItemSummary> items) {
    final repository = favorites;
    if (_disposed || repository == null) {
      throw StateError('Favourites are unavailable.');
    }
    final playlistId = items.firstOrNull?.playlistId;
    if (items.isEmpty ||
        playlistId == null ||
        items.any(
          (item) =>
              item.kind != CatalogItemKind.live ||
              item.playlistId != playlistId ||
              item.itemKey == null,
        )) {
      throw ArgumentError.value(
        items,
        'items',
        'Expected Live items with stable keys from one playlist.',
      );
    }
    return (
      repository: repository,
      playlistId: playlistId,
      profileId: _libraryIdentity?.profileId ?? 'default',
      itemKeys: items.map((item) => item.itemKey!).toSet().toList(),
    );
  }

  void _logFavoriteBatchFailure(
    String event,
    Object error,
    StackTrace stack,
    int itemCount,
  ) {
    _logger.error(
      event,
      error: safePlaybackLabel(error.toString()),
      stackTrace: StackTrace.fromString(redactSensitiveText(stack.toString())),
      context: {'itemCount': itemCount},
    );
  }

  Future<bool> selectTrack(String id, {required bool subtitle}) async {
    if (_disposed) return false;
    final adapter = playbackAdapter;
    if (!(subtitle
        ? capabilities.supportsSubtitleTracks
        : capabilities.supportsAudioTracks)) {
      return false;
    }
    final generation = _playbackLoadGeneration;
    final selectedTrack = subtitle
        ? _playbackState.value.mediaInfo.subtitleTracks
              .where((track) => track.id == id)
              .firstOrNull
        : null;
    if (subtitle) _subtitleManuallySelected = true;
    _controlError = null;
    final tracks = adapter;
    try {
      if (subtitle) {
        await tracks.selectSubtitleTrack(id);
      } else {
        await tracks.selectAudioTrack(id);
      }
      if (_disposed || generation != _playbackLoadGeneration) return false;
      _handlePlaybackState(adapter.state);
      if (selectedTrack != null &&
          _playbackState.value.item?.type == ContentType.vod) {
        final language = normalizeSubtitleLanguage(selectedTrack.language);
        final store = preferences;
        if (store != null && (selectedTrack.isOff || language != null)) {
          final save = _subtitleSaveTail.then(
            (_) => store.setLastSubtitleLanguage(language),
          );
          _subtitleSaveTail = save.then<void>(
            (_) {},
            onError: (Object error, StackTrace stack) {},
          );
          try {
            await save;
          } catch (error, stack) {
            if (!_disposed && generation == _playbackLoadGeneration) {
              _controlFailure(
                'player_subtitle_preference_save_failed',
                'Subtitle changed, but could not be remembered. Please retry.',
                error,
                stack,
              );
            } else {
              _logger.error(
                'player_subtitle_preference_save_failed',
                context: {'errorType': error.runtimeType.toString()},
              );
            }
            return false;
          }
        }
      }
      return true;
    } catch (error, stack) {
      if (!_disposed && generation == _playbackLoadGeneration) {
        _controlFailure(
          'player_track_selection_failed',
          'Could not change track. Please try again.',
          error,
          stack,
        );
      }
      return false;
    }
  }

  void _applySubtitles(PlaybackState state) {
    final options = _subtitles;
    if (!_subtitleLoadReady ||
        _subtitleManuallySelected ||
        options == null ||
        state.item?.type != ContentType.vod ||
        !capabilities.supportsSubtitleTracks ||
        (state.status != PlaybackStatus.playing &&
            state.status != PlaybackStatus.paused)) {
      return;
    }
    final tracks = state.mediaInfo.subtitleTracks;
    PlaybackTrack? target;
    if (options.automatic) {
      for (final language in [
        options.preferredLanguage,
        options.lastLanguage,
      ]) {
        if (language == null) continue;
        target = tracks
            .where(
              (track) =>
                  !track.isOff &&
                  normalizeSubtitleLanguage(track.language) == language,
            )
            .firstOrNull;
        if (target != null) break;
      }
    }
    target ??= tracks.where((track) => track.isOff).firstOrNull;
    if (target == null || _subtitleRequestedId == target.id) return;
    _subtitleRequestedId = target.id;
    if (state.mediaInfo.selectedSubtitleId == target.id) return;
    final generation = _playbackLoadGeneration;
    unawaited(_selectAutomaticSubtitle(target.id, generation));
  }

  Future<void> _selectAutomaticSubtitle(String id, int generation) async {
    try {
      await playbackAdapter.selectSubtitleTrack(id);
    } catch (error, stack) {
      if (!_disposed && generation == _playbackLoadGeneration) {
        _controlFailure(
          'player_automatic_subtitle_failed',
          'Could not select subtitles automatically. Choose a track manually.',
          error,
          stack,
        );
      }
    }
  }

  void _controlFailure(
    String event,
    String message,
    Object error,
    StackTrace stack,
  ) {
    _logger.error(
      event,
      error: safePlaybackLabel(error.toString()),
      stackTrace: StackTrace.fromString(redactSensitiveText(stack.toString())),
    );
    _controlError = message;
    notifyListeners();
  }

  Future<void> setVolume(double volume) async {
    if (!capabilities.supportsVolume) return;
    await _runCommand(
      'playback_volume_failed',
      () => playbackAdapter.setVolume(volume),
    );
  }

  Future<void> stop() async {
    if (_disposed) return;
    _finishProgress();
    _resumeVodOnForeground = false;
    await _stopPlayback();
  }

  Future<void> close() async {
    if (_disposed) return;
    _inlinePlaybackRoute = null;
    _finishProgress();
    _playbackLoadGeneration++;
    _libraryIdentity = null;
    await _stopPlayback();
  }

  void _handlePlaybackState(PlaybackState state) {
    if (_disposed) return;
    final generation = _playbackLoadGeneration;
    _playbackState.value = state;
    if (_disposed || generation != _playbackLoadGeneration) return;
    _applySubtitles(state);
    _recordStartHistory(state);
    final progress = _progress;
    if (progress != null &&
        state.item?.catalogPlaylistId == progress.identity.playlistId &&
        state.item?.catalogItemKey == progress.identity.itemKey) {
      try {
        _reportProgress(
          progress.observe(
            elapsed: _progressElapsed(),
            position: state.position,
            duration: state.duration,
            playing: state.status == PlaybackStatus.playing,
            buffering: state.isBuffering,
          ),
        );
      } on ArgumentError catch (error) {
        _logger.error(
          'playback_checkpoint_invalid_sample',
          context: {'errorType': error.runtimeType.toString()},
        );
      }
    }
  }

  void _reportProgress(Future<void> work) {
    unawaited(
      work.then<void>(
        (_) {},
        onError: (Object error, StackTrace stack) {
          _logger.error(
            'playback_checkpoint_failed',
            context: {'errorType': error.runtimeType.toString()},
          );
        },
      ),
    );
  }

  void _recordStartHistory(PlaybackState state) {
    final library = userLibrary;
    final identity = _libraryIdentity;
    final item = state.item;
    if (_startHistoryRecorded ||
        library == null ||
        identity == null ||
        item == null ||
        (item.type != ContentType.live && !item.isEpisode) ||
        state.status != PlaybackStatus.playing ||
        state.isBuffering ||
        state.item?.catalogPlaylistId != identity.playlistId ||
        state.item?.catalogItemKey != identity.itemKey) {
      return;
    }
    _startHistoryRecorded = true;
    final generation = _playbackLoadGeneration;
    final event = item.type == ContentType.live
        ? 'live_history_save_failed'
        : 'series_history_save_failed';
    _historyTail = _historyTail.then((_) async {
      try {
        await library.recordWatchHistory(
          playlistId: identity.playlistId,
          profileId: identity.profileId,
          itemKey: identity.itemKey,
          completed: false,
        );
        if (!_disposed) onHistoryChanged?.call(identity.playlistId);
      } catch (error, stack) {
        if (!_disposed && generation == _playbackLoadGeneration) {
          _controlFailure(
            event,
            'Could not save this ${item.type == ContentType.live ? 'channel' : 'episode'} to Recent. Reopen it to try again.',
            error,
            stack,
          );
        } else {
          _logger.error(
            event,
            context: {'errorType': error.runtimeType.toString()},
          );
        }
      }
    });
  }

  void _checkpointProgress() {
    final progress = _progress;
    if (progress != null) _reportProgress(progress.checkpoint());
  }

  void _finishProgress() {
    final progress = _progress;
    _progress = null;
    _progressSeeks = 0;
    if (progress != null) _reportProgress(progress.finish());
  }

  Future<void> _runCommand(
    String event,
    Future<void> Function() command,
  ) async {
    if (_disposed) return;
    final generation = _playbackLoadGeneration;
    try {
      await command();
      if (_disposed || generation != _playbackLoadGeneration) return;
      _handlePlaybackState(playbackAdapter.state);
    } catch (error, stackTrace) {
      if (_disposed || generation != _playbackLoadGeneration) return;
      _recordFailure(event, error, stackTrace);
    }
  }

  void _recordFailure(
    String event,
    Object error,
    StackTrace stackTrace, {
    ContentItem? item,
  }) {
    _logger.error(
      event,
      error: safePlaybackLabel(error.toString()),
      stackTrace: StackTrace.fromString(
        redactSensitiveText(stackTrace.toString()),
      ),
    );
    if (!_disposed) {
      _playbackState.value = _playbackState.value.copyWith(
        status: PlaybackStatus.error,
        item: item,
        errorKind: playbackErrorKind(error),
        clearMessage: true,
      );
    }
  }

  void _handleNavigationChanged() {
    final route = navigationController.currentRoute;
    if ((_observedRoute is PlayerRoute ||
            identical(_observedRoute, _inlinePlaybackRoute)) &&
        !identical(_observedRoute, route)) {
      unawaited(close());
    }
    _observedRoute = route;
  }

  void _handleLifecycleStateChanged(AppLifecycleState state) {
    final diagnostics = _diagnostics;
    final owner = _diagnosticOwner;
    if (diagnostics != null && owner != null) {
      diagnostics.record(
        switch (state) {
          AppLifecycleState.resumed => PlaybackEndTraceEvent.lifecycleResumed,
          AppLifecycleState.inactive => PlaybackEndTraceEvent.lifecycleInactive,
          AppLifecycleState.hidden => PlaybackEndTraceEvent.lifecycleHidden,
          AppLifecycleState.paused => PlaybackEndTraceEvent.lifecyclePaused,
          AppLifecycleState.detached => PlaybackEndTraceEvent.lifecycleDetached,
        },
        owner: owner,
        generation: _playbackLoadGeneration,
        status: _playbackState.value.status,
        position: _playbackState.value.position,
        duration: _playbackState.value.duration,
      );
    }
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      if (_isBackgrounded) return;
      _isBackgrounded = true;
      _checkpointProgress();
      final playback = _playbackState.value;
      final item = playback.item;
      _resumeVodOnForeground =
          item?.type == ContentType.vod &&
          playback.status == PlaybackStatus.playing;
      _backgroundedItemId = item?.id;
      _backgroundedLoadGeneration = _playbackLoadGeneration;
      if (item == null) return;
      if (playback.status == PlaybackStatus.loading) {
        unawaited(_stopPlayback());
        return;
      }
      if (playback.status != PlaybackStatus.playing) return;

      if (item.type == ContentType.live) {
        unawaited(_stopPlayback());
      } else {
        unawaited(pause());
      }
      return;
    }

    if (state == AppLifecycleState.resumed && _isBackgrounded) {
      _isBackgrounded = false;
      final shouldResume = _resumeVodOnForeground;
      final itemId = _backgroundedItemId;
      final generation = _backgroundedLoadGeneration;
      _resumeVodOnForeground = false;
      _backgroundedItemId = null;
      _backgroundedLoadGeneration = null;

      final route = navigationController.currentRoute;
      if (shouldResume &&
          route is PlayerRoute &&
          route.item.id == itemId &&
          generation == _playbackLoadGeneration &&
          _playbackState.value.item?.id == itemId) {
        unawaited(play());
      }
    }
  }

  Future<void> _stopPlayback() async {
    final generation = _playbackLoadGeneration;
    try {
      await playbackAdapter.stop();
      if (_disposed || generation != _playbackLoadGeneration) return;
      _handlePlaybackState(playbackAdapter.state);
    } catch (error, stackTrace) {
      if (_disposed || generation != _playbackLoadGeneration) return;
      _recordFailure('playback_stop_failed', error, stackTrace);
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _finishProgress();
    _disposed = true;
    ++_playbackLoadGeneration;
    _libraryIdentity = null;
    _lifecycleListener.dispose();
    navigationController.removeListener(_handleNavigationChanged);
    _backHandlerOwner = null;
    _backRequestHandler = null;
    _disposeFuture = _disposePlayback();
    unawaited(
      _disposeFuture!.then<void>(
        (_) {},
        onError: (Object error, StackTrace stack) {
          _logger.error(
            'playback_dispose_failed',
            error: safePlaybackLabel(error.toString()),
            stackTrace: StackTrace.fromString(
              redactSensitiveText(stack.toString()),
            ),
          );
        },
      ),
    );
    _playbackState.dispose();
    super.dispose();
  }

  Future<void> _disposePlayback() async {
    final disposal = playbackAdapter.dispose();
    try {
      await _statesSubscription.cancel();
    } finally {
      try {
        await disposal;
      } finally {
        await _historyTail;
      }
    }
  }
}
