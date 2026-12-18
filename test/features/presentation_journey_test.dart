import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/app/navigation/app_route.dart';
import 'package:iptv_flutter/models/content_item.dart';
import 'package:iptv_flutter/models/library_identity.dart';
import 'package:iptv_flutter/platform/platform_capabilities.dart';
import 'package:iptv_flutter/services/catalog/catalog_query.dart';
import 'package:iptv_flutter/services/catalog/catalog_query_service.dart';
import 'package:iptv_flutter/services/catalog/user_library_repository.dart';
import 'package:iptv_flutter/services/playback/playback_contract.dart';
import 'package:iptv_flutter/services/playback/playback_progress_foundation.dart';
import 'package:iptv_flutter/ui/widgets/media_tile.dart';
import 'package:material_ui/material_ui.dart';

import '../support/app_harness.dart';
import '../support/controlled_playback.dart';

const _movie = ContentItem(
  id: 'movie',
  title: 'The Very Long Provider Movie Title With [HD] And Extra Information',
  type: ContentType.vod,
  streamUrl: 'https://fixture.test/private-token/movie',
  group: 'Cinema',
);
const _episode = ContentItem(
  id: 'episode',
  title: 'Harbour Stories S01E01',
  type: ContentType.vod,
  streamUrl: 'https://fixture.test/private-token/series',
  group: 'Series',
);
const _live = ContentItem(
  id: 'live',
  title: 'SVT1 FHD SE [Provider Extra Long Channel Name]',
  type: ContentType.live,
  streamUrl: 'https://fixture.test/private-token/live',
  group: 'Sweden',
);
const _savedMovie = ContentItem(
  id: 'saved-movie',
  title: 'Saved movie',
  type: ContentType.vod,
  streamUrl: 'https://fixture.test/movie',
  group: 'Cinema',
  catalogPlaylistId: 'test-fixture-playlist',
  catalogItemKey: 10,
  isMovie: true,
);

