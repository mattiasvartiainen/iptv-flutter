import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/app.dart';
import 'package:iptv_flutter/app/app_dependencies.dart';
import 'package:iptv_flutter/app/navigation/navigation_controller.dart';
import 'package:iptv_flutter/services/catalog/catalog_maintenance.dart';
import 'package:iptv_flutter/services/catalog/catalog_query.dart';
import 'package:iptv_flutter/services/catalog/catalog_query_service.dart';
import 'package:iptv_flutter/services/catalog/catalog_repository.dart';
import 'package:iptv_flutter/services/diagnostics/startup_preflight.dart';
import 'package:iptv_flutter/services/playback/fake_playback.dart';
import 'package:iptv_flutter/services/settings/settings_repository.dart';
import 'package:iptv_flutter/state/app_preferences_controller.dart';
import 'package:iptv_flutter/state/app_startup.dart';
import 'package:iptv_flutter/state/catalog_view_state.dart';
import 'package:iptv_flutter/state/playlists_controller.dart';
import 'package:material_ui/material_ui.dart';

import '../support/app_harness.dart';
import '../support/catalog_fixtures.dart';
import '../support/in_memory_settings_repository.dart';

void main() {
  testWidgets('startup keeps the owl until saved Home previews are ready', (
    tester,
  ) async {
    final settings = InMemorySettingsRepository();
    await settings.upsertPlaylist(
      const PlaylistSourceConfig.url(
        playlistId: 'saved',
        name: 'Saved playlist',
        url: 'https://fixture.test/saved.m3u',
      ),
    );
    settings.appSettings['active_playlist_id'] = 'saved';
    final storage = Completer<void>();
    final previews = _DelayedHomeQueries();
    final dependencies = _testDependencies(
      settings,
      storageInitializer: () => storage.future,
      queries: previews,
    );
    await tester.pumpWidget(IptvApp(dependencies: dependencies));
    expect(find.byType(Image), findsOneWidget);
    expect(find.text('Add playlist'), findsNothing);
    expect(find.text('Live TV'), findsNothing);

    storage.complete();
    await tester.pumpAndSettle();
    expect(dependencies.playlistsController.playlists, hasLength(1));
    expect(previews.requests, greaterThan(0));
    expect(find.byType(Image), findsOneWidget);
    expect(find.text('Live TV'), findsNothing);
    expect(find.text('No live channels to preview.'), findsNothing);

    previews.ready.complete();
    await tester.pumpAndSettle();
    expect(find.text('News 24'), findsOneWidget);
    expect(find.text('Add playlist'), findsNothing);
    expect(dependencies.appController.catalogView.hasContent, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('first run shows Add playlist only after startup settles', (
    tester,
  ) async {
    final storage = Completer<void>();
    final dependencies = _testDependencies(
      InMemorySettingsRepository(),
      storageInitializer: () => storage.future,
    );
    await tester.pumpWidget(IptvApp(dependencies: dependencies));
    expect(find.byType(Image), findsOneWidget);
    expect(find.text('Add playlist'), findsNothing);
    storage.complete();
    await tester.pumpAndSettle();
    expect(find.text('Add playlist'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });

  for (final (phase, total) in <(CatalogImportPhase, int?)>[
    (CatalogImportPhase.downloading, 200),
    (CatalogImportPhase.downloading, null),
    (CatalogImportPhase.starting, null),
  ]) {
    testWidgets('startup displays $phase progress with total $total', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 480);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final settings = InMemorySettingsRepository();
      await settings.upsertPlaylist(
        const PlaylistSourceConfig.url(
          playlistId: 'saved',
          name: 'Saved playlist',
          url: 'https://fixture.test/saved.m3u',
        ),
      );
      settings.appSettings['active_playlist_id'] = 'saved';
      final repository = _ProgressCatalogRepository(phase: phase, total: total);
      final dependencies = _testDependencies(
        settings,
        storageInitializer: () async {},
        repository: repository,
        queries: InMemoryCatalogQueryService('saved', fixtureCatalog),
      );
      await tester.pumpWidget(IptvApp(dependencies: dependencies));
      for (var attempt = 0; attempt < 20 && !repository.started; attempt++) {
        await tester.pump();
      }
      await tester.pump();

      expect(repository.started, isTrue);
      expect(dependencies.preferencesController.verboseRefreshInfo, isFalse);
      expect(
        find.textContaining(
          phase == CatalogImportPhase.starting
              ? 'Preparing playlist'
              : 'Downloading playlist',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('private/source'), findsNothing);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        total == null ? isNull : 0.5,
      );
      expect(find.text('Live TV'), findsNothing);
      expect(tester.takeException(), isNull);

      repository.ready.complete();
      await tester.pumpAndSettle();
      expect(find.text('News 24'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('startup immediately shows each Xtream section and phase', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 480);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final settings = InMemorySettingsRepository();
    await settings.upsertPlaylist(
      const PlaylistSourceConfig.url(
        playlistId: 'saved',
        name: 'Saved playlist',
        url: 'https://fixture.test/saved.m3u',
      ),
    );
    settings.appSettings['active_playlist_id'] = 'saved';
    final repository = _ProgressCatalogRepository(
      phase: CatalogImportPhase.starting,
      total: null,
    );
    final dependencies = _testDependencies(
      settings,
      storageInitializer: () async {},
      repository: repository,
      queries: InMemoryCatalogQueryService('saved', fixtureCatalog),
    );
    await tester.pumpWidget(IptvApp(dependencies: dependencies));
    for (var attempt = 0; attempt < 20 && !repository.started; attempt++) {
      await tester.pump();
    }
    await tester.pump();
    for (final (section, label) in [
      (CatalogImportSection.live, 'Live TV'),
      (CatalogImportSection.movies, 'movies'),
      (CatalogImportSection.series, 'series'),
    ]) {
      repository.emit(
        CatalogImportProgress(
          phase: CatalogImportPhase.downloading,
          section: section,
          startedAt: DateTime.now(),
        ),
      );
      await tester.pump();
      expect(find.textContaining('Downloading $label'), findsOneWidget);
      repository.emit(
        CatalogImportProgress(
          phase: CatalogImportPhase.importing,
          section: section,
          startedAt: DateTime.now(),
          current: 2,
          total: 10,
          currentOperation: 'diffing_rows',
        ),
      );
      await tester.pump();
      expect(
        find.textContaining('Importing $label… 2 / 10 items'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    }
    repository.ready.complete();
    await tester.pumpAndSettle();
    expect(find.text('News 24'), findsOneWidget);
  });

  testWidgets('startup failure is safe and retry can finish initialization', (
    tester,
  ) async {
    var attempts = 0;
    final dependencies = _testDependencies(
      InMemorySettingsRepository(),
      storageInitializer: () async {
        if (++attempts == 1) {
          throw StateError('https://fixture.test/private/source');
        }
      },
    );
    await tester.pumpWidget(IptvApp(dependencies: dependencies));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not start Bubo'), findsOneWidget);
    expect(find.textContaining('private/source'), findsNothing);
    expect(find.text('Add playlist'), findsNothing);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.text('Add playlist'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('startup completion after unmount does not update disposed UI', (
    tester,
  ) async {
    final storage = Completer<void>();
    final dependencies = _testDependencies(
      InMemorySettingsRepository(),
      storageInitializer: () => storage.future,
    );
    await tester.pumpWidget(IptvApp(dependencies: dependencies));
    await tester.pumpWidget(const SizedBox());
    storage.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  test(
    'initializes storage before preferences and playlist restoration',
    () async {
      final settings = InMemorySettingsRepository();
      final preferences = AppPreferencesController(
        settingsRepository: settings,
      );
      final catalogView = CatalogViewState();
      final navigationController = NavigationController();
      final playlists = PlaylistsController(
        catalogRepository: const FixtureCatalogRepository(),
        catalogQueryService: InMemoryCatalogQueryService('unused', const []),
        settingsRepository: settings,
        catalogView: catalogView,
        navigationController: navigationController,
        preferencesController: preferences,
      );
      addTearDown(playlists.dispose);
      addTearDown(preferences.dispose);
      addTearDown(catalogView.dispose);
      addTearDown(navigationController.dispose);
      final startup = AppStartup(
        preflight: StartupPreflight(checks: [_RecordingCheck(settings.calls)]),
        storageInitializer: () async => settings.calls.add('storage'),
        catalogMaintenance: _RecordingCatalogMaintenance(settings.calls),
        preferencesController: preferences,
        playlistsController: playlists,
      );

      await startup.initialize();
      final events = settings.calls;

      expect(events.sublist(0, 4), [
        'preflight',
        'storage',
        'recover',
        'resume',
      ]);
      expect(events.indexOf('get:show_home_live_tv'), greaterThan(0));
      expect(
        events.indexOf('listPlaylists'),
        greaterThan(events.indexOf('get:verbose_refresh_info')),
      );
      expect(events.last, 'get:active_playlist_id');
    },
  );

  test(
    'restores the saved active playlist after storage initialization',
    () async {
      final settings = InMemorySettingsRepository();
      await settings.upsertPlaylist(
        const PlaylistSourceConfig.url(
          playlistId: 'saved',
          name: 'Saved playlist',
          url: 'https://fixture.test/saved.m3u',
        ),
      );
      settings.appSettings['active_playlist_id'] = 'saved';
      final preferences = AppPreferencesController(
        settingsRepository: settings,
      );
      final view = CatalogViewState();
      final navigation = NavigationController();
      final playlists = PlaylistsController(
        catalogRepository: const FixtureCatalogRepository(),
        catalogQueryService: InMemoryCatalogQueryService(
          'saved',
          fixtureCatalog,
        ),
        settingsRepository: settings,
        catalogView: view,
        navigationController: navigation,
        preferencesController: preferences,
      );
      addTearDown(playlists.dispose);
      addTearDown(preferences.dispose);
      addTearDown(view.dispose);
      addTearDown(navigation.dispose);
      final startup = AppStartup(
        storageInitializer: () async {},
        catalogMaintenance: const _NoopCatalogMaintenance(),
        preferencesController: preferences,
        playlistsController: playlists,
      );

      await startup.initialize();
      expect(playlists.activePlaylistId, 'saved');
      expect(view.itemCount, fixtureCatalog.length);
      expect(view.homeLive, hasLength(2));
    },
  );

  test('storage failure stops startup before reading settings', () async {
    final settings = InMemorySettingsRepository();
    final preferences = AppPreferencesController(settingsRepository: settings);
    final view = CatalogViewState();
    final navigation = NavigationController();
    final playlists = PlaylistsController(
      catalogRepository: const FixtureCatalogRepository(),
      settingsRepository: settings,
      catalogView: view,
      navigationController: navigation,
      preferencesController: preferences,
    );
    addTearDown(playlists.dispose);
    addTearDown(preferences.dispose);
    addTearDown(view.dispose);
    addTearDown(navigation.dispose);
    final startup = AppStartup(
      storageInitializer: () async => throw StateError('Storage unavailable'),
      catalogMaintenance: const _NoopCatalogMaintenance(),
      preferencesController: preferences,
      playlistsController: playlists,
    );

    await expectLater(startup.initialize(), throwsStateError);
    expect(settings.calls, isEmpty);
  });
}

AppDependencies _testDependencies(
  InMemorySettingsRepository settings, {
  required Future<void> Function() storageInitializer,
  CatalogQueryService? queries,
  CatalogRepository repository = const FixtureCatalogRepository(),
}) {
  final controllers = createTestControllers(
    catalogRepository: repository,
    catalogQueryService: queries,
    settingsRepository: settings,
    playbackAdapter: FakePlaybackAdapter(),
  );
  addTearDown(() => disposeTestControllers(controllers));
  return AppDependencies.forTesting(
    appController: controllers.app,
    playerController: controllers.player,
    playlistsController: controllers.playlists,
    preferencesController: controllers.preferences,
    startup: AppStartup(
      storageInitializer: storageInitializer,
      catalogMaintenance: const _NoopCatalogMaintenance(),
      preferencesController: controllers.preferences,
      playlistsController: controllers.playlists,
    ),
  );
}

class _ProgressCatalogRepository implements CatalogRepository {
  _ProgressCatalogRepository({required this.phase, required this.total});

  final CatalogImportPhase phase;
  final int? total;
  final ready = Completer<void>();
  bool started = false;
  CatalogImportProgressCallback? _onProgress;

  void emit(CatalogImportProgress progress) => _onProgress?.call(progress);

  @override
  Future<CatalogLoadResult> load({
    required String playlistUrl,
    String? playlistId,
    String? playlistName,
    CatalogLoadPolicy policy = CatalogLoadPolicy.cacheFirst,
    CatalogImportProgressCallback? onProgress,
  }) async {
    _onProgress = onProgress;
    onProgress?.call(
      CatalogImportProgress(
        phase: phase,
        startedAt: DateTime.now(),
        current: 100,
        total: total,
        message: 'https://fixture.test/private/source',
      ),
    );
    started = true;
    await ready.future;
    return CatalogLoadResult(
      playlistId: playlistId,
      itemCount: fixtureCatalog.length,
    );
  }
}

class _DelayedHomeQueries extends InMemoryCatalogQueryService {
  _DelayedHomeQueries() : super('saved', fixtureCatalog);

  final ready = Completer<void>();
  int requests = 0;

  @override
  Future<List<GroupSummary>> queryGroups(
    String playlistId, {
    required CatalogGroupKind kind,
    String profileId = 'default',
    bool includeHidden = false,
  }) async {
    requests++;
    await ready.future;
    return super.queryGroups(
      playlistId,
      kind: kind,
      profileId: profileId,
      includeHidden: includeHidden,
    );
  }
}

class _RecordingCheck implements PreflightCheck {
  _RecordingCheck(this.events);

  final List<String> events;

  @override
  String get name => 'recording';

  @override
  Future<PreflightResult> run() async {
    events.add('preflight');
    return const PreflightResult.ok();
  }
}

class _RecordingCatalogMaintenance implements CatalogMaintenance {
  _RecordingCatalogMaintenance(this.events);

  final List<String> events;

  @override
  Future<void> recoverAbandonedImports() async {
    events.add('recover');
  }

  @override
  Future<void> resumeSearchIndexing() async {
    events.add('resume');
  }
}

class _NoopCatalogMaintenance implements CatalogMaintenance {
  const _NoopCatalogMaintenance();

  @override
  Future<void> recoverAbandonedImports() async {}

  @override
  Future<void> resumeSearchIndexing() async {}
}
