import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../models/content_item.dart';
import '../../../services/catalog/catalog_query.dart';
import '../../../services/playback/playback_contract.dart';
import '../../../services/playback/playback_labels.dart';
import '../../../ui/widgets/app_scope.dart';
import '../../../ui/widgets/app_shell_scaffold.dart';
import '../../../ui/widgets/media_artwork.dart';
import '../../../ui/widgets/paged_grid_view.dart';
import '../../../ui/widgets/selected_value_builder.dart';
import '../../../ui/widgets/state_views.dart';
import '../../player/player_screen.dart';
import 'group_sidebar.dart';

class DesktopLiveCatalog extends StatefulWidget {
  const DesktopLiveCatalog({super.key});

  @override
  State<DesktopLiveCatalog> createState() => _DesktopLiveCatalogState();
}

class _DesktopLiveCatalogState extends State<DesktopLiveCatalog> {
  bool _fullscreen = false;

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
                                    child: PagedGridView<CatalogItemSummary>(
                                      collection: view.items,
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
                                      itemBuilder: (context, channel, _) =>
                                          ListTile(
                                            key: ValueKey(
                                              'live-channel-${channel.id}',
                                            ),
                                            selected: item?.id == channel.id,
                                            leading: workspace.maxWidth >= 350
                                                ? SizedBox(
                                                    width: 40,
                                                    height: 40,
                                                    child: MediaArtwork(
                                                      imageUrl: channel.logoUrl,
                                                      decodeWidth: 96,
                                                      decodeHeight: 96,
                                                      resizePolicy:
                                                          ResizeImagePolicy.fit,
                                                      fallbackIcon:
                                                          Icons.live_tv,
                                                    ),
                                                  )
                                                : null,
                                            title: Text(
                                              safePlaybackLabel(channel.title),
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            onTap: () => unawaited(
                                              app.activateSummary(
                                                channel,
                                                playLive: player.openInlineLive,
                                              ),
                                            ),
                                          ),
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
}
