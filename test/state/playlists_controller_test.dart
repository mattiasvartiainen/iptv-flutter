import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/app/navigation/app_route.dart';
import 'package:iptv_flutter/app/navigation/navigation_controller.dart';
import 'package:iptv_flutter/services/catalog/catalog_import_worker.dart';
import 'package:iptv_flutter/services/catalog/catalog_query.dart';
import 'package:iptv_flutter/services/catalog/catalog_query_service.dart';
import 'package:iptv_flutter/services/catalog/catalog_repository.dart';
import 'package:iptv_flutter/services/epg/guide_update.dart';
import 'package:iptv_flutter/services/errors/app_issue.dart';
import 'package:iptv_flutter/services/logging/app_logger.dart';
import 'package:iptv_flutter/services/settings/app_preferences.dart';
import 'package:iptv_flutter/services/settings/settings_repository.dart';
import 'package:iptv_flutter/services/sources/playlist_connection_checker.dart';
import 'package:iptv_flutter/services/sources/source_contracts.dart';
import 'package:iptv_flutter/services/sources/source_verification_record.dart';
import 'package:iptv_flutter/state/app_controller.dart';
import 'package:iptv_flutter/state/app_preferences_controller.dart';
import 'package:iptv_flutter/state/catalog_view_state.dart';
import 'package:iptv_flutter/state/playlists_controller.dart';

import '../support/catalog_fixtures.dart';
import '../support/in_memory_settings_repository.dart';

