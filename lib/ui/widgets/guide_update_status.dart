import 'package:material_ui/material_ui.dart';

import '../../services/epg/guide_update.dart';
import '../formatting.dart';

class GuideUpdateStatus extends StatelessWidget {
  const GuideUpdateStatus({super.key, required this.state});

  final GuideUpdateState state;

  @override
  Widget build(BuildContext context) {
    final label = switch (state.phase) {
      GuideUpdatePhase.downloading =>
        state.total == null
            ? 'Downloading TV guide… ${formatBytes(state.current)}'
            : 'Downloading TV guide… ${formatBytes(state.current)} / ${formatBytes(state.total!)}',
      GuideUpdatePhase.importing =>
        'Updating TV guide… ${state.current} programmes',
      GuideUpdatePhase.completed =>
        'TV guide updated · ${state.current} programmes',
      GuideUpdatePhase.failed =>
        'TV guide update failed. Existing guide data was not replaced.',
    };
    return Semantics(
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          if (state.isRunning) ...[
            const SizedBox(height: 4),
            LinearProgressIndicator(
              value:
                  state.phase == GuideUpdatePhase.downloading &&
                      state.total != null &&
                      state.total! > 0
                  ? (state.current / state.total!).clamp(0.0, 1.0)
                  : null,
            ),
          ],
        ],
      ),
    );
  }
}
