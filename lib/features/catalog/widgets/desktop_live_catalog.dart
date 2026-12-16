import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../models/content_item.dart';
import '../../../services/catalog/catalog_query.dart';
import '../../../services/playback/playback_contract.dart';
import '../../../services/playback/playback_labels.dart';
import '../../../state/app_controller.dart';
import '../../../state/catalog_view_state.dart';
import '../../../ui/widgets/app_scope.dart';
import '../../../ui/widgets/app_shell_scaffold.dart';
import '../../../ui/widgets/media_artwork.dart';
import '../../../ui/widgets/paged_grid_view.dart';
import '../../../ui/widgets/selected_value_builder.dart';
import '../../../ui/widgets/state_views.dart';
import '../../player/player_controller.dart';
import '../../player/player_screen.dart';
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
  int _variantGeneration = 0;
  bool _variantLoadFailureShown = false;
  final Map<LiveChannelKey, List<CatalogItemSummary>> _completeVariants = {};
  final Set<LiveChannelKey> _pendingVariantKeys = {};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.appControllerOf(context);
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
  }

  @override
  void dispose() {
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
      return;
    }
    _requestVariants(app, view.items.items);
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
    } on Exception {
      _pendingVariantKeys.removeAll(requestKeys);
      if (!mounted ||
          generation != _variantGeneration ||
          _variantLoadFailureShown) {
        return;
      }
      _variantLoadFailureShown = true;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not load stream options.')),
      );
    }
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
                    builder: (context, workspace) => Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          width: fullscreen
                              ? 0
                              : (workspace.maxWidth * 0.35).clamp(0.0, 240.0),
                          child: Offstage(
                            offstage: fullscreen,
                            child: ExcludeFocus(
                              excluding: fullscreen,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  ListenableBuilder(
                                    listenable: view,
                                    builder: (context, _) {
                                      final failure =
                                          view.groupSaveFailureFor(
                                            CatalogGroupKind.live,
                                          ) ??
                                          view.sortFailureFor(
                                            CatalogGroupKind.live,
                                          );
                                      return failure == null
                                          ? const SizedBox.shrink()
                                          : Text(
                                              catalogFailureMessage(failure),
                                            );
                                    },
                                  ),
                                  Expanded(
                                    child: ListenableBuilder(
                                      listenable: view.items,
                                      builder: (context, _) {
                                        final displayItems =
                                            LiveChannelGrouping.groupPage(
                                              view.items.items,
                                              _completeVariants,
                                            );
                                        return PagedGridView<
                                          CatalogItemSummary
                                        >(
                                          collection: view.items,
                                          displayItems: displayItems,
                                          resetScrollOnLoad: true,
                                          emptyMessage:
                                              'No channels in this group.',
                                          gridDelegate:
                                              SliverGridDelegateWithFixedCrossAxisCount(
                                                crossAxisCount: 1,
                                                mainAxisExtent:
                                                    MediaQuery.textScalerOf(
                                                          context,
                                                        ).scale(16) *
                                                        2.6 +
                                                    24,
                                              ),
                                          itemBuilder: (context, channel, _) {
                                            final key =
                                                LiveChannelGrouping.keyOf(
                                                  channel,
                                                );
                                            final selectedVariants = key == null
                                                ? null
                                                : _completeVariants[key];
                                            return ListTile(
                                              key: ValueKey(
                                                'live-channel-${channel.id}',
                                              ),
                                              selected:
                                                  item?.id == channel.id ||
                                                  selectedVariants?.any(
                                                        (variant) =>
                                                            variant.id ==
                                                            item?.id,
                                                      ) ==
                                                      true,
                                              leading: workspace.maxWidth >= 350
                                                  ? SizedBox(
                                                      width: 40,
                                                      height: 40,
                                                      child: MediaArtwork(
                                                        imageUrl:
                                                            channel.logoUrl,
                                                        decodeWidth: 96,
                                                        decodeHeight: 96,
                                                        resizePolicy:
                                                            ResizeImagePolicy
                                                                .fit,
                                                        fallbackIcon:
                                                            Icons.live_tv,
                                                      ),
                                                    )
                                                  : null,
                                              title: Text(
                                                safePlaybackLabel(
                                                  channel.variantCount > 1
                                                      ? LiveChannelGrouping.displayName(
                                                          channel.title,
                                                        )
                                                      : channel.title,
                                                ),
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                              trailing: channel.variantCount > 1
                                                  ? Row(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        Builder(
                                                          builder: (buttonContext) => IconButton(
                                                            tooltip:
                                                                'Choose stream (${channel.variantCount})',
                                                            onPressed: () => unawaited(
                                                              _showStreamVariants(
                                                                buttonContext,
                                                                app,
                                                                player
                                                                    .openInlineLive,
                                                                channel,
                                                              ),
                                                            ),
                                                            icon: Badge(
                                                              label: Text(
                                                                '${channel.variantCount}',
                                                              ),
                                                              child: const Icon(
                                                                Icons
                                                                    .video_library_outlined,
                                                              ),
                                                            ),
                                                          ),
                                                        ),
                                                        _VariantFavoriteButton(
                                                          key: ValueKey(
                                                            'favorite-streams-${channel.id}',
                                                          ),
                                                          player: player,
                                                          variants:
                                                              selectedVariants,
                                                        ),
                                                      ],
                                                    )
                                                  : null,
                                              onTap: () => unawaited(
                                                app.activateSummary(
                                                  channel,
                                                  playLive:
                                                      player.openInlineLive,
                                                ),
                                              ),
                                            );
                                          },
                                        );
                                      },
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        SizedBox(
                          width: fullscreen
                              ? 0
                              : (workspace.maxWidth * 0.05).clamp(0.0, 16.0),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: item == null
                                    ? const EmptyView(
                                        message: 'Select a channel to watch.',
                                        icon: Icons.live_tv,
                                      )
                                    : PlayerScreen(
                                        item: item,
                                        fullscreen: fullscreen,
                                        onToggleFullscreen: canExpand
                                            ? () => setState(
                                                () =>
                                                    _fullscreen = !_fullscreen,
                                              )
                                            : null,
                                      ),
                              ),
                              SizedBox(
                                height: fullscreen ? 0 : pane.maxHeight * 0.34,
                                child: Offstage(
                                  offstage: fullscreen,
                                  child: SingleChildScrollView(
                                    padding: const EdgeInsets.all(16),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        if (item != null) ...[
                                          Text(
                                            safePlaybackLabel(item.title),
                                            style: Theme.of(
                                              context,
                                            ).textTheme.headlineSmall,
                                          ),
                                          if (item.group.isNotEmpty) ...[
                                            const SizedBox(height: 8),
                                            Text(safePlaybackLabel(item.group)),
                                          ],
                                          if (item.description.isNotEmpty) ...[
                                            const SizedBox(height: 12),
                                            Text(
                                              safePlaybackLabel(
                                                item.description,
                                              ),
                                            ),
                                          ],
                                          const SizedBox(height: 20),
                                          Text(
                                            'Now / Next',
                                            style: Theme.of(
                                              context,
                                            ).textTheme.titleMedium,
                                          ),
                                          const SizedBox(height: 8),
                                          const Text(
                                            'Programme guide unavailable. Current and upcoming programmes are not provided yet.',
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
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
