import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/features/settings/widgets/appearance_section.dart';
import 'package:iptv_flutter/services/settings/app_preferences.dart';
import 'package:iptv_flutter/state/app_preferences_controller.dart';
import 'package:iptv_flutter/ui/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

import '../support/in_memory_settings_repository.dart';

void main() {
  late _Settings settings;
  late AppPreferencesController controller;

  setUp(() async {
    settings = _Settings();
    controller = AppPreferencesController(settingsRepository: settings);
    await controller.initialize();
  });
  tearDown(() => controller.dispose());

  Future<void> showSettings(WidgetTester tester, {bool remote = false}) =>
      tester.pumpWidget(
        ListenableBuilder(
          listenable: controller,
          builder: (context, _) => MaterialApp(
            theme: AppTheme.dark(
              preset: controller.themePreset,
              remoteFirst: remote,
            ),
            home: Scaffold(
              body: ListView(
                children: [
                  AppearanceSection(controller: controller),
                  TextButton(onPressed: () {}, child: const Text('Back')),
                ],
              ),
            ),
          ),
        ),
      );

  testWidgets('keyboard and directional theme selection stay inline', (
    tester,
  ) async {
    await showSettings(tester, remote: true);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    final twilight = find.widgetWithText(OutlinedButton, 'Twilight');
    expect(Focus.of(tester.element(find.text('Twilight'))).hasFocus, isTrue);
    expect(tester.getSize(twilight).height, greaterThanOrEqualTo(56));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(controller.themePreset, AppThemePreset.twilight);
    expect(
      Theme.of(tester.element(twilight)).colorScheme,
      AppTheme.dark(preset: AppThemePreset.twilight).colorScheme,
    );
    expect(
      await AppPreferences(settingsRepository: settings).themePreset(),
      AppThemePreset.twilight,
    );
    expect(find.byType(Dialog), findsNothing);
    expect(
      tester.getSemantics(twilight),
      matchesSemantics(
        label: 'Twilight',
        isButton: true,
        hasEnabledState: true,
        isEnabled: true,
        isFocusable: true,
        isFocused: true,
        hasSelectedState: true,
        isSelected: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(controller.themePreset, AppThemePreset.graphite);
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed save preserves theme, reports error and allows retry', (
    tester,
  ) async {
    await showSettings(tester);
    settings.failWrites = true;
    await tester.tap(find.text('Graphite'));
    await tester.pumpAndSettle();
    expect(controller.themePreset, AppThemePreset.midnight);
    expect(find.text('Could not save theme. Please retry.'), findsOneWidget);
    expect(
      await AppPreferences(settingsRepository: settings).themePreset(),
      AppThemePreset.midnight,
    );
    settings.failWrites = false;
    await tester.tap(find.text('Graphite'));
    await tester.pumpAndSettle();
    expect(controller.themePreset, AppThemePreset.graphite);
    expect(controller.themeSettingsError, isNull);
  });
}

class _Settings extends InMemorySettingsRepository {
  bool failWrites = false;

  @override
  Future<void> setAppSetting(String key, String value) {
    if (failWrites) throw StateError('Storage unavailable');
    return super.setAppSetting(key, value);
  }
}
