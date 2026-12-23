import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/features/settings/widgets/import_progress_indicator.dart';
import 'package:iptv_flutter/features/settings/widgets/playlist_card.dart';
import 'package:iptv_flutter/services/catalog/catalog_import_progress.dart';
import 'package:iptv_flutter/services/catalog/catalog_import_worker.dart';
import 'package:iptv_flutter/services/epg/guide_update.dart';
import 'package:iptv_flutter/services/errors/playlist_issue_mapper.dart';
import 'package:iptv_flutter/services/settings/settings_repository.dart';
import 'package:iptv_flutter/ui/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('TV guide update is separately keyboard accessible', (
    tester,
  ) async {
    var updates = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              PlaylistCard(
                playlist: const ManagedPlaylist(
                  playlistId: 'p',
                  name: 'Test',
                  enabled: true,
                  sourceConfig: null,
                  sourceKind: PlaylistSourceKind.xtream,
                  sourceSummary: 'Provider',
                  resolvedUrl: '',
                  sourceUrlRedacted: null,
                  lastImportStatus: null,
                  lastImportWarning: null,
                  lastImportCompletedAt: null,
                  refreshSettings: null,
                ),
                isActive: true,
                isRefreshing: false,
                guideProgress: const GuideUpdateState(
                  phase: GuideUpdatePhase.importing,
                  current: 209,
                ),
                onUpdateGuide: () => updates++,
                onSelect: () {},
                onRefresh: () {},
                onEdit: () {},
                onDelete: () {},
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Updating TV guide… 209 programmes'), findsOneWidget);
    final update = find.widgetWithText(OutlinedButton, 'Updating TV guide');
    expect(tester.widget<OutlinedButton>(update).onPressed, isNull);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              PlaylistCard(
                playlist: const ManagedPlaylist(
                  playlistId: 'p',
                  name: 'Test',
                  enabled: true,
                  sourceConfig: null,
                  sourceKind: PlaylistSourceKind.xtream,
                  sourceSummary: 'Provider',
                  resolvedUrl: '',
                  sourceUrlRedacted: null,
                  lastImportStatus: null,
                  lastImportWarning: null,
                  lastImportCompletedAt: null,
                  refreshSettings: null,
                ),
                isActive: true,
                isRefreshing: false,
                onUpdateGuide: () => updates++,
                onSelect: () {},
                onRefresh: () {},
                onEdit: () {},
                onDelete: () {},
              ),
            ],
          ),
        ),
      ),
    );
    Focus.of(tester.element(find.text('Update TV guide'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(updates, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV guide status fits a narrow card at large text size', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(
          body: ListView(
            padding: const EdgeInsets.all(36),
            children: [
              PlaylistCard(
                playlist: const ManagedPlaylist(
                  playlistId: 'p',
                  name: 'Test',
                  enabled: true,
                  sourceConfig: null,
                  sourceKind: PlaylistSourceKind.xtream,
                  sourceSummary: 'Provider',
                  resolvedUrl: '',
                  sourceUrlRedacted: null,
                  lastImportStatus: null,
                  lastImportWarning: null,
                  lastImportCompletedAt: null,
                  refreshSettings: null,
                ),
                isActive: true,
                isRefreshing: false,
                guideProgress: const GuideUpdateState(
                  phase: GuideUpdatePhase.importing,
                  current: 209,
                ),
                onUpdateGuide: () {},
                onSelect: () {},
                onRefresh: () {},
                onEdit: () {},
                onDelete: () {},
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Updating TV guide… 209 programmes'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows section-specific Xtream item progress', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ImportProgressIndicator(
            progress: CatalogImportProgress(
              phase: CatalogImportPhase.importing,
              startedAt: DateTime.now(),
              section: CatalogImportSection.movies,
              current: 209,
              total: 5037,
            ),
          ),
        ),
      ),
    );
    expect(
      find.textContaining('Importing movies… 209 / 5037 items'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      closeTo(209 / 5037, 0.00001),
    );
  });

  testWidgets('finalizing and queued search do not claim indexing progress', (
    tester,
  ) async {
    Future<void> show(CatalogImportProgress progress) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ImportProgressIndicator(progress: progress)),
      ),
    );

    await show(
      CatalogImportProgress(
        phase: CatalogImportPhase.parsing,
        startedAt: DateTime.now(),
        current: 209,
      ),
    );
    expect(find.textContaining('209 items'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      isNull,
    );

    await show(
      CatalogImportProgress(
        phase: CatalogImportPhase.importing,
        startedAt: DateTime.now(),
        currentOperation: 'finalizing',
      ),
    );
    expect(find.textContaining('Finishing import'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      isNull,
    );

    await show(
      CatalogImportProgress(
        phase: CatalogImportPhase.indexing,
        startedAt: DateTime.now(),
        current: 4,
        total: 4,
        indexedItems: 4,
      ),
    );
    expect(find.textContaining('Search indexing queued'), findsOneWidget);
    expect(find.textContaining('4 indexed'), findsNothing);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      isNull,
    );
  });

  for (final viewport in [
    const Size(320, 800),
    const Size(360, 800),
    const Size(390, 844),
    const Size(800, 360),
    const Size(1440, 900),
  ]) {
    for (final textScale in [1.0, 2.0]) {
      testWidgets('playlist refresh fits $viewport at scale $textScale', (
        tester,
      ) async {
        tester.view.physicalSize = viewport;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        var editCount = 0;
        var deleteCount = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
            home: Scaffold(
              body: ListView(
                padding: const EdgeInsets.all(36),
                children: [
                  PlaylistCard(
                    playlist: const ManagedPlaylist(
                      playlistId: 'portrait-playlist',
                      name: 'My saved television playlist',
                      enabled: true,
                      sourceConfig: null,
                      sourceKind: PlaylistSourceKind.url,
                      sourceSummary: 'https://playlist.example.com',
                      resolvedUrl: '',
                      sourceUrlRedacted: null,
                      lastImportStatus: null,
                      lastImportWarning: null,
                      lastImportCompletedAt: null,
                      refreshSettings: null,
                    ),
                    isActive: true,
                    isRefreshing: true,
                    issue: playlistIssueFor(
                      const CatalogImportWorkerException(
                        errorType: 'HttpException',
                        message: 'HTTP 511',
                        workerStackTrace: '',
                        diagnostics: {'http.response.status_code': 511},
                      ),
                    ),
                    progress: CatalogImportProgress(
                      phase: CatalogImportPhase.importing,
                      startedAt: DateTime.now(),
                      current: 1200,
                      total: 5000,
                    ),
                    onSelect: () {},
                    onRefresh: () {},
                    onEdit: () => editCount++,
                    onDelete: () => deleteCount++,
                  ),
                ],
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        expect(
          tester.getSize(find.text('https://playlist.example.com')).width,
          greaterThan(200),
        );
        final actionsBelow = viewport.width - 104 < 600 * textScale;
        final refreshTop = tester.getTopLeft(find.text('Refreshing')).dy;
        final detailsBottom = tester
            .getBottomLeft(find.byType(LinearProgressIndicator))
            .dy;
        expect(
          refreshTop,
          actionsBelow ? greaterThan(detailsBottom) : lessThan(detailsBottom),
        );
        final refreshButton = find.widgetWithText(OutlinedButton, 'Refreshing');
        expect(tester.widget<OutlinedButton>(refreshButton).onPressed, isNull);
        final editButton = find.widgetWithText(OutlinedButton, 'Edit');
        await tester.pump();
        await tester.ensureVisible(editButton);
        await tester.pump();
        await tester.tap(editButton);
        expect(editCount, 1);
        Focus.of(tester.element(find.text('Edit'))).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(editCount, 2);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(deleteCount, 0);
        expect(
          find.text('Delete "My saved television playlist" and its catalog?'),
          findsOneWidget,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(deleteCount, 1);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}
