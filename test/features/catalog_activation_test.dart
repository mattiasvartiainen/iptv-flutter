import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/app/navigation/app_route.dart';
import 'package:iptv_flutter/features/player/player_screen.dart';
import 'package:iptv_flutter/models/content_item.dart';
import 'package:iptv_flutter/platform/platform_capabilities.dart';
import 'package:iptv_flutter/services/catalog/catalog_query.dart';
import 'package:iptv_flutter/services/catalog/catalog_query_service.dart';
import 'package:iptv_flutter/services/catalog/favorite_repository.dart';
import 'package:iptv_flutter/services/catalog/m3u_parser.dart';
import 'package:iptv_flutter/services/epg/guide_update.dart';
import 'package:iptv_flutter/services/epg/live_epg_repository.dart';
import 'package:iptv_flutter/services/playback/playback_contract.dart';
import 'package:iptv_flutter/ui/widgets/media_artwork.dart';
import 'package:iptv_flutter/ui/widgets/media_tile.dart';
import 'package:iptv_flutter/ui/widgets/paged_grid_view.dart';
import 'package:material_ui/material_ui.dart';

import '../support/app_harness.dart';
import '../support/controlled_playback.dart';
import '../support/visual_fixture_http.dart';

class _GuideUpdater extends GuideUpdater {
  GuideUpdateState? state;
  void set(GuideUpdateState value) {
    state = value;
    notifyListeners();
  }

  @override
  GuideUpdateState? stateFor(String playlistId) => state;

  @override
  Future<void> update(String playlistId) async {}

  @override
  Future<void> shutdown() async {}
}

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
const _liveVariants = '''
#EXTM3U
#EXTINF:-1 tvg-id="svt1.se" tvg-name="SVT1 SD SE" tvg-logo="https://fixture.test/svt1.png" group-title="Sweden",SVT1 SD SE
https://fixture.test/svt1-sd.m3u8
#EXTINF:-1 tvg-id="svt1.se" tvg-name="SVT1 HD SE" tvg-logo="https://fixture.test/svt1.png" group-title="Sweden",SVT1 HD SE
https://fixture.test/svt1-hd.m3u8
#EXTINF:-1 tvg-id="svt1.se" tvg-name="SVT1 FHD SE" tvg-logo="https://fixture.test/svt1.png" group-title="Sweden",SVT1 FHD SE
https://fixture.test/svt1-fhd.m3u8
''';

List<ContentItem> _withCatalogKeys(
  List<ContentItem> items,
  String playlistId,
) => [
  for (var index = 0; index < items.length; index++)
    ContentItem(
      id: items[index].id,
      title: items[index].title,
      type: items[index].type,
      streamUrl: items[index].streamUrl,
      group: items[index].group,
      description: items[index].description,
      logoUrl: items[index].logoUrl,
      posterUrl: items[index].posterUrl,
      metadata: items[index].metadata,
      sourceIndex: items[index].sourceIndex,
      catalogPlaylistId: playlistId,
      catalogItemKey: index + 1,
    ),
];