void main() {
  test(
    'startup loads only the active playlist with startup refresh enabled',
    () async {
      final fixture = await _Fixture.create();
      addTearDown(fixture.dispose);
      for (final id in ['first', 'second']) {
        await fixture.settings.upsertPlaylist(
          PlaylistSourceConfig.url(
            playlistId: id,
            name: id,
            url: 'https://fixture.test/$id.m3u',
          ),
          refreshMode: RefreshMode.onStartup,
        );
      }
      await AppPreferences(
        settingsRepository: fixture.settings,
      ).setActivePlaylistId('first');
      await fixture.playlists.initialize();
      expect(fixture.repository.calls, [
        ('first', CatalogLoadPolicy.cacheFirst),
      ]);
      await fixture.playlists.selectPlaylist('second');
      expect(fixture.repository.calls.last, (
        'second',
        CatalogLoadPolicy.cacheFirst,
      ));
    },
  );

  test(
    'only a successful Xtream import starts a background guide update',
    () async {
      final updater = _RecordingGuideUpdater();
      addTearDown(updater.dispose);
      final fixture = await _Fixture.create(guideUpdater: updater);
      addTearDown(fixture.dispose);
      await fixture.settings.upsertPlaylist(
        PlaylistSourceConfig.xtream(
          playlistId: 'xtream',
          name: 'Xtream',
          server: 'https://provider.test',
          username: 'user',
          password: 'pass',
          verificationRecord: SourceVerificationRecord(
            verification: SourceVerificationState.verified,
            accountState: SourceAccountState.active,
            checkedAt: DateTime.utc(2026),
            apiEnabled: true,
          ),
        ),
      );
      expect(await fixture.playlists.selectPlaylist('xtream'), isTrue);
      expect(updater.ids, isEmpty);
      fixture.repository.completeImport = true;
      expect(await fixture.playlists.refreshPlaylist('xtream'), isTrue);
      expect(updater.ids, ['xtream']);
      fixture.repository.failure = StateError('failed');
      expect(await fixture.playlists.refreshPlaylist('xtream'), isFalse);
      expect(updater.ids, ['xtream']);
      fixture.repository.failure = null;
      expect(await fixture.playlists.refreshPlaylist('first'), isTrue);
      expect(updater.ids, ['xtream']);
    },
  );

  test(
    'imports a new playlist immediately without switching an active playlist',
    () async {
      final fixture = await _Fixture.create();
      addTearDown(fixture.dispose);
      await fixture.playlists.selectPlaylist('first');
      fixture.repository.calls.clear();
      expect(
        await fixture.playlists.savePlaylistConfig(
          PlaylistSourceConfig.url(
            name: 'New playlist',
            url: 'https://fixture.test/new.m3u',
          ),
        ),
        isTrue,
      );
      expect(fixture.repository.calls.single.$2, CatalogLoadPolicy.networkOnly);
      expect(fixture.repository.calls.single.$1, isNot('first'));
      expect(fixture.playlists.activePlaylistId, 'first');
    },
  );

  test(
    'failed first import keeps the saved playlist and its safe error',
    () async {
      final fixture = await _Fixture.create();
      addTearDown(fixture.dispose);
      fixture.repository.failure = const CatalogImportWorkerException(
        errorType: 'HttpException',
        message: 'private-pass',
        workerStackTrace: '',
        diagnostics: {'http.response.status_code': 404},
      );
      expect(
        await fixture.playlists.savePlaylistConfig(
          PlaylistSourceConfig.url(
            name: 'New playlist',
            url: 'https://fixture.test/missing.m3u',
          ),
        ),
        isFalse,
      );
      expect(fixture.playlists.playlistSaveCommitted, isTrue);
      expect(fixture.playlists.playlists, hasLength(3));
      expect(
        fixture.playlists.errorMessage,
        contains('Check the playlist address'),
      );
    },
  );

  test(
    'startup connection check does not delay cached Home and exposes a safe warning',
    () async {
      final checker = _ConnectionChecker();
      final fixture = await _Fixture.create(connectionChecker: checker);
      addTearDown(fixture.dispose);
      await AppPreferences(
        settingsRepository: fixture.settings,
      ).setActivePlaylistId('first');
      await fixture.playlists.initialize();
      expect(fixture.playlists.activePlaylistId, 'first');
      expect(fixture.view.hasContent, isTrue);
      await checker.started.future;
      expect(checker.result.isCompleted, isFalse);
      final reported = Completer<void>();
      fixture.playlists.addListener(() {
        if (fixture.playlists.issueForPlaylist('first') != null &&
            !reported.isCompleted) {
          reported.complete();
        }
      });
      checker.result.complete(
        const AppIssue(
          kind: AppIssueKind.networkUnavailable,
          source: AppIssueSource.playlistImport,
          title: 'Playlist server unreachable',
          message: 'Could not connect to the playlist server.',
        ),
      );
      await reported.future;
      expect(fixture.view.hasContent, isTrue);
      expect(
        fixture.playlists.issueForPlaylist('first')?.kind,
        AppIssueKind.networkUnavailable,
      );
    },
  );

  for (final disposed in [false, true]) {
    test(
      'ignores late startup check after ${disposed ? 'disposal' : 'playlist change'}',
      () async {
        final checker = _ConnectionChecker();
        final fixture = await _Fixture.create(connectionChecker: checker);
        await fixture.playlists.selectPlaylist('first');
        final pending = fixture.playlists.checkActivePlaylistConnection();
        await checker.started.future;
        if (disposed) {
          fixture.dispose();
        } else {
          addTearDown(fixture.dispose);
          await fixture.playlists.selectPlaylist('second');
        }
        checker.result.complete(
          const AppIssue(
            kind: AppIssueKind.networkUnavailable,
            source: AppIssueSource.playlistImport,
            title: 'Unreachable',
            message: 'Could not connect.',
          ),
        );
        await pending;
        expect(fixture.playlists.issueForPlaylist('first'), isNull);
      },
    );
  }
  const sensitiveUrl = 'https://provider.test/live/private-user/private-pass/1';
  final suppliedIssue = AppIssueException(
    const AppIssue(
      kind: AppIssueKind.storageUnavailable,
      source: AppIssueSource.storage,
      title: 'Storage unavailable',
      message: 'Failed $sensitiveUrl',
      details: sensitiveUrl,
      retryable: false,
    ),
    cause: StateError(sensitiveUrl),
    stackTrace: StackTrace.fromString('provider stack $sensitiveUrl'),
  );

  for (final xtream in [false, true]) {
    for (final typed in [false, true]) {
      test(
        'save xtream=$xtream typed=$typed handles failure and recovery',
        () async {
          final settings = _FailingSettingsRepository();
          final logger = _RecordingLogger();
          final fixture = await _Fixture.create(
            settings: settings,
            logger: logger,
          );
          addTearDown(fixture.dispose);
          settings.failure = typed ? suppliedIssue : StateError(sensitiveUrl);
          Future<bool> save() => xtream
              ? fixture.playlists.saveXtreamPlaylist(
                  name: 'Saved',
                  server: 'https://provider.test',
                  username: 'private-user',
                  password: 'private-pass',
                )
              : fixture.playlists.savePlaylistUrl(
                  name: 'Saved',
                  url: sensitiveUrl,
                );
          final states = <LoadStatus>[];
          fixture.playlists.addListener(
            () => states.add(fixture.playlists.playlistStatus),
          );

          expect(await save(), isFalse);
          expect(
            fixture.playlists.activeIssue?.kind,
            typed ? AppIssueKind.storageUnavailable : AppIssueKind.unknown,
          );
          expect(
            fixture.playlists.activeIssue?.source,
            typed ? AppIssueSource.storage : AppIssueSource.setup,
          );
          expect(
            fixture.playlists.errorMessage,
            typed
                ? startsWith('Failed ')
                : 'Could not load that playlist. Try again.',
          );
          expect(states, [LoadStatus.error]);
          final entry = logger.errors.single;
          expect(entry.message, 'playlist_import_failed');
          expect(entry.context['playlistHost'], 'provider.test');
          expect(entry.context['retryable'], !typed);
          expect(entry.error, typed ? isNotNull : isNull);
          expect(entry.stackTrace, typed ? isNotNull : isNull);
          expect(
            '${fixture.playlists.activeIssue?.details} ${fixture.playlists.errorMessage} $entry',
            isNot(contains('private-user')),
          );
          expect(
            '${fixture.playlists.activeIssue?.details} $entry',
            isNot(contains('private-pass')),
          );
          expect(fixture.repository.calls, isEmpty);
          expect(fixture.playlists.errorDiagnostics, isNull);
          await fixture.preferences.setVerboseRefreshInfo(true);
          expect(fixture.playlists.errorDiagnostics, contains('Exception:'));
          expect(fixture.playlists.errorDiagnostics, contains('Stack trace:'));
          expect(
            fixture.playlists.errorDiagnostics,
            isNot(contains('private-user')),
          );
          expect(
            fixture.playlists.errorDiagnostics,
            isNot(contains('private-pass')),
          );
          await fixture.preferences.setVerboseRefreshInfo(false);
          expect(fixture.playlists.errorDiagnostics, isNull);

          settings.failure = null;
          expect(await save(), isTrue);
          expect(fixture.playlists.activeIssue, isNull);
          expect(fixture.playlists.errorMessage, isNull);
          await fixture.preferences.setVerboseRefreshInfo(true);
          expect(fixture.playlists.errorDiagnostics, isNull);
          expect(fixture.playlists.playlistStatus, LoadStatus.ready);
          expect(logger.errors, hasLength(1));
          expect(fixture.playlists.playlists, hasLength(3));
        },
      );
    }
  }

  test(
    'refresh catches source lookup failures with verbose diagnostics',
    () async {
      final settings = _FailingSettingsRepository();
      final fixture = await _Fixture.create(settings: settings);
      addTearDown(fixture.dispose);
      await fixture.preferences.setVerboseRefreshInfo(true);
      settings.lookupFailure = StateError('Source lookup $sensitiveUrl');

      expect(await fixture.playlists.refreshPlaylist('first'), isFalse);
      expect(fixture.playlists.refreshingPlaylistId, isNull);
      expect(fixture.playlists.errorDiagnostics, contains('Source lookup'));
      expect(fixture.playlists.errorDiagnostics, contains('Stack trace:'));
      expect(
        fixture.playlists.errorDiagnostics,
        isNot(contains('private-pass')),
      );
      expect(fixture.repository.calls, isEmpty);
    },
  );

  final failures = <(Object, AppIssueKind, String)>[
    (suppliedIssue, AppIssueKind.storageUnavailable, 'Failed '),
    (
      const FormatException(sensitiveUrl),
      AppIssueKind.playlistFormatInvalid,
      'The playlist could not be parsed.',
    ),
    (
      StateError(sensitiveUrl),
      AppIssueKind.unknown,
      'Could not load that playlist. Try again.',
    ),
    for (final worker in [
      (
        'TimeoutException',
        'Timed out',
        AppIssueKind.timeout,
        'The playlist server took too long to respond.',
      ),
      (
        'SocketException',
        'Offline',
        AppIssueKind.networkUnavailable,
        'Could not connect to the playlist server.',
      ),
      (
        'HttpException',
        'HTTP 401',
        AppIssueKind.authorizationFailure,
        'The playlist server rejected the request. Check your account details in Settings.',
      ),
      (
        'HttpException',
        'HTTP 403',
        AppIssueKind.authorizationFailure,
        'The playlist server rejected the request. Check your account details in Settings.',
      ),
      (
        'HttpException',
        'HTTP 500',
        AppIssueKind.unknown,
        'The playlist server is temporarily unavailable. Try again later.',
      ),
    ])
      (
        CatalogImportWorkerException(
          errorType: worker.$1,
          message: worker.$2,
          workerStackTrace: 'worker stack $sensitiveUrl',
          diagnostics: {
            if (worker.$1 == 'HttpException')
              'http.response.status_code': int.parse(worker.$2.split(' ').last),
          },
        ),
        worker.$3,
        worker.$4,
      ),
  ];
  for (final failure in failures) {
    test(
      'refresh maps ${failure.$1.runtimeType} ${failure.$2.name} and cleans up',
      () async {
        final logger = _RecordingLogger();
        final fixture = await _Fixture.create(logger: logger);
        addTearDown(fixture.dispose);
        await fixture.playlists.selectPlaylist('first');
        final firstItem = fixture.view.homeLive.first;
        await fixture.preferences.setVerboseRefreshInfo(true);
        fixture.repository.failure = failure.$1;

        expect(await fixture.playlists.refreshPlaylist('first'), isFalse);

        expect(fixture.playlists.activeIssue?.kind, failure.$2);
        expect(fixture.playlists.errorMessage, startsWith(failure.$3));
        expect(fixture.view.homeLive.first, same(firstItem));
        expect(fixture.playlists.playlistStatus, LoadStatus.error);
        expect(fixture.playlists.refreshingPlaylistId, isNull);
        expect(fixture.playlists.importProgress, isNull);
        expect(fixture.playlists.errorDiagnostics, isNotNull);
        expect(fixture.playlists.errorDiagnostics, contains('Stack trace:'));
        expect(
          fixture.playlists.errorDiagnostics,
          isNot(contains('private-user')),
        );
        expect(
          fixture.playlists.errorDiagnostics,
          isNot(contains('private-pass')),
        );
        if (failure.$1 is CatalogImportWorkerException) {
          expect(fixture.playlists.errorDiagnostics, contains('worker stack'));
        }
        final entry = logger.errors.single;
        expect(entry.message, 'playlist_import_failed');
        expect(entry.context['playlistId'], 'first');
        expect(
          entry.context['source'],
          failure.$1 is AppIssueException ? 'storage' : 'playlistImport',
        );
        expect(entry.context['kind'], failure.$2.name);
        expect(entry.context, isNot(contains('playlistHost')));
        if (failure.$1 is CatalogImportWorkerException) {
          expect(entry.error, isNull);
          expect(entry.stackTrace.toString(), contains('worker stack'));
          expect(
            entry.context['workerErrorType'],
            (failure.$1 as CatalogImportWorkerException).errorType,
          );
        } else {
          expect(entry.error, isNotNull);
        }
        expect(
          '${fixture.playlists.activeIssue?.details} ${fixture.playlists.errorMessage} $entry',
          isNot(contains('private-user')),
        );
        expect(
          '${fixture.playlists.activeIssue?.details} $entry',
          isNot(contains('private-pass')),
        );
      },
    );
  }

  test(
    'startup restores the stored active playlist with cache-first policy',
    () async {
      final fixture = await _Fixture.create();
      addTearDown(fixture.dispose);
      fixture.settings.appSettings['active_playlist_id'] = 'second';

      await fixture.playlists.initialize();

      expect(fixture.playlists.activePlaylistId, 'second');
      expect(fixture.repository.calls.single, (
        'second',
        CatalogLoadPolicy.cacheFirst,
      ));
    },
  );

  test(
    'playlist failures survive another playlist refresh and retry',
    () async {
      final fixture = await _Fixture.create();
      addTearDown(fixture.dispose);
      await fixture.preferences.setVerboseRefreshInfo(true);
      fixture.repository.failure = const CatalogImportWorkerException(
        errorType: 'HttpException',
        message: 'HTTP 511',
        workerStackTrace: 'worker stack $sensitiveUrl',
        diagnostics: {'http.response.status_code': 511},
      );

      expect(await fixture.playlists.refreshPlaylist('first'), isFalse);
      final firstIssue = fixture.playlists.issueForPlaylist('first');
      expect(firstIssue?.kind, AppIssueKind.networkAuthenticationRequired);
      expect(fixture.playlists.issuePlaylistId, 'first');
      expect(
        fixture.playlists.diagnosticsForPlaylist('first'),
        isNot(contains('private-pass')),
      );
      expect(await fixture.playlists.refreshPlaylist('second'), isFalse);
      expect(fixture.playlists.issueForPlaylist('second'), isNotNull);
      expect(fixture.playlists.issueForPlaylist('first'), same(firstIssue));

      fixture.repository.failure = null;
      fixture.repository.gate = Completer<void>();
      fixture.repository.started = Completer<void>();
      final retry = fixture.playlists.refreshPlaylist('second');
      await fixture.repository.started!.future;
      expect(fixture.playlists.issueForPlaylist('second'), isNull);
      expect(fixture.playlists.diagnosticsForPlaylist('second'), isNull);
      expect(fixture.playlists.issueForPlaylist('first'), same(firstIssue));
      fixture.repository.gate!.complete();
      expect(await retry, isTrue);
      expect(fixture.playlists.issueForPlaylist('first'), same(firstIssue));
      expect(fixture.playlists.issueForPlaylist('second'), isNull);

      await fixture.preferences.setVerboseRefreshInfo(false);
      expect(fixture.playlists.diagnosticsForPlaylist('first'), isNull);
      expect(fixture.playlists.issueForPlaylist('first'), same(firstIssue));
    },
  );

  for (final save in ['config', 'url', 'xtream', 'delete']) {
    test('$save clears only the affected playlist failure', () async {
      final fixture = await _Fixture.create();
      addTearDown(fixture.dispose);
      await fixture.preferences.setVerboseRefreshInfo(true);
      fixture.repository.failure = const FormatException('Invalid playlist');
      await fixture.playlists.refreshPlaylist('first');
      await fixture.playlists.refreshPlaylist('second');
      final otherIssue = fixture.playlists.issueForPlaylist('second');
      switch (save) {
        case 'config':
          await fixture.playlists.savePlaylistConfig(
            const PlaylistSourceConfig.url(
              playlistId: 'first',
              name: 'Updated',
              url: 'https://fixture.test/changed.m3u',
            ),
          );
        case 'url':
          await fixture.playlists.savePlaylistUrl(
            playlistId: 'first',
            name: 'Updated',
            url: 'https://fixture.test/changed.m3u',
          );
        case 'xtream':
          await fixture.playlists.saveXtreamPlaylist(
            playlistId: 'first',
            name: 'Updated',
            server: 'https://fixture.test',
            username: 'fixture',
            password: 'fixture',
          );
        case 'delete':
          await fixture.playlists.deletePlaylist('first');
      }
      expect(fixture.playlists.issueForPlaylist('first'), isNull);
      expect(fixture.playlists.diagnosticsForPlaylist('first'), isNull);
      expect(fixture.playlists.issueForPlaylist('second'), same(otherIssue));
    });
  }

  test(
    'deleting the last failed playlist clears its section-level state',
    () async {
      final fixture = await _Fixture.create();
      addTearDown(fixture.dispose);
      await fixture.preferences.setVerboseRefreshInfo(true);
      fixture.repository.failure = const FormatException('Invalid playlist');
      await fixture.playlists.refreshPlaylist('first');
      expect(fixture.playlists.issuePlaylistId, 'first');

      await fixture.playlists.deletePlaylist('first');

      expect(fixture.playlists.issueForPlaylist('first'), isNull);
      expect(fixture.playlists.issuePlaylistId, isNull);
      expect(fixture.playlists.activeIssue, isNull);
      expect(fixture.playlists.errorMessage, isNull);
      expect(fixture.playlists.errorDiagnostics, isNull);
    },
  );

  for (final change in ['edit', 'delete']) {
    test('$change ignores a late refresh error but still logs it', () async {
      final logger = _RecordingLogger();
      final fixture = await _Fixture.create(logger: logger);
      addTearDown(fixture.dispose);
      await fixture.preferences.setVerboseRefreshInfo(true);
      fixture.repository.failure = const FormatException('Invalid playlist');
      fixture.repository.gate = Completer<void>();
      fixture.repository.started = Completer<void>();
      final pending = fixture.playlists.refreshPlaylist('second');
      await fixture.repository.started!.future;

      if (change == 'edit') {
        expect(
          await fixture.playlists.savePlaylistConfig(
            const PlaylistSourceConfig.url(
              playlistId: 'second',
              name: 'Updated',
              url: 'https://fixture.test/changed.m3u',
            ),
          ),
          isTrue,
        );
      } else {
        expect(await fixture.playlists.deletePlaylist('second'), isTrue);
      }
      fixture.repository.gate!.complete();
      expect(await pending, isFalse);

      expect(fixture.playlists.issueForPlaylist('second'), isNull);
      expect(fixture.playlists.diagnosticsForPlaylist('second'), isNull);
      expect(fixture.playlists.issuePlaylistId, isNull);
      expect(fixture.playlists.activeIssue, isNull);
      expect(fixture.playlists.errorMessage, isNull);
      expect(fixture.playlists.errorDiagnostics, isNull);
      expect(logger.errors.single.message, 'playlist_import_failed');
    });
  }

  test('direct load lookup errors belong to the requested playlist', () async {
    final settings = _FailingSettingsRepository();
    final fixture = await _Fixture.create(settings: settings);
    addTearDown(fixture.dispose);
    settings.lookupFailure = StateError('lookup failed');

    expect(
      await fixture.playlists.loadPlaylist(
        'first',
        intent: PlaylistLoadIntent.activate,
      ),
      isFalse,
    );
    expect(fixture.playlists.issueForPlaylist('first'), isNotNull);
    expect(fixture.playlists.issueForPlaylist('second'), isNull);
    expect(fixture.playlists.issuePlaylistId, 'first');
  });

  test(
    'loading a playlist activates it and binds the catalog query view',
    () async {
      const playlistId = 'active-playlist';
      final settings = InMemorySettingsRepository();
      await settings.upsertPlaylist(
        const PlaylistSourceConfig.url(
          playlistId: playlistId,
          name: 'Fixture',
          url: 'https://fixture.test/list.m3u',
        ),
      );
      final queryService = InMemoryCatalogQueryService(
        playlistId,
        fixtureCatalog,
      );
      final catalogView = CatalogViewState();
      final navigation = NavigationController();
      final preferences = AppPreferencesController(
        settingsRepository: settings,
      );
      final playlists = PlaylistsController(
        catalogRepository: const FixtureCatalogRepository(),
        catalogQueryService: queryService,
        settingsRepository: settings,
        catalogView: catalogView,
        navigationController: navigation,
        preferencesController: preferences,
      );
      final app = AppController(
        catalogView: catalogView,
        navigationController: navigation,
      );
      addTearDown(navigation.dispose);
      addTearDown(catalogView.dispose);
      addTearDown(playlists.dispose);
      addTearDown(preferences.dispose);

      await preferences.initialize();
      final loaded = await playlists.loadPlaylist(
        playlistId,
        intent: PlaylistLoadIntent.setup,
      );

      expect(loaded, isTrue);
      expect(playlists.activePlaylistId, playlistId);
      expect(app.catalogItemCount, fixtureCatalog.length);
      expect(catalogView.homeLive, hasLength(2));
      expect(settings.appSettings['active_playlist_id'], playlistId);
    },
  );

  test('inactive refresh preserves the active catalog and route', () async {
    final fixture = await _Fixture.create();
    addTearDown(fixture.dispose);
    await fixture.playlists.selectPlaylist('first');
    fixture.navigation.resetToHomeAndPush(const SearchRoute());
    final route = fixture.navigation.currentRoute;
    final firstItem = fixture.view.homeLive.first;

    expect(await fixture.playlists.refreshPlaylist('second'), isTrue);

    expect(fixture.playlists.activePlaylistId, 'first');
    expect(fixture.view.homeLive.first, same(firstItem));
    expect(fixture.navigation.currentRoute, same(route));
    expect(fixture.repository.calls.last, (
      'second',
      CatalogLoadPolicy.networkOnly,
    ));
    expect(fixture.playlists.refreshingPlaylistId, isNull);
  });

  test(
    'concurrent refresh is rejected and progress clears on completion',
    () async {
      final fixture = await _Fixture.create();
      addTearDown(fixture.dispose);
      fixture.repository.gate = Completer<void>();
      fixture.repository.started = Completer<void>();
      final refreshing = fixture.playlists.refreshPlaylist('first');
      await fixture.repository.started!.future;

      expect(fixture.playlists.importProgress, isNotNull);
      expect(fixture.playlists.importProgressPlaylistId, 'first');
      expect(await fixture.playlists.refreshPlaylist('second'), isFalse);
      expect(fixture.repository.calls, hasLength(1));
      fixture.repository.gate!.complete();
      expect(await refreshing, isTrue);
      expect(fixture.playlists.importProgress, isNull);
      expect(fixture.playlists.importProgressPlaylistId, isNull);
      expect(fixture.playlists.refreshingPlaylistId, isNull);
    },
  );

  test('an older import cannot replace or clear newer progress', () async {
    final fixture = await _Fixture.create();
    addTearDown(fixture.dispose);
    final firstGate = Completer<void>();
    final secondGate = Completer<void>();
    final firstStarted = Completer<void>();
    final secondStarted = Completer<void>();
    fixture.repository.gates.addAll({'first': firstGate, 'second': secondGate});
    fixture.repository.starts.addAll({
      'first': firstStarted,
      'second': secondStarted,
    });

    final first = fixture.playlists.loadPlaylist(
      'first',
      intent: PlaylistLoadIntent.refreshInactive,
    );
    await firstStarted.future;
    final second = fixture.playlists.loadPlaylist(
      'second',
      intent: PlaylistLoadIntent.refreshInactive,
    );
    await secondStarted.future;
    expect(fixture.playlists.importProgressPlaylistId, 'second');

    fixture.repository.progressCallbacks['first']!(
      CatalogImportProgress(
        phase: CatalogImportPhase.importing,
        startedAt: DateTime.now(),
        current: 99,
      ),
    );
    expect(fixture.playlists.importProgress?.current, 1);
    firstGate.complete();
    expect(await first, isTrue);
    expect(fixture.playlists.importProgressPlaylistId, 'second');
    expect(fixture.playlists.importProgress, isNotNull);
    secondGate.complete();
    expect(await second, isTrue);
    expect(fixture.playlists.importProgress, isNull);
    expect(fixture.playlists.importProgressPlaylistId, isNull);
  });

  test(
    'deleting the active playlist activates the next using cache-first',
    () async {
      final fixture = await _Fixture.create();
      addTearDown(fixture.dispose);
      await fixture.playlists.selectPlaylist('first');

      expect(await fixture.playlists.deletePlaylist('first'), isTrue);
      expect(fixture.playlists.activePlaylistId, 'second');
      expect(fixture.settings.appSettings['active_playlist_id'], 'second');
      expect(fixture.repository.calls.last, (
        'second',
        CatalogLoadPolicy.cacheFirst,
      ));
      expect(fixture.playlists.playlists.single.playlistId, 'second');

      await fixture.playlists.deletePlaylist('second');
      expect(fixture.playlists.activePlaylistId, isNull);
      expect(fixture.playlists.playlistUrl, isNull);
      expect(fixture.settings.appSettings['active_playlist_id'], '');
      expect(fixture.view.hasContent, isFalse);
      expect(fixture.navigation.currentRoute, isA<HomeRoute>());
    },
  );

  test(
    'active refresh updates the catalog without replacing its route',
    () async {
      final fixture = await _Fixture.create();
      addTearDown(fixture.dispose);
      await fixture.playlists.selectPlaylist('first');
      fixture.navigation.resetToHomeAndPush(const SeriesRoute());
      final route = fixture.navigation.currentRoute;

      expect(await fixture.playlists.refreshPlaylist('first'), isTrue);
      expect(fixture.navigation.currentRoute, same(route));
      expect(fixture.repository.calls.last, (
        'first',
        CatalogLoadPolicy.networkOnly,
      ));
      expect(fixture.playlists.playlistStatus, LoadStatus.ready);
    },
  );

  test(
    'failed refresh keeps the last good catalog and reports a safe issue',
    () async {
      final fixture = await _Fixture.create();
      addTearDown(fixture.dispose);
      await fixture.playlists.selectPlaylist('first');
      final firstItem = fixture.view.homeLive.first;
      fixture.repository.failure = const FormatException('Invalid playlist');

      expect(await fixture.playlists.refreshPlaylist('first'), isFalse);
      expect(fixture.view.homeLive.first, same(firstItem));
      expect(
        fixture.playlists.activeIssue?.kind,
        AppIssueKind.playlistFormatInvalid,
      );
      expect(fixture.playlists.playlistStatus, LoadStatus.error);
      expect(fixture.playlists.refreshingPlaylistId, isNull);
    },
  );
}

