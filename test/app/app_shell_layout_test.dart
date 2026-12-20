import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/app.dart';
import 'package:iptv_flutter/app/app_dependencies.dart';
import 'package:iptv_flutter/app/navigation/app_route.dart';
import 'package:iptv_flutter/app/navigation/navigation_controller.dart';
import 'package:iptv_flutter/features/player/player_controller.dart';
import 'package:iptv_flutter/platform/platform_capabilities.dart';
import 'package:iptv_flutter/services/catalog/catalog_query.dart';
import 'package:iptv_flutter/services/catalog/catalog_query_service.dart';
import 'package:iptv_flutter/services/catalog/catalog_repository.dart';
import 'package:iptv_flutter/services/catalog/m3u_parser.dart';
import 'package:iptv_flutter/services/errors/app_issue.dart';
import 'package:iptv_flutter/services/playback/fake_playback.dart';
import 'package:iptv_flutter/services/settings/app_preferences.dart';
import 'package:iptv_flutter/state/app_controller.dart';
import 'package:iptv_flutter/state/app_preferences_controller.dart';
import 'package:iptv_flutter/state/catalog_view_state.dart';
import 'package:iptv_flutter/state/playlists_controller.dart';
import 'package:iptv_flutter/ui/theme/app_theme.dart';
import 'package:iptv_flutter/ui/theme/app_tokens.dart';
import 'package:material_ui/material_ui.dart';

import '../support/app_harness.dart';
import '../support/catalog_fixtures.dart';
import '../support/in_memory_settings_repository.dart';

