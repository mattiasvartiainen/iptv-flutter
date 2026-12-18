import 'package:material_ui/material_ui.dart';

import '../../../services/settings/app_preferences.dart';
import '../../../state/app_preferences_controller.dart';
import '../../../ui/theme/app_theme.dart';
import '../../../ui/theme/app_tokens.dart';

class AppearanceSection extends StatelessWidget {
  const AppearanceSection({super.key, required this.controller});

  final AppPreferencesController controller;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(AppTokens.panelPadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Appearance', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          const Text(
            'Choose your Bubo theme. Changes are saved automatically.',
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final preset in AppThemePreset.values)
                MergeSemantics(
                  child: Semantics(
                    selected: controller.themePreset == preset,
                    child: OutlinedButton.icon(
                      label: Text(switch (preset) {
                        AppThemePreset.midnight => 'Midnight',
                        AppThemePreset.twilight => 'Twilight',
                        AppThemePreset.graphite => 'Graphite',
                      }),
                      icon: Icon(
                        controller.themePreset == preset
                            ? Icons.check_circle
                            : Icons.circle,
                        color: AppTheme.dark(
                          preset: preset,
                        ).colorScheme.primary,
                        size: 18,
                      ),
                      style: controller.themePreset == preset
                          ? OutlinedButton.styleFrom(
                              backgroundColor: Theme.of(
                                context,
                              ).colorScheme.secondaryContainer,
                              foregroundColor: Theme.of(
                                context,
                              ).colorScheme.onSecondaryContainer,
                            )
                          : null,
                      onPressed: controller.savingTheme
                          ? null
                          : () => controller.setThemePreset(preset),
                    ),
                  ),
                ),
            ],
          ),
          if (controller.themeSettingsError case final error?) ...[
            const SizedBox(height: 12),
            Semantics(
              liveRegion: true,
              child: Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          ],
        ],
      ),
    ),
  );
}
