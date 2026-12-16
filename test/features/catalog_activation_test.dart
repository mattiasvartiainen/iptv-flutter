import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/app/navigation/app_route.dart';
import 'package:iptv_flutter/models/content_item.dart';
import 'package:iptv_flutter/platform/platform_capabilities.dart';
import 'package:iptv_flutter/services/catalog/catalog_query.dart';
import 'package:iptv_flutter/services/catalog/catalog_query_service.dart';
import 'package:iptv_flutter/services/catalog/m3u_parser.dart';
import 'package:iptv_flutter/services/playback/playback_contract.dart';
import 'package:iptv_flutter/ui/widgets/media_artwork.dart';
import 'package:iptv_flutter/ui/widgets/media_tile.dart';
import 'package:iptv_flutter/ui/widgets/paged_grid_view.dart';
import 'package:material_ui/material_ui.dart';

import '../support/app_harness.dart';
import '../support/controlled_playback.dart';
import '../support/visual_fixture_http.dart';

const _movie = ContentItem(
  id: 'movie',
  title: 'Fixture Movie',
  type: ContentType.vod,
  streamUrl: 'https://fixture.test/movie.mp4',
  group: 'Movies',
);
const _live = ContentItem(
  id: 'live',
  title: 'Fixture Channel',
  type: ContentType.live,
  streamUrl: 'https://fixture.test/channel.m3u8',
  group: 'Live',
);