void main() {
  testWidgets('unknown-duration progress can be removed', (tester) async {
    final library = _MovieLibrary(durationMs: null);
    final store = _MovieStore(library);
    final harness = await pumpIptvApp(
      tester,
      size: const Size(390, 844),
      userLibrary: library,
      progressCoordinator: PlaybackProgressCoordinator(store),
    );
    harness.controllers.app.navigationController.push(
      const DetailsRoute(_savedMovie),
    );
    await tester.pumpAndSettle();
    expect(find.text('In progress · 01:05'), findsOneWidget);
    await tester.tap(find.text('Remove from Continue Watching'));
    await tester.pumpAndSettle();
    expect(store.removed, isTrue);
    expect(library.progress, isNull);
  });

  testWidgets('movie progress removal failure can be retried', (tester) async {
    final library = _MovieLibrary();
    final store = _MovieStore(library)..failRemoval = true;
    final harness = await pumpIptvApp(
      tester,
      size: const Size(1280, 800),
      userLibrary: library,
      progressCoordinator: PlaybackProgressCoordinator(store),
    );
    harness.controllers.app.navigationController.push(
      const DetailsRoute(_savedMovie),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove from Continue Watching'));
    await tester.pumpAndSettle();
    expect(find.text('Could not remove movie progress. Retry'), findsOneWidget);
    expect(library.progress, isNotNull);
    await tester.tap(find.text('Could not remove movie progress. Retry'));
    await tester.pumpAndSettle();
    expect(library.progress, isNull);
  });

  testWidgets('movie list and Continue Watching open saved movie details', (
    tester,
  ) async {
    final library = _MovieLibrary();
    final store = _MovieStore(library);
    final harness = await pumpIptvApp(
      tester,
      size: const Size(1280, 800),
      capabilities: const PlatformCapabilities(
        primaryInput: PrimaryInput.pointer,
        hasHardwareBack: false,
        supportsHover: true,
      ),
      catalogQueryService: _MovieQueries(library),
      userLibrary: library,
      progressCoordinator: PlaybackProgressCoordinator(store),
    );
    harness.controllers.app.openMovies();
    await tester.pumpAndSettle();
    expect(find.text('In progress · Cinema'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Continue Watching')).dy,
      greaterThan(tester.getTopLeft(find.text('Favourites')).dy),
    );
    expect(
      tester.getTopLeft(find.text('Continue Watching')).dy,
      lessThan(tester.getTopLeft(find.text('All groups')).dy),
    );
    await tester.tap(find.text('Continue Watching'));
    await tester.pumpAndSettle();
    expect(find.text('Saved movie'), findsOneWidget);
    await tester.tap(find.text('Saved movie'));
    await tester.pumpAndSettle();
    expect(
      harness.controllers.app.navigationController.currentRoute,
      isA<DetailsRoute>(),
    );
    await tester.tap(find.text('Remove from Continue Watching'));
    await tester.pumpAndSettle();
    expect(store.removed, isTrue);
    expect(find.text('In progress · 01:05'), findsNothing);
  });

  testWidgets('remote can select Continue Watching in compact groups', (
    tester,
  ) async {
    final library = _MovieLibrary();
    final harness = await pumpIptvApp(
      tester,
      size: const Size(800, 700),
      capabilities: const PlatformCapabilities(
        primaryInput: PrimaryInput.remote,
        hasHardwareBack: true,
        supportsHover: false,
      ),
      catalogQueryService: _MovieQueries(library),
      userLibrary: library,
    );
    harness.controllers.app.openMovies();
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Groups:'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('Continue Watching')).dy,
      greaterThan(tester.getTopLeft(find.text('Favourites')).dy),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(
      harness.controllers.app.catalogView.continueWatchingSelected,
      isTrue,
    );
    expect(find.text('Saved movie'), findsOneWidget);
  });

  testWidgets('movie details offers keyboard resume and start over', (
    tester,
  ) async {
    final library = _MovieLibrary(positionMs: 97000);
    final store = _MovieStore(library);
    final playback = ControlledPlayback();
    final harness = await pumpIptvApp(
      tester,
      size: const Size(1280, 800),
      capabilities: const PlatformCapabilities(
        primaryInput: PrimaryInput.remote,
        hasHardwareBack: true,
        supportsHover: false,
      ),
      userLibrary: library,
      progressCoordinator: PlaybackProgressCoordinator(store),
      playbackAdapter: playback,
    );
    harness.controllers.app.navigationController.push(
      const DetailsRoute(_savedMovie),
    );
    await tester.pumpAndSettle();
    expect(find.text('In progress · 01:37'), findsOneWidget);
    final playFocus = tester
        .widget<ElevatedButton>(
          find.widgetWithText(ElevatedButton, 'Play selected stream'),
        )
        .focusNode!;
    for (var i = 0; i < 12 && !playFocus.hasFocus; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(playFocus.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Resume (01:37)'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(playback.calls, containsAllInOrder(['load:saved-movie', 'seek']));
    expect(playback.state.position, const Duration(seconds: 97));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(
      harness.controllers.app.navigationController.currentRoute,
      isA<DetailsRoute>(),
    );
    await tester.tap(find.text('Play selected stream'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start from beginning'));
    await tester.pumpAndSettle();
    expect(store.removed, isTrue);
    expect(playback.calls.where((call) => call == 'seek'), hasLength(1));
  });

  testWidgets('movie progress includes hours, minutes and seconds', (
    tester,
  ) async {
    final library = _MovieLibrary(positionMs: 5825000, durationMs: 7200000);
    final harness = await pumpIptvApp(
      tester,
      size: const Size(1280, 800),
      userLibrary: library,
      progressCoordinator: PlaybackProgressCoordinator(_MovieStore(library)),
    );
    harness.controllers.app.navigationController.push(
      const DetailsRoute(_savedMovie),
    );
    await tester.pumpAndSettle();
    expect(find.text('In progress · 1:37:05'), findsOneWidget);
    await tester.tap(find.text('Play selected stream'));
    await tester.pumpAndSettle();
    expect(find.text('Resume (1:37:05)'), findsOneWidget);
  });

  for (final (label, size) in [
    ('compact portrait', const Size(390, 844)),
    ('remote-first TV', const Size(1920, 1080)),
  ]) {
    testWidgets('live activation returns to its channel on $label', (
      tester,
    ) async {
      final playback = ControlledPlayback();
      final harness = await pumpIptvApp(
        tester,
        size: size,
        mediaQueryData: label == 'compact portrait'
            ? const MediaQueryData(
                padding: EdgeInsets.only(top: 24, bottom: 20),
                viewPadding: EdgeInsets.only(top: 24, bottom: 20),
                disableAnimations: true,
              )
            : null,
        capabilities: const PlatformCapabilities(
          primaryInput: PrimaryInput.remote,
          hasHardwareBack: true,
          supportsHover: false,
        ),
        catalogQueryService: InMemoryCatalogQueryService(
          'test-fixture-playlist',
          [_live],
        ),
        playbackAdapter: playback,
      );
      final app = harness.controllers.app;
      app.openLiveTv();
      await tester.pumpAndSettle();
      final tile = find.byKey(const ValueKey<String>('live'));
      if (label == 'compact portrait') {
        final media = MediaQuery.of(
          tester.element(find.byType(Scaffold).first),
        );
        expect(media.padding.top, 24);
        expect(media.disableAnimations, isTrue);
      }

      final focus = Focus.of(
        tester.element(
          find.descendant(of: tile, matching: find.text(_live.title)),
        ),
      );
      focus.requestFocus();
      await tester.pumpAndSettle();
      expect(playback.calls.where((call) => call.startsWith('load:')), isEmpty);
      expect(find.textContaining('private-token'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(app.navigationController.currentRoute, isA<PlayerRoute>());
      expect(playback.calls.where((call) => call == 'load:live'), hasLength(1));
      expect(find.textContaining('private-token'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(app.navigationController.currentRoute, isA<CatalogRoute>());
      expect(playback.state.status, PlaybackStatus.stopped);
      expect(focus.hasFocus, isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('search accepts text with a keyboard inset', (tester) async {
    final playback = ControlledPlayback();
    final harness = await pumpIptvApp(
      tester,
      size: const Size(390, 844),
      mediaQueryData: const MediaQueryData(
        viewInsets: EdgeInsets.only(bottom: 280),
      ),
      catalogQueryService: InMemoryCatalogQueryService(
        'test-fixture-playlist',
        [_live],
      ),
      playbackAdapter: playback,
    );
    harness.controllers.app.openSearch();
    await tester.pumpAndSettle();
    final field = find.byType(TextField);
    expect(
      MediaQuery.of(
        tester.element(find.byType(Scaffold).first),
      ).viewInsets.bottom,
      280,
    );
    await tester.enterText(field, 'SVT1');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text(_live.title), findsOneWidget);
    expect(playback.calls.where((call) => call.startsWith('load:')), isEmpty);
    expect(tester.takeException(), isNull);
  });

  for (final (label, size, scale) in [
    ('compact portrait', const Size(390, 844), 1.0),
    ('short landscape', const Size(800, 360), 2.0),
    ('medium', const Size(800, 1000), 1.0),
    ('expanded', const Size(1440, 900), 2.0),
    ('TV', const Size(1920, 1080), 1.0),
  ]) {
    testWidgets('movie playback and Back restore the catalog on $label', (
      tester,
    ) async {
      final playback = ControlledPlayback();
      final harness = await pumpIptvApp(
        tester,
        size: size,
        textScale: scale,
        capabilities: const PlatformCapabilities(
          primaryInput: PrimaryInput.remote,
          hasHardwareBack: true,
          supportsHover: false,
        ),
        catalogQueryService: InMemoryCatalogQueryService(
          'test-fixture-playlist',
          [_movie, _episode],
        ),
        playbackAdapter: playback,
      );
      final app = harness.controllers.app;
      app.openMovies();
      await tester.pumpAndSettle();
      expect(playback.calls.where((call) => call.startsWith('load:')), isEmpty);
      expect(find.textContaining('private-token'), findsNothing);
      final tile = find.byKey(const ValueKey<String>('movie'));
      final focus = tester
          .widget<FocusableActionDetector>(
            find
                .descendant(
                  of: tile,
                  matching: find.byType(FocusableActionDetector),
                )
                .first,
          )
          .focusNode!;
      focus.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(app.navigationController.currentRoute, isA<DetailsRoute>());
      expect(playback.calls.where((call) => call.startsWith('load:')), isEmpty);
      expect(find.textContaining('private-token'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(app.navigationController.currentRoute, isA<PlayerRoute>());
      expect(
        playback.calls.where((call) => call == 'load:movie'),
        hasLength(1),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(app.navigationController.currentRoute, isA<DetailsRoute>());
      expect(playback.state.status, PlaybackStatus.stopped);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(app.navigationController.currentRoute, isA<CatalogRoute>());
      expect(focus.hasFocus, isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'series episode playback returns to its inline season and focus',
    (tester) async {
      final playback = ControlledPlayback();
      final harness = await pumpIptvApp(
        tester,
        size: const Size(390, 844),
        catalogQueryService: InMemoryCatalogQueryService(
          'test-fixture-playlist',
          [_movie, _episode],
        ),
        playbackAdapter: playback,
      );
      final app = harness.controllers.app;
      app.openSeries();
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(MediaTile, 'Harbour Stories'));
      await tester.pumpAndSettle();
      expect(app.navigationController.currentRoute, isA<SeriesDetailsRoute>());
      await tester.ensureVisible(find.text('Season 1'));
      await tester.tap(find.text('Season 1'));
      await tester.pumpAndSettle();
      final tile = find.widgetWithText(MediaTile, _episode.title);
      await Scrollable.ensureVisible(tester.element(tile), alignment: 0.1);
      await tester.pumpAndSettle();
      tester.widget<MediaTile>(tile).focusNode!.requestFocus();
      await tester.pumpAndSettle();
      expect(find.textContaining('private-token'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(app.navigationController.currentRoute, isA<DetailsRoute>());
      expect(playback.calls.where((call) => call.startsWith('load:')), isEmpty);
      expect(find.textContaining('private-token'), findsNothing);
      await tester.tap(find.text('Play selected stream'));
      await tester.pumpAndSettle();
      expect(app.navigationController.currentRoute, isA<PlayerRoute>());
      expect(
        playback.calls.where((call) => call == 'load:episode'),
        hasLength(1),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(playback.state.status, PlaybackStatus.stopped);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(app.navigationController.currentRoute, isA<SeriesDetailsRoute>());
      expect(find.text('Episodes - Season 1'), findsOneWidget);
      expect(tester.widget<MediaTile>(tile).focusNode!.hasFocus, isTrue);
      expect(tester.takeException(), isNull);
    },
  );
}

class _MovieLibrary extends Fake implements UserLibraryRepository {
  _MovieLibrary({int? durationMs = 150000, int positionMs = 65000})
    : progress = CatalogPlaybackProgress(
        itemKey: 10,
        positionMs: positionMs,
        durationMs: durationMs,
        updatedAt: DateTime(2026),
      );
  CatalogPlaybackProgress? progress;

  @override
  Future<CatalogPlaybackProgress?> playbackProgress({
    required String playlistId,
    required int itemKey,
    String profileId = 'default',
  }) async => progress;
}

class _MovieStore implements PlaybackCheckpointStore, PlaybackCheckpointWriter {
  _MovieStore(this.library);
  final _MovieLibrary library;
  bool removed = false;
  bool failRemoval = false;

  @override
  PlaybackCheckpointWriter newSession() => this;

  @override
  Future<void> removeProgress(LibraryIdentity identity) async {
    if (failRemoval) {
      failRemoval = false;
      throw StateError('Storage unavailable');
    }
    removed = true;
    library.progress = null;
  }

  @override
  Future<void> write(PlaybackCheckpoint checkpoint) async {}
}

class _MovieQueries extends InMemoryCatalogQueryService
    implements MovieContinuityCatalog {
  _MovieQueries(this.library)
    : super('test-fixture-playlist', const [_savedMovie]);
  final _MovieLibrary library;

  CatalogPage<CatalogItemSummary> _decorate(
    CatalogPage<CatalogItemSummary> page,
  ) => CatalogPage(
    offset: page.offset,
    total: page.total,
    items: [
      for (final item in page.items)
        CatalogItemSummary(
          id: item.id,
          title: item.title,
          sortTitle: item.sortTitle,
          kind: item.kind,
          group: item.group,
          groupId: item.groupId,
          playlistId: item.playlistId,
          itemKey: item.itemKey,
          inProgress: library.progress != null,
        ),
    ],
  );

  @override
  Future<CatalogPage<CatalogItemSummary>> itemsInGroup(
    String playlistId,
    int groupId, {
    int offset = 0,
    int limit = kCatalogPageSize,
    CatalogSort sort = CatalogSort.title,
    bool excludeMarkedAdult = false,
  }) async => _decorate(
    await super.itemsInGroup(
      playlistId,
      groupId,
      offset: offset,
      limit: limit,
      sort: sort,
      excludeMarkedAdult: excludeMarkedAdult,
    ),
  );

  @override
  Future<CatalogPage<CatalogItemSummary>> continueWatchingMovies(
    String playlistId, {
    int offset = 0,
    int limit = kCatalogPageSize,
    bool excludeMarkedAdult = false,
  }) async {
    if (library.progress == null) return const CatalogPage.empty();
    return _decorate(
      await queryItems(
        CatalogQuery(
          playlistId: playlistId,
          kinds: const [CatalogItemKind.movie],
          offset: offset,
          limit: limit,
        ),
      ),
    );
  }
}
