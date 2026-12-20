import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/navigation/app_route.dart';
import '../../platform/app_environment.dart';
import '../../platform/platform_capabilities.dart';
import '../../services/catalog/catalog_query.dart';
import '../../services/epg/live_epg_repository.dart';
import '../../services/playback/playback_labels.dart';
import '../../ui/catalog_item_kind_presentation.dart';
import '../../ui/theme/app_tokens.dart';
import '../../ui/widgets/app_scope.dart';
import '../../ui/widgets/app_shell_scaffold.dart';
import '../../ui/widgets/media_tile.dart';
import '../catalog/widgets/live_channel_grouping.dart';
import 'widgets/home_artwork.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final c = AppScope.appControllerOf(context);
    final preferences = AppScope.preferencesControllerOf(context);
    final playlists = AppScope.playlistsControllerOf(context);
    final navigation = AppScope.navigationControllerOf(context);

    return AppShellScaffold(
      child: ListenableBuilder(
        listenable: Listenable.merge([c.catalogView, preferences, playlists]),
        builder: (context, _) {
          final isHomeRoute = navigation.currentRoute is HomeRoute;
          if (playlists.playlists.isEmpty && !c.catalogView.hasContent) {
            return _AddPlaylistPrompt(
              autofocus: isHomeRoute,
              onAdd: () => navigation.push(const PlaylistEditorRoute()),
            );
          }
          final focusRecent =
              isHomeRoute && c.catalogView.homeRecent.isNotEmpty;
          final focusLive =
              isHomeRoute &&
              !focusRecent &&
              preferences.showHomeLiveTv &&
              c.catalogView.homeLive.isNotEmpty;
          final focusMovies =
              isHomeRoute &&
              !focusRecent &&
              !focusLive &&
              preferences.showHomeMovies &&
              c.catalogView.homeMovies.isNotEmpty;
          final focusSeries =
              isHomeRoute &&
              !focusRecent &&
              !focusLive &&
              !focusMovies &&
              preferences.showHomeSeries &&
              c.catalogView.homeSeries.isNotEmpty;
          return FocusTraversalGroup(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final compactTouch =
                    constraints.maxWidth < AppTokens.compactBreakpoint &&
                    AppEnvironment.maybeOf(context)?.primaryInput ==
                        PrimaryInput.touch;
                return ListView(
                  padding: AppTokens.homePaddingFor(
                    MediaQuery.sizeOf(context).width,
                  ),
                  children: [
                    if (c.catalogView.homeRecent.isNotEmpty) ...[
                      const _SectionHeader(title: 'Recent'),
                      _RecentStrip(
                        entries: c.catalogView.homeRecent,
                        revision: c.catalogView.bindingGeneration,
                        autofocusFirst: focusRecent,
                        compactTouch: compactTouch,
                      ),
                      const SizedBox(height: AppTokens.sectionGap),
                    ],
                    if (c.catalogView.homeRecentFailed)
                      TextButton(
                        onPressed: c.catalogView.refreshRecent,
                        child: const Text('Could not load Recent. Retry'),
                      ),
                    if (preferences.showHomeLiveTv) ...[
                      _SectionHeader(
                        title: 'Live TV',
                        group: c.catalogView.homeLiveGroup?.title,
                        actionLabel: 'See all',
                        onAction: c.openLiveTv,
                        onFavorites: () =>
                            c.openFavorites(CatalogGroupKind.live),
                      ),
                      _ContentStrip(
                        items: c.catalogView.homeLive,
                        revision: c.catalogView.bindingGeneration,
                        emptyText: 'No live channels to preview.',
                        onTap: (item) =>
                            AppScope.activateSummary(context, item),
                        autofocusFirst: focusLive,
                        compactTouch: compactTouch,
                      ),
                      const SizedBox(height: AppTokens.sectionGap),
                    ],
                    if (preferences.showHomeMovies) ...[
                      _SectionHeader(
                        title: 'Movies',
                        group: c.catalogView.homeMoviesGroup?.title,
                        actionLabel: 'See all',
                        onAction: c.openMovies,
                        onFavorites: () =>
                            c.openFavorites(CatalogGroupKind.movie),
                      ),
                      _ContentStrip(
                        items: c.catalogView.homeMovies,
                        revision: c.catalogView.bindingGeneration,
                        emptyText: 'No movies to preview.',
                        onTap: (item) =>
                            AppScope.activateSummary(context, item),
                        autofocusFirst: focusMovies,
                        compactTouch: compactTouch,
                      ),
                      const SizedBox(height: AppTokens.sectionGap),
                    ],
                    if (preferences.showHomeSeries) ...[
                      _SectionHeader(
                        title: 'Series',
                        group: c.catalogView.homeSeriesGroup?.title,
                        actionLabel: 'See all',
                        onAction: c.openSeries,
                        onFavorites: () =>
                            c.openFavorites(CatalogGroupKind.series),
                      ),
                      _SeriesStrip(
                        series: c.catalogView.homeSeries,
                        autofocusFirst: focusSeries,
                        compactTouch: compactTouch,
                      ),
                    ],
                    if (!preferences.showHomeLiveTv &&
                        !preferences.showHomeMovies &&
                        !preferences.showHomeSeries &&
                        c.catalogView.homeRecent.isEmpty)
                      const _EmptyTile(
                        text:
                            'All Home sections are hidden by settings. Re-enable them in storage settings.',
                      ),
                  ],
                );
              },
            ),
          );
        },
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    this.group,
    this.actionLabel = 'See all',
    this.onAction,
    this.onFavorites,
  });

  final String title;
  final String? group;
  final String actionLabel;
  final VoidCallback? onAction;
  final VoidCallback? onFavorites;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final titleStyle = theme.textTheme.headlineSmall?.copyWith(
      fontWeight: FontWeight.w700,
    );
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (onAction == null)
          Text(title, style: titleStyle)
        else
          TextButton(
            key: ValueKey('home-title-$title'),
            onPressed: onAction,
            style: TextButton.styleFrom(
              padding: EdgeInsets.zero,
              alignment: Alignment.centerLeft,
              foregroundColor: theme.colorScheme.onSurface,
            ),
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: titleStyle,
            ),
          ),
        if (group case final group?)
          Text(group, maxLines: 1, overflow: TextOverflow.ellipsis),
      ],
    );
    if (onAction == null) return heading;
    final actions = Wrap(
      children: [
        if (onFavorites != null)
          TextButton(
            key: ValueKey('home-favourites-$title'),
            onPressed: onFavorites,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            child: Text(
              'Favourites',
              semanticsLabel: '$title Favourites',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        TextButton(
          key: ValueKey('home-see-all-$title'),
          onPressed: onAction,
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 8),
          ),
          child: Text(
            actionLabel,
            semanticsLabel: '$title $actionLabel',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth <
            MediaQuery.textScalerOf(context).scale(500)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [heading, actions],
          );
        }
        return Row(
          children: [
            Expanded(child: heading),
            actions,
          ],
        );
      },
    );
  }
}