void main() {
  testWidgets('guide update status does not hide the visible timeline', (
    tester,
  ) async {
    final updater = _GuideUpdater();
    addTearDown(updater.dispose);
    final epg = _FixtureLiveEpgRepository();
    final harness = await pumpIptvApp(
      tester,
      catalogQueryService: InMemoryCatalogQueryService(
        'test-fixture-playlist',
        const [_live],
      ),
      liveEpgRepository: epg,
      guideUpdater: updater,
      capabilities: const PlatformCapabilities(
        primaryInput: PrimaryInput.pointer,
        hasHardwareBack: false,
        supportsHover: true,
      ),
      size: const Size(1280, 800),
    );
    harness.controllers.app.openLiveTv();
    await tester.pumpAndSettle();
    expect(find.text('Fixture current programme'), findsOneWidget);
    updater.set(
      const GuideUpdateState(phase: GuideUpdatePhase.importing, current: 209),
    );
    await tester.pump();
    expect(find.text('Updating TV guide… 209 programmes'), findsOneWidget);
    expect(find.text('Fixture current programme'), findsOneWidget);
    expect(find.byKey(const ValueKey('desktop-epg-guide')), findsOneWidget);
    epg.gate = Completer<void>();
    updater.set(
      const GuideUpdateState(phase: GuideUpdatePhase.completed, current: 209),
    );
    await tester.pump();
    expect(find.text('Fixture current programme'), findsOneWidget);
    epg.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Fixture current programme'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(
      harness.controllers.app.navigationController.currentRoute,
      isA<HomeRoute>(),
    );
  });

  testWidgets(
    'desktop EPG failure explains the cause and supports remote retry',
    (tester) async {
      final epg = _FixtureLiveEpgRepository()..failure = LiveEpgFailure.network;
      final harness = await pumpIptvApp(
        tester,
        catalogQueryService: InMemoryCatalogQueryService(
          'test-fixture-playlist',
          const [_live],
        ),
        liveEpgRepository: epg,
        capabilities: const PlatformCapabilities(
          primaryInput: PrimaryInput.pointer,
          hasHardwareBack: false,
          supportsHover: true,
        ),
        size: const Size(1280, 800),
      );
      harness.controllers.app.openLiveTv();
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Could not connect to the EPG server.'),
        findsOneWidget,
      );
      expect(find.text('Playlist settings'), findsOneWidget);
      final retry = find.widgetWithText(TextButton, 'Retry');
      Focus.of(
        tester.element(
          find.descendant(of: retry, matching: find.text('Retry')),
        ),
      ).requestFocus();
      await tester.pump();
      epg.failure = null;
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Could not connect to the EPG server.'),
        findsNothing,
      );
      expect(find.text('Fixture current programme'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        harness.controllers.app.navigationController.currentRoute,
        isA<HomeRoute>(),
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('desktop Live groups streams and defaults to the best quality', (
    tester,
  ) async {
    final playback = ControlledPlayback();
    final channels = const M3uParser().parse(_liveVariants);
    final harness = await pumpIptvApp(
      tester,
      catalogQueryService: InMemoryCatalogQueryService(
        'test-fixture-playlist',
        channels,
      ),
      playbackAdapter: playback,
      liveEpgRepository: _FixtureLiveEpgRepository(),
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
    final groupedRow = find.widgetWithText(ListTile, 'SVT1 SE');
    expect(groupedRow, findsOneWidget);
    expect(find.byTooltip('Choose stream (3)'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'SVT1 HD SE'), findsNothing);
    expect(find.widgetWithText(ListTile, 'SVT1 SD SE'), findsNothing);
    expect(find.widgetWithText(ListTile, 'SVT1 FHD SE'), findsNothing);
    await tester.tap(find.text('Fixture current programme'));
    await tester.pumpAndSettle();
    expect(
      playback.state.item?.streamUrl,
      'https://fixture.test/svt1-fhd.m3u8',
    );
    expect(
      await app.catalogView.liveVariants(app.catalogView.items.items.first),
      hasLength(3),
    );

    await tester.tap(find.byTooltip('Choose stream (3)'));
    await tester.pumpAndSettle();
    expect(find.text('SVT1 SD SE', skipOffstage: false), findsWidgets);
    await tester.tap(find.text('SVT1 SD SE', skipOffstage: false).last);
    await tester.pumpAndSettle();
    expect(playback.state.item?.streamUrl, 'https://fixture.test/svt1-sd.m3u8');
    expect(tester.takeException(), isNull);
  });

  testWidgets('programme hover waits and only on-air cells start playback', (
    tester,
  ) async {
    final playback = ControlledPlayback();
    final harness = await pumpIptvApp(
      tester,
      catalogQueryService: InMemoryCatalogQueryService(
        'test-fixture-playlist',
        const [_live],
      ),
      liveEpgRepository: _FixtureLiveEpgRepository(),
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
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(
      location: tester.getCenter(find.text('Fixture current programme')),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await mouse.moveTo(tester.getCenter(find.text('Fixture next programme')));
    await tester.pump(const Duration(seconds: 2));
    final description = find.text(_programmeDescription);
    expect(description, findsNothing);
    await mouse.moveTo(
      tester.getCenter(find.text('Fixture current programme')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1999));
    expect(description, findsNothing);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump(const Duration(milliseconds: 200));
    expect(description, findsOneWidget);
    final paragraph = tester.renderObject<RenderParagraph>(description);
    expect(paragraph.size.width, lessThanOrEqualTo(360));
    final linePositions = paragraph
        .getBoxesForSelection(
          const TextSelection(
            baseOffset: 0,
            extentOffset: _programmeDescription.length,
          ),
        )
        .map((box) => box.top)
        .toSet();
    expect(linePositions.length, greaterThan(1));
    await mouse.moveTo(tester.getCenter(find.text('Fixture next programme')));
    await tester.pumpAndSettle();
    expect(description, findsNothing);
    await tester.tap(find.text('Fixture next programme'));
    await tester.pumpAndSettle();
    expect(playback.state.item, isNull);
    await tester.tap(find.text('Fixture previous programme'));
    await tester.pumpAndSettle();
    expect(playback.state.item, isNull);
    await tester.tap(find.text('Fixture current programme'));
    await tester.pumpAndSettle();
    expect(playback.state.item?.id, _live.id);
    await mouse.removePointer();
  });

  testWidgets('desktop Live can favorite all grouped stream variants', (
    tester,
  ) async {
    const playlistId = 'test-fixture-playlist';
    final favorites = _MemoryFavoriteRepository()
      ..favoriteKeys.add((playlistId, 2));
    final channels = _withCatalogKeys(
      const M3uParser().parse(_liveVariants),
      playlistId,
    );
    final harness = await pumpIptvApp(
      tester,
      catalogQueryService: InMemoryCatalogQueryService(playlistId, channels),
      favorites: favorites,
      capabilities: const PlatformCapabilities(
        primaryInput: PrimaryInput.pointer,
        hasHardwareBack: false,
        supportsHover: true,
      ),
      size: const Size(1280, 800),
    );
    harness.controllers.app.openLiveTv();
    await tester.pumpAndSettle();

    expect(find.byTooltip('Add all 3 streams to favourites'), findsOneWidget);
    expect(favorites.favoriteKeys, {(playlistId, 2)});

    await tester.tap(find.byTooltip('Add all 3 streams to favourites'));
    await tester.pumpAndSettle();
    expect(favorites.favoriteKeys, {
      (playlistId, 1),
      (playlistId, 2),
      (playlistId, 3),
    });
    expect(
      find.byTooltip('Remove all 3 streams from favourites'),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('Remove all 3 streams from favourites'));
    await tester.pumpAndSettle();
    expect(favorites.favoriteKeys, isEmpty);
    expect(find.byTooltip('Add all 3 streams to favourites'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'desktop Live shows an aligned timeline and keeps it while playing',
    (tester) async {
      final epg = _FixtureLiveEpgRepository();
      final harness = await pumpIptvApp(
        tester,
        catalogQueryService: InMemoryCatalogQueryService(
          'test-fixture-playlist',
          const [_live],
        ),
        liveEpgRepository: epg,
        capabilities: const PlatformCapabilities(
          primaryInput: PrimaryInput.pointer,
          hasHardwareBack: false,
          supportsHover: true,
        ),
        size: const Size(1280, 800),
      );
      harness.controllers.app.openLiveTv();
      await tester.pumpAndSettle();

      final channel = find.widgetWithText(ListTile, _live.title);
      final row = find.byKey(const ValueKey('epg-row-live'));
      expect(tester.getRect(row).top, tester.getRect(channel).top);
      expect(find.text('Fixture current programme'), findsOneWidget);
      expect(find.text('Fixture next programme'), findsOneWidget);
      Finder cell(String title) => find.ancestor(
        of: find.text(title),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Container &&
              widget.key is ValueKey<String> &&
              (widget.key! as ValueKey<String>).value.startsWith(
                'epg-programme-',
              ),
        ),
      );
      final currentCell = tester.getRect(cell('Fixture current programme'));
      final nextCell = tester.getRect(cell('Fixture next programme'));
      expect(currentCell.width, closeTo(180, 0.1));
      expect(nextCell.left, closeTo(currentCell.right, 0.1));
      final before = tester.getTopLeft(find.text('Fixture next programme')).dx;
      final laterIcon = find.descendant(
        of: find.byTooltip('Later programmes'),
        matching: find.byIcon(Icons.chevron_right),
      );
      Focus.of(tester.element(laterIcon)).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Fixture current programme'), findsNothing);
      await tester.tap(find.byTooltip('Jump to now'));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('Fixture next programme')).dx,
        closeTo(before, 1),
      );
      await tester.tap(channel);
      await tester.pumpAndSettle();
      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('epg-row-live')), findsOneWidget);
      expect(
        tester.getRect(find.byType(PlayerScreen)).bottom,
        lessThan(tester.getRect(row).top),
      );
      expect(epg.calls, 2);
      await tester.pump(const Duration(minutes: 1));
      await tester.pumpAndSettle();
      expect(epg.calls, 3);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('timeline rows stay aligned when dragged horizontally', (
    tester,
  ) async {
    const second = ContentItem(
      id: 'live-2',
      title: 'Second Channel',
      type: ContentType.live,
      streamUrl: 'https://fixture.test/second.m3u8',
      group: 'Live',
    );
    final harness = await pumpIptvApp(
      tester,
      catalogQueryService: InMemoryCatalogQueryService(
        'test-fixture-playlist',
        const [_live, second],
      ),
      liveEpgRepository: _FixtureLiveEpgRepository(),
      capabilities: const PlatformCapabilities(
        primaryInput: PrimaryInput.pointer,
        hasHardwareBack: false,
        supportsHover: true,
      ),
      size: const Size(1280, 800),
    );
    harness.controllers.app.openLiveTv();
    await tester.pumpAndSettle();

    final firstRow = find.byKey(const ValueKey('epg-row-live'));
    final secondRow = find.byKey(const ValueKey('epg-row-live-2'));
    Finder programme(Finder row) => find.descendant(
      of: row,
      matching: find.text('Fixture current programme'),
    );
    final firstBefore = tester.getTopLeft(programme(firstRow)).dx;
    final secondBefore = tester.getTopLeft(programme(secondRow)).dx;
    expect(firstBefore, closeTo(secondBefore, 0.1));

    await tester.drag(firstRow, const Offset(-100, 0));
    await tester.pumpAndSettle();
    final firstAfter = tester.getTopLeft(programme(firstRow)).dx;
    final secondAfter = tester.getTopLeft(programme(secondRow)).dx;
    expect(firstAfter, closeTo(firstBefore - 100, 1));
    expect(secondAfter, closeTo(secondBefore - 100, 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('long current programmes remain labelled at the viewport edge', (
    tester,
  ) async {
    final harness = await pumpIptvApp(
      tester,
      catalogQueryService: InMemoryCatalogQueryService(
        'test-fixture-playlist',
        const [_live],
      ),
      liveEpgRepository: _FixtureLiveEpgRepository(longCurrent: true),
      capabilities: const PlatformCapabilities(
        primaryInput: PrimaryInput.pointer,
        hasHardwareBack: false,
        supportsHover: true,
      ),
      size: const Size(1280, 800),
    );
    harness.controllers.app.openLiveTv();
    await tester.pumpAndSettle();

    final row = find.byKey(const ValueKey('epg-row-live'));
    final title = find.text('Fixture current programme');
    expect(title, findsOneWidget);
    expect(
      tester.getRect(title).left,
      greaterThanOrEqualTo(tester.getRect(row).left),
    );
    expect(tester.getRect(title).left, lessThan(tester.getRect(row).right));
    expect(tester.takeException(), isNull);
  });

  testWidgets('touch Live keeps stream variants as separate rows', (
    tester,
  ) async {
    final channels = const M3uParser().parse(_liveVariants);
    final harness = await pumpIptvApp(
      tester,
      catalogQueryService: InMemoryCatalogQueryService(
        'test-fixture-playlist',
        channels,
      ),
      capabilities: const PlatformCapabilities(
        primaryInput: PrimaryInput.touch,
        hasHardwareBack: true,
        supportsHover: false,
      ),
      size: const Size(390, 844),
    );
    harness.controllers.app.openLiveTv();
    await tester.pumpAndSettle();

    expect(find.text('SVT1 HD SE'), findsOneWidget);
    expect(find.text('SVT1 SD SE'), findsOneWidget);
    expect(find.text('SVT1 FHD SE'), findsOneWidget);
    expect(find.byTooltip('Choose stream (3)'), findsNothing);
  });

  testWidgets('desktop Live keeps channels without tvg-id separate', (
    tester,
  ) async {
    final channels = const M3uParser().parse('''
#EXTM3U
#EXTINF:-1 group-title="Live",Unlinked HD
https://fixture.test/unlinked-hd.m3u8
#EXTINF:-1 group-title="Live",Unlinked SD
https://fixture.test/unlinked-sd.m3u8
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

    expect(find.widgetWithText(ListTile, 'Unlinked HD'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Unlinked SD'), findsOneWidget);
    expect(find.byTooltip('Choose stream (2)'), findsNothing);
  });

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
        tester.getRect(find.byKey(const ValueKey('epg-row-live'))).left,
        channelRect.right,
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

class _MemoryFavoriteRepository implements FavoriteRepository {
  final Set<(String, int)> favoriteKeys = {};

  @override
  Future<bool> isFavorite({
    required String playlistId,
    required int itemKey,
    String profileId = 'default',
  }) async => favoriteKeys.contains((playlistId, itemKey));

  @override
  Future<void> setFavorite({
    required String playlistId,
    required int itemKey,
    required bool favorite,
    String profileId = 'default',
  }) async {
    final key = (playlistId, itemKey);
    if (favorite) {
      favoriteKeys.add(key);
    } else {
      favoriteKeys.remove(key);
    }
  }
}

const _programmeDescription =
    'A local historian visits the old railway station and talks with the '
    'volunteers who are restoring it. The programme follows the work from '
    'the first drawings to the opening day, when the town can finally see '
    'the station in use again.';

class _FixtureLiveEpgRepository implements LiveEpgRepository {
  _FixtureLiveEpgRepository({this.longCurrent = false});

  final bool longCurrent;
  LiveEpgFailure? failure;
  int calls = 0;
  Completer<void>? gate;

  @override
  Future<LiveEpgGroupResult> loadNowNext(
    List<CatalogItemSummary> channels,
  ) async {
    calls++;
    await gate?.future;
    if (failure != null) {
      return LiveEpgGroupResult(
        schedules: const {},
        isAvailable: true,
        hasFailures: true,
        failure: failure,
      );
    }
    final now = DateTime.now().toUtc();
    final current = LiveEpgProgram(
      title: 'Fixture current programme',
      description: _programmeDescription,
      startsAt: now.subtract(
        longCurrent ? const Duration(hours: 4) : const Duration(minutes: 30),
      ),
      endsAt: now.add(
        longCurrent ? const Duration(hours: 4) : const Duration(minutes: 30),
      ),
    );
    final next = LiveEpgProgram(
      title: 'Fixture next programme',
      startsAt: current.endsAt,
      endsAt: current.endsAt.add(const Duration(hours: 1)),
    );
    final previous = LiveEpgProgram(
      title: 'Fixture previous programme',
      startsAt: current.startsAt.subtract(const Duration(minutes: 30)),
      endsAt: current.startsAt,
    );
    return LiveEpgGroupResult(
      isAvailable: true,
      schedules: {
        for (final channel in channels)
          channel.id: LiveEpgNowNext(
            current: current,
            next: next,
            programmes: [previous, current, next],
          ),
      },
    );
  }
}
