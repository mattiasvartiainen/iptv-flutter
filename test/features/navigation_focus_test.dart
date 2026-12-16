import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/app.dart';
import 'package:iptv_flutter/app/app_dependencies.dart';
import 'package:iptv_flutter/app/navigation/app_route.dart';
import 'package:iptv_flutter/app/navigation/navigation_controller.dart';
import 'package:iptv_flutter/features/player/player_controller.dart';
import 'package:iptv_flutter/features/settings/widgets/playlist_editor_dialog.dart';
import 'package:iptv_flutter/platform/platform_capabilities.dart';
import 'package:iptv_flutter/services/catalog/catalog_query.dart';
import 'package:iptv_flutter/services/catalog/catalog_query_service.dart';
import 'package:iptv_flutter/services/playback/fake_playback.dart';
import 'package:iptv_flutter/services/settings/settings_repository.dart';
import 'package:iptv_flutter/state/app_controller.dart';
import 'package:iptv_flutter/state/app_preferences_controller.dart';
import 'package:iptv_flutter/state/catalog_view_state.dart';
import 'package:iptv_flutter/state/playlists_controller.dart';
import 'package:iptv_flutter/ui/widgets/media_tile.dart';
import 'package:material_ui/material_ui.dart';

import '../support/catalog_fixtures.dart';
import '../support/in_memory_settings_repository.dart';

typedef _NavigationHarness = ({
  AppController app,
  NavigationController navigation,
  PlayerController player,
  PlaylistsController playlists,
  AppPreferencesController preferences,
  CatalogViewState catalog,
});

void _disposeHarness(_NavigationHarness harness) {
  harness.player.dispose();
  harness.playlists.dispose();
  harness.preferences.dispose();
  harness.catalog.dispose();
  harness.navigation.dispose();
}