void main() {
  for (final remote in [false, true]) {
    testWidgets(
      'playlist warning is visible and actionable with ${remote ? 'remote' : 'large phone text'}',
      (tester) async {
        final repository = _WarningRepository();
        await pumpIptvApp(
          tester,
          catalogRepository: repository,
          catalogQueryService: InMemoryCatalogQueryService(
            'test-fixture-playlist',
            fixtureCatalog,
          ),
          size: remote ? const Size(1280, 800) : const Size(320, 844),
          textScale: remote ? 1 : 2,
          capabilities: PlatformCapabilities(
            primaryInput: remote ? PrimaryInput.remote : PrimaryInput.touch,
            hasHardwareBack: true,
            supportsHover: false,
          ),
        );
        expect(
          find.byKey(const ValueKey('active-playlist-warning')),
          findsOneWidget,
        );
        expect(
          find.textContaining('Check the playlist address'),
          findsOneWidget,
        );
        final settings = find.widgetWithText(TextButton, 'Playlist settings');
        await tester.tap(settings);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        repository.warning = null;
        final retry = find.widgetWithText(TextButton, 'Retry playlist');
        if (remote) {
          Focus.of(
            tester.element(
              find.descendant(of: retry, matching: find.text('Retry playlist')),
            ),
          ).requestFocus();
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        } else {
          await tester.tap(retry);
        }
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('active-playlist-warning')),
          findsNothing,
        );
        expect(repository.loads, 2);
        expect(tester.takeException(), isNull);
      },
    );
  }
  for (final textScale in [1.0, 2.0]) {
    testWidgets('compact brand shows the owl before its title at $textScale', (
      tester,
    ) async {
      await pumpIptvApp(
        tester,
        size: Size(textScale == 1 ? 390 : 320, 844),
        textScale: textScale,
      );
      final logo = find.descendant(
        of: find.byType(AppBar),
        matching: find.byType(Image),
      );
      final title = find.text('Bubo IPTV Player');
      expect(logo, findsOneWidget);
      expect(tester.getRect(logo).right, lessThan(tester.getRect(title).left));
      expect(tester.getRect(title).width, greaterThan(0));
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      expect(logo, findsNothing);
      expect(find.byTooltip('Back'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(logo, findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'Bubo header centers navigation and preserves route on theme change',
    (tester) async {
      final harness = await pumpIptvApp(
        tester,
        size: const Size(1440, 900),
        capabilities: const PlatformCapabilities(
          primaryInput: PrimaryInput.pointer,
          hasHardwareBack: false,
          supportsHover: true,
        ),
      );
      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).title,
        'Bubo IPTV Player',
      );
      final logo = find.byWidgetPredicate(
        (widget) => widget is Image && widget.image is ResizeImage,
      );
      expect(logo, findsOneWidget);
      expect(tester.getRect(logo).right, lessThan(80));
      final home = find.widgetWithText(TextButton, 'Home');
      final settings = find.widgetWithText(TextButton, 'Settings');
      expect(
        (tester.getRect(home).left + tester.getRect(settings).right) / 2,
        closeTo(720, 1),
      );
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('desktop-top-menu')),
          matching: find.widgetWithText(TextButton, 'Movies'),
        ),
      );
      await tester.pumpAndSettle();
      final view = harness.controllers.app.catalogView;
      final ids = view.items.items.map((item) => item.id).toList();
      final group = view.selectedGroupId;
      final route = harness.controllers.app.navigationController.currentRoute;
      final focus = Focus.of(
        tester.element(
          find.descendant(
            of: find.widgetWithText(TextButton, 'Movies'),
            matching: find.text('Movies'),
          ),
        ),
      );
      focus.requestFocus();
      await tester.pump();
      await harness.controllers.preferences.setThemePreset(
        AppThemePreset.twilight,
      );
      await tester.pumpAndSettle();
      expect(
        harness.controllers.app.navigationController.currentRoute,
        same(route),
      );
      expect(view.selectedGroupId, group);
      expect(view.items.items.map((item) => item.id), ids);
      expect(focus.hasPrimaryFocus, isTrue);
      expect(
        Theme.of(tester.element(home)).colorScheme,
        AppTheme.dark(preset: AppThemePreset.twilight).colorScheme,
      );
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      Focus.of(tester.element(find.text('Settings'))).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        harness.controllers.app.navigationController.currentRoute,
        isA<SettingsRoute>(),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        harness.controllers.app.navigationController.currentRoute,
        same(route),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'pointer layout keeps top navigation and section groups visible',
    (tester) async {
      final service = InMemoryCatalogQueryService(
        'test-fixture-playlist',
        const M3uParser().parse(firstGroupsPlaylistText),
      );
      final harness = await pumpIptvApp(
        tester,
        catalogQueryService: service,
        size: const Size(1280, 800),
        capabilities: const PlatformCapabilities(
          primaryInput: PrimaryInput.pointer,
          hasHardwareBack: false,
          supportsHover: true,
        ),
      );
      for (final label in [
        'Home',
        'Live',
        'Movies',
        'Series',
        'Search',
        'Settings',
      ]) {
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('desktop-top-menu')),
            matching: find.widgetWithText(TextButton, label),
          ),
          findsOneWidget,
        );
      }
      expect(find.byType(NavigationRail), findsNothing);
      Focus.of(tester.element(find.text('Live'))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ListTile, 'Alpha Live'), findsOneWidget);
      expect(find.text('Groups: Sweden'), findsNothing);
      Focus.of(tester.element(find.text('Alpha Live'))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Movies'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ListTile, 'Alpha Movies'), findsOneWidget);
      await tester.tap(find.widgetWithText(ListTile, 'Alpha Movies'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Series'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ListTile, 'Alpha Series'), findsOneWidget);
      await tester.tap(find.widgetWithText(ListTile, 'Alpha Series'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Live'));
      await tester.pumpAndSettle();
      expect(
        harness.controllers.app.catalogView.items.items.single.title,
        'A channel',
      );
      await tester.tap(find.widgetWithText(TextButton, 'Movies'));
      await tester.pumpAndSettle();
      expect(
        harness.controllers.app.catalogView.items.items.single.title,
        'A movie',
      );
      await tester.tap(find.widgetWithText(TextButton, 'Series'));
      await tester.pumpAndSettle();
      expect(
        harness.controllers.app.catalogView.series.items.single.title,
        'A Show',
      );
      tester.view.physicalSize = const Size(500, 700);
      await tester.pumpAndSettle();
      expect(find.text('GROUPS'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Live'));
      await tester.pumpAndSettle();
      expect(find.text('GROUPS'), findsOneWidget);
      tester.view.physicalSize = const Size(320, 700);
      await tester.pumpAndSettle();
      expect(find.text('GROUPS'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  test('responsive page insets follow the approved width classes', () {
    expect(AppTokens.pageInsetFor(390), 16);
    expect(AppTokens.pageInsetFor(800), 24);
    expect(AppTokens.pageInsetFor(1440), 40);
    expect(AppTokens.searchPaddingFor(390).left, 16);
  });

  testWidgets(
    'shell adapts navigation and preserves the current route and loaded page',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final settings = InMemorySettingsRepository();
      final catalogView = CatalogViewState();
      final navigation = NavigationController();
      final preferences = AppPreferencesController(
        settingsRepository: settings,
      );
      final playlists = PlaylistsController(
        catalogRepository: const FixtureCatalogRepository(),
        settingsRepository: settings,
        catalogView: catalogView,
        navigationController: navigation,
        preferencesController: preferences,
      );
      final app = AppController(
        catalogView: catalogView,
        navigationController: navigation,
      );
      final player = PlayerController(
        playbackAdapter: FakePlaybackAdapter(),
        navigationController: navigation,
      );
      addTearDown(() {
        player.dispose();
        playlists.dispose();
        preferences.dispose();
        catalogView.dispose();
        navigation.dispose();
      });

      const playlistId = 'adaptive-layout-playlist';
      final queryService = InMemoryCatalogQueryService(
        playlistId,
        fixtureCatalog,
      );
      await catalogView.bind(service: queryService, playlistId: playlistId);
      await catalogView.showItems(CatalogItemKind.movie);
      const movieRoute = CatalogRoute(CatalogItemKind.movie);
      navigation.resetTo(movieRoute);
      final displayedIds = catalogView.items.items
          .map((item) => item.id)
          .toList();

      await tester.pumpWidget(
        IptvApp(
          dependencies: AppDependencies.forTesting(
            appController: app,
            playerController: player,
            playlistsController: playlists,
            preferencesController: preferences,
            capabilities: const PlatformCapabilities(
              primaryInput: PrimaryInput.touch,
              hasHardwareBack: true,
              supportsHover: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);
      expect(find.byTooltip('Search'), findsOneWidget);
      expect(find.byTooltip('Settings'), findsOneWidget);

      tester.view.physicalSize = const Size(800, 1000);
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byType(NavigationRail), findsOneWidget);
      expect(
        tester.widget<NavigationRail>(find.byType(NavigationRail)).extended,
        false,
      );
      expect(navigation.currentRoute, same(movieRoute));
      expect(catalogView.items.items.map((item) => item.id), displayedIds);

      tester.view.physicalSize = const Size(1440, 900);
      await tester.pumpAndSettle();
      expect(
        tester.widget<NavigationRail>(find.byType(NavigationRail)).extended,
        true,
      );
      expect(navigation.currentRoute, same(movieRoute));

      tester.view.physicalSize = const Size(1440, 480);
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);
      expect(navigation.currentRoute, same(movieRoute));
      expect(catalogView.items.items.map((item) => item.id), displayedIds);

      await tester.tap(find.byTooltip('Search'));
      await tester.pumpAndSettle();
      expect(navigation.currentRoute, isA<SearchRoute>());
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      expect(navigation.currentRoute, isA<SettingsRoute>());
    },
  );
}

class _WarningRepository implements CatalogRepository {
  AppIssue? warning = const AppIssue(
    kind: AppIssueKind.invalidUrl,
    source: AppIssueSource.playlistImport,
    title: 'Playlist address not found',
    message: 'Check the playlist address in Settings.',
  );
  int loads = 0;

  @override
  Future<CatalogLoadResult> load({
    required String playlistUrl,
    String? playlistId,
    String? playlistName,
    CatalogLoadPolicy policy = CatalogLoadPolicy.cacheFirst,
    CatalogImportProgressCallback? onProgress,
  }) async {
    loads++;
    return CatalogLoadResult(
      playlistId: playlistId,
      itemCount: fixtureCatalog.length,
      warning: warning,
    );
  }
}
