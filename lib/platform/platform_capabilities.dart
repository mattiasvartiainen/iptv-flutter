import 'package:flutter/foundation.dart';

enum PrimaryInput { remote, pointer, touch }

@immutable
class PlatformCapabilities {
  const PlatformCapabilities({
    required this.primaryInput,
    required this.hasHardwareBack,
    required this.supportsHover,
    this.supportsLocalPlaylistPairing = false,
    this.remoteUiScale = 1,
  });

  final PrimaryInput primaryInput;
  final bool hasHardwareBack;
  final bool supportsHover;
  final bool supportsLocalPlaylistPairing;
  final double remoteUiScale;

  bool get isRemoteFirst => primaryInput == PrimaryInput.remote;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PlatformCapabilities &&
          primaryInput == other.primaryInput &&
          hasHardwareBack == other.hasHardwareBack &&
          supportsHover == other.supportsHover &&
          supportsLocalPlaylistPairing == other.supportsLocalPlaylistPairing &&
          remoteUiScale == other.remoteUiScale;

  @override
  int get hashCode => Object.hash(
    primaryInput,
    hasHardwareBack,
    supportsHover,
    supportsLocalPlaylistPairing,
    remoteUiScale,
  );
}
