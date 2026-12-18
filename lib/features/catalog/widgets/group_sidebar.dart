import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../platform/app_environment.dart';
import '../../../platform/platform_capabilities.dart';
import '../../../services/catalog/catalog_query.dart';
import '../../../state/catalog_view_state.dart';
import '../../../ui/theme/app_tokens.dart';
import '../../../ui/widgets/app_scope.dart';
import '../../../ui/widgets/state_views.dart';
import 'compact_group_strip.dart';

class GroupSidebarLayout extends StatefulWidget {
  const GroupSidebarLayout({
    super.key,
    required this.kind,
    required this.collection,
    required this.seriesCollection,
    required this.child,
    this.compact = false,
    this.hideSidebar = false,
  });

  final CatalogGroupKind kind;
  final PagedCollection<CatalogItemSummary>? collection;
  final PagedCollection<SeriesSummary>? seriesCollection;
  final Widget child;
  final bool compact;
  final bool hideSidebar;

  static const double _sidebarBreakpoint = 1050;
  static const double _sidebarWidth = 250;

  @override
  State<GroupSidebarLayout> createState() => _GroupSidebarLayoutState();
}

class _GroupSidebarLayoutState extends State<GroupSidebarLayout> {
  final _contentKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final view = AppScope.appControllerOf(context).catalogView;
    final remoteScale = AppEnvironment.maybeOf(context)?.remoteUiScale ?? 1.0;
    final pointer =
        AppEnvironment.maybeOf(context)?.primaryInput == PrimaryInput.pointer;
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!pointer &&
            (widget.compact ||
                constraints.maxWidth < GroupSidebarLayout._sidebarBreakpoint)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListenableBuilder(
                listenable: view,
                builder: (context, _) => _CompactGroupSelector(view: view),
              ),
              if (!widget.compact &&
                  constraints.maxWidth < AppTokens.compactBreakpoint)
                ListenableBuilder(
                  listenable: view,
                  builder: (context, _) =>
                      CompactGroupStrip(key: ValueKey(widget.kind), view: view),
                ),
              Expanded(
                child: FocusTraversalGroup(
                  key: _contentKey,
                  child: widget.child,
                ),
              ),
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Offstage(
              offstage: widget.hideSidebar,
              child: ExcludeFocus(
                excluding: widget.hideSidebar,
                child: FocusTraversalGroup(
                  child: Container(
                    key: const ValueKey('catalog-groups-panel'),
                    width: pointer
                        ? (constraints.maxWidth * 0.2).clamp(150.0, 220.0)
                        : GroupSidebarLayout._sidebarWidth * remoteScale,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          scheme.surfaceContainerLow,
                          scheme.surfaceContainer,
                        ],
                      ),
                      borderRadius: BorderRadius.circular(
                        AppTokens.panelRadius,
                      ),
                      border: Border.all(color: scheme.outlineVariant),
                    ),
                    child: Material(
                      type: MaterialType.transparency,
                      child: ListenableBuilder(
                        listenable: Listenable.merge([
                          view,
                          ?widget.collection,
                          ?widget.seriesCollection,
                        ]),
                        builder: (context, _) => _GroupFilterMenu(
                          kind: widget.kind,
                          groups: view.browseGroups,
                          selectedGroupId: view.selectedGroupId,
                          favoriteGroupSelected: view.favoriteGroupSelected,
                          continueWatchingSelected:
                              view.continueWatchingSelected,
                          recentGroupSelected: view.recentGroupSelected,
                          showRecent: view.canShowRecent,
                          showContinueWatching:
                              widget.kind == CatalogGroupKind.movie &&
                              view.canContinueWatching,
                          awaitingGroupSelection: view.awaitingGroupSelection,
                          loading: view.isLoadingGroups,
                          error: view.groupsFailure,
                          totalItems:
                              widget.collection?.total ??
                              widget.seriesCollection?.total ??
                              0,
                          onSelected: view.selectBrowseGroup,
                          onFavoritesSelected: view.selectFavorites,
                          onContinueWatchingSelected:
                              view.selectContinueWatching,
                          onRecentSelected: view.selectRecent,
                          onRetry: () => unawaited(view.retryBrowseGroups()),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            SizedBox(width: widget.hideSidebar ? 0 : 24),
            Expanded(
              child: FocusTraversalGroup(key: _contentKey, child: widget.child),
            ),
          ],
        );
      },
    );
  }
}

class _CompactGroupSelector extends StatefulWidget {
  const _CompactGroupSelector({required this.view});

