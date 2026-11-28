import '../../models/content_item.dart';
import '../../services/catalog/catalog_query.dart';
import '../../services/settings/settings_repository.dart';

sealed class AppRoute {
  const AppRoute();
}

final class HomeRoute extends AppRoute {
  const HomeRoute();
}

final class CatalogRoute extends AppRoute {
  const CatalogRoute(this.kind);

  final CatalogItemKind kind;
}

final class SeriesRoute extends AppRoute {
  const SeriesRoute();
}

final class SeasonsRoute extends AppRoute {
  const SeasonsRoute(this.series);

  final SeriesSummary series;
}

final class SeriesDetailsRoute extends AppRoute {
  const SeriesDetailsRoute(this.series);
  final SeriesSummary series;
}

final class EpisodesRoute extends AppRoute {
  const EpisodesRoute(this.series, this.season);

  final SeriesSummary series;
  final SeasonSummary season;
}

final class DetailsRoute extends AppRoute {
  const DetailsRoute(this.item);

  final ContentItem item;
}

final class PlayerRoute extends AppRoute {
  const PlayerRoute(this.item);

  final ContentItem item;
}

final class SearchRoute extends AppRoute {
  const SearchRoute();
}

final class SettingsRoute extends AppRoute {
  const SettingsRoute();
}

final class PlaylistEditorRoute extends AppRoute {
  const PlaylistEditorRoute({this.playlist});

  final ManagedPlaylist? playlist;
}

final class PlaylistPairingRoute extends AppRoute {
  const PlaylistPairingRoute();
}

final class PlayerTrackSelectionRoute extends AppRoute {
  const PlayerTrackSelectionRoute({required this.subtitle});

  final bool subtitle;
}
