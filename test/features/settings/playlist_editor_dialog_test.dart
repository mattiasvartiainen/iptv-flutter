import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/app.dart';
import 'package:iptv_flutter/app/app_dependencies.dart';
import 'package:iptv_flutter/app/navigation/app_route.dart';
import 'package:iptv_flutter/app/navigation/navigation_controller.dart';
import 'package:iptv_flutter/features/player/player_controller.dart';
import 'package:iptv_flutter/features/settings/widgets/playlist_editor_dialog.dart';
import 'package:iptv_flutter/features/settings/widgets/playlist_error_details.dart';
import 'package:iptv_flutter/features/settings/widgets/playlist_pairing_dialog.dart';
import 'package:iptv_flutter/features/settings/widgets/playlist_section.dart';
import 'package:iptv_flutter/models/content_item.dart';
import 'package:iptv_flutter/services/catalog/catalog_query.dart';
import 'package:iptv_flutter/services/catalog/catalog_query_service.dart';
import 'package:iptv_flutter/services/catalog/catalog_repository.dart';
import 'package:iptv_flutter/services/playback/fake_playback.dart';
import 'package:iptv_flutter/services/settings/settings_repository.dart';
import 'package:iptv_flutter/services/sources/playlist_pairing_server.dart';
import 'package:iptv_flutter/services/sources/source_contracts.dart';
import 'package:iptv_flutter/services/sources/source_verifier.dart';
import 'package:iptv_flutter/state/app_controller.dart';
import 'package:iptv_flutter/state/app_preferences_controller.dart';
import 'package:iptv_flutter/state/catalog_view_state.dart';
import 'package:iptv_flutter/state/playlists_controller.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/catalog_fixtures.dart';
import '../../support/in_memory_settings_repository.dart';

const _url =
    'https://provider.test/get.php?username=private-user&password=private-pass&type=m3u_plus&output=ts&custom=keep';
const _verified = XtreamAuthResult(
  verification: SourceVerificationState.verified,
  accountState: SourceAccountState.active,
);

