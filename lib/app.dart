import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app/app_dependencies.dart';
import 'app/app_shortcuts.dart';
import 'app/navigation/app_route.dart';
import 'features/catalog/catalog_screen.dart';
import 'features/details/details_screen.dart';
import 'features/details/series_details_screen.dart';
import 'features/home/home_screen.dart';
import 'features/player/player_controller.dart';
import 'features/player/player_screen.dart';
import 'features/player/player_track_screen.dart';
import 'features/search/search_screen.dart';
import 'features/settings/settings_screen.dart';
import 'features/settings/widgets/import_progress_indicator.dart';
import 'features/settings/widgets/playlist_editor_dialog.dart';
import 'features/settings/widgets/playlist_pairing_dialog.dart';
import 'platform/app_environment.dart';
import 'services/playback/playback_contract.dart';
import 'state/app_controller.dart';
import 'state/playlists_controller.dart';
import 'ui/theme/app_theme.dart';
import 'ui/widgets/app_scope.dart';

class IptvApp extends StatefulWidget {
  const IptvApp({super.key, required this.dependencies});

  final AppDependencies dependencies;

  @override
  State<IptvApp> createState() => _IptvAppState();
}

class _IptvAppState extends State<IptvApp> with WidgetsBindingObserver {
  final ValueNotifier<bool> _rootModalActive = ValueNotifier(false);
  late final NavigatorObserver _rootFocusObserver = _RootModalFocusObserver(
    _rootModalActive,
  );
  final GlobalKey<NavigatorState> _rootNavigatorKey =
      GlobalKey<NavigatorState>();
  AppController get controller => widget.dependencies.appController;
  bool _keyLoggerRegistered = false;
  Future<void>? _initialization;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    FocusManager.instance.addHighlightModeListener(_highlightModeChanged);
    widget.dependencies.preferencesController.addListener(_syncDebugKeyLogger);
    _syncDebugKeyLogger();
    if (widget.dependencies.requiresInitialization) {
      _initialization = _initialize();
    }
    if (widget.dependencies.autoRunPlaybackSpike) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        widget.dependencies.playerController.openPlaybackSpike();
      });
    }
  }

  Future<void> _initialize() async {
    try {
      await widget.dependencies.initialize();
    } catch (error) {
      widget.dependencies.logger.error(
        'app_startup_failed',
        context: {'errorType': error.runtimeType.toString()},
      );
      rethrow;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _rootModalActive.dispose();
    FocusManager.instance.removeHighlightModeListener(_highlightModeChanged);
    widget.dependencies.preferencesController.removeListener(
      _syncDebugKeyLogger,
    );
    if (_keyLoggerRegistered) {
      HardwareKeyboard.instance.removeHandler(_logHardwareKey);
    }
    unawaited(widget.dependencies.dispose());
    super.dispose();
  }

  @override
  Future<bool> didPopRoute() async {
    if (!widget.dependencies.capabilities.isRemoteFirst) return false;
    await _handleBack(controller);
    return true;
  }

  void _highlightModeChanged(FocusHighlightMode mode) {
    if (mounted) setState(() {});
  }

  void _syncDebugKeyLogger() {
    final shouldRegister =
        kDebugMode &&
        widget.dependencies.preferencesController.verboseRefreshInfo;
    if (shouldRegister == _keyLoggerRegistered) return;
    _keyLoggerRegistered = shouldRegister;
    if (shouldRegister) {
      HardwareKeyboard.instance.addHandler(_logHardwareKey);
    } else {
      HardwareKeyboard.instance.removeHandler(_logHardwareKey);
    }
  }

  bool _logHardwareKey(KeyEvent event) {
    widget.dependencies.logger.info(
      'hardware_key',
      context: {
        'event': event.runtimeType.toString(),
        'logicalKey': '0x${event.logicalKey.keyId.toRadixString(16)}',
        'physicalKey': '0x${event.physicalKey.usbHidUsage.toRadixString(16)}',
      },
    );
    return false;
  }

  Future<void> _handleBack(AppController appController) async {
    final rootNavigator = _rootNavigatorKey.currentState;
    if (rootNavigator?.canPop() ?? false) {
      await rootNavigator!.maybePop();
      return;
    }
    if (widget.dependencies.playerController.isPlaybackRouteActive &&
        widget.dependencies.playerController.handleBackRequest()) {
      return;
    }
    appController.goBack();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.dependencies.preferencesController,
    builder: (context, _) => _buildApp(context),
  );

  Widget _buildApp(BuildContext context) {
    final remoteFirst = widget.dependencies.capabilities.isRemoteFirst;
    final remoteUiScale = widget.dependencies.capabilities.remoteUiScale;
    return MaterialApp(
      title: 'Bubo IPTV Player',
      navigatorKey: _rootNavigatorKey,
      navigatorObservers: [_rootFocusObserver],
      shortcuts: buildAppShortcuts(
        extraShortcuts: widget.dependencies.extraShortcuts,
      ),
      theme: AppTheme.dark(
        preset: widget.dependencies.preferencesController.themePreset,
        remoteFirst: remoteFirst,
        remoteUiScale: remoteUiScale,
      ),
      builder: (context, child) {
        final mediaQuery = MediaQuery.of(context);
        return MediaQuery(
          data: mediaQuery.copyWith(
            textScaler: _ScaledTextScaler(
              mediaQuery.textScaler,
              remoteFirst ? remoteUiScale : 1,
            ),
          ),
          child: Actions(
            actions: {
              BackIntent: CallbackAction<BackIntent>(
                onInvoke: (_) {
                  unawaited(_handleBack(controller));
                  return null;
                },
              ),
            },
            child: Theme(
              data: AppTheme.dark(
                preset: widget.dependencies.preferencesController.themePreset,
                remoteFirst: remoteFirst,
                remoteUiScale: remoteUiScale,
                traditionalFocus:
                    FocusManager.instance.highlightMode ==
                    FocusHighlightMode.traditional,
                disableAnimations: MediaQuery.disableAnimationsOf(context),
              ),
              child: child!,
            ),
          ),
        );
      },
      home: ValueListenableBuilder<bool>(
        valueListenable: _rootModalActive,
        builder: (context, modalActive, child) =>
            ExcludeFocus(excluding: modalActive, child: child!),
        child: AppEnvironment(
          capabilities: widget.dependencies.capabilities,
          child: AppScope(
            movieMetadataRepository:
                widget.dependencies.movieMetadataRepository,
            seriesMetadataRepository:
                widget.dependencies.seriesMetadataRepository,
            liveEpgRepository: widget.dependencies.liveEpgRepository,
            appController: controller,
            playerController: widget.dependencies.playerController,
            playlistsController: widget.dependencies.playlistsController,
            playlistPairingService: widget.dependencies.playlistPairingService,
            preferencesController: widget.dependencies.preferencesController,
            telemetryController: widget.dependencies.telemetryController,
            navigationController: controller.navigationController,
            child: _initialization == null
                ? const AppShell()
                : FutureBuilder<void>(
                    future: _initialization,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return Scaffold(
                          body: SafeArea(
                            child: Center(
                              child: SingleChildScrollView(
                                padding: const EdgeInsets.all(24),
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 320,
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Semantics(
                                        label: 'Loading Bubo IPTV Player',
                                        child: const Image(
                                          image: ResizeImage(
                                            AssetImage('images/bubo-owl.png'),
                                            width: 576,
                                          ),
                                          width: 192,
                                          height: 192,
                                          fit: BoxFit.contain,
                                          excludeFromSemantics: true,
                                        ),
                                      ),
                                      const SizedBox(height: 24),
                                      ListenableBuilder(
                                        listenable: widget
                                            .dependencies
                                            .playlistsController,
                                        builder: (context, _) {
                                          final playlists = widget
                                              .dependencies
                                              .playlistsController;
                                          final progress =
                                              playlists.importProgress;
                                          if (progress != null) {
                                            return ImportProgressIndicator(
                                              progress: progress.copyWith(
                                                message: '',
                                              ),
                                            );
                                          }
                                          return Text(
                                            playlists.playlistStatus ==
                                                    LoadStatus.loading
                                                ? 'Loading playlist…'
                                                : 'Starting Bubo IPTV Player…',
                                            textAlign: TextAlign.center,
                                          );
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      }
                      if (snapshot.hasError) {
                        return Scaffold(
                          body: SafeArea(
                            child: Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Text(
                                      'Could not start Bubo IPTV Player. Please try again.',
                                      textAlign: TextAlign.center,
                                    ),
                                    const SizedBox(height: 16),
                                    FilledButton(
                                      autofocus: true,
                                      onPressed: () => setState(() {
                                        _initialization = _initialize();
                                      }),
                                      child: const Text('Retry'),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      }
                      return const AppShell();
                    },
                  ),
          ),
        ),
      ),
    );
  }
}

class _ScaledTextScaler extends TextScaler {
  const _ScaledTextScaler(this.base, this.factor);

  final TextScaler base;
  final double factor;

  @override
  double scale(double fontSize) => base.scale(fontSize) * factor;

  @override
  double get textScaleFactor => scale(14) / 14;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _ScaledTextScaler &&
          other.base == base &&
          other.factor == factor;

  @override
  int get hashCode => Object.hash(base, factor);
}

class _RootModalFocusObserver extends NavigatorObserver {
  _RootModalFocusObserver(this.modalActive);

  final ValueNotifier<bool> modalActive;
  FocusNode? _invokingFocus;
  bool _restorationPending = false;
  int _topRevision = 0;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute?.isFirst == true && !_restorationPending) {
      _invokingFocus = FocusManager.instance.primaryFocus;
    }
    _restorationPending = false;
  }

  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    final revision = ++_topRevision;
    final active = !topRoute.isFirst;
    final wasActive = modalActive.value;
    modalActive.value = active;
    if (wasActive && !active) {
      final invokingFocus = _invokingFocus;
      _restorationPending = true;
      void restore() {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (navigator?.mounted != true || revision != _topRevision) return;
          _restorationPending = false;
          _invokingFocus = null;
          if (!modalActive.value &&
              invokingFocus?.context?.mounted == true &&
              invokingFocus!.canRequestFocus) {
            invokingFocus.requestFocus();
          }
        });
        WidgetsBinding.instance.ensureVisualUpdate();
      }

      if (previousTopRoute is TransitionRoute<dynamic>) {
        unawaited(previousTopRoute.completed.then((_) => restore()));
      } else {
        restore();
      }
    }
  }
}

class AppShell extends StatelessWidget {
  const AppShell({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.appControllerOf(context);
    final navigation = AppScope.navigationControllerOf(context);
    return ListenableBuilder(
      listenable: navigation,
      builder: (context, _) {
        final routes = navigation.stack;
        final playerController = AppScope.playerControllerOf(context);
        return Actions(
          actions: _playerActions(playerController),
          child: Focus(
            autofocus: true,
            child: PopScope(
              key: const ValueKey('app-shell-back-boundary'),
              canPop:
                  routes.length == 1 &&
                  !AppEnvironment.of(context).isRemoteFirst,
              onPopInvokedWithResult: (didPop, _) {
                if (!didPop) {
                  final player = AppScope.playerControllerOf(context);
                  final handled =
                      player.isPlaybackRouteActive &&
                      player.handleBackRequest();
                  if (!handled) controller.goBack();
                }
              },
              child: Navigator(
                pages: [
                  for (final route in routes)
                    MaterialPage<void>(
                      key: ValueKey<AppRoute>(route),
                      arguments: route,
                      child: _screenForRoute(context, route),
                    ),
                ],
                onDidRemovePage: (page) {
                  final route = page.arguments;
                  if (route is AppRoute) navigation.popIfCurrent(route);
                },
              ),
            ),
          ),
        );
      },
    );
  }

  Map<Type, Action<Intent>> _playerActions(PlayerController player) {
    final capabilities = player.capabilities;
    bool isPlayerActive() => player.isPlaybackRouteActive;

    return {
      PlayPauseIntent: CallbackAction<PlayPauseIntent>(
        onInvoke: (_) {
          if (!isPlayerActive() || !capabilities.supportsPause) return null;
          unawaited(player.togglePlayPause());
          return null;
        },
      ),
      PlayIntent: CallbackAction<PlayIntent>(
        onInvoke: (_) {
          if (isPlayerActive() &&
              capabilities.supportsPause &&
              player.playbackState.value.status != PlaybackStatus.playing) {
            unawaited(player.play());
          }
          return null;
        },
      ),
      PauseIntent: CallbackAction<PauseIntent>(
        onInvoke: (_) {
          if (isPlayerActive() &&
              capabilities.supportsPause &&
              player.playbackState.value.status == PlaybackStatus.playing) {
            unawaited(player.pause());
          }
          return null;
        },
      ),
      SeekIntent: CallbackAction<SeekIntent>(
        onInvoke: (intent) {
          if (!isPlayerActive() || !capabilities.supportsSeek) return null;
          unawaited(player.seekBy(intent.offset));
          return null;
        },
      ),
      ChannelStepIntent: CallbackAction<ChannelStepIntent>(
        onInvoke: (_) => null,
      ),
    };
  }

  Widget _screenForRoute(BuildContext context, AppRoute route) =>
      switch (route) {
        HomeRoute() => const HomeScreen(),
        CatalogRoute() ||
        SeriesRoute() ||
        SeasonsRoute() ||
        EpisodesRoute() => CatalogScreen(route: route),
        SeriesDetailsRoute(:final series) => SeriesDetailsScreen(
          series: series,
        ),
        DetailsRoute(:final item) => DetailsScreen(item: item),
        PlayerRoute(:final item) => PlayerScreen(item: item),
        SearchRoute() => const SearchScreen(),
        SettingsRoute() => const SettingsScreen(),
        PlaylistEditorRoute(:final playlist) => PlaylistEditorScreen(
          controller: AppScope.playlistsControllerOf(context),
          playlist: playlist,
          onBack: AppScope.navigationControllerOf(context).pop,
        ),
        PlaylistPairingRoute() => PlaylistPairingScreen(
          controller: AppScope.playlistsControllerOf(context),
          pairingService: AppScope.playlistPairingServiceOf(context)!,
          onBack: AppScope.navigationControllerOf(context).pop,
        ),
        PlayerTrackSelectionRoute(:final subtitle) => PlayerTrackScreen(
          player: AppScope.playerControllerOf(context),
          subtitle: subtitle,
        ),
      };
}
