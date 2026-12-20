import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/navigation/app_route.dart';
import '../../app/navigation/navigation_controller.dart';
import '../../platform/app_environment.dart';
import '../../platform/platform_capabilities.dart';
import '../../services/catalog/catalog_query.dart';
import '../../state/app_controller.dart';
import '../../state/catalog_view_state.dart';
import '../theme/app_theme.dart';
import '../theme/app_tokens.dart';
import 'app_scope.dart';

class AppShellScaffold extends StatefulWidget {
  const AppShellScaffold({
    super.key,
    required this.child,
    this.showBack = false,
    this.title,
    this.fullscreen = false,
    this.showViewToggle = true,
  });

  final Widget child;
  final bool showBack;
  final String? title;
  final bool fullscreen;
  final bool showViewToggle;

  @override
  State<AppShellScaffold> createState() => _AppShellScaffoldState();
}

class _AppShellScaffoldState extends State<AppShellScaffold>
    with WidgetsBindingObserver {
  final FocusScopeNode _pageFocusScope = FocusScopeNode(debugLabel: 'App page');
  bool _focusCheckScheduled = false;
  ValueNotifier<ItemActivationFailure?>? _activationFailure;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final failure = AppScope.appControllerOf(
      context,
    ).catalogView.activationFailure;
    if (identical(failure, _activationFailure)) return;
    _activationFailure?.removeListener(_showActivationFailure);
    _activationFailure = failure;
    failure.addListener(_showActivationFailure);
  }

  void _showActivationFailure() {
    final failure = _activationFailure?.value;
    if (failure == null || ModalRoute.of(context)?.isCurrent != true) return;
    final route = AppScope.navigationControllerOf(context).currentRoute;
    final binding = AppScope.appControllerOf(
      context,
    ).catalogView.bindingGeneration;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          ModalRoute.of(context)?.isCurrent != true ||
          _activationFailure?.value != failure ||
          AppScope.appControllerOf(context).catalogView.bindingGeneration !=
              binding ||
          !identical(
            AppScope.navigationControllerOf(context).currentRoute,
            route,
          )) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            failure == ItemActivationFailure.notFound
                ? 'This item is no longer available. Refresh the playlist.'
                : 'Could not open this item. Please try again.',
          ),
        ),
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  final FocusNode _sortFocus = FocusNode(debugLabel: 'Catalog sort');
  final FocusNode _wideSortFocus = FocusNode(
    debugLabel: 'Catalog sort heading',
  );
  final List<GlobalKey> _railLabelKeys = List.generate(6, (_) => GlobalKey());
  final FocusScopeNode _contentFocusScope = FocusScopeNode(
    debugLabel: 'App page content',
    traversalEdgeBehavior: TraversalEdgeBehavior.parentScope,
    directionalTraversalEdgeBehavior: TraversalEdgeBehavior.parentScope,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    FocusManager.instance.addListener(_scheduleFocusCheck);
  }

  void _scheduleFocusCheck() {
    if (!mounted || _focusCheckScheduled) return;
    _focusCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusCheckScheduled = false;
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (Navigator.of(context, rootNavigator: true).canPop()) return;
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
      final navigation = AppScope.navigationControllerOf(context);
      if (ModalRoute.of(context)?.settings.arguments !=
          navigation.currentRoute) {
        return;
      }
      final requestedIndex = navigation.requestedRailFocusIndex;
      if (requestedIndex != null && !widget.fullscreen) {
        if (ModalRoute.of(context)?.animation?.status !=
            AnimationStatus.completed) {
          _scheduleFocusCheck();
          return;
        }
        final labelContext = _railLabelKeys[requestedIndex].currentContext;
        if (labelContext != null) {
          navigation.requestedRailFocusIndex = null;
          Focus.of(labelContext).requestFocus();
          return;
        }
      }
      final focused = FocusManager.instance.primaryFocus;
      if (focused == null || focused is FocusScopeNode) {
        _pageFocusScope.nextFocus();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _scheduleFocusCheck();
  }

  @override
  void dispose() {
    _activationFailure?.removeListener(_showActivationFailure);
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance.removeListener(_scheduleFocusCheck);
    _pageFocusScope.dispose();
    _sortFocus.dispose();
    _wideSortFocus.dispose();
    _contentFocusScope.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _scheduleFocusCheck();
    final controller = AppScope.appControllerOf(context);
    final navigation = AppScope.navigationControllerOf(context);
    return ListenableBuilder(
      listenable: Listenable.merge([
        navigation,
        AppScope.preferencesControllerOf(context),
        AppScope.playlistsControllerOf(context),
      ]),
      builder: (context, _) => LayoutBuilder(
        builder: (context, constraints) {
          final desktop =
              AppEnvironment.maybeOf(context)?.primaryInput ==
              PrimaryInput.pointer;
          final compact =
              !desktop &&
              (constraints.maxWidth < AppTokens.compactBreakpoint ||
                  constraints.maxHeight <
                      AppTokens.compactNavigationFallbackHeight);
          final extendedRail =
              !compact && constraints.maxWidth >= AppTokens.expandedBreakpoint;
          return _buildScaffold(
            context,
            controller,
            compact: compact,
            extendedRail: extendedRail,
            desktop: desktop,
          );
        },
      ),
    );
  }

  Widget _buildPlaylistWarning(BuildContext context, AppController controller) {
    final playlists = AppScope.playlistsControllerOf(context);
    final id = playlists.activePlaylistId;
    if (id == null) return const SizedBox.shrink();
    final issue = playlists.issueForPlaylist(id);
    if (issue == null) return const SizedBox.shrink();
    return Semantics(
      liveRegion: true,
      child: Container(
        key: const ValueKey('active-playlist-warning'),
        width: double.infinity,
        color: Theme.of(context).colorScheme.errorContainer,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Text(
              '${issue.title}: ${issue.message}',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onErrorContainer,
              ),
            ),
            TextButton(
              onPressed: playlists.refreshingPlaylistId != null
                  ? null
                  : () => unawaited(playlists.refreshPlaylist(id)),
              child: const Text('Retry playlist'),
            ),
            TextButton(
              onPressed: controller.openSettings,
              child: const Text('Playlist settings'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildScaffold(
    BuildContext context,
    AppController controller, {
    required bool compact,
    required bool extendedRail,
    required bool desktop,
  }) {
    final theme = Theme.of(context);
    return FocusScope(
      node: _pageFocusScope,
      child: FocusTraversalGroup(
        child: Scaffold(
          appBar: desktop && !widget.fullscreen
              ? PreferredSize(
                  preferredSize: const Size.fromHeight(72),
                  child: _buildTopNavigation(context, controller),
                )
              : compact && !widget.fullscreen
              ? AppBar(
                  automaticallyImplyLeading: false,
                  leading: widget.showBack
                      ? IconButton(
                          tooltip: 'Back',
                          onPressed: controller.goBack,
                          icon: const Icon(Icons.arrow_back),
                        )
                      : null,
                  title: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.title == null) ...[
                        Image.asset(
                          'images/bubo-owl.png',
                          width: 32,
                          height: 32,
                          cacheWidth: 96,
                          fit: BoxFit.contain,
                          excludeFromSemantics: true,
                        ),
                        const SizedBox(width: 8),
                      ],
                      Flexible(
                        child: Text(
                          widget.title ?? 'Bubo IPTV Player',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  actions: [
                    FocusTraversalGroup(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_catalogSortKind(context) != null)
                            _buildCatalogSort(context, heading: false),
                          if (_supportsViewToggle(context))
                            _buildViewToggle(context),
                          IconButton(
                            tooltip: 'Search',
                            onPressed: controller.openSearch,
                            icon: const Icon(Icons.search),
                          ),
                          IconButton(
                            tooltip: 'Settings',
                            onPressed: controller.openSettings,
                            icon: const Icon(Icons.settings),
                          ),
                        ],
                      ),
                    ),
                  ],
                )
              : null,
          body: DecoratedBox(
            decoration: BoxDecoration(
              gradient: widget.fullscreen
                  ? null
                  : AppTheme.backgroundGradient(theme.colorScheme),
            ),
            child: SafeArea(
              top: !widget.fullscreen,
              bottom: !widget.fullscreen,
              child: Row(
                children: [
                  Offstage(
                    offstage: desktop || compact || widget.fullscreen,
                    child: desktop
                        ? const SizedBox.shrink()
                        : Shortcuts(
                            shortcuts: const {
                              SingleActivator(LogicalKeyboardKey.arrowRight):
                                  _FocusPageContentIntent(),
                            },
                            child: Actions(
                              actions: _focusContentActions(),
                              child: ExcludeFocus(
                                excluding: widget.fullscreen,
                                child: _buildNavigationRail(
                                  context,
                                  controller,
                                  extended: extendedRail,
                                ),
                              ),
                            ),
                          ),
                  ),
                  Offstage(
                    offstage: desktop || compact || widget.fullscreen,
                    child: const VerticalDivider(width: 1),
                  ),
                  Expanded(
                    child: Column(
                      children: [
                        if (!widget.fullscreen)
                          _buildPlaylistWarning(context, controller),
                        Offstage(
                          offstage:
                              widget.fullscreen ||
                              compact ||
                              (!widget.showBack &&
                                  widget.title == null &&
                                  !_supportsViewToggle(context)),
                          child: ExcludeFocus(
                            excluding: widget.fullscreen,
                            child: _buildPageHeading(
                              context,
                              controller,
                              theme,
                            ),
                          ),
                        ),
                        Expanded(
                          child: FocusScope(
                            node: _contentFocusScope,
                            child: FocusTraversalGroup(child: widget.child),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          bottomNavigationBar: compact && !widget.fullscreen
              ? FocusTraversalGroup(
                  child: Shortcuts(
                    shortcuts: const {
                      SingleActivator(LogicalKeyboardKey.arrowUp):
                          _FocusPageContentIntent(),
                    },
                    child: Actions(
                      actions: _focusContentActions(),
                      child: NavigationBar(
                        selectedIndex: _compactSelectedIndex(controller),
                        onDestinationSelected: (index) =>
                            _openCompactDestination(controller, index),
                        destinations: const [
                          NavigationDestination(
                            icon: Icon(Icons.home_outlined),
                            selectedIcon: Icon(Icons.home),
                            label: 'Home',
                          ),
                          NavigationDestination(
                            icon: Icon(Icons.live_tv_outlined),
                            selectedIcon: Icon(Icons.live_tv),
                            label: 'Live',
                          ),
                          NavigationDestination(
                            icon: Icon(Icons.movie_outlined),
                            selectedIcon: Icon(Icons.movie),
                            label: 'Movies',
                          ),
                          NavigationDestination(
                            icon: Icon(Icons.tv_outlined),
                            selectedIcon: Icon(Icons.tv),
                            label: 'Series',
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              : null,
        ),
      ),
    );
  }

  Map<Type, Action<Intent>> _focusContentActions() => {
    _FocusPageContentIntent: CallbackAction<_FocusPageContentIntent>(
      onInvoke: (_) {
        _focusPageContent();
        return null;
      },
    ),
  };

  bool _supportsViewToggle(BuildContext context) {
    if (!widget.showViewToggle) return false;
    final route = AppScope.navigationControllerOf(context).currentRoute;
    return route is HomeRoute ||
        route is CatalogRoute ||
        route is SeriesRoute ||
        route is SeriesDetailsRoute ||
        route is SeasonsRoute ||
        route is EpisodesRoute;
  }

  Widget _buildViewToggle(BuildContext context) {
    final preferences = AppScope.preferencesControllerOf(context);
    final isLive = switch (AppScope.navigationControllerOf(
      context,
    ).currentRoute) {
      CatalogRoute(kind: CatalogItemKind.live) => true,
      _ => false,
    };
    final listView = isLive
        ? preferences.liveUseListView
        : preferences.useListView;
    return IconButton(
      tooltip: listView ? 'Show card view' : 'Show list view',
      isSelected: listView,
      onPressed: () => isLive
          ? preferences.setLiveUseListView(!listView)
          : preferences.setUseListView(!listView),
      icon: Icon(
        listView ? Icons.grid_view_outlined : Icons.view_list_outlined,
      ),
    );
  }

  CatalogGroupKind? _catalogSortKind(BuildContext context) {
    final route = AppScope.navigationControllerOf(context).currentRoute;
    return switch (route) {
      CatalogRoute(kind: CatalogItemKind.live) => CatalogGroupKind.live,
      CatalogRoute(kind: CatalogItemKind.movie) => CatalogGroupKind.movie,
      SeriesRoute() => CatalogGroupKind.series,
      _ => null,
    };
  }

  Widget _buildCatalogSort(BuildContext context, {required bool heading}) {
    final view = AppScope.appControllerOf(context).catalogView;
    final kind = _catalogSortKind(context)!;
    final focus = heading ? _wideSortFocus : _sortFocus;
    return ListenableBuilder(
      listenable: view,
      builder: (context, _) {
        if (view.recentGroupSelected) {
          return const Tooltip(
            message: 'Recent: newest watched first',
            child: Padding(
              padding: EdgeInsets.all(12),
              child: Icon(Icons.history),
            ),
          );
        }
        final alphabetical = view.sortFor(kind) == CatalogSort.title;
        final label = alphabetical ? 'Alphabetical (A-Z)' : 'Playlist order';
        final nextSort = alphabetical
            ? CatalogSort.playlistOrder
            : CatalogSort.title;
        final action = alphabetical
            ? 'Use playlist order'
            : 'Sort alphabetically (A-Z)';
        return IconButton(
          focusNode: focus,
          tooltip: '$label: $action',
          isSelected: alphabetical,
          onPressed: view.playlistId == null
              ? null
              : () => unawaited(view.setCatalogSort(kind, nextSort)),
          icon: Icon(
            alphabetical ? Icons.sort_by_alpha : Icons.format_list_numbered,
          ),
        );
      },
    );
  }

  void _focusPageContent() {
    final remembered = _contentFocusScope.focusedChild;
    if (remembered != null && remembered.canRequestFocus) {
      remembered.requestFocus();
      return;
    }
    final firstFocusable = _contentFocusScope.traversalDescendants
        .where((node) => node.canRequestFocus && !node.skipTraversal)
        .firstOrNull;
    firstFocusable?.requestFocus();
  }

  Widget _buildNavigationRail(
    BuildContext context,
    AppController controller, {
    required bool extended,
  }) {
    final navigation = AppScope.navigationControllerOf(context);
    final remoteScale = AppEnvironment.maybeOf(context)?.remoteUiScale ?? 1.0;
    final selectedIndex = navigation.currentRoute is SettingsRoute
        ? 5
        : switch (controller.activeNavItem) {
            PrimaryNavItem.home => 0,
            PrimaryNavItem.liveTv => 1,
            PrimaryNavItem.movies => 2,
            PrimaryNavItem.series => 3,
            PrimaryNavItem.search => 4,
          };
    return NavigationRail(
      extended: extended,
      minWidth: 72.0 * remoteScale,
      minExtendedWidth: 190.0 * remoteScale,
      labelType: extended ? null : NavigationRailLabelType.selected,
      leading: extended
          ? Padding(
              padding: EdgeInsets.symmetric(vertical: 16.0 * remoteScale),
              child: SizedBox(
                width: 166 * remoteScale,
                child: Column(
                  children: [
                    Text(
                      'Bubo',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      'IPTV Player',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ],
                ),
              ),
            )
          : const SizedBox(height: 16),
      selectedIndex: selectedIndex,
      onDestinationSelected: (index) {
        navigation.requestedRailFocusIndex = index;
        _openRailDestination(controller, index);
        _scheduleFocusCheck();
      },
      destinations: [
        NavigationRailDestination(
          icon: Icon(Icons.home_outlined, size: 24 * remoteScale),
          selectedIcon: Icon(Icons.home, size: 24 * remoteScale),
          label: Text(
            'Home',
            key: _railLabelKeys[0],
            style: Theme.of(context).textTheme.labelLarge,
          ),
        ),
        NavigationRailDestination(
          icon: Icon(Icons.live_tv_outlined, size: 24 * remoteScale),
          selectedIcon: Icon(Icons.live_tv, size: 24 * remoteScale),
          label: Text(
            'Live',
            key: _railLabelKeys[1],
            style: Theme.of(context).textTheme.labelLarge,
          ),
        ),
        NavigationRailDestination(
          icon: Icon(Icons.movie_outlined, size: 24 * remoteScale),
          selectedIcon: Icon(Icons.movie, size: 24 * remoteScale),
          label: Text(
            'Movies',
            key: _railLabelKeys[2],
            style: Theme.of(context).textTheme.labelLarge,
          ),
        ),
        NavigationRailDestination(
          icon: Icon(Icons.tv_outlined, size: 24 * remoteScale),
          selectedIcon: Icon(Icons.tv, size: 24 * remoteScale),
          label: Text(
            'Series',
            key: _railLabelKeys[3],
            style: Theme.of(context).textTheme.labelLarge,
          ),
        ),
        NavigationRailDestination(
          icon: Icon(Icons.search, size: 24 * remoteScale),
          label: Text(
            'Search',
            key: _railLabelKeys[4],
            style: Theme.of(context).textTheme.labelLarge,
          ),
        ),
        NavigationRailDestination(
          icon: Icon(Icons.settings_outlined, size: 24 * remoteScale),
          selectedIcon: Icon(Icons.settings, size: 24 * remoteScale),
          label: Text(
            'Settings',
            key: _railLabelKeys[5],
            style: Theme.of(context).textTheme.labelLarge,
          ),
        ),
      ],
    );
  }

  Widget _buildTopNavigation(BuildContext context, AppController controller) {
    final navigation = AppScope.navigationControllerOf(context);
    final selected = navigation.currentRoute is SettingsRoute
        ? 5
        : switch (controller.activeNavItem) {
            PrimaryNavItem.home => 0,
            PrimaryNavItem.liveTv => 1,
            PrimaryNavItem.movies => 2,
            PrimaryNavItem.series => 3,
            PrimaryNavItem.search => 4,
          };
    const labels = ['Home', 'Live', 'Movies', 'Series', 'Search', 'Settings'];
    const icons = [
      Icons.home_outlined,
      Icons.live_tv_outlined,
      Icons.movie_outlined,
      Icons.tv_outlined,
      Icons.search,
      Icons.settings_outlined,
    ];
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface,
      child: SafeArea(
        bottom: false,
        child: Container(
          height: 72,
          decoration: BoxDecoration(
            gradient: AppTheme.backgroundGradient(scheme),
            border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 1100;
              final showName =
                  wide && MediaQuery.textScalerOf(context).scale(16) <= 24;
              final brandWidth = showName ? 220.0 : 64.0;
              return Row(
                children: [
                  SizedBox(
                    width: brandWidth,
                    child: Semantics(
                      label: 'Bubo IPTV Player',
                      image: true,
                      child: ExcludeSemantics(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Image.asset(
                                  'images/bubo-owl.png',
                                  width: 48,
                                  height: 48,
                                  cacheWidth: 144,
                                  fit: BoxFit.contain,
                                ),
                              ),
                              if (showName) ...[
                                const SizedBox(width: 10),
                                Flexible(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Bubo',
                                        maxLines: 1,
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleLarge
                                            ?.copyWith(
                                              fontWeight: FontWeight.w700,
                                              letterSpacing: 0.6,
                                            ),
                                      ),
                                      Text(
                                        'IPTV Player',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelSmall
                                            ?.copyWith(
                                              color: scheme.onSurfaceVariant,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, menu) => SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(minWidth: menu.maxWidth),
                          child: Row(
                            key: const ValueKey('desktop-top-menu'),
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              for (
                                var index = 0;
                                index < labels.length;
                                index++
                              )
                                Semantics(
                                  selected: selected == index,
                                  child: TextButton.icon(
                                    onPressed: () {
                                      navigation.requestedRailFocusIndex =
                                          index;
                                      _openRailDestination(controller, index);
                                      _scheduleFocusCheck();
                                    },
                                    icon: Icon(icons[index]),
                                    label: Text(
                                      labels[index],
                                      key: _railLabelKeys[index],
                                    ),
                                    style: selected == index
                                        ? TextButton.styleFrom(
                                            backgroundColor:
                                                scheme.secondaryContainer,
                                            foregroundColor:
                                                scheme.onSecondaryContainer,
                                          )
                                        : null,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (wide) SizedBox(width: brandWidth),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildPageHeading(
    BuildContext context,
    AppController controller,
    ThemeData theme,
  ) => FocusTraversalGroup(
    child: Padding(
      padding: AppTokens.shellTitlePaddingFor(MediaQuery.sizeOf(context).width),
      child: Row(
        children: [
          if (widget.showBack)
            TextButton.icon(
              onPressed: controller.goBack,
              icon: const Icon(Icons.arrow_back),
              label: const Text('Back'),
            ),
          if (widget.title != null) ...[
            if (widget.showBack) const SizedBox(width: 12),
            Expanded(
              child: Text(
                widget.title!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
          if (widget.title == null) const Spacer(),
          if (_catalogSortKind(context) != null)
            _buildCatalogSort(context, heading: true),
          if (_supportsViewToggle(context)) _buildViewToggle(context),
        ],
      ),
    ),
  );

  int _compactSelectedIndex(AppController controller) =>
      switch (controller.activeNavItem) {
        PrimaryNavItem.home || PrimaryNavItem.search => 0,
        PrimaryNavItem.liveTv => 1,
        PrimaryNavItem.movies => 2,
        PrimaryNavItem.series => 3,
      };

  void _openCompactDestination(AppController controller, int index) {
    switch (index) {
      case 0:
        controller.openHome();
      case 1:
        controller.openLiveTv();
      case 2:
        controller.openMovies();
      case 3:
        controller.openSeries();
    }
  }

  void _openRailDestination(AppController controller, int index) {
    switch (index) {
      case 0:
        controller.openHome();
      case 1:
        controller.openLiveTv();
      case 2:
        controller.openMovies();
      case 3:
        controller.openSeries();
      case 4:
        controller.openSearch();
      case 5:
        controller.openSettings();
    }
  }
}

final class _FocusPageContentIntent extends Intent {
  const _FocusPageContentIntent();
}