void main() {
  testWidgets('remote selects startup interval and it persists after Back', (
    tester,
  ) async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    final playlist = await fixture.settings.upsertPlaylist(
      const PlaylistSourceConfig.url(
        name: 'Existing',
        url: 'https://provider.test/list.m3u',
      ),
    );
    await fixture.open(tester, playlist: playlist);
    final dropdown = find.byType(DropdownButtonFormField<RefreshMode>);
    await tester.ensureVisible(dropdown);
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Every startup'), findsOneWidget);
    expect(
      fixture.settings.refreshSettings[playlist.playlistId]?.refreshMode,
      RefreshMode.onStartup,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(PlaylistEditorScreen), findsNothing);
    expect(
      fixture.settings.refreshSettings[playlist.playlistId]?.refreshMode,
      RefreshMode.onStartup,
    );
    expect(fixture.settings.saved, hasLength(1));
  });

  testWidgets('failed interval save restores selection and allows retry', (
    tester,
  ) async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    final playlist = await fixture.settings.upsertPlaylist(
      const PlaylistSourceConfig.url(
        name: 'Existing',
        url: 'https://provider.test/list.m3u',
      ),
      refreshMode: RefreshMode.every3Days,
    );
    fixture.settings.failRefreshModeSave = true;
    await fixture.open(tester, playlist: playlist);
    await tester.tap(find.text('Every 3 days'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Every day').last);
    await tester.pumpAndSettle();
    expect(
      find.text('Could not save update interval. Try again.'),
      findsOneWidget,
    );
    expect(find.text('Every 3 days'), findsOneWidget);
    expect(
      fixture.settings.refreshSettings[playlist.playlistId]?.refreshMode,
      RefreshMode.every3Days,
    );
    fixture.settings.failRefreshModeSave = false;
    await tester.tap(find.text('Every 3 days'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Every day').last);
    await tester.pumpAndSettle();
    expect(
      find.text('Could not save update interval. Try again.'),
      findsNothing,
    );
    expect(
      fixture.settings.refreshSettings[playlist.playlistId]?.refreshMode,
      RefreshMode.daily,
    );
    expect(fixture.playlists.issueForPlaylist(playlist.playlistId), isNull);
  });

  testWidgets('interval save finishes after leaving the editor', (
    tester,
  ) async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    final playlist = await fixture.settings.upsertPlaylist(
      const PlaylistSourceConfig.url(
        name: 'Existing',
        url: 'https://provider.test/list.m3u',
      ),
    );
    final gate = Completer<void>();
    fixture.settings.refreshModeGate = gate;
    await fixture.open(tester, playlist: playlist);
    await tester.tap(find.text('Every 3 days'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Every day').last);
    await tester.pump();
    expect(find.text('Saving…'), findsOneWidget);
    await _tap(tester, find.text('Cancel'));
    await tester.pumpAndSettle();
    gate.complete();
    await tester.pumpAndSettle();
    expect(
      fixture.settings.refreshSettings[playlist.playlistId]?.refreshMode,
      RefreshMode.daily,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('successive interval saves stay ordered across editor visits', (
    tester,
  ) async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    final playlist = await fixture.settings.upsertPlaylist(
      const PlaylistSourceConfig.url(
        name: 'Existing',
        url: 'https://provider.test/list.m3u',
      ),
    );
    final gate = Completer<void>();
    fixture.settings.refreshModeGate = gate;
    await fixture.open(tester, playlist: playlist);
    await tester.tap(find.text('Every 3 days'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Every day').last);
    await tester.pump();
    await _tap(tester, find.text('Cancel'));
    await tester.pumpAndSettle();
    fixture.navigation.push(PlaylistEditorRoute(playlist: playlist));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Every 3 days'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Every week').last);
    await tester.pump();
    expect(fixture.settings.refreshModeCalls, [RefreshMode.daily]);
    gate.complete();
    await tester.pumpAndSettle();
    expect(fixture.settings.refreshModeCalls, [
      RefreshMode.daily,
      RefreshMode.weekly,
    ]);
    expect(
      fixture.settings.refreshSettings[playlist.playlistId]?.refreshMode,
      RefreshMode.weekly,
    );
  });

  testWidgets('saved interval reports playlist list reload failure', (
    tester,
  ) async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    final playlist = await fixture.settings.upsertPlaylist(
      const PlaylistSourceConfig.url(
        name: 'Existing',
        url: 'https://provider.test/list.m3u',
      ),
    );
    await fixture.open(tester, playlist: playlist);
    fixture.settings._failList = true;
    await tester.tap(find.text('Every 3 days'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Every day').last);
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Update interval saved, but playlist settings could not be reloaded.',
      ),
      findsOneWidget,
    );
    expect(
      fixture.settings.refreshSettings[playlist.playlistId]?.refreshMode,
      RefreshMode.daily,
    );
  });

  testWidgets('new playlist interval is saved when the playlist is added', (
    tester,
  ) async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    await fixture.open(tester);
    expect(find.text('Saved when the playlist is added'), findsOneWidget);
    await _enter(tester, 'Name', 'New playlist');
    await _enter(tester, 'Playlist URL', 'https://provider.test/list.m3u');
    await tester.tap(find.text('Every 3 days'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Every startup').last);
    await tester.pumpAndSettle();
    expect(fixture.settings.refreshSettings, isEmpty);
    await _tap(tester, find.text('Save'));
    await tester.pumpAndSettle();
    expect(
      fixture.settings.refreshSettings.values.single.refreshMode,
      RefreshMode.onStartup,
    );
  });

  testWidgets('adding a playlist trims its URL and imports it before closing', (
    tester,
  ) async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    await fixture.open(tester);
    await _enter(tester, 'Name', 'New playlist');
    await _enter(tester, 'Playlist URL', '  https://provider.test/list.m3u  ');
    await _tap(tester, find.text('Save'));
    await tester.pumpAndSettle();
    expect(fixture.catalog.loads, 1);
    expect(fixture.settings.saved.single.url, 'https://provider.test/list.m3u');
    expect(fixture.playlists.activePlaylistId, isNotNull);
    expect(find.byType(PlaylistEditorScreen), findsNothing);
  });

  testWidgets(
    'new playlist shows import progress without verbose diagnostics',
    (tester) async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      fixture.catalog.gate = Completer<void>();
      await fixture.open(tester);
      await _enter(tester, 'Name', 'New playlist');
      await _enter(tester, 'Playlist URL', 'https://provider.test/list.m3u');
      await _tap(tester, find.text('Save'));
      await tester.pump();

      expect(find.textContaining('Writing items… 1 / 4 items'), findsOneWidget);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        0.25,
      );
      fixture.catalog.gate!.complete();
      await tester.pumpAndSettle();
      expect(find.byType(PlaylistEditorScreen), findsNothing);
    },
  );

  testWidgets(
    'failed first update is visible without allowing a duplicate save',
    (tester) async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      fixture.catalog.failure = StateError('private-pass');
      await fixture.open(tester);
      await _enter(tester, 'Name', 'New playlist');
      await _enter(tester, 'Playlist URL', 'https://provider.test/list.m3u');
      await _tap(tester, find.text('Save'));
      await tester.pumpAndSettle();
      expect(fixture.settings.saved, hasLength(1));
      expect(fixture.catalog.loads, 1);
      expect(
        find.textContaining(
          'The playlist was saved, but could not be updated.',
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'))
            .onPressed,
        isNull,
      );
      _expectSafeStatus(tester);
    },
  );
  testWidgets(
    'a saved playlist cannot be duplicated when display refresh fails',
    (tester) async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      await fixture.open(tester);
      await _enter(tester, 'Name', 'New playlist');
      await _enter(tester, 'Playlist URL', 'https://provider.test/list.m3u');
      fixture.settings.failRefreshAfterSave = true;
      await _tap(tester, find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.textContaining('The playlist was saved'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'))
            .onPressed,
        isNull,
      );
      expect(fixture.settings.saved, hasLength(1));
    },
  );

  testWidgets('group visibility and interval both save immediately', (
    tester,
  ) async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    final initial = await fixture.settings.upsertPlaylist(
      const PlaylistSourceConfig.url(
        name: 'Existing',
        url: 'https://provider.test/list.m3u',
      ),
    );
    await fixture.open(tester, playlist: initial);
    expect(find.text('Every 3 days'), findsOneWidget);
    await tester.ensureVisible(find.text('News'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('News'));
    await tester.pumpAndSettle();
    expect(
      await fixture.settings.isGroupHidden(
        playlistId: initial.playlistId,
        kind: CatalogGroupKind.live,
        groupTitle: 'News',
      ),
      isTrue,
    );
    await tester.ensureVisible(find.text('Update interval'));
    await tester.tap(find.text('Every 3 days'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Every day').last);
    await tester.pumpAndSettle();
    expect(
      await fixture.settings.isGroupHidden(
        playlistId: initial.playlistId,
        kind: CatalogGroupKind.live,
        groupTitle: 'News',
      ),
      isTrue,
    );
    expect(
      fixture
          .settings
          .refreshSettings[initial.playlistId]
          ?.refreshIntervalHours,
      24,
    );
    await _tap(tester, find.text('Cancel'));
    await tester.pumpAndSettle();
    final savedPlaylist = await fixture.settings.getPlaylist(
      initial.playlistId,
    );
    fixture.navigation.push(PlaylistEditorRoute(playlist: savedPlaylist));
    await tester.pumpAndSettle();
    expect(find.text('Every day'), findsOneWidget);
    await tester.ensureVisible(find.text('News'));
    expect(
      tester
          .widget<SwitchListTile>(find.widgetWithText(SwitchListTile, 'News'))
          .value,
      isFalse,
    );
    await tester.tap(find.text('News'));
    await tester.pumpAndSettle();
    expect(
      await fixture.settings.isGroupHidden(
        playlistId: initial.playlistId,
        kind: CatalogGroupKind.live,
        groupTitle: 'News',
      ),
      isFalse,
    );
  });

  testWidgets(
    'a saved switch reports a catalog refresh failure without reverting',
    (tester) async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final initial = await fixture.settings.upsertPlaylist(
        const PlaylistSourceConfig.url(
          name: 'Existing',
          url: 'https://provider.test/list.m3u',
        ),
      );
      fixture.view.forcedPlaylistId = initial.playlistId;
      fixture.view.failVisibilityRefresh = true;
      await fixture.open(tester, playlist: initial);
      await tester.ensureVisible(find.text('News'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('News'));
      await tester.pumpAndSettle();
      expect(fixture.view.visibilityRefreshes, 1);
      expect(
        find.text(
          'Group visibility was saved, but the catalog could not be refreshed.',
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<SwitchListTile>(find.widgetWithText(SwitchListTile, 'News'))
            .value,
        isFalse,
      );
      expect(
        await fixture.settings.isGroupHidden(
          playlistId: initial.playlistId,
          kind: CatalogGroupKind.live,
          groupTitle: 'News',
        ),
        isTrue,
      );
    },
  );

  testWidgets('group switches support keyboard and survive cancel', (
    tester,
  ) async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    final initial = await fixture.settings.upsertPlaylist(
      const PlaylistSourceConfig.url(
        name: 'Existing',
        url: 'https://provider.test/list.m3u',
      ),
    );
    await fixture.open(tester, playlist: initial);
    await tester.ensureVisible(find.text('News'));
    await tester.pumpAndSettle();
    final tile = find.widgetWithText(SwitchListTile, 'News');
    expect(
      find.descendant(of: tile, matching: find.text('Visible')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: tile,
        matching: find.byIcon(Icons.visibility_outlined),
      ),
      findsOneWidget,
    );
    bool hasTileFocus() {
      var found = false;
      FocusManager.instance.primaryFocus?.context?.visitAncestorElements((
        element,
      ) {
        if (element == tile.evaluate().single) found = true;
        return !found;
      });
      return found;
    }

    for (var i = 0; i < 20 && !hasTileFocus(); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
    }
    expect(hasTileFocus(), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(tester.widget<SwitchListTile>(tile).value, isFalse);
    expect(
      find.descendant(of: tile, matching: find.text('Hidden')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: tile,
        matching: find.byIcon(Icons.visibility_off_outlined),
      ),
      findsOneWidget,
    );
    await _tap(tester, find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(
      await fixture.settings.isGroupHidden(
        playlistId: initial.playlistId,
        kind: CatalogGroupKind.live,
        groupTitle: 'News',
      ),
      isTrue,
    );
  });

  testWidgets('movie and series switches save independently', (tester) async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    final initial = await fixture.settings.upsertPlaylist(
      const PlaylistSourceConfig.url(
        name: 'Existing',
        url: 'https://provider.test/list.m3u',
      ),
    );
    await fixture.open(tester, playlist: initial);
    final contentType = find.byType(DropdownButtonFormField<CatalogGroupKind>);
    await tester.ensureVisible(contentType);
    await tester.tap(contentType);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Movies').last);
    await tester.pumpAndSettle();
    final movie = find.widgetWithText(SwitchListTile, 'Movies');
    await tester.ensureVisible(movie);
    await tester.tap(movie);
    await tester.pumpAndSettle();
    await tester.ensureVisible(contentType);
    await tester.tap(contentType);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Series').last);
    await tester.pumpAndSettle();
    final series = find.widgetWithText(SwitchListTile, 'Shows');
    await tester.ensureVisible(series);
    await tester.tap(series);
    await tester.pumpAndSettle();
    for (final (kind, title) in [
      (CatalogGroupKind.movie, 'Movies'),
      (CatalogGroupKind.series, 'Shows'),
    ]) {
      expect(
        await fixture.settings.isGroupHidden(
          playlistId: initial.playlistId,
          kind: kind,
          groupTitle: title,
        ),
        isTrue,
      );
    }
  });

  testWidgets(
    'failed visibility save restores the switch and reports an error',
    (tester) async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final initial = await fixture.settings.upsertPlaylist(
        const PlaylistSourceConfig.url(
          name: 'Existing',
          url: 'https://provider.test/list.m3u',
        ),
      );
      fixture.settings.failGroupSave = true;
      await fixture.open(tester, playlist: initial);
      await tester.ensureVisible(find.text('News'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('News'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SwitchListTile>(find.widgetWithText(SwitchListTile, 'News'))
            .value,
        isTrue,
      );
      expect(
        find.text('Could not save group visibility. Try again.'),
        findsOneWidget,
      );
      expect(
        await fixture.settings.isGroupHidden(
          playlistId: initial.playlistId,
          kind: CatalogGroupKind.live,
          groupTitle: 'News',
        ),
        isFalse,
      );
      fixture.settings.failGroupSave = false;
      await tester.tap(find.text('News'));
      await tester.pumpAndSettle();
      expect(
        find.text('Could not save group visibility. Try again.'),
        findsNothing,
      );
      expect(fixture.playlists.activeIssue, isNull);
      expect(
        await fixture.settings.isGroupHidden(
          playlistId: initial.playlistId,
          kind: CatalogGroupKind.live,
          groupTitle: 'News',
        ),
        isTrue,
      );
    },
  );

  testWidgets('visibility writes finish in order even after leaving', (
    tester,
  ) async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    final initial = await fixture.settings.upsertPlaylist(
      const PlaylistSourceConfig.url(
        name: 'Existing',
        url: 'https://provider.test/list.m3u',
      ),
    );
    final gate = Completer<void>();
    fixture.settings.groupSaveGate = gate;
    await fixture.open(tester, playlist: initial);
    await tester.ensureVisible(find.text('News'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('News'));
    await tester.pump();
    await tester.ensureVisible(find.text('Sports'));
    await tester.tap(find.text('Sports'));
    await tester.pump();
    expect(fixture.settings.groupSaveCalls, ['News']);
    await _tap(tester, find.text('Cancel'));
    await tester.pumpAndSettle();
    gate.complete();
    await tester.pumpAndSettle();
    expect(fixture.settings.groupSaveCalls, ['News', 'Sports']);
    for (final title in ['News', 'Sports']) {
      expect(
        await fixture.settings.isGroupHidden(
          playlistId: initial.playlistId,
          kind: CatalogGroupKind.live,
          groupTitle: title,
        ),
        isTrue,
      );
    }
  });

  testWidgets('a failed write is reported even after leaving the editor', (
    tester,
  ) async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    final initial = await fixture.settings.upsertPlaylist(
      const PlaylistSourceConfig.url(
        name: 'Existing',
        url: 'https://provider.test/list.m3u',
      ),
    );
    final gate = Completer<void>();
    fixture.settings.groupSaveGate = gate;
    fixture.settings.failGroupSave = true;
    await fixture.open(tester, playlist: initial);
    await tester.ensureVisible(find.text('News'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('News'));
    await tester.pump();
    await _tap(tester, find.text('Cancel'));
    await tester.pumpAndSettle();
    gate.complete();
    await tester.pumpAndSettle();
    expect(
      fixture.playlists.activeIssue?.message,
      'Could not save group visibility. Try again.',
    );
  });

  testWidgets('reopening waits for pending visibility changes', (tester) async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    final initial = await fixture.settings.upsertPlaylist(
      const PlaylistSourceConfig.url(
        name: 'Existing',
        url: 'https://provider.test/list.m3u',
      ),
    );
    final gate = Completer<void>();
    fixture.settings.groupSaveGate = gate;
    await fixture.open(tester, playlist: initial);
    await tester.ensureVisible(find.text('News'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('News'));
    await tester.pump();
    await _tap(tester, find.text('Cancel'));
    await tester.pumpAndSettle();
    fixture.navigation.push(PlaylistEditorRoute(playlist: initial));
    await tester.pump();
    gate.complete();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('News'));
    expect(
      tester
          .widget<SwitchListTile>(find.widgetWithText(SwitchListTile, 'News'))
          .value,
      isFalse,
    );
  });

  testWidgets('visibility indicators fit a narrow screen with large text', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    final initial = await fixture.settings.upsertPlaylist(
      const PlaylistSourceConfig.url(
        name: 'Existing',
        url: 'https://provider.test/list.m3u',
      ),
    );
    await fixture.open(tester, playlist: initial, textScale: 2);
    await tester.ensureVisible(find.text('News'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('News'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final tile = find.widgetWithText(SwitchListTile, 'News');
    expect(
      find.descendant(of: tile, matching: find.text('Hidden')),
      findsOneWidget,
    );
  });

  for (final updateFails in [false, true]) {
    testWidgets(
      'phone pairing confirms before saving; update failure=$updateFails',
      (tester) async {
        final fixture = _Fixture();
        fixture.catalog.gate = Completer<void>();
        if (updateFails) {
          fixture.catalog.failure = const FormatException('private-pass');
        }
        final pairing = _Pairing();
        addTearDown(fixture.dispose);
        addTearDown(pairing.close);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showPlaylistPairing(
                    context,
                    controller: fixture.playlists,
                    pairingService: pairing,
                  ),
                  child: const Text('Pair with phone'),
                ),
              ),
            ),
          ),
        );
        await _tap(tester, find.text('Pair with phone'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('playlist-pairing-qr')),
          findsOneWidget,
        );

        pairing.pending.complete(
          const PlaylistSourceConfig.xtream(
            name: 'Living room',
            server: 'https://provider.test',
            username: 'private-user',
            password: 'private-pass',
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Add "Living room"?'), findsOneWidget);
        expect(find.text('Source: provider.test'), findsOneWidget);
        _expectSafeStatus(tester);
        expect(fixture.settings.saved, isEmpty);
        final add = find.text('Add playlist');
        await tester.ensureVisible(add);
        await tester.pumpAndSettle();
        expect(add, findsOneWidget);
        expect(Focus.of(tester.element(add)).hasFocus, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        await tester.pump();
        expect(
          find.textContaining('Writing items… 1 / 4 items'),
          findsOneWidget,
        );
        fixture.catalog.gate!.complete();
        await tester.pumpAndSettle();

        expect(fixture.settings.saved.single.username, 'private-user');
        expect(fixture.settings.saved.single.password, 'private-pass');
        expect(fixture.catalog.loads, 1);
        if (updateFails) {
          expect(
            find.textContaining(
              'The playlist was saved, but could not be updated.',
            ),
            findsOneWidget,
          );
          await tester.scrollUntilVisible(
            find.text('Add playlist'),
            150,
            scrollable: find
                .descendant(
                  of: find.byKey(const ValueKey('playlist-pairing-scroll')),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
          await tester.pumpAndSettle();
          expect(
            tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
            isNull,
          );
          await tester.tap(find.text('Add playlist'));
          await tester.pumpAndSettle();
          expect(fixture.settings.saved, hasLength(1));
          _expectSafeStatus(tester);
          await _tap(tester, find.text('Cancel'));
          await tester.pumpAndSettle();
        }
        expect(pairing.closed, isTrue);
      },
    );
  }

  testWidgets('cancelling phone pairing discards its pending submission', (
    tester,
  ) async {
    final fixture = _Fixture();
    final pairing = _Pairing();
    addTearDown(fixture.dispose);
    addTearDown(pairing.close);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showPlaylistPairing(
                context,
                controller: fixture.playlists,
                pairingService: pairing,
              ),
              child: const Text('Pair with phone'),
            ),
          ),
        ),
      ),
    );
    await _tap(tester, find.text('Pair with phone'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(pairing.closed, isTrue);
    expect(fixture.settings.saved, isEmpty);
  });

  for (final verbose in [false, true]) {
    for (final editing in [false, true]) {
      testWidgets('save diagnostics verbose=$verbose editing=$editing', (
        tester,
      ) async {
        final fixture = _Fixture();
        addTearDown(fixture.dispose);
        await fixture.preferences.setVerboseRefreshInfo(verbose);
        final initial = editing
            ? await fixture.settings.upsertPlaylist(
                const PlaylistSourceConfig.url(name: 'Existing', url: _url),
              )
            : null;
        fixture.settings.fail = true;
        await fixture.open(tester, playlist: initial);
        await _enter(tester, 'Name', 'Save failure');
        await _enter(tester, 'Playlist URL', _url);
        await _tap(tester, find.text('Save'));
        await tester.pumpAndSettle();
        expect(find.byType(PlaylistEditorScreen), findsOneWidget);
        expect(
          find.byType(PlaylistErrorDetails),
          verbose ? findsOneWidget : findsNothing,
        );
        if (verbose) {
          final diagnostics = tester
              .widget<PlaylistErrorDetails>(find.byType(PlaylistErrorDetails))
              .diagnostics;
          expect(diagnostics, contains('Exception: Bad state:'));
          expect(diagnostics, contains('Stack trace:'));
          expect(diagnostics, contains('_Settings.upsertPlaylist'));
          expect(diagnostics, isNot(contains('private-user')));
          expect(diagnostics, isNot(contains('private-pass')));
        }
        if (!verbose) _expectSafeStatus(tester);
        fixture.settings.fail = false;
        await _tap(tester, find.text('Save'));
        await tester.pumpAndSettle();
        expect(find.byType(PlaylistEditorScreen), findsNothing);
        expect(fixture.playlists.errorDiagnostics, isNull);
      });
    }

    testWidgets('refresh diagnostics verbose=$verbose', (tester) async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      await fixture.preferences.setVerboseRefreshInfo(verbose);
      await fixture.settings.upsertPlaylist(
        const PlaylistSourceConfig.url(name: 'Refresh me', url: _url),
      );
      await fixture.playlists.refreshPlaylists();
      fixture.catalog.failure = StateError('Refresh failed $_url');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListenableBuilder(
              listenable: Listenable.merge([
                fixture.playlists,
                fixture.preferences,
              ]),
              builder: (context, _) => SingleChildScrollView(
                child: PlaylistSection(
                  controller: fixture.playlists,
                  preferencesController: fixture.preferences,
                  onEdit: (_) {},
                  onDelete: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await _tap(tester, find.text('Refresh'));
      await tester.pumpAndSettle();
      expect(
        find.byType(PlaylistErrorDetails),
        verbose ? findsOneWidget : findsNothing,
      );
      if (verbose) {
        final details = find.byType(PlaylistErrorDetails);
        final diagnostics = tester
            .widget<PlaylistErrorDetails>(details)
            .diagnostics;
        expect(diagnostics, contains('Refresh failed'));
        expect(diagnostics, contains('Stack trace:'));
        expect(diagnostics, isNot(contains('private-pass')));
        final focus = tester.widget<Focus>(
          find.descendant(of: details, matching: find.byType(Focus)).first,
        );
        Focus.of(
          tester.element(
            find.descendant(of: details, matching: find.byType(Text)).first,
          ),
        ).requestFocus();
        await tester.pumpAndSettle();
        expect(focus.onKeyEvent, isNotNull);
        final scroll = tester
            .widget<SingleChildScrollView>(
              find.descendant(
                of: details,
                matching: find.byType(SingleChildScrollView),
              ),
            )
            .controller!;
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(scroll.offset, greaterThan(0));
        await fixture.preferences.setVerboseRefreshInfo(false);
        await tester.pumpAndSettle();
        expect(find.byType(PlaylistErrorDetails), findsNothing);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'Name has initial focus and plain URL saves without verification',
    (tester) async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      await fixture.open(tester);
      expect(find.text('Add playlist'), findsOneWidget);
      expect(find.text('Name / URL'), findsOneWidget);
      final name = tester.widget<TextField>(_field('Name'));
      expect(name.focusNode!.hasFocus, isTrue);
      await _enter(tester, 'Name', 'Plain');
      await _enter(tester, 'Playlist URL', 'https://provider.test/list.m3u');
      expect(find.text('Verify connection'), findsNothing);
      await _tap(tester, find.text('Save'));
      await tester.pumpAndSettle();
      expect(fixture.verifier.requests, isEmpty);
      expect(fixture.settings.saved.single.name, 'Plain');
      expect(fixture.catalog.loads, 1);
      expect(find.byType(PlaylistEditorScreen), findsNothing);
    },
  );

  testWidgets(
    'detection is local, Enter verifies, save preserves URL options',
    (tester) async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      await fixture.open(tester);
      await _enter(tester, 'Name', 'Provider');
      await _enter(tester, 'Playlist URL', _url);
      expect(find.text('API host: provider.test'), findsOneWidget);
      expect(find.text('Use Xtream API'), findsOneWidget);
      expect(fixture.verifier.requests, isEmpty);
      _expectSafeStatus(tester);
      final verify = find.widgetWithText(OutlinedButton, 'Verify connection');
      await tester.ensureVisible(verify);
      final focus = Focus.of(tester.element(find.text('Verify connection')));
      focus.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(fixture.verifier.requests, hasLength(1));
      expect(find.text('Checking connection...'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      fixture.verifier.requests.single.result.complete(_verified);
      await tester.pumpAndSettle();
      expect(find.text('API verified.'), findsOneWidget);
      expect(find.text('Account: Active'), findsOneWidget);
      expect(fixture.settings.saved, isEmpty);
      expect(fixture.catalog.loads, 0);
      await _tap(tester, find.text('Save'));
      await tester.pumpAndSettle();
      final saved = fixture.settings.saved.single;
      expect(saved.kind, PlaylistSourceKind.url);
      expect(saved.url, _url);
      expect(
        saved.verificationRecord?.verification,
        SourceVerificationState.verified,
      );
      expect(saved.verificationRecord?.apiEnabled, isTrue);
      expect(fixture.verifier.requests, hasLength(1));
      expect(fixture.catalog.loads, 1);
    },
  );

  testWidgets(
    'safe failure retains fields, retries, and permits URL-only save',
    (tester) async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      await fixture.open(tester);
      await _enter(tester, 'Name', 'Keep me');
      await _enter(tester, 'Playlist URL', _url);
      await _tap(tester, find.text('Verify connection'));
      fixture.verifier.requests.single.result.completeError(StateError(_url));
      await tester.pumpAndSettle();
      expect(
        find.text('Could not verify the connection. Try again.'),
        findsOneWidget,
      );
      expect(_text(tester, 'Name'), 'Keep me');
      expect(_text(tester, 'Playlist URL'), _url);
      _expectSafeStatus(tester);
      await _tap(tester, find.text('Retry verification'));
      fixture.verifier.requests.last.result.complete(
        const XtreamAuthResult(
          verification: SourceVerificationState.unsupported,
          failure: XtreamAuthFailure.unsupported,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('API verification is not supported.'), findsOneWidget);
      await _tap(tester, find.text('Use Xtream API'));
      expect(find.text('Retry verification'), findsNothing);
      await _tap(tester, find.text('Save'));
      await tester.pumpAndSettle();
      expect(fixture.settings.saved.single.url, _url);
      expect(
        fixture.settings.saved.single.verificationRecord?.apiEnabled,
        isFalse,
      );
      expect(fixture.verifier.requests, hasLength(2));
      expect(fixture.catalog.loads, 1);
    },
  );

  for (final address in [
    _url.replaceFirst('https:', 'http:'),
    _url.replaceFirst('get.php', 'custom.php'),
  ]) {
    testWidgets(
      'confirmation gates verification for ${Uri.parse(address).path} ${Uri.parse(address).scheme}',
      (tester) async {
        final fixture = _Fixture();
        addTearDown(fixture.dispose);
        await fixture.open(tester);
        await _enter(tester, 'Playlist URL', address);
        expect(find.text('Confirm this server connection'), findsOneWidget);
        final button = find.widgetWithText(OutlinedButton, 'Verify connection');
        expect(tester.widget<OutlinedButton>(button).onPressed, isNull);
        if (address.startsWith('http:')) {
          expect(
            find.text('HTTP is not encrypted. Credentials may be exposed.'),
            findsOneWidget,
          );
        }
        await _tap(tester, find.text('Confirm this server connection'));
        await _tap(tester, find.text('Verify connection'));
        expect(fixture.verifier.requests.single.confirmed, isTrue);
        await _tap(tester, find.text('Cancel verification'));
        expect(
          fixture.verifier.requests.single.cancellation.isCancelled,
          isTrue,
        );
        fixture.verifier.requests.single.result.complete(_verified);
        await tester.pumpAndSettle();
        expect(find.text('API verified.'), findsNothing);
        await _tap(tester, find.text('Cancel'));
        await tester.pumpAndSettle();
      },
    );
  }

  testWidgets(
    'explicit Xtream has obscured password and bare-host confirmation',
    (tester) async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      await fixture.open(tester);
      await _enter(tester, 'Name', 'Explicit');
      await _tap(
        tester,
        find.byType(DropdownButtonFormField<PlaylistSourceKind>),
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Xtream Codes').last);
      await tester.pumpAndSettle();
      await _enter(tester, 'Server', 'provider.test');
      await _enter(tester, 'Username', 'private-user');
      await _enter(tester, 'Password', ' private-pass ');
      final password = find.descendant(
        of: _field('Password'),
        matching: find.byType(EditableText),
      );
      expect(tester.widget<EditableText>(password).obscureText, isTrue);
      expect(find.text('API host: provider.test'), findsOneWidget);
      expect(find.text('Confirm this server connection'), findsOneWidget);
      await _tap(tester, find.text('Confirm this server connection'));
      await _tap(tester, find.text('Save'));
      await tester.pumpAndSettle();
      expect(fixture.settings.saved.single.password, ' private-pass ');
      expect(fixture.settings.saved.single.server, 'https://provider.test');
      expect(fixture.verifier.requests, isEmpty);
      expect(fixture.catalog.loads, 1);
    },
  );

  testWidgets(
    'editing retains identity, disabled state, and exact source URL',
    (tester) async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final initial = await fixture.settings.upsertPlaylist(
        const PlaylistSourceConfig.url(
          playlistId: 'existing-playlist',
          name: 'Original',
          url: _url,
          enabled: false,
        ),
      );
      fixture.settings.saved.clear();
      await fixture.open(tester, playlist: initial);
      expect(find.text('Edit playlist'), findsOneWidget);
      expect(_text(tester, 'Playlist URL'), _url);
      await _enter(tester, 'Name', 'Renamed');
      await _tap(tester, find.text('Save'));
      await tester.pumpAndSettle();
      final saved = fixture.settings.saved.single;
      expect(saved.playlistId, 'existing-playlist');
      expect(saved.enabled, isFalse);
      expect(saved.name, 'Renamed');
      expect(saved.url, _url);
      expect(fixture.verifier.requests, isEmpty);
      expect(fixture.catalog.loads, 0);
    },
  );

  for (final back in [false, true]) {
    testWidgets(
      'closing with back=$back cancels and ignores late verification',
      (tester) async {
        final fixture = _Fixture();
        addTearDown(fixture.dispose);
        await fixture.open(tester);
        await _enter(tester, 'Playlist URL', _url);
        await _tap(tester, find.text('Verify connection'));
        if (back) {
          await tester.binding.handlePopRoute();
        } else {
          await _tap(tester, find.text('Cancel'));
        }
        await tester.pumpAndSettle();
        expect(
          fixture.verifier.requests.single.cancellation.isCancelled,
          isTrue,
        );
        fixture.verifier.requests.single.result.complete(_verified);
        await tester.pumpAndSettle();
        expect(find.byType(PlaylistEditorScreen), findsNothing);
        expect(tester.takeException(), isNull);
        expect(fixture.settings.saved, isEmpty);
      },
    );
  }

  testWidgets(
    'save failure stays open and can be retried without verification',
    (tester) async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      fixture.settings.fail = true;
      await fixture.open(tester);
      await _enter(tester, 'Name', 'Still here');
      await _enter(tester, 'Playlist URL', _url);
      await _tap(tester, find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.byType(PlaylistEditorScreen), findsOneWidget);
      expect(_text(tester, 'Name'), 'Still here');
      expect(_text(tester, 'Playlist URL'), _url);
      expect(find.textContaining('Could not'), findsWidgets);
      _expectSafeStatus(tester);
      fixture.settings.fail = false;
      await _tap(tester, find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.byType(PlaylistEditorScreen), findsNothing);
      expect(fixture.verifier.requests, isEmpty);
      expect(fixture.catalog.loads, 1);
    },
  );

  for (final size in [const Size(360, 800), const Size(800, 360)]) {
    testWidgets('verification form fits $size at 2x text', (tester) async {
      tester.view.reset();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      await fixture.open(tester, textScale: 2);
      await _enter(tester, 'Name', 'Responsive');
      await _enter(
        tester,
        'Playlist URL',
        _url.replaceFirst('https:', 'http:'),
      );
      await _tap(tester, find.text('Confirm this server connection'));
      await _tap(tester, find.text('Verify connection'));
      expect(fixture.verifier.requests, hasLength(1));
      await _tap(tester, find.text('Cancel verification'));
      fixture.verifier.requests.single.result.complete(_verified);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _tap(tester, find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(PlaylistEditorScreen), findsNothing);
    });
  }
}

Finder _field(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);

String _text(WidgetTester tester, String label) =>
    tester.widget<TextField>(_field(label)).controller!.text;

Future<void> _enter(WidgetTester tester, String label, String value) async {
  await tester.ensureVisible(_field(label));
  await tester.enterText(_field(label), value);
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pump();
}

void _expectSafeStatus(WidgetTester tester) {
  final visibleText = tester
      .widgetList<Text>(find.byType(Text))
      .map((text) => text.data ?? '')
      .join(' ');
  expect(visibleText, isNot(contains('private-user')));
  expect(visibleText, isNot(contains('private-pass')));
  expect(visibleText, isNot(contains('get.php?')));
}

class _Fixture {
  _Fixture() {
    preferences = AppPreferencesController(settingsRepository: settings);
    playlists = PlaylistsController(
      catalogRepository: catalog,
      catalogQueryService: InMemoryCatalogQueryService('playlist-1', [
        ...fixtureCatalog,
        const ContentItem(
          id: 'show-episode',
          title: 'Show S01 E01',
          type: ContentType.vod,
          streamUrl: 'https://example.invalid/series/show.mkv',
          group: 'Shows',
        ),
      ]),
      settingsRepository: settings,
      catalogView: view,
      navigationController: navigation,
      preferencesController: preferences,
      sourceVerifier: verifier,
    );
  }

  final settings = _Settings();
  final catalog = _Catalog();
  final verifier = _Verifier();
  final view = _CatalogView();
  final navigation = NavigationController();
  late final app = AppController(
    catalogView: view,
    navigationController: navigation,
  );
  late final player = PlayerController(
    playbackAdapter: FakePlaybackAdapter(),
    navigationController: navigation,
  );
  late final AppPreferencesController preferences;
  late final PlaylistsController playlists;

  Future<void> open(
    WidgetTester tester, {
    double textScale = 1,
    ManagedPlaylist? playlist,
  }) async {
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData().copyWith(
          textScaler: TextScaler.linear(textScale),
        ),
        child: IptvApp(
          dependencies: AppDependencies.forTesting(
            appController: app,
            playerController: player,
            playlistsController: playlists,
            preferencesController: preferences,
          ),
        ),
      ),
    );
    navigation.push(PlaylistEditorRoute(playlist: playlist));
    await tester.pumpAndSettle();
  }

  void dispose() {
    player.dispose();
    playlists.dispose();
    preferences.dispose();
    view.dispose();
    navigation.dispose();
  }
}

class _CatalogView extends CatalogViewState {
  String? forcedPlaylistId;
  bool failVisibilityRefresh = false;
  int visibilityRefreshes = 0;

  @override
  String? get playlistId => forcedPlaylistId ?? super.playlistId;

  @override
  Future<void> refreshGroupVisibility() async {
    visibilityRefreshes++;
    if (failVisibilityRefresh) throw StateError('Catalog refresh failed');
    await super.refreshGroupVisibility();
  }
}

class _Pairing implements PlaylistPairingService {
  final pending = Completer<PlaylistSourceConfig>();
  bool closed = false;

  @override
  Future<PlaylistPairingSession> start() async => PlaylistPairingSession(
    addresses: [Uri.parse('http://192.168.1.25:43210/pair/test-token')],
    submission: pending.future,
  );

  @override
  Future<void> close() async {
    closed = true;
  }
}

class _Settings extends InMemorySettingsRepository {
  final saved = <PlaylistSourceConfig>[];
  bool fail = false;
  bool failRefreshAfterSave = false;
  bool _failList = false;
  bool failGroupSave = false;
  bool failRefreshModeSave = false;
  Completer<void>? refreshModeGate;
  final List<RefreshMode> refreshModeCalls = [];
  Completer<void>? groupSaveGate;
  final List<String> groupSaveCalls = [];

  @override
  Future<void> setPlaylistRefreshMode(
    String playlistId,
    RefreshMode mode,
  ) async {
    refreshModeCalls.add(mode);
    if (refreshModeGate case final gate?) await gate.future;
    if (failRefreshModeSave) throw StateError('Refresh settings unavailable');
    await super.setPlaylistRefreshMode(playlistId, mode);
  }

  @override
  Future<void> setGroupHidden({
    required String playlistId,
    required CatalogGroupKind kind,
    required String groupTitle,
    required bool hidden,
    String? profileId,
  }) async {
    groupSaveCalls.add(groupTitle);
    if (groupSaveGate case final gate?) await gate.future;
    if (failGroupSave) throw StateError('Group storage unavailable');
    await super.setGroupHidden(
      playlistId: playlistId,
      kind: kind,
      groupTitle: groupTitle,
      hidden: hidden,
      profileId: profileId,
    );
  }

  @override
  Future<List<ManagedPlaylist>> listPlaylists() async {
    if (_failList) throw StateError('Unable to reload playlists');
    return super.listPlaylists();
  }

  @override
  Future<ManagedPlaylist> upsertPlaylist(
    PlaylistSourceConfig config, {
    RefreshMode? refreshMode,
    Map<(CatalogGroupKind, String), bool> groupVisibility = const {},
  }) async {
    if (fail) throw StateError(_url);
    saved.add(config);
    final result = await super.upsertPlaylist(
      config,
      refreshMode: refreshMode,
      groupVisibility: groupVisibility,
    );
    if (failRefreshAfterSave) _failList = true;
    return result;
  }
}

class _Catalog implements CatalogRepository {
  int loads = 0;
  Object? failure;
  Completer<void>? gate;

  @override
  Future<CatalogLoadResult> load({
    required String playlistUrl,
    String? playlistId,
    String? playlistName,
    CatalogLoadPolicy policy = CatalogLoadPolicy.cacheFirst,
    CatalogImportProgressCallback? onProgress,
  }) async {
    loads++;
    if (gate case final pending?) {
      onProgress?.call(
        CatalogImportProgress(
          phase: CatalogImportPhase.importing,
          startedAt: DateTime.now(),
          current: 1,
          total: 4,
          currentOperation: 'bulk_writing',
        ),
      );
      await pending.future;
    }
    if (failure case final error?) throw error;
    return CatalogLoadResult(
      playlistId: playlistId,
      itemCount: fixtureCatalog.length,
    );
  }
}

class _Verifier implements SourceVerifier {
  final requests =
      <
        ({
          PlaylistSourceConfig config,
          bool confirmed,
          XtreamCancellation cancellation,
          Completer<XtreamAuthResult> result,
        })
      >[];

  @override
  Future<XtreamAuthResult> verify(
    PlaylistSourceConfig config, {
    required bool confirmed,
    required XtreamCancellation cancellation,
  }) {
    final result = Completer<XtreamAuthResult>();
    requests.add((
      config: config,
      confirmed: confirmed,
      cancellation: cancellation,
      result: result,
    ));
    return result.future;
  }
}