void main() {
  testWidgets('desktop Live rows show playlist logos and fallback icons', (
    tester,
  ) async {
    installVisualFixtureHttp();
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    addTearDown(() {
      uninstallVisualFixtureHttp();
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    });
    const logoUrl = 'https://example.invalid/landscape.png?raw=true';
    final channels = const M3uParser().parse('''
#EXTM3U
#EXTINF:-1 tvg-logo="$logoUrl" group-title="Live",With logo
https://example.invalid/live/logo.m3u8
#EXTINF:-1 tvg-logo="https://example.invalid/missing.png" group-title="Live",Broken logo
https://example.invalid/live/broken.m3u8
#EXTINF:-1 group-title="Live",No logo
https://example.invalid/live/no-logo.m3u8
''');
    final harness = await pumpIptvApp(
      tester,
      catalogQueryService: InMemoryCatalogQueryService(
        'test-fixture-playlist',
        channels,
      ),
      capabilities: const PlatformCapabilities(
        primaryInput: PrimaryInput.pointer,
        hasHardwareBack: false,
        supportsHover: true,
      ),
      size: const Size(1280, 800),
    );
    harness.controllers.app.openLiveTv();
    await tester.pumpAndSettle();
    final logoRow = find.widgetWithText(ListTile, 'With logo');
    final artwork = find.descendant(
      of: logoRow,
      matching: find.byType(MediaArtwork),
    );
    expect(tester.widget<MediaArtwork>(artwork).imageUrl, logoUrl);
    final image = tester.widget<Image>(
      find.descendant(of: artwork, matching: find.byType(Image)),
    );
    final provider = image.image as ResizeImage;
    expect((provider.imageProvider as NetworkImage).url, logoUrl);
    final rawImage = find.descendant(
      of: artwork,
      matching: find.byWidgetPredicate(
        (widget) => widget is RawImage && widget.image != null,
      ),
    );
    for (
      var attempt = 0;
      attempt < 100 && rawImage.evaluate().isEmpty;
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(rawImage, findsOneWidget);
    final noLogo = find.widgetWithText(ListTile, 'No logo');
    expect(
      find.descendant(of: noLogo, matching: find.byIcon(Icons.live_tv)),
      findsOneWidget,
    );
    final broken = find.widgetWithText(ListTile, 'Broken logo');
    final brokenImage = tester.widget<Image>(
      find.descendant(of: broken, matching: find.byType(Image)),
    );
    var failed = false;
    final stream = brokenImage.image.resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener(
      (_, _) {},
      onError: (Object error, StackTrace? stackTrace) => failed = true,
    );
    stream.addListener(listener);
    for (var attempt = 0; attempt < 100 && !failed; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    stream.removeListener(listener);
    expect(failed, isTrue);
    expect(
      find.descendant(of: broken, matching: find.byIcon(Icons.live_tv)),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop Live channel list loads further pages on scroll', (
    tester,
  ) async {
    final channels = List.generate(
      240,
      (index) => ContentItem(
        id: 'channel-$index',
        title: 'Channel ${index.toString().padLeft(3, '0')}',
        type: ContentType.live,
        streamUrl: 'https://fixture.test/$index.m3u8',
        group: 'Live',
      ),
    );
    final playback = ControlledPlayback();
    final harness = await pumpIptvApp(
      tester,
      catalogQueryService: InMemoryCatalogQueryService(
        'test-fixture-playlist',
        channels,
      ),
      playbackAdapter: playback,
      capabilities: const PlatformCapabilities(
        primaryInput: PrimaryInput.pointer,
        hasHardwareBack: false,
        supportsHover: true,
      ),
      size: const Size(1280, 800),
    );
    harness.controllers.app.openLiveTv();
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, channels.first.title));
    await tester.pumpAndSettle();
    final collection = harness.controllers.app.catalogView.items;
    final initialCount = collection.items.length;
    expect(collection.total, channels.length);
    expect(initialCount, lessThan(channels.length));
    final grid = find.byType(PagedGridView<CatalogItemSummary>);
    await tester.drag(grid, const Offset(0, -7000));
    await tester.pumpAndSettle();
    expect(collection.items.length, greaterThan(initialCount));
    expect(playback.state.item?.id, channels.first.id);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'desktop Live switches channels in place and retains group browsing',
    (tester) async {
      const second = ContentItem(
        id: 'live-2',
        title: 'Second Channel',
        type: ContentType.live,
        streamUrl: 'https://fixture.test/second.m3u8',
        group: 'Live',
        description: 'Second channel information',
      );
      const other = ContentItem(
        id: 'live-other',
        title: 'Other Channel',
        type: ContentType.live,
        streamUrl: 'https://fixture.test/other.m3u8',
        group: 'Other',
      );
      final playback = ControlledPlayback();
      final harness = await pumpIptvApp(
        tester,
        catalogQueryService: InMemoryCatalogQueryService(
          'test-fixture-playlist',
          [_live, second, other],
        ),
        playbackAdapter: playback,
        capabilities: const PlatformCapabilities(
          primaryInput: PrimaryInput.pointer,
          hasHardwareBack: false,
          supportsHover: true,
        ),
        size: const Size(1280, 800),
      );
      final app = harness.controllers.app;
      app.openLiveTv();
      await tester.pumpAndSettle();
      final origin = app.navigationController.currentRoute;
      expect(find.text('GROUPS'), findsOneWidget);
      expect(find.text('Groups: Live'), findsNothing);
      expect(find.byType(NavigationRail), findsNothing);
      final channelRect = tester.getRect(
        find.widgetWithText(ListTile, _live.title),
      );
      expect(channelRect.width, lessThanOrEqualTo(240));
      expect(
        tester.getRect(find.text('Select a channel to watch.')).left,
        greaterThan(channelRect.right),
      );
      await tester.tap(find.widgetWithText(ListTile, _live.title));
      await tester.pumpAndSettle();
      expect(app.navigationController.currentRoute, same(origin));
      expect(find.byType(NavigationRail), findsNothing);
      final groupId = app.catalogView.selectedGroupId;
      final channel = find.widgetWithText(ListTile, second.title);
      final channelFocus = Focus.of(
        tester.element(
          find.descendant(of: channel, matching: find.text(second.title)),
        ),
      );
      channelFocus.requestFocus();
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));
      expect(channelFocus.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlayPause);
      await tester.pumpAndSettle();
      expect(playback.state.status, PlaybackStatus.paused);
      expect(channelFocus.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(playback.state.item?.id, second.id);
      expect(find.text(second.description), findsOneWidget);
      expect(app.catalogView.selectedGroupId, groupId);
      expect(app.navigationController.stack.whereType<PlayerRoute>(), isEmpty);
      expect(playback.calls.where((call) => call.startsWith('load:')), [
        'load:live',
        'load:live-2',
      ]);
      await tester.ensureVisible(find.widgetWithText(ListTile, 'Other'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Other'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ListTile, other.title), findsOneWidget);
      expect(playback.state.item?.id, second.id);
      await tester.tap(find.widgetWithText(ListTile, other.title));
      await tester.pumpAndSettle();
      expect(playback.state.item?.id, other.id);
      expect(app.navigationController.currentRoute, same(origin));
      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();
      expect(app.navigationController.currentRoute, isA<HomeRoute>());
      expect(playback.state.status, PlaybackStatus.stopped);
      expect(tester.takeException(), isNull);
    },
  );

  for (final surface in ['Home', 'Live cards', 'Live list', 'Search']) {
    testWidgets('$surface starts Live immediately and restores focus on Back', (
      tester,
    ) async {
      final playback = ControlledPlayback();
      final harness = await pumpIptvApp(
        tester,
        catalogQueryService: InMemoryCatalogQueryService(
          'test-fixture-playlist',
          [_live, _movie],
        ),
        playbackAdapter: playback,
        size: const Size(1440, 900),
      );
      final app = harness.controllers.app;
      if (surface.startsWith('Live')) {
        await harness.controllers.preferences.setLiveUseListView(
          surface == 'Live list',
        );
        app.openLiveTv();
        await tester.pumpAndSettle();
      } else if (surface == 'Search') {
        app.openSearch();
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'Fixture Channel');
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
      }
      expect(
        playback.calls,
        isEmpty,
        reason: 'Entering a section does not autoplay',
      );
      final origin = app.navigationController.currentRoute;
      final title = surface == 'Search'
          ? find.descendant(
              of: find.widgetWithText(ListTile, _live.title),
              matching: find.text(_live.title),
            )
          : find.text(_live.title).first;
      final focus = Focus.of(tester.element(title));
      focus.requestFocus();
      await tester.pump();
      if (surface.startsWith('Live') || surface == 'Search') {
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      } else {
        await tester.tap(title);
      }
      await tester.pumpAndSettle();
      expect(app.navigationController.currentRoute, isA<PlayerRoute>());
      expect(app.navigationController.stack.whereType<DetailsRoute>(), isEmpty);
      expect(playback.calls.where((call) => call.startsWith('load:')), [
        'load:live',
      ]);
      expect(playback.state.status, PlaybackStatus.playing);
      expect(playback.state.item, _live);
      expect(find.text(_live.streamUrl), findsNothing);
      // Player Back first dismisses controls, then leaves playback.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(app.navigationController.currentRoute, same(origin));
      expect(playback.state.status, PlaybackStatus.stopped);
      expect(focus.hasFocus, isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Back during Live lookup never starts playback', (tester) async {
    final queries = _Queries([_live]);
    final playback = ControlledPlayback();
    final harness = await pumpIptvApp(
      tester,
      catalogQueryService: queries,
      playbackAdapter: playback,
      size: const Size(1440, 900),
    );
    harness.controllers.app.openLiveTv();
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MediaTile, _live.title));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    queries.requests.single.complete(_live);
    await tester.pumpAndSettle();
    expect(
      harness.controllers.app.navigationController.currentRoute,
      isA<HomeRoute>(),
    );
    expect(playback.calls, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Movies still require Play from Details', (tester) async {
    final playback = ControlledPlayback();
    final harness = await pumpIptvApp(
      tester,
      catalogQueryService: InMemoryCatalogQueryService(
        'test-fixture-playlist',
        [_movie],
      ),
      playbackAdapter: playback,
      size: const Size(1440, 900),
    );
    harness.controllers.app.openMovies();
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MediaTile, _movie.title));
    await tester.pumpAndSettle();
    expect(
      harness.controllers.app.navigationController.currentRoute,
      isA<DetailsRoute>(),
    );
    expect(playback.calls, isEmpty);
    await tester.tap(find.text('Play selected stream'));
    await tester.pumpAndSettle();
    expect(
      harness.controllers.app.navigationController.currentRoute,
      isA<PlayerRoute>(),
    );
    expect(playback.state.item, _movie);
    expect(playback.state.status, PlaybackStatus.playing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'remote repeated OK opens one Details; Back prevents late activation',
    (tester) async {
      final queries = _Queries();
      final harness = await pumpIptvApp(
        tester,
        catalogQueryService: queries,
        size: const Size(1440, 900),
      );
      final app = harness.controllers.app;
      app.openMovies();
      await tester.pumpAndSettle();
      final tile = find.byType(MediaTile).first;
      Focus.of(tester.element(find.text(_movie.title).first)).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(queries.requests, hasLength(1));
      queries.requests.single.complete(_movie);
      await tester.pumpAndSettle();
      expect(
        app.navigationController.stack.whereType<DetailsRoute>(),
        hasLength(1),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      queries.requests.last.complete(_movie);
      await tester.pumpAndSettle();
      expect(app.navigationController.currentRoute, isA<HomeRoute>());
      expect(tester.takeException(), isNull);
    },
  );
  for (final missing in [true, false]) {
    testWidgets(
      'activation ${missing ? 'missing' : 'error'} is visible without stealing focus',
      (tester) async {
        final queries = _Queries();
        final harness = await pumpIptvApp(
          tester,
          catalogQueryService: queries,
          size: const Size(1440, 900),
        );
        final app = harness.controllers.app;
        app.openMovies();
        await tester.pumpAndSettle();
        final focus = Focus.of(tester.element(find.text(_movie.title).first));
        focus.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        if (missing) {
          queries.requests.single.complete(null);
        } else {
          queries.requests.single.completeError(
            StateError('Fixture lookup failure'),
          );
        }
        await tester.pumpAndSettle();
        expect(
          find.text(
            missing
                ? 'This item is no longer available. Refresh the playlist.'
                : 'Could not open this item. Please try again.',
          ),
          findsOneWidget,
        );
        expect(focus.hasFocus, isTrue);
        expect(app.navigationController.currentRoute, isA<CatalogRoute>());
        expect(tester.takeException(), isNull);
      },
    );
  }
}

class _Queries extends InMemoryCatalogQueryService {
  _Queries([List<ContentItem> items = const [_movie]])
    : super('test-fixture-playlist', items);
  final requests = <Completer<ContentItem?>>[];
  @override
  Future<ContentItem?> itemById(String itemId) {
    final request = Completer<ContentItem?>();
    requests.add(request);
    return request.future;
  }
}
