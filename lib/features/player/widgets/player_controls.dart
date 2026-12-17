import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../models/content_item.dart';
import '../../../services/playback/playback_contract.dart';
import '../../../services/playback/playback_labels.dart';
import '../../../ui/formatting.dart';
import '../../../ui/theme/player_theme.dart';
import '../../../ui/widgets/selected_value_builder.dart';
import '../player_controller.dart';
import '../player_layout.dart';
import 'player_header.dart';
import 'player_seek_bar.dart';

class PlayerControls extends StatelessWidget {
  const PlayerControls({
    super.key,
    required this.item,
    required this.player,
    this.compactInline = false,
    this.positionUpdatesEnabled = true,
    required this.showDiagnostics,
    required this.playFocus,
    required this.seekFocus,
    required this.seekPreview,
    required this.onSeekStart,
    required this.onSeekChanged,
    required this.onSeekEnd,
    required this.onBack,
    required this.onChooseSubtitles,
    required this.onChooseAudio,
    this.onToggleFullscreen,
    this.fullscreen = false,
  });

  final ContentItem item;
  final PlayerController player;
  final bool compactInline;
  final bool positionUpdatesEnabled;
  final bool showDiagnostics;
  final FocusNode playFocus;
  final FocusNode seekFocus;
  final double? seekPreview;
  final ValueChanged<double> onSeekStart;
  final ValueChanged<double> onSeekChanged;
  final ValueChanged<double> onSeekEnd;
  final VoidCallback onBack;
  final VoidCallback onChooseSubtitles;
  final VoidCallback onChooseAudio;
  final VoidCallback? onToggleFullscreen;
  final bool fullscreen;

  @override
  Widget build(BuildContext context) =>
      SelectedValueBuilder<PlaybackState, Object>(
        valueListenable: player.playbackState,
        select: (state) => (
          state.status,
          state.isBuffering,
          state.item,
          state.duration,
          state.mediaInfo.width,
          state.mediaInfo.height,
          state.mediaInfo.fps?.isFinite == true && state.mediaInfo.fps! > 0
              ? state.mediaInfo.fps
              : null,
          state.mediaInfo.videoCodec,
          state.mediaInfo.audioCodec,
          state.mediaInfo.channelLayout,
        ),
        builder: (context, _) =>
            _buildControls(context, player.playbackState.value),
      );

