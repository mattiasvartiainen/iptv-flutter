import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../models/content_item.dart';
import '../../../services/catalog/catalog_query.dart';
import '../../../services/epg/guide_update.dart';
import '../../../services/epg/live_epg_repository.dart';
import '../../../services/playback/playback_contract.dart';
import '../../../services/playback/playback_labels.dart';
import '../../../state/app_controller.dart';
import '../../../state/catalog_view_state.dart';
import '../../../ui/widgets/app_scope.dart';
import '../../../ui/widgets/app_shell_scaffold.dart';
import '../../../ui/widgets/guide_update_status.dart';
import '../../../ui/widgets/media_artwork.dart';
import '../../../ui/widgets/selected_value_builder.dart';
import '../../../ui/widgets/state_views.dart';
import '../../player/player_controller.dart';
import '../../player/player_screen.dart';
import 'desktop_epg_timeline.dart';
import 'group_sidebar.dart';
import 'live_channel_grouping.dart';

class DesktopLiveCatalog extends StatefulWidget {
  const DesktopLiveCatalog({super.key});

  @override
  State<DesktopLiveCatalog> createState() => _DesktopLiveCatalogState();
}

class _DesktopLiveCatalogState extends State<DesktopLiveCatalog> {
  bool _fullscreen = false;
  CatalogViewState? _observedView;
  AppController? _observedApp;
  LiveEpgRepository? _epgRepository;
  GuideUpdater? _guideUpdater;
  (String?, GuideUpdatePhase?)? _lastGuideState;
  String? _epgRequestKey;
  int _epgGeneration = 0;
  bool _epgLoading = false;
  bool _epgLoadFailed = false;
  LiveEpgGroupResult? _epgResult;
  Timer? _epgRefreshTimer;
  int _variantGeneration = 0;
  bool _variantLoadFailureShown = false;
  final Map<LiveChannelKey, List<CatalogItemSummary>> _completeVariants = {};
  final Set<LiveChannelKey> _pendingVariantKeys = {};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.appControllerOf(context);
    final epgRepository = AppScope.liveEpgRepositoryOf(context);
    final guideUpdater = AppScope.playlistsControllerOf(context).guideUpdater;
    if (_guideUpdater != guideUpdater) {
      _guideUpdater?.removeListener(_guideChanged);
      _guideUpdater = guideUpdater;
      _guideUpdater?.addListener(_guideChanged);
      _lastGuideState = null;
    }
    if (_epgRepository != epgRepository) {
      _epgRepository = epgRepository;
      _epgRequestKey = null;
    }
    if (_observedView != app.catalogView) {
      _observedView?.items.removeListener(_catalogItemsChanged);
      _observedView = app.catalogView;
      _observedApp = app;
      _observedView!.items.addListener(_catalogItemsChanged);
      _variantGeneration++;
      _completeVariants.clear();
      _pendingVariantKeys.clear();
    }
    _requestVariants(app, app.catalogView.items.items);
    _requestEpg(epgRepository, app, app.catalogView.items.items);
  }

  @override
  void dispose() {
    _epgRefreshTimer?.cancel();
    _guideUpdater?.removeListener(_guideChanged);
    _observedView?.items.removeListener(_catalogItemsChanged);
    super.dispose();
  }

  void _catalogItemsChanged() {
    final app = _observedApp;
    final view = _observedView;
    if (app == null || view == null) return;
    if (view.items.isLoading && view.items.items.isEmpty) {
      _variantGeneration++;
      _completeVariants.clear();
      _pendingVariantKeys.clear();
      _variantLoadFailureShown = false;
      _epgGeneration++;
      _epgRequestKey = null;
      _epgResult = null;
      _epgLoading = false;
      _epgLoadFailed = false;
      _epgRefreshTimer?.cancel();
      _epgRefreshTimer = null;
      if (mounted) setState(() {});
      return;
    }
    _requestVariants(app, view.items.items);
    _requestEpg(_epgRepository, app, view.items.items);
  }

  void _requestVariants(AppController app, List<CatalogItemSummary> items) {
    final requestKeys = <LiveChannelKey>{};
    final channels = <CatalogItemSummary>[];
    for (final item in items) {
      final key = LiveChannelGrouping.keyOf(item);
      if (key == null ||
          _completeVariants.containsKey(key) ||
          !_pendingVariantKeys.add(key) ||
          !requestKeys.add(key)) {
        continue;
      }
      channels.add(item);
    }
    if (channels.isEmpty) return;
    unawaited(
      _loadCompleteVariants(app, channels, requestKeys, _variantGeneration),
    );
  }

  Future<void> _loadCompleteVariants(
    AppController app,
    List<CatalogItemSummary> channels,
    Set<LiveChannelKey> requestKeys,
    int generation,
  ) async {
    try {
      final variants = await app.catalogView.liveVariantsFor(channels);
      if (!mounted || generation != _variantGeneration) return;
      setState(() {
        for (final key in requestKeys) {
          final matches = variants
              .where((variant) => LiveChannelGrouping.keyOf(variant) == key)
              .toList();
          _completeVariants[key] = matches.isEmpty
              ? [
                  channels.firstWhere(
                    (channel) => LiveChannelGrouping.keyOf(channel) == key,
                  ),
                ]
              : matches;
        }
        _pendingVariantKeys.removeAll(requestKeys);
        _variantLoadFailureShown = false;
      });
      _requestEpg(_epgRepository, app, app.catalogView.items.items);
    } on Exception {
      if (!mounted || generation != _variantGeneration) return;
      _pendingVariantKeys.removeAll(requestKeys);
      if (!_variantLoadFailureShown) {
        _variantLoadFailureShown = true;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not load stream options.')),
        );
      }
      _requestEpg(_epgRepository, app, app.catalogView.items.items);
    }
  }

  void _requestEpg(
    LiveEpgRepository? repository,
    AppController app,
    List<CatalogItemSummary> items, {
    bool preserveCurrent = false,
  }) {
    final view = app.catalogView;
    final channels = LiveChannelGrouping.groupPage(
      items,
      _completeVariants,
    ).where((channel) => channel.kind == CatalogItemKind.live).toList();
    final waitingForVariants = items.any((item) {
      final key = LiveChannelGrouping.keyOf(item);
      return key != null &&
          item.variantCount > 1 &&
          _pendingVariantKeys.contains(key);
    });
    if (waitingForVariants) {
      _epgGeneration++;
      _epgRequestKey = null;
      if (!preserveCurrent) _epgResult = null;
      _epgLoading = true;
      _epgLoadFailed = false;
      return;
    }

    final requestKey = [
      view.bindingGeneration,
      view.selectedGroupId,
      view.favoriteGroupSelected,
      view.recentGroupSelected,
      for (final channel in channels) channel.id,
    ].join('|');
    if (requestKey == _epgRequestKey) return;
    _epgRequestKey = requestKey;
    final generation = ++_epgGeneration;
    if (!preserveCurrent) _epgResult = null;
    _epgLoadFailed = false;
    _epgLoading = repository != null && channels.isNotEmpty;
    if (mounted) setState(() {});
    if (repository == null || channels.isEmpty) {
      _epgRefreshTimer?.cancel();
      _epgRefreshTimer = null;
      return;
    }
    _epgRefreshTimer ??= Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) _retryEpg(app);
    });
    unawaited(_loadEpg(repository, channels, generation));
  }

  Future<void> _loadEpg(
    LiveEpgRepository repository,
    List<CatalogItemSummary> channels,
    int generation,
  ) async {
    try {
      final result = await repository.loadNowNext(channels);
      if (!mounted || generation != _epgGeneration) return;
      setState(() {
        _epgResult = result;
        _epgLoading = false;
        _epgLoadFailed = false;
      });
    } on Exception {
      if (!mounted || generation != _epgGeneration) return;
      setState(() {
        _epgLoading = false;
        _epgLoadFailed = true;
      });
    }
  }

  void _retryEpg(AppController app) {
    _epgRequestKey = null;
    _requestEpg(
      _epgRepository,
      app,
      app.catalogView.items.items,
      preserveCurrent: true,
    );
  }

  void _guideChanged() {
    final app = _observedApp;
    if (!mounted || app == null) return;
    final playlistId = app.catalogView.playlistId;
    final state = playlistId == null
        ? null
        : _guideUpdater?.stateFor(playlistId);
    final next = (playlistId, state?.phase);
    if (state?.phase == GuideUpdatePhase.completed && next != _lastGuideState) {
      _retryEpg(app);
    }
    _lastGuideState = next;
    setState(() {});
  }

  Widget _buildPlayingNowNext(BuildContext context, ContentItem item) {
    final view = _observedView;
    final schedules = _epgResult?.schedules;
    LiveEpgNowNext? schedule = schedules?[item.id];
    if (schedule == null && view != null) {
      final tvgId = item.metadata['tvg-id']?.trim().toLowerCase();
      if (tvgId != null && tvgId.isNotEmpty) {
        for (final channel in LiveChannelGrouping.groupPage(
          view.items.items,
          _completeVariants,
        )) {
          if (channel.tvgId?.trim().toLowerCase() == tvgId) {
            schedule = schedules?[channel.id];
            if (schedule != null) break;
          }
        }
      }
    }
    if (schedule == null) {
      return Text(
        _epgLoading
            ? 'Loading programme data for this group.'
            : 'Programme data is unavailable for this channel.',
      );
    }
    return _buildScheduleLines(context, schedule);
  }

  Widget _buildScheduleLines(BuildContext context, LiveEpgNowNext schedule) {
    String line(String label, LiveEpgProgram programme) {
      final localizations = MaterialLocalizations.of(context);
      final start = localizations.formatTimeOfDay(
        TimeOfDay.fromDateTime(programme.startsAt.toLocal()),
      );
      final end = localizations.formatTimeOfDay(
        TimeOfDay.fromDateTime(programme.endsAt.toLocal()),
      );
      return '$label  $start-$end  ${safePlaybackLabel(programme.title)}';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (schedule.current case final current?)
          Text(
            line('Now', current),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        if (schedule.next case final next?)
          Text(
            line('Next', next),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
      ],
    );
  }

  Widget _buildChannelRow(
    BuildContext context,
    CatalogItemSummary channel,
    ContentItem? item,
    AppController app,
    PlayerController player,
    double workspaceWidth,
  ) {
    final key = LiveChannelGrouping.keyOf(channel);
    final variants = key == null ? null : _completeVariants[key];
    final channelWidth = (workspaceWidth * 0.35).clamp(0.0, 240.0);
    return ListTile(
      key: ValueKey('live-channel-${channel.id}'),
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      selected:
          item?.id == channel.id ||
          variants?.any((variant) => variant.id == item?.id) == true,
      leading: channelWidth >= 200
          ? SizedBox(
              width: 40,
              height: 40,
              child: MediaArtwork(
                imageUrl: channel.logoUrl,
                decodeWidth: 96,
                decodeHeight: 96,
                resizePolicy: ResizeImagePolicy.fit,
                fallbackIcon: Icons.live_tv,
              ),
            )
          : null,
      title: Text(
        safePlaybackLabel(
          channel.variantCount > 1
              ? LiveChannelGrouping.displayName(channel.title)
              : channel.title,
        ),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: channel.variantCount > 1
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Builder(
                  builder: (buttonContext) => IconButton(
                    tooltip: 'Choose stream (${channel.variantCount})',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => unawaited(
                      _showStreamVariants(
                        buttonContext,
                        app,
                        player.openInlineLive,
                        channel,
                      ),
                    ),
                    icon: Badge(
                      label: Text('${channel.variantCount}'),
                      child: const Icon(Icons.video_library_outlined),
                    ),
                  ),
                ),
                _VariantFavoriteButton(
                  key: ValueKey('favorite-streams-${channel.id}'),
                  player: player,
                  variants: variants,
                ),
              ],
            )
          : null,
      onTap: () => unawaited(
        app.activateSummary(channel, playLive: player.openInlineLive),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.appControllerOf(context);
    final view = app.catalogView;
    final player = AppScope.playerControllerOf(context);
    return SelectedValueBuilder<PlaybackState, ContentItem?>(
      valueListenable: player.playbackState,
      select: (state) =>
          player.isPlaybackRouteActive && state.item?.type == ContentType.live
          ? state.item
          : null,
      builder: (context, item) => LayoutBuilder(
        builder: (context, constraints) {
          final canExpand =
              constraints.maxWidth >= 720 && constraints.maxHeight >= 480;
          final fullscreen = _fullscreen || (item != null && !canExpand);
          return AppShellScaffold(
            showBack: true,
            title: 'Live TV',
            showViewToggle: false,
            fullscreen: fullscreen,
            child: Padding(
              padding: fullscreen ? EdgeInsets.zero : const EdgeInsets.all(16),
              child: LayoutBuilder(
                builder: (context, pane) => GroupSidebarLayout(
                  kind: CatalogGroupKind.live,
                  collection: view.items,
                  seriesCollection: null,
                  hideSidebar: fullscreen,
                  child: LayoutBuilder(
                    builder: (context, workspace) => Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (item != null)
                          SizedBox(
                            height: fullscreen
                                ? workspace.maxHeight
                                : (workspace.maxHeight * 0.48).clamp(
                                    120.0,
                                    346.4101615,
                                  ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                SizedBox(
                                  width: fullscreen
                                      ? workspace.maxWidth
                                      : (workspace.maxWidth * 0.69).clamp(
                                          0.0,
                                          554.2562584,
                                        ),
                                  child: PlayerScreen(
                                    item: item,
                                    fullscreen: fullscreen,
                                    compactInline: !fullscreen,
                                    onToggleFullscreen: canExpand
                                        ? () => setState(
                                            () => _fullscreen = !_fullscreen,
                                          )
                                        : null,
                                  ),
                                ),
                                if (!fullscreen)
                                  Expanded(
                                    child: SingleChildScrollView(
                                      padding: const EdgeInsets.all(16),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            safePlaybackLabel(item.title),
                                            style: Theme.of(
                                              context,
                                            ).textTheme.titleLarge,
                                          ),
                                          if (item.group.isNotEmpty)
                                            Text(safePlaybackLabel(item.group)),
                                          if (item.description.isNotEmpty)
                                            Text(
                                              safePlaybackLabel(
                                                item.description,
                                              ),
                                            ),
                                          const SizedBox(height: 8),
                                          Text(
                                            'Now / Next',
                                            style: Theme.of(
                                              context,
                                            ).textTheme.titleMedium,
                                          ),
                                          _buildPlayingNowNext(context, item),
                                        ],
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        if (!fullscreen) ...[
                          if (view.playlistId case final playlistId?)
                            if (_guideUpdater?.stateFor(playlistId)
                                case final guideState?)
                              GuideUpdateStatus(state: guideState),
                          ListenableBuilder(
                            listenable: view,
                            builder: (context, _) {
                              final failure =
                                  view.groupSaveFailureFor(
                                    CatalogGroupKind.live,
                                  ) ??
                                  view.sortFailureFor(CatalogGroupKind.live);
                              return failure == null
                                  ? const SizedBox.shrink()
                                  : Text(catalogFailureMessage(failure));
                            },
                          ),
                          if (_epgLoading)
                            const LinearProgressIndicator()
                          else if (_epgLoadFailed ||
                              _epgResult?.failure != null ||
                              (_epgResult?.hasFailures ?? false))
                            Semantics(
                              liveRegion: true,
                              child: Wrap(
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 8,
                                children: [
                                  Text(switch (_epgResult?.failure) {
                                    LiveEpgFailure.network =>
                                      'Could not connect to the EPG server. Check your connection and playlist address.',
                                    LiveEpgFailure.timeout =>
                                      'The EPG server took too long to respond. Try again.',
                                    LiveEpgFailure.denied =>
                                      'The provider rejected the EPG request. Check your account details in Settings.',
                                    LiveEpgFailure.unavailable =>
                                      'EPG is unavailable from this server. Check the playlist address in Settings.',
                                    LiveEpgFailure.serverUnavailable =>
                                      'The EPG server is temporarily unavailable. Try again later.',
                                    LiveEpgFailure.rateLimited =>
                                      'Too many EPG requests. Wait a moment and retry.',
                                    LiveEpgFailure.malformed =>
                                      'The provider returned unreadable programme data. Try again later.',
                                    LiveEpgFailure.sourceMismatch =>
                                      'These channels do not match the saved account. Check the playlist address and update the playlist.',
                                    LiveEpgFailure.unverified =>
                                      'Verify this playlist connection in Settings to load EPG.',
                                    null =>
                                      'Some programme data could not be loaded.',
                                  }),
                                  TextButton(
                                    onPressed: () => _retryEpg(app),
                                    child: const Text('Retry'),
                                  ),
                                  TextButton(
                                    onPressed: AppScope.appControllerOf(
                                      context,
                                    ).openSettings,
                                    child: const Text('Playlist settings'),
                                  ),
                                ],
                              ),
                            )
                          else if (_epgResult == null ||
                              !_epgResult!.isAvailable)
                            const Text(
                              'EPG is available for verified Xtream sources.',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          Expanded(
                            key: const ValueKey('desktop-epg-guide'),
                            child: ListenableBuilder(
                              listenable: view.items,
                              builder: (context, _) => DesktopEpgTimeline(
                                collection: view.items,
                                channels: LiveChannelGrouping.groupPage(
                                  view.items.items,
                                  _completeVariants,
                                ),
                                schedules: _epgResult?.schedules ?? const {},
                                onProgrammeSelected: (channel) => unawaited(
                                  app.activateSummary(
                                    channel,
                                    playLive: player.openInlineLive,
                                  ),
                                ),
                                channelWidth: (workspace.maxWidth * 0.35).clamp(
                                  0.0,
                                  240.0,
                                ),
                                rowHeight:
                                    MediaQuery.textScalerOf(context).scale(16) *
                                        2.6 +
                                    24,
                                channelBuilder: (context, channel) =>
                                    _buildChannelRow(
                                      context,
                                      channel,
                                      item,
                                      app,
                                      player,
                                      workspace.maxWidth,
                                    ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _showStreamVariants(
    BuildContext context,
    AppController app,
    Future<void> Function(ContentItem) playLive,
    CatalogItemSummary channel,
  ) async {
    final key = LiveChannelGrouping.keyOf(channel);
    final cached = key == null ? null : _completeVariants[key];
    late List<CatalogItemSummary> variants;
    try {
      variants = cached ?? await app.catalogView.liveVariants(channel);
      variants = [...variants]..sort(LiveChannelGrouping.compareVariants);
    } on Exception {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not load stream options.')),
        );
      }
      return;
    }
    if (!context.mounted || variants.isEmpty) return;
    final buttonBox = context.findRenderObject();
    final overlay = Overlay.of(context);
    if (!overlay.mounted) return;
    final overlayBox = overlay.context.findRenderObject();
    if (buttonBox is! RenderBox || overlayBox is! RenderBox) return;
    final topLeft = buttonBox.localToGlobal(Offset.zero, ancestor: overlayBox);
    final bottomRight = buttonBox.localToGlobal(
      buttonBox.size.bottomRight(Offset.zero),
      ancestor: overlayBox,
    );
    final selected = await showMenu<CatalogItemSummary>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromPoints(topLeft, bottomRight),
        Offset.zero & overlayBox.size,
      ),
      items: [
        for (final variant in variants)
          PopupMenuItem(
            value: variant,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: Text(safePlaybackLabel(variant.title))),
                if (LiveChannelGrouping.qualityOf(variant) !=
                    LiveStreamQuality.other) ...[
                  const SizedBox(width: 16),
                  Text(LiveChannelGrouping.qualityLabel(variant)),
                ],
              ],
            ),
          ),
      ],
    );
    if (selected != null && context.mounted) {
      await app.activateSummary(selected, playLive: playLive);
    }
  }
}

class _VariantFavoriteButton extends StatefulWidget {
  const _VariantFavoriteButton({
    super.key,
    required this.player,
    required this.variants,
  });

  final PlayerController player;
  final List<CatalogItemSummary>? variants;

  @override
  State<_VariantFavoriteButton> createState() => _VariantFavoriteButtonState();
}

class _VariantFavoriteButtonState extends State<_VariantFavoriteButton> {
  int _generation = 0;
  bool? _allFavorite;
  bool _statusLoading = false;
  bool _statusFailed = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadStatus();
  }

  @override
  void didUpdateWidget(covariant _VariantFavoriteButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.player != widget.player ||
        oldWidget.variants != widget.variants) {
      _generation++;
      _allFavorite = null;
      _statusLoading = false;
      _statusFailed = false;
      _loadStatus();
    }
  }

  bool get _canFavorite {
    final variants = widget.variants;
    return widget.player.canFavoriteCatalogItems &&
        variants != null &&
        variants.length > 1 &&
        variants.every(
          (variant) => variant.playlistId != null && variant.itemKey != null,
        );
  }

  void _loadStatus() {
    final variants = widget.variants;
    if (!_canFavorite || variants == null) return;
    final generation = ++_generation;
    _statusLoading = true;
    unawaited(_readStatus(variants, generation));
  }

  Future<void> _readStatus(
    List<CatalogItemSummary> variants,
    int generation,
  ) async {
    try {
      final allFavorite = await widget.player.areAllFavoriteItems(variants);
      if (!mounted || generation != _generation) return;
      setState(() {
        _allFavorite = allFavorite;
        _statusLoading = false;
        _statusFailed = false;
      });
    } on Exception {
      if (!mounted || generation != _generation) return;
      setState(() {
        _statusLoading = false;
        _statusFailed = true;
      });
    }
  }

  Future<void> _toggle() async {
    final variants = widget.variants;
    if (!_canFavorite || variants == null || _busy || _statusLoading) return;
    setState(() => _busy = true);
    try {
      final allFavorite = await widget.player.toggleFavoriteItems(variants);
      if (!mounted) return;
      setState(() {
        _allFavorite = allFavorite;
        _statusFailed = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            allFavorite
                ? 'Added all ${variants.length} streams to favourites.'
                : 'Removed all ${variants.length} streams from favourites.',
          ),
        ),
      );
    } on Exception {
      if (!mounted) return;
      setState(() {
        _allFavorite = null;
        _statusFailed = true;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not update favourites. Please try again.'),
        ),
      );
      _loadStatus();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final variants = widget.variants;
    final count = variants?.length ?? 0;
    final tooltip = !_canFavorite
        ? 'Favourites unavailable for these streams'
        : _statusLoading
        ? 'Checking favourites'
        : _statusFailed
        ? 'Retry favourites'
        : _allFavorite == true
        ? 'Remove all $count streams from favourites'
        : 'Add all $count streams to favourites';
    return IconButton(
      tooltip: tooltip,
      onPressed: _canFavorite && !_busy && !_statusLoading ? _toggle : null,
      icon: _busy
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(_allFavorite == true ? Icons.favorite : Icons.favorite_border),
    );
  }
}