  final CatalogViewState view;

  @override
  State<_CompactGroupSelector> createState() => _CompactGroupSelectorState();
}

class _CompactGroupSelectorState extends State<_CompactGroupSelector> {
  final _focus = FocusNode(debugLabel: 'Catalog group selector');
  final _firstGroupFocus = FocusNode(debugLabel: 'First catalog group');
  bool _expanded = false;

  @override
  void dispose() {
    _focus.dispose();
    _firstGroupFocus.dispose();
    super.dispose();
  }

  void _toggleExpanded() {
    final expanding = !_expanded;
    setState(() => _expanded = expanding);
    if (expanding) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _expanded) _firstGroupFocus.requestFocus();
      });
    } else {
      _focus.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final view = widget.view;
    final remoteScale = AppEnvironment.maybeOf(context)?.remoteUiScale ?? 1.0;
    final error = view.groupsFailure;
    if (error != null) {
      return TextButton.icon(
        focusNode: _focus,
        onPressed: () => unawaited(view.retryBrowseGroups()),
        icon: const Icon(Icons.refresh),
        label: Text(catalogFailureMessage(error)),
      );
    }
    if (view.isLoadingGroups && view.browseGroups.isEmpty) {
      return const LinearProgressIndicator(minHeight: 2);
    }
    final selected = view.browseGroups
        .where((group) => group.id == view.selectedGroupId)
        .firstOrNull;
    final height = MediaQuery.sizeOf(context).height;
    return PopScope<Object?>(
      canPop: !_expanded,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _expanded) {
          setState(() => _expanded = false);
          _focus.requestFocus();
        }
      },
      child: Focus(
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent &&
              (event.logicalKey == LogicalKeyboardKey.escape ||
                  event.logicalKey == LogicalKeyboardKey.goBack ||
                  event.logicalKey == LogicalKeyboardKey.browserBack) &&
              _expanded) {
            setState(() => _expanded = false);
            _focus.requestFocus();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                focusNode: _focus,
                onPressed: _toggleExpanded,
                icon: Icon(
                  _expanded
                      ? Icons.close
                      : view.favoriteGroupSelected
                      ? Icons.favorite_border
                      : Icons.filter_list,
                  size: 24 * remoteScale,
                ),
                label: Text(
                  'Groups: ${view.recentGroupSelected
                      ? 'Recent'
                      : view.continueWatchingSelected
                      ? 'Continue Watching'
                      : view.favoriteGroupSelected
                      ? 'Favourites'
                      : selected?.title ?? (view.awaitingGroupSelection ? 'Choose a group' : 'All groups')}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            if (_expanded) ...[
              const SizedBox(height: 8),
              Text(
                'Choose group',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: (height * 0.38).clamp(160.0, 360.0),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: Theme.of(context).colorScheme.outline,
                    ),
                    borderRadius: BorderRadius.circular(AppTokens.cardRadius),
                  ),
                  child: ListView.builder(
                    key: const ValueKey('compact-group-options'),
                    itemCount:
                        view.browseGroups.length +
                        2 +
                        (view.canShowRecent ? 1 : 0) +
                        (view.browseGroupKind == CatalogGroupKind.movie &&
                                view.canContinueWatching
                            ? 1
                            : 0),
                    itemBuilder: (context, index) {
                      final isFavorite = index == 0;
                      final showContinue =
                          view.browseGroupKind == CatalogGroupKind.movie &&
                          view.canContinueWatching;
                      final isContinue = showContinue && index == 1;
                      final recentIndex = showContinue ? 2 : 1;
                      final isRecent =
                          view.canShowRecent && index == recentIndex;
                      final fixedCount =
                          recentIndex + 1 + (view.canShowRecent ? 1 : 0);
                      final group = index < fixedCount
                          ? null
                          : view.browseGroups[index - fixedCount];
                      return ListTile(
                        focusNode: index == 0 ? _firstGroupFocus : null,
                        leading: isFavorite
                            ? const Icon(Icons.favorite_border)
                            : null,
                        selected: isFavorite
                            ? view.favoriteGroupSelected
                            : isContinue
                            ? view.continueWatchingSelected
                            : isRecent
                            ? view.recentGroupSelected
                            : !view.favoriteGroupSelected &&
                                  !view.continueWatchingSelected &&
                                  !view.recentGroupSelected &&
                                  group?.id == view.selectedGroupId &&
                                  !view.awaitingGroupSelection,
                        title: Text(
                          isFavorite
                              ? 'Favourites'
                              : isContinue
                              ? 'Continue Watching'
                              : isRecent
                              ? 'Recent'
                              : group?.title ?? 'All groups',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodyLarge,
                        ),
                        onTap: () {
                          setState(() => _expanded = false);
                          if (isFavorite) {
                            unawaited(view.selectFavorites());
                          } else if (isContinue) {
                            unawaited(view.selectContinueWatching());
                          } else if (isRecent) {
                            unawaited(view.selectRecent());
                          } else {
                            unawaited(view.selectBrowseGroup(group?.id));
                          }
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted) _focus.requestFocus();
                          });
                        },
                      );
                    },
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _GroupFilterMenu extends StatelessWidget {
  const _GroupFilterMenu({
    required this.kind,
    required this.groups,
    required this.selectedGroupId,
    required this.favoriteGroupSelected,
    required this.continueWatchingSelected,
    required this.showContinueWatching,
    required this.recentGroupSelected,
    required this.showRecent,
    required this.awaitingGroupSelection,
    required this.loading,
    required this.error,
    required this.totalItems,
    required this.onSelected,
    required this.onFavoritesSelected,
    required this.onContinueWatchingSelected,
    required this.onRecentSelected,
    required this.onRetry,
  });

  final CatalogGroupKind kind;
  final List<GroupSummary> groups;
  final int? selectedGroupId;
  final bool favoriteGroupSelected;
  final bool continueWatchingSelected;
  final bool showContinueWatching;
  final bool recentGroupSelected;
  final bool showRecent;
  final bool awaitingGroupSelection;
  final bool loading;
  final CatalogFailure? error;
  final int totalItems;
  final ValueChanged<int?> onSelected;
  final VoidCallback onFavoritesSelected;
  final VoidCallback onContinueWatchingSelected;
  final VoidCallback onRecentSelected;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          child: Text(
            'GROUPS',
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        if (loading) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: error == null
              ? FocusTraversalGroup(
                  child: ListView.builder(
                    itemCount:
                        groups.length +
                        (showContinueWatching ? 3 : 2) +
                        (showRecent ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index == 0) {
                        return _GroupChoice(
                          label: 'Favourites',
                          icon: Icons.favorite_border,
                          count: favoriteGroupSelected ? totalItems : null,
                          selected: favoriteGroupSelected,
                          onTap: onFavoritesSelected,
                        );
                      }
                      if (showContinueWatching && index == 1) {
                        return _GroupChoice(
                          label: 'Continue Watching',
                          icon: Icons.play_circle_outline,
                          count: continueWatchingSelected ? totalItems : null,
                          selected: continueWatchingSelected,
                          onTap: onContinueWatchingSelected,
                        );
                      }
                      final recentIndex = showContinueWatching ? 2 : 1;
                      if (showRecent && index == recentIndex) {
                        return _GroupChoice(
                          label: 'Recent',
                          icon: Icons.history,
                          count: recentGroupSelected ? totalItems : null,
                          selected: recentGroupSelected,
                          onTap: onRecentSelected,
                        );
                      }
                      final allIndex = recentIndex + (showRecent ? 1 : 0);
                      if (index == allIndex) {
                        return _GroupChoice(
                          label: 'All groups',
                          count:
                              selectedGroupId == null &&
                                  !awaitingGroupSelection &&
                                  !favoriteGroupSelected &&
                                  !continueWatchingSelected &&
                                  !recentGroupSelected
                              ? totalItems
                              : null,
                          selected:
                              selectedGroupId == null &&
                              !awaitingGroupSelection &&
                              !favoriteGroupSelected &&
                              !continueWatchingSelected &&
                              !recentGroupSelected,
                          onTap: () => onSelected(null),
                        );
                      }
                      final group = groups[index - allIndex - 1];
                      return _GroupChoice(
                        label: group.title,
                        count: group.itemCount,
                        selected: selectedGroupId == group.id,
                        onTap: () => onSelected(group.id),
                      );
                    },
                  ),
                )
              : ErrorView(
                  message: catalogFailureMessage(error!),
                  onRetry: onRetry,
                ),
        ),
      ],
    );
  }
}

class _GroupChoice extends StatelessWidget {
  const _GroupChoice({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String label;
  final int? count;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => ListTile(
    selected: selected,
    leading: icon == null ? null : Icon(icon),
    title: Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.bodyLarge,
    ),
    trailing: count == null
        ? null
        : Text('$count', style: Theme.of(context).textTheme.labelMedium),
    onTap: onTap,
  );
}
