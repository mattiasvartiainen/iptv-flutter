import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/services/settings/app_preferences.dart';
import 'package:iptv_flutter/ui/theme/app_theme.dart';
import 'package:iptv_flutter/ui/theme/app_tokens.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('dark presets use distinct accents and layered browsing surfaces', () {
    final accents = <Color>{};
    for (final preset in AppThemePreset.values) {
      final theme = AppTheme.dark(preset: preset);
      final colors = theme.colorScheme;
      accents.add(colors.primary);
      expect(theme.brightness, Brightness.dark);
      expect(theme.scaffoldBackgroundColor, colors.surfaceDim);
      expect(theme.scaffoldBackgroundColor.computeLuminance(), lessThan(0.003));
      final gradient = AppTheme.backgroundGradient(colors);
      expect(gradient.colors.toSet(), hasLength(3));
      for (final tint in gradient.colors) {
        expect(tint.computeLuminance(), lessThan(0.02));
      }
      expect({
        colors.surfaceContainerLowest,
        colors.surfaceContainerLow,
        colors.surfaceContainer,
        colors.surfaceContainerHigh,
      }, hasLength(4));
      expect(theme.cardTheme.shape, AppTokens.cardShape);
      expect(theme.listTileTheme.selectedTileColor, colors.secondaryContainer);
      expect(theme.listTileTheme.selectedTileColor, isNot(AppTokens.focusRing));
    }
    expect(accents, hasLength(AppThemePreset.values.length));
  });

  test('compact and remote density use discrete type and target sizes', () {
    for (final remote in [false, true]) {
      final theme = AppTheme.dark(remoteFirst: remote);
      final expectedSize = remote ? 18.0 : 16.0;
      expect(theme.textTheme.bodyLarge?.fontSize, expectedSize);
      expect(theme.textTheme.bodyMedium?.fontSize, expectedSize);
      expect(theme.textTheme.bodySmall?.fontSize, expectedSize);
      for (final style in [
        theme.textButtonTheme.style,
        theme.filledButtonTheme.style,
        theme.elevatedButtonTheme.style,
        theme.outlinedButtonTheme.style,
        theme.iconButtonTheme.style,
      ]) {
        expect(
          style?.minimumSize?.resolve({}),
          remote ? const Size(56, 56) : const Size(48, 48),
        );
      }
    }
  });

  test(
    'webOS remote scale enlarges targets and icons without changing desktop',
    () {
      final webOs = AppTheme.dark(remoteFirst: true, remoteUiScale: 1.5);
      final desktop = AppTheme.dark(remoteFirst: true);

      final webOsSize = webOs.filledButtonTheme.style?.minimumSize?.resolve({});
      expect(webOsSize?.width, closeTo(84, 0.001));
      expect(webOsSize?.height, closeTo(84, 0.001));
      expect(webOs.iconTheme.size, closeTo(36, 0.001));
      expect(
        desktop.filledButtonTheme.style?.minimumSize?.resolve({}),
        const Size(56, 56),
      );
      expect(desktop.iconTheme.size, 24);
    },
  );

  test('focus styling is distinct and respects input and reduced motion', () {
    final theme = AppTheme.dark(disableAnimations: true);
    final style = theme.filledButtonTheme.style!;
    expect(
      style.side?.resolve({WidgetState.focused}),
      const BorderSide(color: Colors.white, width: 3),
    );
    expect(style.side?.resolve({}), isNull);
    expect(
      style.side?.resolve({WidgetState.disabled, WidgetState.focused}),
      isNull,
    );
    expect(style.animationDuration, Duration.zero);
    expect(
      AppTheme.dark(
        traditionalFocus: false,
      ).filledButtonTheme.style?.side?.resolve({WidgetState.focused}),
      isNull,
    );
  });

  test('text and focus colors meet contrast thresholds on actual surfaces', () {
    double contrast(Color foreground, Color background) {
      final foregroundLuminance = foreground.computeLuminance();
      final backgroundLuminance = background.computeLuminance();
      final brighter = foregroundLuminance > backgroundLuminance
          ? foregroundLuminance
          : backgroundLuminance;
      final darker = foregroundLuminance < backgroundLuminance
          ? foregroundLuminance
          : backgroundLuminance;
      return (brighter + 0.05) / (darker + 0.05);
    }

    for (final preset in AppThemePreset.values) {
      final colors = AppTheme.dark(preset: preset).colorScheme;
      for (final surface in [
        colors.surfaceDim,
        colors.surface,
        colors.surfaceContainerLow,
        colors.surfaceContainer,
        colors.surfaceContainerHigh,
        colors.surfaceContainerHighest,
        ...AppTheme.backgroundGradient(colors).colors,
      ]) {
        expect(contrast(colors.onSurface, surface), greaterThanOrEqualTo(4.5));
        expect(
          contrast(colors.onSurfaceVariant, surface),
          greaterThanOrEqualTo(4.5),
        );
        expect(contrast(AppTokens.focusRing, surface), greaterThanOrEqualTo(3));
      }
      expect(
        contrast(colors.onPrimary, colors.primary),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(colors.onSecondaryContainer, colors.secondaryContainer),
        greaterThanOrEqualTo(4.5),
      );
    }
  });

  for (final remote in [false, true]) {
    testWidgets('controls fit with large text, remote=$remote', (tester) async {
      tester.view.physicalSize = remote
          ? const Size(1280, 720)
          : const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);
      var activations = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(remoteFirst: remote),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(
            body: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const Text('Playlist preferences and playback controls'),
                FilledButton(
                  focusNode: focusNode,
                  onPressed: () => activations++,
                  child: const Text('Refresh selected playlist'),
                ),
                OutlinedButton(
                  onPressed: () {},
                  child: const Text('Open playlist settings'),
                ),
                TextButton(
                  onPressed: () {},
                  child: const Text('Return to catalog'),
                ),
                ElevatedButton(
                  onPressed: () {},
                  child: const Text('Play selected stream'),
                ),
                IconButton(
                  onPressed: () {},
                  tooltip: 'Settings',
                  icon: const Icon(Icons.settings),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      for (final type in [
        FilledButton,
        OutlinedButton,
        TextButton,
        ElevatedButton,
        IconButton,
      ]) {
        expect(
          tester.getSize(find.byType(type)).height,
          greaterThanOrEqualTo(remote ? 56 : 48),
        );
      }
      focusNode.requestFocus();
      await tester.pump();
      expect(focusNode.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(activations, 1);
      expect(tester.takeException(), isNull);
    });
  }
}
