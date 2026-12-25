import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/app/navigation/app_route.dart';
import 'package:iptv_flutter/models/content_item.dart';
import 'package:iptv_flutter/platform/app_environment.dart';
import 'package:iptv_flutter/platform/platform_capabilities.dart';
import 'package:iptv_flutter/services/catalog/catalog_query.dart';
import 'package:iptv_flutter/services/catalog/catalog_query_service.dart';
import 'package:iptv_flutter/services/catalog/m3u_parser.dart';
import 'package:iptv_flutter/services/catalog/user_library_repository.dart';
import 'package:iptv_flutter/services/epg/live_epg_repository.dart';
import 'package:iptv_flutter/services/metadata/movie_metadata.dart';
import 'package:iptv_flutter/services/metadata/series_metadata.dart';
import 'package:iptv_flutter/ui/theme/app_tokens.dart';
import 'package:iptv_flutter/ui/widgets/media_artwork.dart';
import 'package:iptv_flutter/ui/widgets/media_tile.dart';
import 'package:material_ui/material_ui.dart';

import '../support/app_harness.dart';
import '../support/catalog_fixtures.dart';
import '../support/controlled_playback.dart';
import '../support/visual_fixture_http.dart';

const _playlist = 'test-fixture-playlist';
const _channels = [
  ContentItem(
    id: 'first',
    title: 'SVT1 SD',
    type: ContentType.live,
    streamUrl: 'https://example.test/first',
    group: 'Sweden',
    logoUrl: 'https://example.test/svt1.png',
    metadata: {'tvg-id': 'svt1.se'},
    catalogPlaylistId: _playlist,
    catalogItemKey: 1,
  ),
  ContentItem(
    id: 'variant',
    title: 'SVT1 HD',
    type: ContentType.live,
    streamUrl: 'https://example.test/variant',
    group: 'Sweden',
    metadata: {'tvg-id': 'SVT1.SE'},
    catalogPlaylistId: _playlist,
    catalogItemKey: 2,
    sourceIndex: 1,
  ),
  ContentItem(
    id: 'blank-a',
    title: 'Unidentified A',
    type: ContentType.live,
    streamUrl: 'https://example.test/a',
    group: 'Sweden',
    sourceIndex: 2,
  ),
  ContentItem(
    id: 'blank-b',
    title: 'Unidentified B',
    type: ContentType.live,
    streamUrl: 'https://example.test/b',
    group: 'Sweden',
    sourceIndex: 3,
  ),
];