class _Fixture {
  _Fixture(
    this.settings,
    this.repository,
    this.view,
    this.navigation,
    this.preferences,
    this.playlists,
  );

  final InMemorySettingsRepository settings;
  final _RecordingRepository repository;
  final CatalogViewState view;
  final NavigationController navigation;
  final AppPreferencesController preferences;
  final PlaylistsController playlists;

  static Future<_Fixture> create({
    InMemorySettingsRepository? settings,
    AppLogger logger = const DebugAppLogger(),
    PlaylistConnectionChecker? connectionChecker,
    GuideUpdater? guideUpdater,
  }) async {
    settings ??= InMemorySettingsRepository();
    for (final id in ['first', 'second']) {
      await settings.upsertPlaylist(
        PlaylistSourceConfig.url(
          playlistId: id,
          name: id,
          url: 'https://fixture.test/$id.m3u',
        ),
      );
    }
    final repository = _RecordingRepository();
    final view = CatalogViewState();
    final navigation = NavigationController();
    final preferences = AppPreferencesController(settingsRepository: settings);
    final playlists = PlaylistsController(
      catalogRepository: repository,
      catalogQueryService: InMemoryCatalogQueryService('first', fixtureCatalog),
      settingsRepository: settings,
      catalogView: view,
      navigationController: navigation,
      preferencesController: preferences,
      logger: logger,
      connectionChecker: connectionChecker,
      guideUpdater: guideUpdater,
    );
    return _Fixture(
      settings,
      repository,
      view,
      navigation,
      preferences,
      playlists,
    );
  }

