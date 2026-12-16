import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/app.dart';
import 'package:iptv_flutter/app/app_dependencies.dart';
import 'package:iptv_flutter/app/navigation/app_route.dart';
import 'package:iptv_flutter/app/navigation/navigation_controller.dart';
import 'package:iptv_flutter/features/player/player_controller.dart';
import 'package:iptv_flutter/features/settings/widgets/playlist_editor_dialog.dart';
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

typedef _FocusHarness = ({
  AppController app,
  PlayerController player,
  PlaylistsController playlists,
  AppPreferencesController preferences,
  CatalogViewState catalog,
});

void _disposeHarness(_FocusHarness harness) {
  harness.player.dispose();
  harness.playlists.dispose();
  harness.preferences.dispose();
  harness.catalog.dispose();
  harness.app.navigationController.dispose();
}

Future<_FocusHarness> _pumpLoadedApp(
  WidgetTester tester, {
  bool loadPlaylist = true,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1440, 900);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  final settings = InMemorySettingsRepository();
  const playlistId = 'navigation-focus-playlist';
  await settings.upsertPlaylist(
    const PlaylistSourceConfig.url(
      playlistId: playlistId,
      name: 'Fixture',
      url: 'https://fixture.test/playlist.m3u',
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
      ),
    ),
  );
  await playlists.refreshPlaylists();
  if (loadPlaylist) {
    await playlists.loadPlaylist(playlistId, intent: PlaylistLoadIntent.setup);
  }
  await tester.pumpAndSettle();
  return harness;
}

MediaTile? _focusedTile() => FocusManager.instance.primaryFocus?.context
    ?.findAncestorWidgetOfExactType<MediaTile>();