Future<_NavigationHarness> _pumpRemoteFirstApp(
  WidgetTester tester, {
  PrimaryInput input = PrimaryInput.remote,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  final settings = InMemorySettingsRepository();
  const playlistId = 'cross-device-focus-playlist';
  await settings.upsertPlaylist(
    const PlaylistSourceConfig.url(
      playlistId: playlistId,
      name: 'Focus fixture',
      url: 'https://fixture.test/focus.m3u',
    ),
  );
  final catalog = CatalogViewState();
  final navigation = NavigationController();
  final preferences = AppPreferencesController(settingsRepository: settings);
  final playlists = PlaylistsController(
    catalogRepository: const FixtureCatalogRepository(),
    catalogQueryService: InMemoryCatalogQueryService(
      playlistId,
      fixtureCatalog,
    ),
    settingsRepository: settings,
    catalogView: catalog,
    navigationController: navigation,
    preferencesController: preferences,
  );
  final app = AppController(
    catalogView: catalog,
    navigationController: navigation,
  );
  final player = PlayerController(
    playbackAdapter: FakePlaybackAdapter(),
    navigationController: navigation,
  );
  final harness = (
    app: app,
    navigation: navigation,
    player: player,
    playlists: playlists,
    preferences: preferences,
    catalog: catalog,
  );
  addTearDown(() => _disposeHarness(harness));

  await tester.pumpWidget(
    IptvApp(
      dependencies: AppDependencies.forTesting(
        appController: app,
        playerController: player,
        playlistsController: playlists,
        preferencesController: preferences,
        capabilities: PlatformCapabilities(
          primaryInput: input,
          hasHardwareBack: false,
          supportsHover: input == PrimaryInput.pointer,
        ),
      ),
    ),
  );
  await playlists.refreshPlaylists();
  await playlists.loadPlaylist(playlistId, intent: PlaylistLoadIntent.setup);
  await tester.pumpAndSettle();
  return harness;
}

MediaTile? _focusedTile() => FocusManager.instance.primaryFocus?.context
    ?.findAncestorWidgetOfExactType<MediaTile>();

void main() {
  testWidgets('every rail destination retains focus after pointer selection', (
    tester,
  ) async {
    await _pumpRemoteFirstApp(tester);
    tester.view.physicalSize = const Size(1440, 900);
    await tester.pumpAndSettle();
    for (final label in [
      'Movies',
      'Series',
      'Live',
      'Search',
      'Settings',
      'Home',
    ]) {
      Finder destination() => find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text(label),
      );
      await tester.tap(destination());
      await tester.pumpAndSettle();
      expect(
        Focus.of(tester.element(destination())).hasPrimaryFocus,
        isTrue,
        reason: '$label must retain focus after activation',
      );
      await tester.pump(const Duration(seconds: 1));
      expect(Focus.of(tester.element(destination())).hasPrimaryFocus, isTrue);
    }
  });

  testWidgets('rail activation keeps Movies focused until Right is pressed', (
    tester,
  ) async {
    final harness = await _pumpRemoteFirstApp(tester);
    tester.view.physicalSize = const Size(1440, 900);
    await tester.pumpAndSettle();
    Finder railLabel(String label) => find.descendant(
      of: find.byType(NavigationRail),
      matching: find.text(label),
    );
    Focus.of(tester.element(railLabel('Movies'))).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(harness.navigation.currentRoute, isA<CatalogRoute>());
    expect(
      Focus.of(tester.element(railLabel('Movies'))).hasPrimaryFocus,
      isTrue,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(_focusedTile(), isNotNull);
  });

  testWidgets('returning to empty Home keeps its rail destination focused', (
    tester,
  ) async {
    final harness = await _pumpRemoteFirstApp(tester);
    tester.view.physicalSize = const Size(1440, 900);
    harness.catalog.unbind();
    harness.app.openMovies();
    await tester.pumpAndSettle();
    Finder home() => find.descendant(
      of: find.byType(NavigationRail),
      matching: find.text('Home'),
    );
    await tester.tap(home());
    await tester.pumpAndSettle();
    expect(harness.navigation.currentRoute, isA<HomeRoute>());
    expect(Focus.of(tester.element(home())).hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    final live = find.descendant(
      of: find.byType(NavigationRail),
      matching: find.text('Live'),
    );
    expect(Focus.of(tester.element(live)).hasPrimaryFocus, isTrue);
  });

  for (final platform in [TargetPlatform.windows, TargetPlatform.linux]) {
    testWidgets('$platform keyboard-only Settings and editor journey', (
      tester,
    ) async {
      final harness = await _pumpRemoteFirstApp(
        tester,
        input: PrimaryInput.pointer,
      );
      tester.view.physicalSize = const Size(1440, 900);
      await tester.pumpAndSettle();
      final settingsLabel = find.descendant(
        of: find.widgetWithText(TextButton, 'Settings'),
        matching: find.text('Settings'),
      );
      final settingsFocus = Focus.of(tester.element(settingsLabel));
      for (var step = 0; step < 80 && !settingsFocus.hasPrimaryFocus; step++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
      }
      expect(settingsFocus.hasPrimaryFocus, isTrue);
      expect(harness.navigation.currentRoute, isA<HomeRoute>());
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(harness.navigation.currentRoute, isA<SettingsRoute>());

      final addFocus = Focus.of(tester.element(find.text('Add playlist')));
      for (var step = 0; step < 80 && !addFocus.hasPrimaryFocus; step++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
      }
      expect(addFocus.hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      final editor = find.byType(PlaylistEditorScreen);
      expect(editor, findsOneWidget);
      final nameField = find
          .descendant(of: editor, matching: find.byType(EditableText))
          .first;
      final name = tester.widget<EditableText>(nameField);
      expect(name.focusNode.hasPrimaryFocus, isTrue);
      await tester.enterText(nameField, 'Keyboard name');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(name.controller.selection.baseOffset, 'Keyboard name'.length - 1);
      expect(name.focusNode.hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(PlaylistEditorScreen), findsNothing);
      expect(addFocus.hasPrimaryFocus, isTrue);
      expect(harness.navigation.currentRoute, isA<SettingsRoute>());
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant({platform}));
  }

  testWidgets('nested root dialogs keep focus until the last dialog closes', (
    tester,
  ) async {
    final harness = await _pumpRemoteFirstApp(
      tester,
      input: PrimaryInput.pointer,
    );
    harness.app.openSettings();
    await tester.pumpAndSettle();
    final addFocus = Focus.of(tester.element(find.text('Add playlist')));
    addFocus.requestFocus();
    await tester.pump();
    final rootContext = tester.element(find.byType(AppShell));
    final navigator = Navigator.of(rootContext, rootNavigator: true);
    unawaited(
      navigator.push(
        DialogRoute<void>(
          context: rootContext,
          builder: (_) => const AlertDialog(
            title: Text('Outer dialog'),
            content: TextField(autofocus: true),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    unawaited(
      navigator.push(
        DialogRoute<void>(
          context: rootContext,
          builder: (_) => const AlertDialog(
            title: Text('Nested dialog'),
            content: TextField(autofocus: true),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final nestedFocus = tester
        .widget<EditableText>(
          find.descendant(
            of: find.widgetWithText(AlertDialog, 'Nested dialog'),
            matching: find.byType(EditableText),
          ),
        )
        .focusNode;
    expect(nestedFocus.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Nested dialog'), findsNothing);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(addFocus.hasPrimaryFocus, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(
      addFocus.hasPrimaryFocus,
      isTrue,
      reason:
          'Invoker is $addFocus; primary focus is ${FocusManager.instance.primaryFocus}',
    );
  });

  testWidgets('reopened root dialog prevents stale focus restoration', (
    tester,
  ) async {
    final harness = await _pumpRemoteFirstApp(
      tester,
      input: PrimaryInput.pointer,
    );
    harness.app.openSettings();
    await tester.pumpAndSettle();
    final add = find.text('Add playlist');
    final addContext = tester.element(add);
    final addFocus = Focus.of(tester.element(add));
    addFocus.requestFocus();
    await tester.pump();

    unawaited(
      showDialog<void>(
        context: addContext,
        builder: (_) => const AlertDialog(
          title: Text('Initial dialog'),
          content: TextField(autofocus: true),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Navigator.of(addContext, rootNavigator: true).pop();
    unawaited(
      showDialog<void>(
        context: addContext,
        builder: (_) => const AlertDialog(
          title: Text('Reopened dialog'),
          content: TextField(autofocus: true),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final reopenedFocus = tester
        .widget<EditableText>(
          find.descendant(
            of: find.widgetWithText(AlertDialog, 'Reopened dialog'),
            matching: find.byType(EditableText),
          ),
        )
        .focusNode;
    expect(reopenedFocus.hasPrimaryFocus, isTrue);
    expect(addFocus.hasPrimaryFocus, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(
      addFocus.hasPrimaryFocus,
      isTrue,
      reason:
          'Invoker is $addFocus; primary focus is ${FocusManager.instance.primaryFocus}',
    );
  });

  testWidgets('closing a dialog does not restore focus to a covered page', (
    tester,
  ) async {
    final harness = await _pumpRemoteFirstApp(
      tester,
      input: PrimaryInput.pointer,
    );
    harness.app.openSettings();
    await tester.pumpAndSettle();
    final addFocus = Focus.of(tester.element(find.text('Add playlist')));
    addFocus.requestFocus();
    await tester.pump();

    final rootContext = tester.element(find.byType(AppShell));
    final navigator = Navigator.of(rootContext, rootNavigator: true);
    unawaited(
      navigator.push(
        DialogRoute<void>(
          context: rootContext,
          builder: (_) => const AlertDialog(
            title: Text('Focus dialog'),
            content: TextField(autofocus: true),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    navigator.pop();
    harness.app.openMovies();
    await tester.pumpAndSettle();
    expect(harness.navigation.currentRoute, isA<CatalogRoute>());
    expect(addFocus.hasPrimaryFocus, isFalse);
    expect(_focusedTile(), isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Tab can leave content and Shift+Tab reverses the boundary', (
    tester,
  ) async {
    final harness = await _pumpRemoteFirstApp(tester);
    tester.view.physicalSize = const Size(1440, 900);
    harness.app.openMovies();
    await tester.pumpAndSettle();
    expect(_focusedTile(), isNotNull);
    FocusNode? previous;
    FocusNode? navigationFocus;
    for (var step = 0; step < 60; step++) {
      previous = FocusManager.instance.primaryFocus;
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      final focused = FocusManager.instance.primaryFocus;
      if (focused?.context?.findAncestorWidgetOfExactType<NavigationRail>() !=
          null) {
        navigationFocus = focused;
        break;
      }
    }
    expect(
      navigationFocus,
      isNotNull,
      reason: 'Tab must escape the content scope',
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, same(previous));
    expect(harness.navigation.currentRoute, isA<CatalogRoute>());
  });

  testWidgets('compact Tab reaches toolbar, bottom navigation and content', (
    tester,
  ) async {
    final harness = await _pumpRemoteFirstApp(tester);
    final visited = <FocusNode>{};
    final start = FocusManager.instance.primaryFocus!;
    var returned = false;
    for (var step = 0; step < 80; step++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      final focused = FocusManager.instance.primaryFocus!;
      visited.add(focused);
      if (focused == start) {
        returned = true;
        break;
      }
    }
    expect(returned, isTrue, reason: 'Tab must form one whole-page cycle');
    for (final tooltip in ['Search', 'Settings', 'Show list view']) {
      final control = find
          .descendant(of: find.byTooltip(tooltip), matching: find.byType(Icon))
          .first;
      expect(visited, contains(Focus.of(tester.element(control))));
    }
    for (final label in ['Home', 'Live', 'Movies', 'Series']) {
      final control = find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text(label),
      );
      expect(visited, contains(Focus.of(tester.element(control))));
    }
    expect(harness.navigation.currentRoute, isA<HomeRoute>());
  });

  testWidgets('D-pad returns from content to rail and restores its item', (
    tester,
  ) async {
    final harness = await _pumpRemoteFirstApp(tester);
    tester.view.physicalSize = const Size(1000, 900);
    harness.app.openMovies();
    await tester.pumpAndSettle();
    final itemFocus = FocusManager.instance.primaryFocus;
    final title = _focusedTile()!.title;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<NavigationRail>(),
      isNotNull,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, same(itemFocus));
    expect(_focusedTile()?.title, title);
    expect(harness.navigation.currentRoute, isA<CatalogRoute>());
  });

  testWidgets('remote-first navigation adapts across the viewport matrix', (
    tester,
  ) async {
    final harness = await _pumpRemoteFirstApp(tester);
    final matrix = [
      (size: const Size(390, 844), compact: true, extended: false),
      (size: const Size(800, 360), compact: true, extended: false),
      (size: const Size(800, 1000), compact: false, extended: false),
      (size: const Size(1440, 900), compact: false, extended: true),
      (size: const Size(1920, 1080), compact: false, extended: true),
    ];

    for (final viewport in matrix) {
      tester.view.physicalSize = viewport.size;
      await tester.pumpAndSettle();
      expect(
        find.byType(NavigationBar),
        viewport.compact ? findsOneWidget : findsNothing,
      );
      expect(
        find.byType(NavigationRail),
        viewport.compact ? findsNothing : findsOneWidget,
      );
      if (!viewport.compact) {
        expect(
          tester.widget<NavigationRail>(find.byType(NavigationRail)).extended,
          viewport.extended,
        );
      }
      expect(
        Theme.of(
          tester.element(find.byType(AppShell)),
        ).textTheme.bodyMedium?.fontSize,
        18,
      );
      expect(tester.takeException(), isNull);
    }

    harness.app.openMovies();
    await tester.pumpAndSettle();
    final movie = harness.catalog.items.items.first;
    expect(_focusedTile()?.title, movie.title);
    expect(find.widgetWithText(MediaTile, movie.title), findsOneWidget);
  });

  testWidgets(
    'rail and bottom navigation move focus into content and Back restores it',
    (tester) async {
      final harness = await _pumpRemoteFirstApp(tester);
      const movieRoute = CatalogRoute(CatalogItemKind.movie);

      tester.view.physicalSize = const Size(1440, 900);
      harness.app.openMovies();
      await tester.pumpAndSettle();
      final movie = harness.catalog.items.items.first;
      final railLiveLabel = find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text('Live'),
      );
      Focus.of(tester.element(railLiveLabel)).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(_focusedTile(), isNotNull);
      expect(_focusedTile()?.title, movie.title);

      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(harness.navigation.currentRoute, isA<DetailsRoute>());
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(harness.navigation.currentRoute, same(movieRoute));
      expect(_focusedTile()?.title, movie.title);

      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsOneWidget);
      final liveDestination = find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Live'),
      );
      Focus.of(tester.element(liveDestination)).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(_focusedTile(), isNotNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('compact touch navigation reaches Search and Settings', (
    tester,
  ) async {
    final harness = await _pumpRemoteFirstApp(tester);
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    expect(harness.navigation.currentRoute, isA<SearchRoute>());
    expect(find.byType(EditableText), findsOneWidget);

    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    expect(harness.navigation.currentRoute, isA<SettingsRoute>());
    expect(tester.takeException(), isNull);
  });
}
