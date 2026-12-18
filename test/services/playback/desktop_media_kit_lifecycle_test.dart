import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/models/content_item.dart';
import 'package:iptv_flutter/services/playback/desktop_media_kit_playback.dart';
import 'package:iptv_flutter/services/playback/playback_contract.dart';
import 'package:iptv_flutter/services/playback/playback_end_diagnostics.dart';
import 'package:iptv_flutter/services/playback/playback_session.dart';
import 'package:media_kit/media_kit.dart';

const item = ContentItem(
  id: 'desktop',
  title: 'Desktop video',
  type: ContentType.vod,
  streamUrl: 'https://example.com/video',
  group: 'Tests',
);

void main() {
  late _ControlledPlatformPlayer native;
  late DesktopMediaKitPlaybackAdapter adapter;
  late bool disposalFailureExpected;
  setUp(() {
    native = _ControlledPlatformPlayer();
    adapter = DesktopMediaKitPlaybackAdapter.forTesting(
      Player(platformPlayer: native),
    );
    disposalFailureExpected = false;
  });
  tearDown(() async {
    if (disposalFailureExpected) {
      await expectLater(adapter.dispose(), throwsStateError);
    } else {
      await adapter.dispose();
    }
  });

  test('session reports raw end events unavailable for MediaKit', () async {
    final session = PlaybackSession(adapter);
    addTearDown(session.dispose);
    expect(session.supportsRawEndEvents, isFalse);
  });

  test(
    'opt-in MediaKit trace observes completion without content data',
    () async {
      final lines = <String>[];
      final diagnostics = PlaybackEndDiagnostics.forTesting(lines.add);
      final player = _ControlledPlatformPlayer();
      final traced = DesktopMediaKitPlaybackAdapter.forTesting(
        Player(platformPlayer: player),
        diagnostics: diagnostics,
      );
      addTearDown(traced.dispose);
      await traced.load(item);
      player.emitCompletion();
      await Future<void>.delayed(Duration.zero);
      expect(
        lines.where(
          (line) =>
              line.contains('event=mediaKitCompletion') &&
              line.contains('completed=true'),
        ),
        isNotEmpty,
      );
      expect(lines.join('\n'), isNot(contains('example.com')));
      expect(lines.join('\n'), isNot(contains('Desktop video')));
    },
  );

  test(
    'initialization cannot autoplay after stop even when native open completes late',
    () async {
      final opening = native.openGate = Completer<void>();
      final loading = adapter.load(item);
      expect(native.calls, ['open:false']);
      await adapter.stop();
      await loading;
      opening.complete();
      native.emitDetachedEvents();
      await Future<void>.delayed(Duration.zero);
      expect(native.calls, ['open:false', 'stop']);
      expect(adapter.state.status, PlaybackStatus.stopped);
      await adapter.play();
      await Future<void>.delayed(Duration.zero);
      expect(native.calls, ['open:false', 'stop', 'open:false', 'play']);
      expect(adapter.state.status, PlaybackStatus.playing);
    },
  );

  test(
    'pause and explicit resume retain the current native resource',
    () async {
      await adapter.load(item);
      await Future<void>.delayed(Duration.zero);
      await adapter.pause();
      expect(adapter.state.status, PlaybackStatus.paused);
      await adapter.play();
      await Future<void>.delayed(Duration.zero);
      expect(native.calls, ['open:false', 'play', 'pause', 'play']);
      expect(adapter.state.status, PlaybackStatus.playing);
    },
  );

  test(
    'resume uses the native start and waits for the actual position',
    () async {
      final session = PlaybackSession(adapter);
      addTearDown(session.dispose);
      const target = Duration(hours: 1, minutes: 33, seconds: 54);
      var finished = false;
      final resume = session.loadAtPosition(item, target).then((value) {
        finished = true;
        return value;
      });
      await Future<void>.delayed(Duration.zero);
      expect((native.lastMedia as Media).start, target);
      expect(native.calls, ['open:false', 'play']);
      native.emitPosition(const Duration(seconds: 1));
      await Future<void>.delayed(Duration.zero);
      expect(finished, isFalse);
      native.emitPosition(target);
      expect(await resume, isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(session.state.position, target);
      expect(native.calls, ['open:false', 'play']);
    },
  );

  test('stop cancels an unconfirmed native resume', () async {
    final session = PlaybackSession(adapter);
    addTearDown(session.dispose);
    final resume = session.loadAtPosition(item, const Duration(minutes: 5));
    await Future<void>.delayed(Duration.zero);
    await session.stop();
    expect(await resume, isFalse);
    native.emitPosition(const Duration(minutes: 5));
    await Future<void>.delayed(Duration.zero);
    expect(session.state.status, PlaybackStatus.stopped);
    expect(native.calls, ['open:false', 'play', 'stop', 'stop']);
  });

  test('unconfirmed native resume reports a timeout', () async {
    final player = _ControlledPlatformPlayer();
    final timed = DesktopMediaKitPlaybackAdapter.forTesting(
      Player(platformPlayer: player),
      resumeTimeout: const Duration(milliseconds: 20),
    );
    addTearDown(timed.dispose);
    await expectLater(
      timed.loadAtPosition(item, const Duration(minutes: 5)),
      throwsA(
        isA<PlaybackException>().having(
          (error) => error.kind,
          'kind',
          PlaybackErrorKind.timeout,
        ),
      ),
    );
    expect(timed.state.position, Duration.zero);
  });

  test('resume timeout cancels a late open without autoplay', () async {
    final player = _ControlledPlatformPlayer();
    final opening = player.openGate = Completer<void>();
    final timed = DesktopMediaKitPlaybackAdapter.forTesting(
      Player(platformPlayer: player),
      resumeTimeout: const Duration(milliseconds: 20),
    );
    addTearDown(timed.dispose);
    await expectLater(
      timed.loadAtPosition(item, const Duration(minutes: 5)),
      throwsA(isA<PlaybackException>()),
    );
    opening.complete();
    await Future<void>.delayed(Duration.zero);
    expect(player.calls, ['open:false']);
    expect(timed.state.status, PlaybackStatus.error);
  });

  test('same-item replacement cancels an unconfirmed native resume', () async {
    final session = PlaybackSession(adapter);
    addTearDown(session.dispose);
    final resume = session.loadAtPosition(item, const Duration(minutes: 5));
    await Future<void>.delayed(Duration.zero);
    final replacement = session.load(item);
    expect(await resume, isFalse);
    await replacement;
    expect((native.lastMedia as Media).start, isNull);
    expect(native.calls, ['open:false', 'play', 'stop', 'open:false', 'play']);
    expect(session.state.status, PlaybackStatus.playing);
  });

  test('disposal cancels an unconfirmed native resume', () async {
    final session = PlaybackSession(adapter);
    final resume = session.loadAtPosition(item, const Duration(minutes: 5));
    await Future<void>.delayed(Duration.zero);
    await session.dispose();
    expect(await resume, isFalse);
    expect(native.calls, ['open:false', 'play', 'stop', 'dispose']);
  });

  test('native resume errors are reported without sensitive text', () async {
    final opening = native.openGate = Completer<void>();
    final resume = adapter.loadAtPosition(item, const Duration(minutes: 5));
    final failure = expectLater(
      resume,
      throwsA(
        isA<PlaybackException>()
            .having(
              (error) => error.kind,
              'kind',
              PlaybackErrorKind.accessDenied,
            )
            .having(
              (error) => error.toString(),
              'message',
              isNot(contains('token')),
            ),
      ),
    );
    native.emitError('403 https://example.com/video?token=secret');
    await failure;
    opening.complete();
    await Future<void>.delayed(Duration.zero);
    expect(native.calls, ['open:false']);
  });

  test(
    'resume fails if the current stream is shorter than the position',
    () async {
      final resume = adapter.loadAtPosition(item, const Duration(minutes: 5));
      final failure = expectLater(resume, throwsA(isA<PlaybackException>()));
      await Future<void>.delayed(Duration.zero);
      native.emitDuration(const Duration(minutes: 3));
      await failure;
      expect(adapter.state.status, PlaybackStatus.error);
    },
  );

  test(
    'desktop native failures preserve typed classification without native text',
    () async {
      final opening = native.openGate = Completer<void>();
      final loading = adapter.load(item);
      final failure = expectLater(
        loading,
        throwsA(
          isA<PlaybackException>()
              .having((error) => error.kind, 'kind', PlaybackErrorKind.timeout)
              .having(
                (error) => error.toString(),
                'safe text',
                isNot(contains('token')),
              ),
        ),
      );
      opening.completeError(
        StateError('Timeout https://example.com/video?token=test'),
      );
      await failure;
      expect(adapter.state.errorKind, PlaybackErrorKind.timeout);
    },
  );

  test(
    'disposal cancels initialization and awaits native cleanup exactly once',
    () async {
      final opening = native.openGate = Completer<void>();
      final loading = adapter.load(item);
      final cleanup = native.disposalGate = Completer<void>();
      final observed = <PlaybackState>[];
      final subscription = adapter.states.listen(observed.add);
      await Future<void>.delayed(Duration.zero);
      observed.clear();
      var done = false;
      final disposal = adapter.dispose();
      final completion = disposal.then((_) => done = true);
      expect(adapter.dispose(), same(disposal));
      await loading;
      await Future<void>.delayed(Duration.zero);
      native.emitDetachedEvents();
      await Future<void>.delayed(Duration.zero);
      expect(observed, isEmpty);
      expect(done, isFalse);
      opening.complete();
      cleanup.complete();
      await completion;
      expect(native.calls, ['open:false', 'dispose']);
      await subscription.cancel();
    },
  );

  test(
    'native disposal failures are observable without repeated release',
    () async {
      native.disposalError = StateError('Desktop cleanup failed');
      disposalFailureExpected = true;
      final disposal = adapter.dispose();
      await expectLater(disposal, throwsStateError);
      expect(adapter.dispose(), same(disposal));
      expect(native.calls, ['dispose']);
    },
  );
}

class _ControlledPlatformPlayer extends PlatformPlayer {
  _ControlledPlatformPlayer()
    : super(configuration: const PlayerConfiguration());

  final calls = <String>[];
  Completer<void>? openGate;
  Completer<void>? disposalGate;
  Object? disposalError;
  Playable? lastMedia;

  void emitDetachedEvents() {
    playingController.add(true);
    errorController.add('Detached error');
  }

  void emitCompletion() => completedController.add(true);

  void emitError(String error) => errorController.add(error);

  void emitPosition(Duration position) {
    state = state.copyWith(position: position);
    positionController.add(position);
  }

  void emitDuration(Duration duration) {
    state = state.copyWith(duration: duration);
    durationController.add(duration);
  }

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    calls.add('open:$play');
    lastMedia = playable;
    final gate = openGate;
    openGate = null;
    if (gate != null) await gate.future;
    state = state.copyWith(playing: false);
    playingController.add(false);
    if (play) await this.play();
  }

  @override
  Future<void> play() async {
    calls.add('play');
    state = state.copyWith(playing: true);
    playingController.add(true);
  }

  @override
  Future<void> pause() async {
    calls.add('pause');
    state = state.copyWith(playing: false);
    playingController.add(false);
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
    state = state.copyWith(playing: false);
    playingController.add(false);
  }

  @override
  Future<void> dispose() async {
    calls.add('dispose');
    try {
      final gate = disposalGate;
      if (gate != null) await gate.future;
      final error = disposalError;
      if (error != null) throw error;
    } finally {
      await super.dispose();
    }
  }
}