void main() {
  for (final operation in ['Add playlist', 'Edit']) {
    testWidgets('$operation contains traversal, resize and foreground focus', (
      tester,
    ) async {
      final harness = await _pumpLoadedApp(tester);
      harness.app.openSettings();
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(operation).first);
      await tester.tap(find.text(operation).first);
      await tester.pumpAndSettle();
      final editorScreen = find.byType(PlaylistEditorScreen);
      final editorRoute = ModalRoute.of(tester.element(editorScreen));
      void expectEditorFocus() {
        final focusedContext = FocusManager.instance.primaryFocus?.context;
        expect(focusedContext, isNotNull);
        expect(ModalRoute.of(focusedContext!), same(editorRoute));
      }

      for (var step = 0; step < 20; step++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        expectEditorFocus();
      }
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      for (var step = 0; step < 20; step++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        expectEditorFocus();
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      for (final key in [
        LogicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowLeft,
        LogicalKeyboardKey.arrowRight,
      ]) {
        for (var step = 0; step < 5; step++) {
          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
          expectEditorFocus();
        }
      }
      tester.view.physicalSize = const Size(800, 600);
      await tester.pumpAndSettle();
      expectEditorFocus();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      FocusManager.instance.primaryFocus!.unfocus();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expectEditorFocus();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expectEditorFocus();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(PlaylistEditorScreen), findsNothing);
      expect(
        harness.app.navigationController.currentRoute,
        isA<SettingsRoute>(),
      );
    });
  }

  testWidgets('playlist delete expands inline and Back cancels it', (
    tester,
  ) async {
    final harness = await _pumpLoadedApp(tester);
    harness.app.openSettings();
    await tester.pumpAndSettle();
    final deleteAction = find.text('Delete').first;
    await tester.ensureVisible(deleteAction);
    await tester.tap(deleteAction);
    await tester.pumpAndSettle();

    expect(find.text('Delete "Fixture" and its catalog?'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Delete "Fixture" and its catalog?'), findsNothing);
    expect(find.text('Fixture'), findsOneWidget);

    await tester.tap(find.text('Delete').first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Delete playlist'));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Fixture'), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('late Home data focus cannot steal an open root modal', (
    tester,
  ) async {
    final harness = await _pumpLoadedApp(tester);
    final context = tester.element(find.byType(AppShell));
    final dialogClosed = showDialog<void>(
      context: context,
      builder: (_) => const AlertDialog(
        title: Text('Modal focus guard'),
        content: TextField(autofocus: true),
      ),
    );
    await tester.pumpAndSettle();
    final field = tester.widget<EditableText>(find.byType(EditableText));
    await harness.preferences.setShowHomeLiveTv(false);
    await tester.pumpAndSettle();
    expect(field.focusNode.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await dialogClosed;
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('Search keyboard submission preserves the search field focus', (
    tester,
  ) async {
    final harness = await _pumpLoadedApp(tester);
    harness.app.openSearch();
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'News');
    final search = tester.widget<EditableText>(find.byType(EditableText));
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(search.focusNode.hasPrimaryFocus, isTrue);
    expect(harness.app.navigationController.currentRoute, isA<SearchRoute>());
  });

  testWidgets('text Next moves focus within the playlist editor page', (
    tester,
  ) async {
    final harness = await _pumpLoadedApp(tester);
    harness.app.openSettings();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add playlist'));
    await tester.pumpAndSettle();
    final editor = find.byType(PlaylistEditorScreen);
    final editorRoute = ModalRoute.of(tester.element(editor));
    final field = find
        .descendant(of: editor, matching: find.byType(EditableText))
        .first;
    await tester.enterText(field, 'TV playlist');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pumpAndSettle();
    final focusedContext = FocusManager.instance.primaryFocus?.context;
    expect(focusedContext, isNotNull);
    expect(
      ModalRoute.of(focusedContext!),
      same(editorRoute),
      reason: 'Text-field actions must keep focus on the playlist editor page',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<PlaylistEditorScreen>(),
      isNotNull,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(PlaylistEditorScreen), findsNothing);
    expect(harness.app.navigationController.currentRoute, isA<SettingsRoute>());
  });

  testWidgets('empty Home starts with an actionable control focused', (
    tester,
  ) async {
    await _pumpLoadedApp(tester, loadPlaylist: false);
    final focused = FocusManager.instance.primaryFocus;
    expect(focused, isNotNull);
    expect(focused, isNot(isA<FocusScopeNode>()));
    expect(
      focused!.context?.findAncestorWidgetOfExactType<InkWell>(),
      isNotNull,
    );
  });

  testWidgets('Settings acquires focus and recovers without a key press', (
    tester,
  ) async {
    final harness = await _pumpLoadedApp(tester);
    harness.app.openSettings();
    await tester.pumpAndSettle();

    final focused = FocusManager.instance.primaryFocus;
    expect(focused, isNotNull);
    expect(focused, isNot(isA<FocusScopeNode>()));
    expect(
      focused!.context?.findAncestorWidgetOfExactType<InkWell>(),
      isNotNull,
    );

    FocusManager.instance.primaryFocus!.unfocus();
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, same(focused));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, isNot(same(focused)));
  });

  testWidgets('D-pad recovers an actionable control after focus is lost', (
    tester,
  ) async {
    await _pumpLoadedApp(tester);
    FocusManager.instance.primaryFocus!.unfocus();
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();

    final focused = FocusManager.instance.primaryFocus;
    expect(focused, isNotNull);
    expect(focused, isNot(isA<FocusScopeNode>()));
    expect(
      focused!.context?.findAncestorWidgetOfExactType<InkWell>(),
      isNotNull,
    );
  });

  testWidgets('foreground return restores a control when focus was lost', (
    tester,
  ) async {
    await _pumpLoadedApp(tester, loadPlaylist: false);
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    FocusManager.instance.primaryFocus!.unfocus();
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, isA<FocusScopeNode>());

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    final focused = FocusManager.instance.primaryFocus;
    expect(focused, isNotNull);
    expect(focused, isNot(isA<FocusScopeNode>()));
    expect(
      focused!.context?.findAncestorWidgetOfExactType<InkWell>(),
      isNotNull,
    );
  });

  testWidgets('Home and Catalog focus their first available tile', (
    tester,
  ) async {
    final harness = await _pumpLoadedApp(tester);
    expect(_focusedTile()?.title, harness.catalog.homeLive.first.title);

    harness.app.openMovies();
    await tester.pumpAndSettle();
    final firstMovie = harness.catalog.items.items.first;
    expect(_focusedTile()?.title, firstMovie.title);

    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(_focusedTile()?.title, firstMovie.title);
  });

  testWidgets('Home falls back to its next populated section after removal', (
    tester,
  ) async {
    final harness = await _pumpLoadedApp(tester);
    expect(_focusedTile()?.title, harness.catalog.homeLive.first.title);

    await harness.preferences.setShowHomeLiveTv(false);
    await tester.pumpAndSettle();

    expect(_focusedTile()?.title, harness.catalog.homeMovies.first.title);
  });

  testWidgets('Details focuses Play and Back restores the prior catalog tile', (
    tester,
  ) async {
    final harness = await _pumpLoadedApp(tester);
    harness.app.openMovies();
    await tester.pumpAndSettle();
    final focusedItem = harness.catalog.items.items.first;
    expect(_focusedTile()?.title, focusedItem.title);

    await harness.app.openDetailsById(focusedItem.id);
    await tester.pumpAndSettle();
    final playLabel = find.text('Play selected stream');
    expect(playLabel, findsOneWidget);
    expect(Focus.of(tester.element(playLabel)).hasPrimaryFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(harness.app.navigationController.currentRoute, isA<CatalogRoute>());
    expect(_focusedTile()?.title, focusedItem.title);
  });

  testWidgets('Search and playlist editor routes focus their primary actions', (
    tester,
  ) async {
    final harness = await _pumpLoadedApp(tester);
    harness.app.openSearch();
    await tester.pumpAndSettle();
    final searchField = find.byType(EditableText);
    expect(
      identical(
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<EditableText>(),
        tester.widget<EditableText>(searchField),
      ),
      isTrue,
    );

    harness.app.openSettings();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add playlist'));
    await tester.pumpAndSettle();
    final editorScreen = find.byType(PlaylistEditorScreen);
    expect(editorScreen, findsOneWidget);
    final nameField = find
        .descendant(of: editorScreen, matching: find.byType(EditableText))
        .first;
    expect(
      identical(
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<EditableText>(),
        tester.widget<EditableText>(nameField),
      ),
      isTrue,
      reason:
          'Primary focus is ${FocusManager.instance.primaryFocus}; '
          'context widget is '
          '${FocusManager.instance.primaryFocus?.context?.widget.runtimeType}.',
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(editorScreen, findsNothing);
    expect(harness.app.navigationController.currentRoute, isA<SettingsRoute>());
    expect(find.text('Add playlist'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(harness.app.navigationController.currentRoute, isA<SearchRoute>());

    harness.app.openSettings();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete').first);
    await tester.pumpAndSettle();
    final deleteAction = find.text('Delete playlist');
    expect(Focus.of(tester.element(deleteAction)).hasPrimaryFocus, isTrue);
  });
}