  void dispose() {
    playlists.dispose();
    preferences.dispose();
    view.dispose();
    navigation.dispose();
  }
}

class _ConnectionChecker implements PlaylistConnectionChecker {
  final started = Completer<void>();
  final result = Completer<AppIssue?>();

  @override
  Future<AppIssue?> check(PlaylistSourceConfig source) {
    started.complete();
    return result.future;
  }
}

class _RecordingRepository implements CatalogRepository {
  final List<(String?, CatalogLoadPolicy)> calls = [];
  final Map<String, Completer<void>> gates = {};
  final Map<String, Completer<void>> starts = {};
  final Map<String, CatalogImportProgressCallback> progressCallbacks = {};
  Completer<void>? gate;
  Completer<void>? started;
  Object? failure;
  bool completeImport = false;

  @override
  Future<CatalogLoadResult> load({
    required String playlistUrl,
    String? playlistId,
    String? playlistName,
    CatalogLoadPolicy policy = CatalogLoadPolicy.cacheFirst,
    CatalogImportProgressCallback? onProgress,
  }) async {
    calls.add((playlistId, policy));
    if (playlistId != null && onProgress != null) {
      progressCallbacks[playlistId] = onProgress;
    }
    onProgress?.call(
      CatalogImportProgress(
        phase: CatalogImportPhase.downloading,
        startedAt: DateTime.now(),
        current: 1,
        total: 2,
      ),
    );
    started?.complete();
    starts[playlistId]?.complete();
    final pending = gates[playlistId] ?? gate;
    if (pending != null) await pending.future;
    if (failure != null) throw failure!;
    if (completeImport) {
      onProgress?.call(
        CatalogImportProgress(
          phase: CatalogImportPhase.completed,
          startedAt: DateTime.now(),
          current: 2,
          total: 2,
        ),
      );
    }
    return CatalogLoadResult(
      playlistId: playlistId,
      itemCount: fixtureCatalog.length,
    );
  }
}