class _ContentStrip extends StatefulWidget {
  const _ContentStrip({
    required this.items,
    required this.emptyText,
    required this.onTap,
    required this.autofocusFirst,
    required this.revision,
    required this.compactTouch,
  });

  final List<CatalogItemSummary> items;
  final String emptyText;
  final ValueChanged<CatalogItemSummary> onTap;
  final bool autofocusFirst;
  final int revision;
  final bool compactTouch;

  @override
  State<_ContentStrip> createState() => _ContentStripState();
}

class _ContentStripState extends State<_ContentStrip> {
  LiveEpgRepository? _repository;
  LiveEpgGroupResult? _epg;
  bool _epgFailed = false;
  int _generation = 0;
  Timer? _timer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final repository = AppScope.liveEpgRepositoryOf(context);
    if (_repository != repository) {
      _repository = repository;
      _requestEpg();
    }
  }

  @override
  void didUpdateWidget(covariant _ContentStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision ||
        !listEquals(oldWidget.items, widget.items)) {
      _requestEpg();
    }
  }

  void _requestEpg() {
    final generation = ++_generation;
    _timer?.cancel();
    _epg = null;
    _epgFailed = false;
    final repository = _repository;
    final channels = _firstChannels(
      widget.items,
    ).where((item) => item.kind == CatalogItemKind.live).toList();
    if (repository == null || channels.isEmpty) return;
    unawaited(_loadEpg(repository, channels, generation));
    _timer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (ModalRoute.of(context)?.isCurrent == true) {
        unawaited(_loadEpg(repository, channels, generation));
      }
    });
  }

  Future<void> _loadEpg(
    LiveEpgRepository repository,
    List<CatalogItemSummary> channels,
    int generation,
  ) async {
    try {
      final result = await repository.loadNowNext(channels);
      if (!mounted || generation != _generation) return;
      setState(() {
        _epg = result;
        _epgFailed = result.hasFailures;
      });
    } on Exception {
      if (!mounted || generation != _generation) return;
      setState(() => _epgFailed = true);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String? _subtitle(BuildContext context, CatalogItemSummary item) {
    final schedule = _epg?.schedules[item.id];
    String line(String label, LiveEpgProgram programme) {
      final time = MaterialLocalizations.of(
        context,
      ).formatTimeOfDay(TimeOfDay.fromDateTime(programme.startsAt.toLocal()));
      return '$label $time ${safePlaybackLabel(programme.title)}';
    }

    return [
      if (item.inProgress) 'In progress',
      ?item.group,
      if (item.kind == CatalogItemKind.live) ...[
        if (schedule?.current case final current?) line('Now', current),
        if (schedule?.next case final next?) line('Next', next),
        if (schedule == null && _epgFailed) 'Could not load programme data.',
      ],
    ].join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final items = _firstChannels(widget.items);
    if (items.isEmpty) {
      return _EmptyTile(text: widget.emptyText);
    }

    if (AppScope.preferencesControllerOf(context).useListView) {
      return Column(
        children: [
          for (var index = 0; index < items.length; index++)
            SizedBox(
              width: double.infinity,
              height: items[index].kind == CatalogItemKind.live
                  ? _liveHeight(context)
                  : AppTokens.mediaListExtentFor(
                      MediaQuery.textScalerOf(context),
                    ),
              child: _homeMediaTile(
                context,
                items[index],
                revision: widget.revision,
                builder: (imageUrl) => MediaTile(
                  key: ValueKey<String>(items[index].id),
                  listView: true,
                  showListArtwork: true,
                  presentation: items[index].kind == CatalogItemKind.live
                      ? MediaTilePresentation.livePreview
                      : MediaTilePresentation.standard,
                  autofocus: widget.autofocusFirst && index == 0,
                  title: _title(items[index]),
                  subtitle: _subtitle(context, items[index]),
                  icon: items[index].kind.icon,
                  imageUrl: imageUrl,
                  onActivate: () => widget.onTap(items[index]),
                ),
              ),
            ),
        ],
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) => SizedBox(
        height: items.every((item) => item.kind == CatalogItemKind.live)
            ? _liveHeight(context)
            : _posterHeight(context, constraints.maxWidth, widget.compactTouch),
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: items.length,
          separatorBuilder: (_, _) =>
              SizedBox(width: _homeStripGap(widget.compactTouch)),
          itemBuilder: (context, index) {
            final item = items[index];
            return SizedBox(
              width: _homeTileWidth(widget.compactTouch, constraints.maxWidth),
              child: _homeMediaTile(
                context,
                item,
                revision: widget.revision,
                builder: (imageUrl) => MediaTile(
                  key: ValueKey<String>(item.id),
                  autofocus: widget.autofocusFirst && index == 0,
                  compactHomePreview: widget.compactTouch,
                  presentation: item.kind == CatalogItemKind.live
                      ? MediaTilePresentation.livePreview
                      : MediaTilePresentation.artwork,
                  title: _title(item),
                  subtitle: _subtitle(context, item),
                  icon: item.kind.icon,
                  imageUrl: imageUrl,
                  onActivate: () => widget.onTap(item),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

List<CatalogItemSummary> _firstChannels(List<CatalogItemSummary> items) {
  final seen = <LiveChannelKey>{};
  return items.where((item) {
    final key = item.kind == CatalogItemKind.live
        ? LiveChannelGrouping.keyOf(item)
        : null;
    return key == null || seen.add(key);
  }).toList();
}

String _title(CatalogItemSummary item) => item.kind == CatalogItemKind.live
    ? LiveChannelGrouping.displayName(item.title)
    : item.title;

String? _artwork(CatalogItemSummary item) => item.kind == CatalogItemKind.live
    ? item.logoUrl ?? item.artworkUrl
    : item.artworkUrl ?? item.logoUrl;

double _liveHeight(BuildContext context) =>
    64 + MediaQuery.textScalerOf(context).scale(120);

double _homeStripGap(bool compactTouch) =>
    compactTouch ? 8 : AppTokens.homeStripGap;

double _homeTileWidth(bool compactTouch, double width) => compactTouch
    ? math.max(56, (width - 2 * _homeStripGap(compactTouch)) / 3)
    : AppTokens.homeTileWidthFor(width);

double _posterHeight(BuildContext context, double width, bool compactTouch) {
  final scaler = MediaQuery.textScalerOf(context);
  final height =
      _homeTileWidth(compactTouch, width) * 1.5 +
      AppTokens.tileFocusInset * 2 +
      scaler.scale(24);
  return compactTouch ? math.max(height, 66 + scaler.scale(80)) : height;
}

Widget _homeMediaTile(
  BuildContext context,
  CatalogItemSummary item, {
  required int revision,
  required Widget Function(String?) builder,
}) {
  final playlistId =
      item.playlistId ??
      AppScope.appControllerOf(context).catalogView.playlistId;
  return item.kind == CatalogItemKind.movie && playlistId != null
      ? HomeArtwork(
          id: item.id,
          playlistId: playlistId,
          isSeries: false,
          revision: revision,
          imageUrl: _artwork(item),
          builder: builder,
        )
      : builder(_artwork(item));
}

Widget _homeSeriesTile(
  BuildContext context,
  SeriesSummary series, {
  required Widget Function(String?) builder,
}) {
  final view = AppScope.appControllerOf(context).catalogView;
  return HomeArtwork(
    id: series.id,
    playlistId: view.playlistId!,
    isSeries: true,
    revision: view.bindingGeneration,
    imageUrl: series.artworkUrl,
    builder: builder,
  );
}

class _RecentStrip extends StatelessWidget {
  const _RecentStrip({
    required this.entries,
    required this.revision,
    required this.autofocusFirst,
    required this.compactTouch,
  });

  final List<RecentEntry> entries;
  final int revision;
  final bool autofocusFirst;
  final bool compactTouch;

  @override
  Widget build(BuildContext context) {
    final listView = AppScope.preferencesControllerOf(context).useListView;
    final seen = <LiveChannelKey>{};
    final visible = entries.where((entry) {
      if (entry is RecentMediaEntry &&
          entry.item.kind == CatalogItemKind.live) {
        final key = LiveChannelGrouping.keyOf(entry.item);
        return key == null || seen.add(key);
      }
      return true;
    }).toList();
    Widget tile(int index) => switch (visible[index]) {
      RecentMediaEntry(:final item) => _homeMediaTile(
        context,
        item,
        revision: revision,
        builder: (imageUrl) => MediaTile(
          key: ValueKey(item.id),
          title: _title(item),
          subtitle: [
            if (item.inProgress) 'In progress',
            ?item.group,
          ].join('\n'),
          icon: item.kind.icon,
          imageUrl: imageUrl,
          listView: listView,
          showListArtwork: true,
          autofocus: autofocusFirst && index == 0,
          compactHomePreview: !listView && compactTouch,
          presentation: item.kind == CatalogItemKind.live
              ? MediaTilePresentation.livePreview
              : listView
              ? MediaTilePresentation.standard
              : MediaTilePresentation.artwork,
          onActivate: () => AppScope.activateSummary(context, item),
        ),
      ),
      RecentSeriesEntry(:final series) => _homeSeriesTile(
        context,
        series,
        builder: (imageUrl) => MediaTile(
          key: ValueKey(series.id),
          title: series.title,
          subtitle:
              '${series.seasonCount} seasons · ${series.episodeCount} episodes',
          icon: Icons.tv,
          imageUrl: imageUrl,
          listView: listView,
          showListArtwork: true,
          autofocus: autofocusFirst && index == 0,
          compactHomePreview: !listView && compactTouch,
          presentation: listView
              ? MediaTilePresentation.standard
              : MediaTilePresentation.artwork,
          onActivate: () =>
              AppScope.appControllerOf(context).openSeriesSeasons(series),
        ),
      ),
    };
    if (listView) {
      return Column(
        children: [
          for (var index = 0; index < visible.length; index++)
            SizedBox(
              width: double.infinity,
              height: switch (visible[index]) {
                RecentMediaEntry(item: final item)
                    when item.kind == CatalogItemKind.live =>
                  _liveHeight(context),
                _ => AppTokens.mediaListExtentFor(
                  MediaQuery.textScalerOf(context),
                ),
              },
              child: tile(index),
            ),
        ],
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) => SizedBox(
        height:
            compactTouch &&
                visible.any(
                  (entry) =>
                      entry is RecentMediaEntry &&
                      entry.item.kind == CatalogItemKind.live,
                )
            ? math.max(
                _liveHeight(context),
                _posterHeight(context, constraints.maxWidth, compactTouch),
              )
            : _posterHeight(context, constraints.maxWidth, compactTouch),
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: visible.length,
          separatorBuilder: (_, _) =>
              SizedBox(width: _homeStripGap(compactTouch)),
          itemBuilder: (_, index) => SizedBox(
            width: _homeTileWidth(compactTouch, constraints.maxWidth),
            child: tile(index),
          ),
        ),
      ),
    );
  }
}

class _SeriesStrip extends StatelessWidget {
  const _SeriesStrip({
    required this.series,
    required this.autofocusFirst,
    required this.compactTouch,
  });

  final List<SeriesSummary> series;
  final bool autofocusFirst;
  final bool compactTouch;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.appControllerOf(context);
    if (series.isEmpty) {
      return const _EmptyTile(text: 'No series to preview.');
    }

    if (AppScope.preferencesControllerOf(context).useListView) {
      return Column(
        children: [
          for (var index = 0; index < series.length; index++)
            SizedBox(
              width: double.infinity,
              height: AppTokens.mediaListExtentFor(
                MediaQuery.textScalerOf(context),
              ),
              child: _homeSeriesTile(
                context,
                series[index],
                builder: (imageUrl) => MediaTile(
                  key: ValueKey<String>(series[index].id),
                  listView: true,
                  showListArtwork: true,
                  autofocus: autofocusFirst && index == 0,
                  title: series[index].title,
                  subtitle:
                      '${series[index].seasonCount} seasons · ${series[index].episodeCount} episodes',
                  icon: Icons.tv,
                  imageUrl: imageUrl,
                  onActivate: () => c.openSeriesSeasons(series[index]),
                ),
              ),
            ),
        ],
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) => SizedBox(
        height: _posterHeight(context, constraints.maxWidth, compactTouch),
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: series.length,
          separatorBuilder: (_, _) =>
              SizedBox(width: _homeStripGap(compactTouch)),
          itemBuilder: (context, index) {
            final value = series[index];
            return SizedBox(
              width: _homeTileWidth(compactTouch, constraints.maxWidth),
              child: _homeSeriesTile(
                context,
                value,
                builder: (imageUrl) => MediaTile(
                  key: ValueKey<String>(value.id),
                  autofocus: autofocusFirst && index == 0,
                  compactHomePreview: compactTouch,
                  presentation: MediaTilePresentation.artwork,
                  title: value.title,
                  subtitle:
                      '${value.seasonCount} seasons · ${value.episodeCount} episodes',
                  icon: Icons.tv,
                  imageUrl: imageUrl,
                  onActivate: () => c.openSeriesSeasons(value),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _AddPlaylistPrompt extends StatelessWidget {
  const _AddPlaylistPrompt({required this.onAdd, required this.autofocus});

  final VoidCallback onAdd;
  final bool autofocus;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: AppTokens.pagePaddingFor(MediaQuery.sizeOf(context).width),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(AppTokens.panelPadding),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 24),
                const Icon(Icons.playlist_add, size: 64),
                const SizedBox(height: 24),
                Text(
                  'Your TV starts here',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 12),
                const Text(
                  'Add a playlist to discover your channels, movies and series.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 32),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    autofocus: autofocus,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 72),
                    ),
                    onPressed: onAdd,
                    icon: const Icon(Icons.add),
                    label: const Text('Add playlist'),
                  ),
                ),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _EmptyTile extends StatelessWidget {
  const _EmptyTile({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 90,
      child: Card(
        child: Center(
          child: Text(text, style: Theme.of(context).textTheme.bodyLarge),
        ),
      ),
    );
  }
}
