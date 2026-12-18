import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/app/navigation/navigation_controller.dart';
import 'package:iptv_flutter/features/player/player_controller.dart';
import 'package:iptv_flutter/models/content_item.dart';
import 'package:iptv_flutter/models/library_identity.dart';
import 'package:iptv_flutter/services/logging/app_logger.dart';
import 'package:iptv_flutter/services/playback/playback_contract.dart';
import 'package:iptv_flutter/services/playback/playback_progress_foundation.dart';

import '../support/controlled_playback.dart';

const vod = ContentItem(
  id: 'vod',
  title: 'VOD',
  type: ContentType.vod,
  streamUrl: 'https://example.test/video',
  group: 'test',
  catalogPlaylistId: 'p',
  catalogItemKey: 42,
  isMovie: true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late NavigationController navigation;
  late ControlledPlayback backend;
  late PlayerController player;
  late _Store store;
  var now = Duration.zero;

  setUp(() {
    now = Duration.zero;
    navigation = NavigationController();
    backend = ControlledPlayback();
    store = _Store();
    player = PlayerController(
      playbackAdapter: backend,
      navigationController: navigation,
      progressCoordinator: PlaybackProgressCoordinator(store),
      progressElapsed: () => now,
    );
  });
  tearDown(() async {
    player.dispose();
    await player.disposalComplete;
    navigation.dispose();
  });

  Future<void> advance(int seconds, int position) async {
    now = Duration(seconds: seconds);
    backend.emit(
      backend.state.copyWith(
        position: Duration(seconds: position),
        duration: const Duration(seconds: 100),
      ),
    );
    await Future<void>.delayed(Duration.zero);
  }

  test(
    'pause, background and exit checkpoint before state is cleared',
    () async {
      await player.openPlayer(vod);
      await advance(30, 30);
      await player.pause();
      await Future<void>.delayed(Duration.zero);
      expect(store.values.last.position.inSeconds, 30);
      await player.play();
      await advance(40, 40);
      TestWidgetsFlutterBinding.ensureInitialized()
          .handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await Future<void>.delayed(Duration.zero);
      expect(store.values.last.position.inSeconds, 40);
      TestWidgetsFlutterBinding.ensureInitialized()
          .handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      TestWidgetsFlutterBinding.ensureInitialized()
          .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);
      await advance(45, 45);
      await player.close();
      await Future<void>.delayed(Duration.zero);
      expect(store.values.last.position.inSeconds, 45);
    },
  );

  test(
    'seek alone cannot produce completion; replacement flushes old item',
    () async {
      await player.openPlayer(vod);
      await advance(30, 30);
      await player.seekTo(const Duration(seconds: 90));
      await player.pause();
      await Future<void>.delayed(Duration.zero);
      expect(store.values.last.completed, isFalse);
      await player.open(vod);
      await Future<void>.delayed(Duration.zero);
      expect(store.values.last.position.inSeconds, 90);
      expect(store.values.last.completed, isFalse);
    },
  );

  test('storage failure is logged and does not stop playback', () async {
    player.dispose();
    await player.disposalComplete;
    backend = ControlledPlayback();
    final logger = _Logger();
    store.fail = true;
    player = PlayerController(
      playbackAdapter: backend,
      navigationController: navigation,
      progressCoordinator: PlaybackProgressCoordinator(store),
      progressElapsed: () => now,
      logger: logger,
    );
    await player.openPlayer(vod);
    await advance(30, 30);
    expect(logger.errors, contains('playback_checkpoint_failed'));
    expect(player.playbackState.value.status, PlaybackStatus.playing);
  });

  test(
    'live, episodes and missing identity do not produce checkpoints',
    () async {
      const live = ContentItem(
        id: 'live',
        title: 'Live',
        type: ContentType.live,
        streamUrl: 'https://example.test/live',
        group: 'test',
        catalogPlaylistId: 'p',
        catalogItemKey: 3,
      );
      const unidentified = ContentItem(
        id: 'unidentified',
        title: 'VOD',
        type: ContentType.vod,
        streamUrl: 'https://example.test/video',
        group: 'test',
        isMovie: true,
      );
      const episode = ContentItem(
        id: 'episode',
        title: 'Episode',
        type: ContentType.vod,
        streamUrl: 'https://example.test/episode',
        group: 'test',
        catalogPlaylistId: 'p',
        catalogItemKey: 4,
      );
      await player.openPlayer(live);
      await advance(30, 30);
      await player.open(unidentified);
      await advance(60, 30);
      await player.open(episode);
      await advance(90, 30);
      await player.close();
      expect(store.values, isEmpty);
    },
  );

  test('dispose schedules the last snapshot before native stop', () async {
    await player.openPlayer(vod);
    await advance(30, 30);
    await advance(35, 35);
    player.dispose();
    await player.disposalComplete;
    await Future<void>.delayed(Duration.zero);
    expect(store.values.last.position.inSeconds, 35);
  });

  test('exit saves the actual playback position', () async {
    await player.openPlayer(vod);
    await advance(30, 30);
    await advance(97, 97);
    await player.close();
    await Future<void>.delayed(Duration.zero);
    expect(store.values.last.position, const Duration(seconds: 97));
  });

  test('a failed resume stops playback without overwriting progress', () async {
    player.dispose();
    await player.disposalComplete;
    backend = _FailingSeekPlayback();
    player = PlayerController(
      playbackAdapter: backend,
      navigationController: navigation,
      progressCoordinator: PlaybackProgressCoordinator(store),
      progressElapsed: () => now,
    );
    await player.openPlayer(vod, resumePosition: const Duration(seconds: 45));
    expect(backend.calls, containsAllInOrder(['load:vod', 'seek', 'stop']));
    expect(backend.state.status, PlaybackStatus.stopped);
    expect(player.playbackState.value.status, PlaybackStatus.error);
    expect(store.values, isEmpty);
  });
}

class _FailingSeekPlayback extends ControlledPlayback {
  @override
  Future<void> seek(Duration position) async {
    calls.add('seek');
    throw StateError('Seek failed');
  }
}

class _Store implements PlaybackCheckpointStore, PlaybackCheckpointWriter {
  final values = <PlaybackCheckpoint>[];
  bool fail = false;
  @override
  Future<void> removeProgress(LibraryIdentity identity) async {}
  @override
  PlaybackCheckpointWriter newSession() => this;
  @override
  Future<void> write(PlaybackCheckpoint checkpoint) async {
    if (fail) throw StateError('storage failure');
    values.add(checkpoint);
  }
}

class _Logger implements AppLogger {
  final errors = <String>[];
  @override
  void error(
    String message, {
    Object? error,
    StackTrace? stackTrace,
    Map<String, Object?> context = const {},
  }) => errors.add(message);
  @override
  void info(String message, {Map<String, Object?> context = const {}}) {}
  @override
  void warning(String message, {Map<String, Object?> context = const {}}) {}
}
