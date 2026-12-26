const bool isWebOsBuild = bool.fromEnvironment(
  'IPTV_WEBOS',
  defaultValue: false,
);

const String desktopPlaybackBackend = String.fromEnvironment(
  'IPTV_DESKTOP_BACKEND',
  defaultValue: 'media_kit',
);

const bool disableDesktopVideoOutput = bool.fromEnvironment(
  'IPTV_DISABLE_VIDEO_OUTPUT',
  defaultValue: false,
);

const _disableHardwareAccelerationFlag = 'IPTV_DISABLE_HW_ACCEL';
const bool? disableDesktopHardwareAcceleration =
    bool.hasEnvironment(_disableHardwareAccelerationFlag)
    ? bool.fromEnvironment(_disableHardwareAccelerationFlag)
    : null;

const bool autoRunPlaybackSpike = bool.fromEnvironment(
  'PLAYBACK_SPIKE_AUTORUN',
  defaultValue: false,
);

const bool playbackEndTraceEnabled = bool.fromEnvironment(
  'IPTV_PLAYBACK_END_TRACE',
  defaultValue: false,
);

const bool isWindowsInstallerBuild = bool.fromEnvironment(
  'IPTV_WINDOWS_INSTALLER',
);
