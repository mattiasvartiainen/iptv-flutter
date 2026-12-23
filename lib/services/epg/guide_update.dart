import 'package:flutter/foundation.dart';

enum GuideUpdatePhase { downloading, importing, completed, failed }

@immutable
class GuideUpdateState {
  const GuideUpdateState({required this.phase, this.current = 0, this.total});

  final GuideUpdatePhase phase;
  final int current;
  final int? total;

  bool get isRunning =>
      phase == GuideUpdatePhase.downloading ||
      phase == GuideUpdatePhase.importing;
}

abstract class GuideUpdater extends ChangeNotifier {
  GuideUpdateState? stateFor(String playlistId);
  Future<void> update(String playlistId);
  Future<void> shutdown();
}