  Widget _buildControls(BuildContext context, PlaybackState playback) {
    final duration = playback.duration;
    final canSeek =
        player.capabilities.supportsSeek &&
        duration != null &&
        duration > Duration.zero &&
        item.type != ContentType.live;
    final canPause = player.capabilities.supportsPause;
    final playerTheme = PlayerTheme.of(context);
    if (compactInline) {
      final ready =
          playback.status == PlaybackStatus.playing ||
          playback.status == PlaybackStatus.paused;
      return Align(
        alignment: Alignment.bottomCenter,
        child: DecoratedBox(
          key: const ValueKey('inline-player-controls'),
          decoration: BoxDecoration(gradient: playerTheme.bottomGradient),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                  safePlaybackLabel(playback.item?.title ?? item.title),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: playerTheme.foreground),
                ),
              ),
              if (player.controlError case final error?)
                Text(error, style: TextStyle(color: playerTheme.warning)),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      focusNode: playFocus,
                      tooltip: playback.status == PlaybackStatus.playing
                          ? 'Pause'
                          : 'Play',
                      color: playerTheme.foreground,
                      onPressed:
                          (ready && canPause) ||
                              playback.status == PlaybackStatus.stopped
                          ? () => unawaited(
                              playback.status == PlaybackStatus.playing
                                  ? player.pause()
                                  : player.play(),
                            )
                          : null,
                      icon: Icon(
                        playback.status == PlaybackStatus.playing
                            ? Icons.pause
                            : Icons.play_arrow,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Rewind 10 seconds',
                      color: playerTheme.foreground,
                      onPressed: canSeek && ready
                          ? () => unawaited(
                              player.seekBy(const Duration(seconds: -10)),
                            )
                          : null,
                      icon: const Icon(Icons.replay_10),
                    ),
                    IconButton(
                      tooltip: 'Forward 10 seconds',
                      color: playerTheme.foreground,
                      onPressed: canSeek && ready
                          ? () => unawaited(
                              player.seekBy(const Duration(seconds: 10)),
                            )
                          : null,
                      icon: const Icon(Icons.forward_10),
                    ),
                    IconButton(
                      tooltip: 'Stop',
                      color: playerTheme.foreground,
                      onPressed:
                          ready || playback.status == PlaybackStatus.loading
                          ? () => unawaited(player.stop())
                          : null,
                      icon: const Icon(Icons.stop),
                    ),
                    IconButton(
                      tooltip: player.capabilities.supportsSubtitleTracks
                          ? 'Subtitles'
                          : 'Subtitles unavailable',
                      color: playerTheme.foreground,
                      onPressed:
                          ready && player.capabilities.supportsSubtitleTracks
                          ? onChooseSubtitles
                          : null,
                      icon: const Icon(Icons.subtitles),
                    ),
                    if (player.capabilities.supportsVolume)
                      SizedBox(
                        width: PlayerLayout.volumeWidth,
                        child: Row(
                          children: [
                            Icon(
                              Icons.volume_up,
                              color: playerTheme.foreground,
                            ),
                            Expanded(
                              child:
                                  SelectedValueBuilder<PlaybackState, double>(
                                    valueListenable: player.playbackState,
                                    select: (state) => state.volume,
                                    builder: (_, volume) => Slider(
                                      key: const ValueKey('player-volume'),
                                      value: volume.clamp(0, 100),
                                      max: 100,
                                      onChanged: ready
                                          ? (value) => unawaited(
                                              player.setVolume(value),
                                            )
                                          : null,
                                    ),
                                  ),
                            ),
                          ],
                        ),
                      ),
                    if (onToggleFullscreen != null)
                      IconButton(
                        tooltip: 'Fullscreen',
                        color: playerTheme.foreground,
                        onPressed: onToggleFullscreen,
                        icon: const Icon(Icons.fullscreen),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final layout = PlayerLayout.fromConstraints(constraints);
        return Stack(
          children: [
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: PlayerHeader(
                title: playback.item?.title ?? item.title,
                playback: playback,
                layout: layout,
                canFavorite: player.canFavorite,
                favorite: player.favorite,
                favoriteBusy: player.favoriteBusy,
                controlError: player.controlError,
                onBack: onBack,
                onToggleFavorite: () => unawaited(player.toggleFavorite()),
              ),
            ),
            if (playback.status != PlaybackStatus.error &&
                playback.status != PlaybackStatus.loading &&
                !playback.isBuffering)
              Center(
                child: IconButton.filled(
                  key: const ValueKey('player-central-play'),
                  focusNode: playFocus,
                  iconSize: layout.centralIconSize,
                  tooltip: playback.status == PlaybackStatus.playing
                      ? 'Pause'
                      : 'Play',
                  onPressed:
                      canPause &&
                          playback.status != PlaybackStatus.loading &&
                          playback.status != PlaybackStatus.error
                      ? () => unawaited(player.togglePlayPause())
                      : null,
                  icon: Icon(
                    playback.status == PlaybackStatus.playing
                        ? Icons.pause
                        : Icons.play_arrow,
                  ),
                ),
              ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: DecoratedBox(
                decoration: BoxDecoration(gradient: playerTheme.bottomGradient),
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: layout.bottomPadding,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (showDiagnostics)
                          SelectedValueBuilder<
                            PlaybackState,
                            (Duration, Duration?, Duration?)
                          >(
                            valueListenable: player.playbackState,
                            enabled: positionUpdatesEnabled,
                            select: (state) => (
                              state.position,
                              state.duration,
                              state.startupLatency,
                            ),
                            builder: (_, _) => _PlayerDiagnostics(
                              playback: player.playbackState.value,
                            ),
                          ),
                        if (canSeek)
                          SelectedValueBuilder<PlaybackState, Duration>(
                            valueListenable: player.playbackState,
                            enabled: positionUpdatesEnabled,
                            select: (state) => state.position,
                            builder: (_, position) => PlayerSeekBar(
                              focusNode: seekFocus,
                              position: position,
                              duration: duration,
                              preview: seekPreview,
                              onChangeStart: onSeekStart,
                              onChanged: onSeekChanged,
                              onChangeEnd: onSeekEnd,
                            ),
                          ),
                        Wrap(
                          alignment: WrapAlignment.center,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 12,
                          runSpacing: 8,
                          children: [
                            if (onToggleFullscreen != null)
                              IconButton(
                                tooltip: fullscreen
                                    ? 'Exit fullscreen'
                                    : 'Fullscreen',
                                color: playerTheme.foreground,
                                onPressed: onToggleFullscreen,
                                icon: Icon(
                                  fullscreen
                                      ? Icons.fullscreen_exit
                                      : Icons.fullscreen,
                                ),
                              ),
                            IconButton.filledTonal(
                              tooltip: 'Rewind 10 seconds',
                              onPressed: canSeek
                                  ? () => unawaited(
                                      player.seekBy(
                                        const Duration(seconds: -10),
                                      ),
                                    )
                                  : null,
                              icon: const Icon(Icons.replay_10),
                            ),
                            IconButton.filledTonal(
                              tooltip: 'Forward 10 seconds',
                              onPressed: canSeek
                                  ? () => unawaited(
                                      player.seekBy(
                                        const Duration(seconds: 10),
                                      ),
                                    )
                                  : null,
                              icon: const Icon(Icons.forward_10),
                            ),
                            IconButton(
                              tooltip:
                                  player.capabilities.supportsSubtitleTracks
                                  ? 'Subtitles'
                                  : 'Subtitles unavailable',
                              color: playerTheme.foreground,
                              onPressed:
                                  player.capabilities.supportsSubtitleTracks
                                  ? onChooseSubtitles
                                  : null,
                              icon: const Icon(Icons.subtitles),
                            ),
                            IconButton(
                              tooltip: player.capabilities.supportsAudioTracks
                                  ? 'Audio tracks'
                                  : 'Audio track selection unavailable',
                              color: playerTheme.foreground,
                              onPressed: player.capabilities.supportsAudioTracks
                                  ? onChooseAudio
                                  : null,
                              icon: const Icon(Icons.audiotrack),
                            ),
                            if (player.capabilities.supportsVolume)
                              SizedBox(
                                width: PlayerLayout.volumeWidth,
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.volume_up,
                                      color: playerTheme.foreground,
                                    ),
                                    Expanded(
                                      child:
                                          SelectedValueBuilder<
                                            PlaybackState,
                                            double
                                          >(
                                            valueListenable:
                                                player.playbackState,
                                            select: (state) => state.volume,
                                            builder: (_, volume) => Slider(
                                              key: const ValueKey(
                                                'player-volume',
                                              ),
                                              value: volume.clamp(0, 100),
                                              max: 100,
                                              onChanged: (value) => unawaited(
                                                player.setVolume(value),
                                              ),
                                            ),
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _PlayerDiagnostics extends StatelessWidget {
  const _PlayerDiagnostics({required this.playback});

  final PlaybackState playback;

  @override
  Widget build(BuildContext context) {
    final position = formatDuration(playback.position);
    final duration = playback.duration == null
        ? 'Unknown'
        : formatDuration(playback.duration!);
    final latency = playback.startupLatency;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Text(
        '$position / $duration${latency == null ? '' : ' · ${latency.inMilliseconds} ms startup'}',
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: PlayerTheme.of(context).secondaryForeground,
        ),
      ),
    );
  }
}
