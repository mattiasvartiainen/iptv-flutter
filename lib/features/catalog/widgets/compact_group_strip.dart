import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../services/catalog/catalog_query.dart';
import '../../../state/catalog_view_state.dart';

class CompactGroupStrip extends StatelessWidget {
  const CompactGroupStrip({super.key, required this.view});

  final CatalogViewState view;

  @override
  Widget build(BuildContext context) {
    if (view.groupsFailure != null ||
        (view.isLoadingGroups && view.browseGroups.isEmpty)) {
      return const SizedBox.shrink();
    }

    final height = math.max(
      48.0,
      MediaQuery.textScalerOf(context).scale(20) + 28,
    );
    return SizedBox(
      height: height,
      child: FocusTraversalGroup(
        child: ListView.builder(
          scrollDirection: Axis.horizontal,
          itemCount:
              view.browseGroups.length +
              2 +
              (view.browseGroupKind == CatalogGroupKind.movie &&
                      view.canContinueWatching
                  ? 1
                  : 0),
          itemBuilder: (context, index) {
            final favorite = index == 0;
            final showContinue =
                view.browseGroupKind == CatalogGroupKind.movie &&
                view.canContinueWatching;
            final continuing = showContinue && index == 1;
            final fixedCount = showContinue ? 3 : 2;
            final group = index < fixedCount
                ? null
                : view.browseGroups[index - fixedCount];
            final selected = favorite
                ? view.favoriteGroupSelected
                : continuing
                ? view.continueWatchingSelected
                : !view.favoriteGroupSelected &&
                      !view.continueWatchingSelected &&
                      !view.awaitingGroupSelection &&
                      group?.id == view.selectedGroupId;
            final label = favorite
                ? 'Favourites'
                : continuing
                ? 'Continue Watching'
                : group?.title ?? 'All groups';
            return Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 220),
                  child: ChoiceChip(
                    avatar: favorite
                        ? const Icon(Icons.favorite_border, size: 18)
                        : null,
                    label: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    selected: selected,
                    onSelected: (_) {
                      if (favorite) {
                        unawaited(view.selectFavorites());
                      } else if (continuing) {
                        unawaited(view.selectContinueWatching());
                      } else {
                        unawaited(view.selectBrowseGroup(group?.id));
                      }
                    },
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
