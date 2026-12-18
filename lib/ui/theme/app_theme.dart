import 'package:material_ui/material_ui.dart';

import '../../services/settings/app_preferences.dart';
import 'app_tokens.dart';
import 'player_theme.dart';

abstract final class AppTheme {
  static ThemeData dark({
    AppThemePreset preset = AppThemePreset.midnight,
    bool remoteFirst = false,
    double remoteUiScale = 1,
    bool traditionalFocus = true,
    bool disableAnimations = false,
  }) {
    final (seed, background) = switch (preset) {
      AppThemePreset.midnight => (
        const Color(0xff54c9ee),
        const Color(0xff0c1425),
      ),
      AppThemePreset.twilight => (
        const Color(0xffb5a0ef),
        const Color(0xff1a1326),
      ),
      AppThemePreset.graphite => (
        const Color(0xff79cbb8),
        const Color(0xff141a1a),
      ),
    };
    Color tintedSurface(double amount) =>
        Color.alphaBlend(seed.withValues(alpha: amount), background);
    final colors =
        ColorScheme.fromSeed(
          seedColor: seed,
          brightness: Brightness.dark,
        ).copyWith(
          surface: tintedSurface(0.03),
          surfaceDim: background,
          surfaceContainerLowest: background,
          surfaceContainerLow: tintedSurface(0.06),
          surfaceContainer: tintedSurface(0.09),
          surfaceContainerHigh: tintedSurface(0.12),
          surfaceContainerHighest: tintedSurface(0.16),
        );
    final base = ThemeData(colorScheme: colors, useMaterial3: true);
    final bodySize = remoteFirst
        ? AppTokens.remoteBodySize
        : AppTokens.compactBodySize;
    final targetSize = remoteFirst
        ? AppTokens.remoteTargetSize * remoteUiScale
        : AppTokens.compactTargetSize;
    final remoteScale = remoteFirst ? remoteUiScale : 1.0;
    final focusSide = WidgetStateProperty.resolveWith<BorderSide?>((states) {
      if (!states.contains(WidgetState.disabled) &&
          states.contains(WidgetState.focused) &&
          traditionalFocus) {
        return BorderSide(
          color: AppTokens.focusRing,
          width: AppTokens.focusRingWidth * remoteScale,
        );
      }
      return null;
    });
    final buttonStyle = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size(targetSize, targetSize)),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      ),
      textStyle: WidgetStatePropertyAll(
        base.textTheme.labelLarge?.copyWith(
          fontSize: bodySize,
          fontWeight: FontWeight.w600,
        ),
      ),
      side: focusSide,
      animationDuration: disableAnimations
          ? Duration.zero
          : AppTokens.focusDuration,
    );
    return base.copyWith(
      extensions: [
        disableAnimations
            ? const PlayerTheme().copyWith(controlsFadeDuration: Duration.zero)
            : const PlayerTheme(),
      ],
      scaffoldBackgroundColor: colors.surfaceDim,
      iconTheme: base.iconTheme.copyWith(
        size: (base.iconTheme.size ?? 24) * (remoteFirst ? remoteUiScale : 1),
      ),
      focusColor: AppTokens.focusRing.withValues(alpha: 0.16),
      visualDensity: VisualDensity.standard,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      textTheme: base.textTheme.copyWith(
        bodyLarge: base.textTheme.bodyLarge?.copyWith(fontSize: bodySize),
        bodyMedium: base.textTheme.bodyMedium?.copyWith(fontSize: bodySize),
        bodySmall: base.textTheme.bodySmall?.copyWith(fontSize: bodySize),
        titleMedium: base.textTheme.titleMedium?.copyWith(
          fontSize: bodySize,
          fontWeight: FontWeight.w600,
        ),
        titleSmall: base.textTheme.titleSmall?.copyWith(fontSize: bodySize),
        labelLarge: base.textTheme.labelLarge?.copyWith(fontSize: bodySize),
      ),
      cardTheme: CardThemeData(
        shape: AppTokens.cardShape,
        color: colors.surfaceContainerLow,
      ),
      textButtonTheme: TextButtonThemeData(style: buttonStyle),
      elevatedButtonTheme: ElevatedButtonThemeData(style: buttonStyle),
      filledButtonTheme: FilledButtonThemeData(style: buttonStyle),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: buttonStyle.copyWith(
          side: WidgetStateProperty.resolveWith(
            (states) =>
                focusSide.resolve(states) ?? BorderSide(color: colors.outline),
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: buttonStyle.copyWith(
          padding: const WidgetStatePropertyAll(EdgeInsets.all(12)),
        ),
      ),
      listTileTheme: ListTileThemeData(
        minTileHeight: targetSize,
        selectedColor: colors.onSecondaryContainer,
        selectedTileColor: colors.secondaryContainer,
      ),
    );
  }
}
