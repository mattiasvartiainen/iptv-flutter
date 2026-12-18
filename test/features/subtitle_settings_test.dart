import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/features/settings/widgets/subtitle_section.dart';
import 'package:iptv_flutter/services/settings/app_preferences.dart';
import 'package:iptv_flutter/state/app_preferences_controller.dart';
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

  Future<void> showSettings(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ListenableBuilder(
          listenable: controller,
          builder: (context, _) => SubtitleSection(controller: controller),
        ),
      ),
    ),
  );

  testWidgets('toggle and language selection save immediately', (tester) async {
    await showSettings(tester);
    await tester.tap(find.text('Automatically use subtitle'));
    await tester.pumpAndSettle();
    expect(controller.subtitles.automatic, isFalse);
    await tester.tap(find.text('Preferred subtitle language'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Swedish'),
      300,
      scrollable: find.byType(Scrollable),
    );
    await tester.tap(find.text('Swedish'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    final saved = await AppPreferences(
      settingsRepository: settings,
    ).subtitlePreferences();
    expect(saved.automatic, isFalse);
    expect(saved.preferredLanguage, 'sv');
    expect(find.text('Swedish'), findsOneWidget);
    expect(find.text('Save'), findsNothing);
  });

  testWidgets('keyboard activation, directional focus and Back work', (
    tester,
  ) async {
    await controller.setPreferredSubtitleLanguage('en');
    await showSettings(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(controller.subtitles.automatic, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    expect(
      Focus.of(tester.element(find.text('English').last)).hasFocus,
      isTrue,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(Focus.of(tester.element(find.text('Estonian'))).hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(controller.subtitles.preferredLanguage, 'et');
    await tester.tap(find.text('Preferred subtitle language'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(controller.subtitles.preferredLanguage, 'et');
  });

  testWidgets('failed save shows an error and permits retry', (tester) async {
    await showSettings(tester);
    settings.failWrites = true;
    await tester.tap(find.text('Automatically use subtitle'));
    await tester.pumpAndSettle();
    expect(controller.subtitles.automatic, isTrue);
    expect(
      find.text('Could not save subtitle settings. Please retry.'),
      findsOneWidget,
    );
    settings.failWrites = false;
    await tester.tap(find.text('Automatically use subtitle'));
    await tester.pumpAndSettle();
    expect(controller.subtitles.automatic, isFalse);
    expect(controller.subtitleSettingsError, isNull);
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
