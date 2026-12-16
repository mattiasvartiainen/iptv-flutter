import 'package:material_ui/material_ui.dart';

import '../../ui/widgets/app_scope.dart';
import '../../ui/widgets/app_shell_scaffold.dart';
import 'player_controller.dart';

class PlayerTrackScreen extends StatelessWidget {
  const PlayerTrackScreen({
    super.key,
    required this.player,
    required this.subtitle,
  });

  final PlayerController player;
  final bool subtitle;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: player.playbackState,
    builder: (context, _) {
      final mediaInfo = player.playbackState.value.mediaInfo;
      final tracks = subtitle
          ? mediaInfo.subtitleTracks
          : mediaInfo.audioTracks;
      final selected = subtitle
          ? mediaInfo.selectedSubtitleId
          : mediaInfo.selectedAudioId;
      return AppShellScaffold(
        showBack: true,
        title: subtitle ? 'Subtitles' : 'Audio tracks',
        child: tracks.isEmpty
            ? const Center(child: Text('No tracks available.'))
            : ListView.builder(
                itemCount: tracks.length,
                itemBuilder: (context, index) {
                  final track = tracks[index];
                  final isSelected = track.id == selected;
                  return ListTile(
                    autofocus: isSelected || (selected == null && index == 0),
                    selected: isSelected,
                    title: Text(track.label),
                    trailing: isSelected ? const Icon(Icons.check) : null,
                    onTap: () async {
                      await player.selectTrack(track.id, subtitle: subtitle);
                      if (context.mounted) {
                        AppScope.navigationControllerOf(context).pop();
                      }
                    },
                  );
                },
              ),
      );
    },
  );
}