void main() {
  testWidgets('Home VOD previews follow selected groups and restore them', (
    tester,
  ) async {
    final items = const M3uParser().parse(firstGroupsPlaylistText);
    final queries = InMemoryCatalogQueryService(_playlist, items);
    final harness = await pumpIptvApp(
      tester,
      catalogQueryService: queries,
      size: const Size(1440, 1600),
    );
    final app = harness.controllers.app;
    final view = app.catalogView;
    app.openMovies();
    await tester.pumpAndSettle();
    await view.selectBrowseGroup(
      view.browseGroups.singleWhere((g) => g.title == 'Alpha Movies').id,
    );
    app.goBack();
    await tester.pumpAndSettle();
    expect(view.homeMovies.map((item) => item.title), ['A movie']);
    expect(view.homeMoviesGroupTitle, 'Alpha Movies');
    expect(find.text('A movie'), findsOneWidget);
    app.openSeries();
    await tester.pumpAndSettle();
    await view.selectBrowseGroup(
      view.browseGroups.singleWhere((g) => g.title == 'Alpha Series').id,
    );
    app.goBack();
    await tester.pumpAndSettle();
    expect(view.homeSeries.map((item) => item.title), ['A Show']);
    expect(view.homeSeriesGroupTitle, 'Alpha Series');
    expect(view.homeLiveGroup?.title, 'Sweden');

    await view.bind(service: queries, playlistId: _playlist);
    expect(view.homeMoviesGroupTitle, 'Alpha Movies');
    expect(view.homeSeriesGroupTitle, 'Alpha Series');
    expect(view.homeMovies.single.title, 'A movie');
    expect(view.homeSeries.single.title, 'A Show');

    await view.bind(
      service: InMemoryCatalogQueryService(
        _playlist,
        items.where((item) => !item.group.startsWith('Alpha')).toList(),
      ),
      playlistId: _playlist,
    );
    expect(view.homeMoviesGroupTitle, 'Zulu Movies');
    expect(view.homeSeriesGroupTitle, 'Zulu Series');
    expect(view.homeMovies.single.title, 'Z movie');
    expect(view.homeSeries.single.title, 'Z Show');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Home VOD previews follow All groups and Favourites', (
    tester,
  ) async {
    final items = const M3uParser().parse(firstGroupsPlaylistText);
    final harness = await pumpIptvApp(
      tester,
      size: const Size(390, 844),
      catalogQueryService: InMemoryCatalogQueryService(
        _playlist,
        items,
        favoriteItemIds: {
          for (final item in items)
            if (item.title == 'A movie' || item.title == 'A Show S01 E01')
              item.id,
        },
      ),
    );
    final app = harness.controllers.app;
    final view = app.catalogView;
    app.openMovies();
    await tester.pumpAndSettle();
    await view.selectBrowseGroup(null);
    expect(view.homeMoviesGroupTitle, 'All groups');
    expect(view.homeMovies.map((item) => item.title), ['A movie', 'Z movie']);
    await view.selectFavorites();
    expect(view.homeMoviesGroupTitle, 'Favourites');
    expect(view.homeMovies.map((item) => item.title), ['A movie']);
    app.openSeries();
    await tester.pumpAndSettle();
    await view.selectBrowseGroup(null);
    expect(view.homeSeriesGroupTitle, 'All groups');
    expect(view.homeSeries.map((item) => item.title), ['A Show', 'Z Show']);
    await view.selectFavorites();
    expect(view.homeSeriesGroupTitle, 'Favourites');
    expect(view.homeSeries.map((item) => item.title), ['A Show']);
    app.goBack();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Home VOD previews follow the selected Recent collection', (
    tester,
  ) async {
    final queries = _RecentQueries(
      const M3uParser().parse(firstGroupsPlaylistText),
    );
    final movies = await queries.queryItems(
      CatalogQuery(playlistId: _playlist, kinds: const [CatalogItemKind.movie]),
    );
    final series = await queries.querySeries(_playlist);
    queries.recent = [
      RecentMediaEntry(
        item: movies.items.first,
        watchedAt: DateTime(2026),
        historyId: 1,
      ),
      RecentSeriesEntry(
        series: series.items.first,
        watchedAt: DateTime(2026),
        historyId: 2,
      ),
    ];
    final harness = await pumpIptvApp(
      tester,
      catalogQueryService: queries,
      size: const Size(1440, 1600),
    );
    final app = harness.controllers.app;
    final view = app.catalogView;
    app.openMovies();
    await tester.pumpAndSettle();
    await view.selectRecent();
    expect(view.homeMoviesGroupTitle, 'Recent');
    expect(view.homeMovies.single.id, movies.items.first.id);
    app.openSeries();
    await tester.pumpAndSettle();
    await view.selectRecent();
    expect(view.homeSeriesGroupTitle, 'Recent');
    expect(view.homeSeries.single.id, series.items.first.id);
    app.goBack();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  for (final (label, size, input) in [
    ('phone', const Size(360, 5000), PrimaryInput.touch),
    ('desktop', const Size(1440, 5000), PrimaryInput.pointer),
  ]) {
    testWidgets('Home section links open the right catalog on $label', (
      tester,
    ) async {
      final items = const M3uParser().parse(firstGroupsPlaylistText);
      final service = InMemoryCatalogQueryService(
        _playlist,
        items,
        favoriteItemIds: {
          for (final item in items)
            if (['A channel', 'A movie', 'A Show S01 E01'].contains(item.title))
              item.id,
        },
      );
      final harness = await pumpIptvApp(
        tester,
        size: size,
        catalogQueryService: service,
        capabilities: PlatformCapabilities(
          primaryInput: input,
          hasHardwareBack: input != PrimaryInput.pointer,
          supportsHover: input == PrimaryInput.pointer,
        ),
      );
      final app = harness.controllers.app;
      final view = app.catalogView;
      for (final (title, kind, expected) in [
        ('Live TV', CatalogGroupKind.live, 'A channel'),
        ('Movies', CatalogGroupKind.movie, 'A movie'),
        ('Series', CatalogGroupKind.series, 'A Show'),
      ]) {
        await tester.tap(find.byKey(ValueKey('home-title-$title')));
        await tester.pumpAndSettle();
        expect(view.browseGroupKind, kind);
        expect(view.favoriteGroupSelected, isFalse);
        expect(
          app.navigationController.currentRoute,
          kind == CatalogGroupKind.series
              ? isA<SeriesRoute>()
              : isA<CatalogRoute>(),
        );
        app.goBack();
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(ValueKey('home-favourites-$title')));
        await tester.pumpAndSettle();
        expect(view.browseGroupKind, kind);
        expect(view.favoriteGroupSelected, isTrue);
        expect(
          kind == CatalogGroupKind.series
              ? view.series.items.map((item) => item.title)
              : view.items.items.map((item) => item.title),
          [expected],
        );
        app.goBack();
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(ValueKey('home-see-all-$title')));
        await tester.pumpAndSettle();
        expect(view.browseGroupKind, kind);
        expect(view.favoriteGroupSelected, isTrue);
        app.goBack();
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Home section shortcuts support remote focus, OK and Back', (
    tester,
  ) async {
    final harness = await pumpIptvApp(
      tester,
      size: const Size(1280, 1400),
      capabilities: const PlatformCapabilities(
        primaryInput: PrimaryInput.remote,
        hasHardwareBack: true,
        supportsHover: false,
        remoteUiScale: 1.35,
      ),
    );
    final title = find.descendant(
      of: find.byKey(const ValueKey('home-title-Live TV')),
      matching: find.text('Live TV'),
    );
    final favorites = find.descendant(
      of: find.byKey(const ValueKey('home-favourites-Live TV')),
      matching: find.text('Favourites'),
    );
    Focus.of(tester.element(title)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(Focus.of(tester.element(favorites)).hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(harness.controllers.app.catalogView.favoriteGroupSelected, isTrue);
    expect(find.text('No favourites in this section yet.'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(
      harness.controllers.app.navigationController.currentRoute,
      isA<HomeRoute>(),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Home shortcuts fit narrow screens with large text', (
    tester,
  ) async {
    await pumpIptvApp(tester, size: const Size(320, 800), textScale: 2);
    expect(find.byKey(const ValueKey('home-title-Live TV')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('home-favourites-Live TV')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('home-see-all-Live TV')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final (width, scale, input) in [
    (320.0, 1.0, PrimaryInput.touch),
    (390.0, 1.0, PrimaryInput.touch),
    (320.0, 2.0, PrimaryInput.touch),
    (800.0, 1.0, PrimaryInput.touch),
    (1440.0, 1.0, PrimaryInput.touch),
    (390.0, 1.0, PrimaryInput.remote),
    (390.0, 1.0, PrimaryInput.pointer),
  ]) {
    testWidgets('Home strip widths at $width, scale $scale, $input', (
      tester,
    ) async {
      final queries = _RecentQueries(
        const M3uParser().parse(
          '#EXTM3U\n${List.generate(4, (index) => '''
#EXTINF:-1 group-title="Live",Channel $index
https://example.invalid/live/$index.m3u8
#EXTINF:-1 group-title="Movies",Movie $index
https://example.invalid/movie/$index.mp4
#EXTINF:-1 group-title="Series",Show $index S01 E01
https://example.invalid/series/$index.mkv
''').join()}',
        ),
      );
      final media = await queries.queryItems(
        CatalogQuery(playlistId: _playlist),
      );
      final series = await queries.querySeries(_playlist);
      queries.recent = [
        RecentMediaEntry(
          item: media.items.firstWhere(
            (item) => item.kind == CatalogItemKind.live,
          ),
          watchedAt: DateTime(2026, 1, 3),
          historyId: 1,
        ),
        RecentMediaEntry(
          item: media.items.firstWhere(
            (item) => item.kind == CatalogItemKind.movie,
          ),
          watchedAt: DateTime(2026, 1, 2),
          historyId: 2,
        ),
        RecentSeriesEntry(
          series: series.items.first,
          watchedAt: DateTime(2026, 1, 1),
          historyId: 3,
        ),
      ];
      final harness = await pumpIptvApp(
        tester,
        catalogQueryService: queries,
        size: Size(width, 5000),
        textScale: scale,
        capabilities: PlatformCapabilities(
          primaryInput: input,
          hasHardwareBack: input != PrimaryInput.pointer,
          supportsHover: input == PrimaryInput.pointer,
        ),
      );
      final strips = find.byWidgetPredicate(
        (widget) =>
            widget is ListView && widget.scrollDirection == Axis.horizontal,
      );
      expect(strips, findsNWidgets(4));
      for (var index = 0; index < 4; index++) {
        final strip = strips.at(index);
        final tiles = find.descendant(
          of: strip,
          matching: find.byType(MediaTile),
        );
        final bounds = tester.getRect(strip);
        final first = tester.getRect(tiles.first);
        if (index != 1) {
          final posters = tiles.evaluate().where(
            (element) =>
                (element.widget as MediaTile).presentation !=
                MediaTilePresentation.livePreview,
          );
          expect(posters, isNotEmpty);
          for (final element in posters) {
            expect(
              (element.widget as MediaTile).presentation,
              MediaTilePresentation.poster,
            );
            final size = (element.findRenderObject()! as RenderBox).size;
            expect(
              size.width,
              closeTo(AppTokens.posterTileWidthFor(bounds.width), 0.1),
            );
            expect(
              size.height,
              AppTokens.posterTileHeightFor(MediaQuery.textScalerOf(element)),
            );
          }
        } else if (input == PrimaryInput.touch && width < 600) {
          expect(tiles.evaluate().length, greaterThanOrEqualTo(3));
          final third = tester.getRect(tiles.at(2));
          expect(first.left, closeTo(bounds.left, 0.1));
          expect(third.right, closeTo(bounds.right, 0.1));
          expect(first.width, greaterThanOrEqualTo(48));
        } else {
          expect(
            first.width,
            closeTo(AppTokens.homeTileWidthFor(bounds.width), 0.1),
          );
        }
      }
      expect(tester.takeException(), isNull);
      if (width == 390 && scale == 1 && input == PrimaryInput.touch) {
        await tester.drag(strips.at(2), const Offset(-420, 0));
        await tester.pumpAndSettle();
        final fourthMovie = find.byWidgetPredicate(
          (widget) => widget is MediaTile && widget.title == 'Movie 3',
        );
        expect(fourthMovie, findsOneWidget);
        await tester.tap(fourthMovie);
        await tester.pumpAndSettle();
        expect(
          harness.controllers.app.navigationController.currentRoute,
          isA<DetailsRoute>(),
        );
      }
    });
  }

  testWidgets(
    'Home merges the newest three per type and opens a series overview',
    (tester) async {
      final queries = _RecentQueries(
        const M3uParser().parse(
          '#EXTM3U\n${List.generate(4, (index) => '''
#EXTINF:-1 group-title="Live",Channel $index
https://example.invalid/live/$index.m3u8
#EXTINF:-1 group-title="Movies",Movie $index
https://example.invalid/movie/$index.mp4
#EXTINF:-1 group-title="Series",Show $index S01 E01
https://example.invalid/series/$index.mkv
''').join()}',
        ),
      );
      final media = await queries.queryItems(
        CatalogQuery(playlistId: _playlist),
      );
      final series = await queries.querySeries(_playlist);
      queries.recent = [
        for (final item in media.items.where(
          (item) => item.kind != CatalogItemKind.episode,
        ))
          RecentMediaEntry(
            item: item,
            watchedAt: DateTime(
              2026,
              1,
              (item.kind == CatalogItemKind.live ? 1 : 5) +
                  int.parse(item.title.split(' ').last),
            ),
            historyId: item.sourceIndex,
          ),
        for (var index = 0; index < series.items.length; index++)
          RecentSeriesEntry(
            series: series.items[index],
            watchedAt: DateTime(2026, 1, 9 + index),
            historyId: 20 + index,
          ),
      ];
      final harness = await pumpIptvApp(
        tester,
        catalogQueryService: queries,
        size: const Size(1440, 900),
      );
      final recent = harness.controllers.app.catalogView.homeRecent;
      expect(recent.map((entry) => entry.watchedAt.day), [
        12,
        11,
        10,
        8,
        7,
        6,
        4,
        3,
        2,
      ]);
      expect(recent.whereType<RecentSeriesEntry>(), hasLength(3));
      final newest = (recent.first as RecentSeriesEntry).series;
      await tester.tap(find.byKey(ValueKey(newest.id)).first);
      await tester.pumpAndSettle();
      expect(
        harness.controllers.app.navigationController.currentRoute,
        isA<SeriesDetailsRoute>(),
      );
    },
  );

  testWidgets(
    'Recent is keyboard selectable, remembered and restored across sections',
    (tester) async {
      final queries = _RecentQueries();
      final page = await queries.queryItems(
        CatalogQuery(playlistId: _playlist),
      );
      queries.recent = [
        RecentMediaEntry(
          item: page.items.first,
          watchedAt: DateTime(2026),
          historyId: 1,
        ),
      ];
      final harness = await pumpIptvApp(
        tester,
        catalogQueryService: queries,
        size: const Size(390, 844),
      );
      final app = harness.controllers.app;
      app.openLiveTv();
      await tester.pumpAndSettle();
      final chip = find.widgetWithText(ChoiceChip, 'Recent');
      Focus.of(
        tester.element(
          find.descendant(of: chip, matching: find.text('Recent')),
        ),
      ).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(app.catalogView.recentGroupSelected, isTrue);
      expect(tester.widget<ChoiceChip>(chip).selected, isTrue);
      expect(find.text('Groups: Recent'), findsOneWidget);
      expect(app.catalogView.items.items.map((item) => item.id), [
        page.items.first.id,
      ]);
      app.openMovies();
      await tester.pumpAndSettle();
      expect(app.catalogView.recentGroupSelected, isFalse);
      app.openLiveTv();
      await tester.pumpAndSettle();
      expect(app.catalogView.recentGroupSelected, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(app.navigationController.currentRoute, isA<HomeRoute>());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Home resolves missing posters and cancels replaced artwork requests',
    (tester) async {
      final movies = _MovieArtwork();
      final series = _SeriesArtwork();
      final queries = InMemoryCatalogQueryService(
        _playlist,
        const M3uParser().parse(
          movieSeriesPlaylistText.replaceFirst(
            'group-title="Movies",Zebra Movie',
            'tvg-logo="https://example.invalid/existing.png" group-title="Movies",Zebra Movie',
          ),
        ),
      );
      final harness = await pumpIptvApp(
        tester,
        catalogQueryService: queries,
        movieMetadataRepository: movies,
        seriesMetadataRepository: series,
        size: const Size(1440, 2000),
      );
      expect(movies.requests, hasLength(2));
      expect(series.requests, hasLength(3));
      final old = movies.requests.first;
      old.events.addError(StateError('Artwork unavailable'));
      await tester.pumpAndSettle();
      expect(
        find.byTooltip('Could not load additional artwork.'),
        findsOneWidget,
      );
      old.events.add(
        MovieMetadataResult(
          metadata: ContentMetadata(
            fields: {
              ContentMetadataField.poster:
                  'https://example.invalid/downloaded.png',
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      MediaTile tileFor(String id) =>
          tester.widget<MediaTile>(find.byKey(ValueKey(id)));
      expect(
        tileFor(old.subject.itemId).imageUrl,
        'https://example.invalid/downloaded.png',
      );
      await harness.controllers.app.catalogView.bind(
        service: queries,
        playlistId: _playlist,
      );
      await tester.pumpAndSettle();
      expect(old.cancellation.isCancelled, isTrue);
      old.events.add(
        MovieMetadataResult(
          metadata: ContentMetadata(
            fields: {
              ContentMetadataField.poster:
                  'https://example.invalid/obsolete.png',
            },
          ),
        ),
      );
      final current = movies.requests.lastWhere(
        (request) => request.subject.itemId == old.subject.itemId,
      );
      current.events.add(
        MovieMetadataResult(
          metadata: ContentMetadata(
            fields: {
              ContentMetadataField.poster:
                  'https://example.invalid/current.png',
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tileFor(old.subject.itemId).imageUrl,
        'https://example.invalid/current.png',
      );
      final seriesRequest = series.requests.last;
      seriesRequest.events.add(
        SeriesMetadataResult(
          metadata: ContentMetadata(
            fields: {
              ContentMetadataField.poster:
                  'https://example.invalid/series-poster.png',
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tileFor(seriesRequest.subject.seriesId).imageUrl,
        'https://example.invalid/series-poster.png',
      );
      await tester.pumpWidget(const SizedBox());
      expect(
        movies.requests.every((request) => request.cancellation.isCancelled),
        isTrue,
      );
      expect(
        series.requests.every((request) => request.cancellation.isCancelled),
        isTrue,
      );
    },
  );

  testWidgets('empty Home offers a large keyboard-accessible Add playlist', (
    tester,
  ) async {
    final harness = await pumpIptvApp(
      tester,
      loadFixturePlaylist: false,
      size: const Size(360, 800),
    );
    final add = find.widgetWithText(FilledButton, 'Add playlist');
    expect(tester.getSize(add).height, greaterThanOrEqualTo(72));
    expect(find.text('No live channels to preview.'), findsNothing);
    expect(find.text('Recent'), findsNothing);
    expect(
      Focus.of(tester.element(find.text('Add playlist'))).hasFocus,
      isTrue,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(
      harness.controllers.app.navigationController.currentRoute,
      isA<PlaylistEditorRoute>(),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(
      harness.controllers.app.navigationController.currentRoute,
      isA<HomeRoute>(),
    );
    expect(add, findsOneWidget);
  });

  testWidgets('Live previews keep the first variant, left logo and EPG', (
    tester,
  ) async {
    final epg = _Epg();
    final playback = ControlledPlayback();
    await pumpIptvApp(
      tester,
      catalogQueryService: InMemoryCatalogQueryService(_playlist, _channels),
      liveEpgRepository: epg,
      playbackAdapter: playback,
      size: const Size(1440, 900),
    );
    final tile = find.byKey(const ValueKey('first'));
    expect(find.byKey(const ValueKey('variant')), findsNothing);
    expect(find.text('Unidentified A'), findsOneWidget);
    expect(find.text('Unidentified B'), findsOneWidget);
    expect(epg.requests.single.map((item) => item.id), [
      'first',
      'blank-a',
      'blank-b',
    ]);
    final logo = find.descendant(of: tile, matching: find.byType(MediaArtwork));
    expect(
      tester.getCenter(logo).dx,
      lessThan(tester.getCenter(find.text('SVT1')).dx),
    );
    expect(find.textContaining('Morning news'), findsOneWidget);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(playback.state.item?.id, 'first');
    expect(find.text('Add playlist'), findsNothing);
  });

  testWidgets('Recent is hidden until playback and precedes Live on return', (
    tester,
  ) async {
    final queries = _RecentQueries();
    final library = _History(queries);
    final harness = await pumpIptvApp(
      tester,
      catalogQueryService: queries,
      userLibrary: library,
      size: const Size(1440, 900),
    );
    expect(find.text('Recent'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('first')));
    await tester.pumpAndSettle();
    expect(library.writes, 1);
    harness.controllers.app.goBack();
    await tester.pumpAndSettle();
    expect(find.text('Recent'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Recent')).dy,
      lessThan(tester.getTopLeft(find.text('Live TV')).dy),
    );
    expect(find.byKey(const ValueKey('first')), findsNWidgets(2));
    await tester.tap(find.byKey(const ValueKey('first')).first);
    await tester.pumpAndSettle();
    expect(harness.controllers.player.playbackState.value.item?.id, 'first');
    expect(library.writes, 2);
  });

  testWidgets('compact large-text Home supports all preview rows', (
    tester,
  ) async {
    final harness = await pumpIptvApp(
      tester,
      catalogQueryService: InMemoryCatalogQueryService(
        _playlist,
        const M3uParser().parse(firstGroupsPlaylistText),
      ),
      size: const Size(360, 800),
      textScale: 2,
    );
    expect(find.byType(MediaTile), findsWidgets);
    final seriesTile = find.byWidgetPredicate(
      (widget) =>
          widget is MediaTile &&
          widget.presentation == MediaTilePresentation.poster &&
          widget.subtitle?.contains('episodes') == true,
    );
    await tester.scrollUntilVisible(
      seriesTile,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(seriesTile, findsOneWidget);
    expect(tester.takeException(), isNull);
    await harness.controllers.preferences.setUseListView(true);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('obsolete EPG results cannot replace a refreshed preview', (
    tester,
  ) async {
    final old = Completer<LiveEpgGroupResult>();
    final epg = _Epg()..firstResult = old;
    final queries = InMemoryCatalogQueryService(_playlist, _channels);
    final harness = await pumpIptvApp(
      tester,
      catalogQueryService: queries,
      liveEpgRepository: epg,
      size: const Size(1440, 900),
    );
    await harness.controllers.app.catalogView.bind(
      service: queries,
      playlistId: _playlist,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Morning news'), findsOneWidget);
    old.complete(
      LiveEpgGroupResult(
        isAvailable: true,
        schedules: {
          'first': LiveEpgNowNext(
            current: LiveEpgProgram(
              title: 'Old programme',
              startsAt: DateTime(2026, 12, 18, 7),
              endsAt: DateTime(2026, 12, 18, 8),
            ),
          ),
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Old programme'), findsNothing);
    expect(find.textContaining('Morning news'), findsOneWidget);
  });

  testWidgets('late Recent response cannot reappear after playlist unbind', (
    tester,
  ) async {
    final queries = _RecentQueries();
    final harness = await pumpIptvApp(
      tester,
      catalogQueryService: queries,
      size: const Size(1440, 900),
    );
    final page = await queries.queryItems(CatalogQuery(playlistId: _playlist));
    final gate = queries.nextResult = Completer<CatalogPage<RecentEntry>>();
    final refresh = harness.controllers.app.catalogView.refreshRecent();
    harness.controllers.app.catalogView.unbind();
    gate.complete(
      CatalogPage(
        items: [
          RecentMediaEntry(
            item: page.items.first,
            watchedAt: DateTime(2026),
            historyId: 1,
          ),
        ],
        offset: 0,
        total: 1,
      ),
    );
    await refresh;
    await tester.pumpAndSettle();
    expect(harness.controllers.app.catalogView.homeRecent, isEmpty);
    expect(find.text('Recent'), findsNothing);
  });

  testWidgets('full-artwork information reveals on hover and keyboard focus', (
    tester,
  ) async {
    installVisualFixtureHttp();
    addTearDown(() {
      uninstallVisualFixtureHttp();
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    });
    final focus = FocusNode();
    addTearDown(focus.dispose);
    var activated = 0;
    await tester.pumpWidget(
      AppEnvironment(
        capabilities: const PlatformCapabilities(
          primaryInput: PrimaryInput.pointer,
          hasHardwareBack: false,
          supportsHover: true,
        ),
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 220,
                height: 330,
                child: MediaTile(
                  title: 'Movie title',
                  subtitle: 'Movie group',
                  imageUrl: 'https://example.invalid/portrait.png',
                  focusNode: focus,
                  presentation: MediaTilePresentation.artwork,
                  onActivate: () => activated++,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final loaded = find.byWidgetPredicate(
      (widget) => widget is RawImage && widget.image != null,
    );
    for (
      var attempt = 0;
      attempt < 100 && loaded.evaluate().isEmpty;
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(loaded, findsOneWidget);
    final opacity = find.byType(AnimatedOpacity);
    expect(tester.widget<AnimatedOpacity>(opacity).opacity, 0);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.byType(MediaTile)));
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedOpacity>(opacity).opacity, 1);
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedOpacity>(opacity).opacity, 0);
    focus.requestFocus();
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedOpacity>(opacity).opacity, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(activated, 1);
    final art = tester.widget<MediaArtwork>(find.byType(MediaArtwork));
    expect(art.fit, BoxFit.cover);
    expect(tester.getSize(find.byType(MediaArtwork)).height, greaterThan(300));
  });
}

class _Epg implements LiveEpgRepository {
  final requests = <List<CatalogItemSummary>>[];
  Completer<LiveEpgGroupResult>? firstResult;

  @override
  Future<LiveEpgGroupResult> loadNowNext(
    List<CatalogItemSummary> channels,
  ) async {
    requests.add(channels);
    if (requests.length == 1 && firstResult != null) {
      return firstResult!.future;
    }
    return LiveEpgGroupResult(
      isAvailable: true,
      schedules: {
        channels.first.id: LiveEpgNowNext(
          current: LiveEpgProgram(
            title: 'Morning news',
            startsAt: DateTime(2026, 12, 18, 8),
            endsAt: DateTime(2026, 12, 18, 9),
          ),
        ),
      },
    );
  }
}

class _RecentQueries extends InMemoryCatalogQueryService
    implements RecentCatalog {
  _RecentQueries([List<ContentItem> items = _channels])
    : super(_playlist, items);
  List<RecentEntry> recent = [];
  Completer<CatalogPage<RecentEntry>>? nextResult;

  @override
  Future<CatalogPage<RecentEntry>> recentPage(
    String playlistId, {
    required CatalogGroupKind kind,
    String profileId = 'default',
    int offset = 0,
    int limit = kCatalogPageSize,
  }) async {
    final result = nextResult;
    nextResult = null;
    if (result != null) return result.future;
    final matching =
        recent
            .where(
              (entry) => switch (entry) {
                RecentSeriesEntry() => kind == CatalogGroupKind.series,
                RecentMediaEntry(:final item) =>
                  (kind == CatalogGroupKind.live &&
                          item.kind == CatalogItemKind.live) ||
                      (kind == CatalogGroupKind.movie &&
                          item.kind == CatalogItemKind.movie),
              },
            )
            .toList()
          ..sort((a, b) => b.watchedAt.compareTo(a.watchedAt));
    return CatalogPage(
      items: matching.skip(offset).take(limit).toList(),
      offset: offset,
      total: matching.length,
    );
  }
}

class _MovieArtwork implements MovieMetadataRepository {
  final requests =
      <
        ({
          MovieMetadataSubject subject,
          MetadataCancellation cancellation,
          StreamController<MovieMetadataResult> events,
        })
      >[];

  @override
  Stream<MovieMetadataResult> resolve(
    MovieMetadataSubject subject, {
    required MetadataCancellation cancellation,
    bool forceRefresh = false,
  }) {
    final events = StreamController<MovieMetadataResult>.broadcast(sync: true);
    addTearDown(events.close);
    requests.add((
      subject: subject,
      cancellation: cancellation,
      events: events,
    ));
    return events.stream;
  }
}

class _SeriesArtwork implements SeriesMetadataRepository {
  final requests =
      <
        ({
          SeriesMetadataSubject subject,
          MetadataCancellation cancellation,
          StreamController<SeriesMetadataResult> events,
        })
      >[];

  @override
  Stream<SeriesMetadataResult> resolve(
    SeriesMetadataSubject subject, {
    required MetadataCancellation cancellation,
    bool forceRefresh = false,
  }) {
    final events = StreamController<SeriesMetadataResult>.broadcast(sync: true);
    addTearDown(events.close);
    requests.add((
      subject: subject,
      cancellation: cancellation,
      events: events,
    ));
    return events.stream;
  }
}

class _History extends Fake implements UserLibraryRepository {
  _History(this.queries);
  final _RecentQueries queries;
  int writes = 0;

  @override
  Future<void> recordWatchHistory({
    required String playlistId,
    required int itemKey,
    required bool completed,
    int? positionMs,
    int? durationMs,
    String profileId = 'default',
  }) async {
    writes++;
    final page = await queries.queryItems(CatalogQuery(playlistId: playlistId));
    queries.recent = [
      RecentMediaEntry(
        item: page.items.firstWhere((item) => item.itemKey == itemKey),
        watchedAt: DateTime.now(),
        historyId: writes,
      ),
    ];
  }
}