class _RecordingGuideUpdater extends GuideUpdater {
  final ids = <String>[];
  @override
  GuideUpdateState? stateFor(String playlistId) => null;
  @override
  Future<void> update(String playlistId) async => ids.add(playlistId);
  @override
  Future<void> shutdown() async {}
}

class _FailingSettingsRepository extends InMemorySettingsRepository {
  Object? failure;
  Object? lookupFailure;

  @override
  Future<ManagedPlaylist?> getPlaylist(String playlistId) async {
    if (lookupFailure case final error?) throw error;
    return super.getPlaylist(playlistId);
  }

  @override
  Future<ManagedPlaylist> upsertPlaylist(
    PlaylistSourceConfig config, {
    RefreshMode? refreshMode,
    Map<(CatalogGroupKind, String), bool> groupVisibility = const {},
  }) async {
    if (failure case final error?) throw error;
    return super.upsertPlaylist(
      config,
      refreshMode: refreshMode,
      groupVisibility: groupVisibility,
    );
  }
}

typedef _LogEntry = ({
  String message,
  Object? error,
  StackTrace? stackTrace,
  Map<String, Object?> context,
});

class _RecordingLogger implements AppLogger {
  final List<_LogEntry> errors = [];

  @override
  void info(String message, {Map<String, Object?> context = const {}}) {}

  @override
  void warning(String message, {Map<String, Object?> context = const {}}) {}

  @override
  void error(
    String message, {
    Object? error,
    StackTrace? stackTrace,
    Map<String, Object?> context = const {},
  }) {
    errors.add((
      message: message,
      error: error,
      stackTrace: stackTrace,
      context: context,
    ));
  }
}
