import 'package:material_ui/material_ui.dart';

import '../../../services/playback/subtitle_language.dart';
import '../../../state/app_preferences_controller.dart';
import '../../../ui/theme/app_tokens.dart';

class SubtitleSection extends StatelessWidget {
  const SubtitleSection({super.key, required this.controller});

  final AppPreferencesController controller;

  Future<void> _chooseLanguage(BuildContext context) => showDialog<void>(
    context: context,
    builder: (context) => Dialog.fullscreen(
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(AppTokens.panelPadding),
              child: Text(
                'Preferred subtitle language',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
            Expanded(
              child: ListView(
                children: [
                  for (final entry in <String, String>{
                    '': 'Use last-used language',
                    ...subtitleLanguages,
                  }.entries)
                    ListTile(
                      autofocus:
                          entry.key ==
                          (controller.subtitles.preferredLanguage ?? ''),
                      selected:
                          entry.key ==
                          (controller.subtitles.preferredLanguage ?? ''),
                      title: Text(entry.value),
                      onTap: () async {
                        Navigator.pop(context);
                        await controller.setPreferredSubtitleLanguage(
                          entry.key.isEmpty ? null : entry.key,
                        );
                      },
                    ),
                ],
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Back'),
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Card(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          title: const Text('Automatically use subtitle'),
          subtitle: const Text(
            'For movies and series, try the preferred language, then the '
            'last-used language. Otherwise start with subtitles off.',
          ),
          value: controller.subtitles.automatic,
          onChanged: controller.savingSubtitles
              ? null
              : controller.setAutomaticSubtitles,
        ),
        ListTile(
          title: const Text('Preferred subtitle language'),
          subtitle: Text(
            subtitleLanguages[controller.subtitles.preferredLanguage] ??
                controller.subtitles.preferredLanguage ??
                'Use last-used language',
          ),
          trailing: const Icon(Icons.chevron_right),
          enabled: !controller.savingSubtitles,
          onTap: () => _chooseLanguage(context),
        ),
        if (controller.subtitleSettingsError case final error?)
          Padding(
            padding: const EdgeInsets.all(AppTokens.panelPadding),
            child: Text(
              error,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
      ],
    ),
  );
}
