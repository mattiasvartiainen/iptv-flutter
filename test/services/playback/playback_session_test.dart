import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/models/content_item.dart';
import 'package:iptv_flutter/services/playback/playback_contract.dart';
import 'package:iptv_flutter/services/playback/playback_session.dart';
import 'package:iptv_flutter/services/playback/video_player_playback.dart';

import '../../support/controlled_playback.dart';

const first = ContentItem(
  id: 'first',
  title: 'First',
  type: ContentType.vod,
  streamUrl: 'https://example.com/first',
  group: 'Tests',
);
const second = ContentItem(
  id: 'second',
  title: 'Second',
  type: ContentType.vod,
  streamUrl: 'https://example.com/second',
  group: 'Tests',
);
const third = ContentItem(
  id: 'third',
  title: 'Third',
  type: ContentType.vod,
  streamUrl: 'https://example.com/third',
  group: 'Tests',
);
const live = ContentItem(
  id: 'live',
  title: 'Live',
  type: ContentType.live,
  streamUrl: 'https://example.com/live',
  group: 'Tests',
);

Future<void> flushCommands() => Future<void>.delayed(Duration.zero);

void main() {
  late ControlledPlayback backend;
  late PlaybackSession session;
  late bool disposalFailureExpected;

  setUp(() {
    backend = ControlledPlayback();
    session = PlaybackSession(backend);
    disposalFailureExpected = false;
  });
  tearDown(() async {
    if (disposalFailureExpected) {
      await expectLater(session.dispose(), throwsStateError);
    } else {
      await session.dispose();
    }
  });

  test(
    'replacement cancels initialization without waiting for its event',
    () async {
      final initialization = backend.loadGate = Completer<void>();
      final opening = session.load(first);
      await flushCommands();
      expect(backend.calls, ['load:first']);

      final replacement = session.load(second);
      expect(session.state.item, second);
      expect(session.state.status, PlaybackStatus.loading);
      await Future.wait([opening, replacement]);
      expect(initialization.isCompleted, isFalse);
      expect(backend.calls, ['load:first', 'stop', 'load:second']);
      expect(session.state.item, second);
      expect(session.state.status, PlaybackStatus.playing);

      initialization.completeError(StateError('Obsolete initialization'));
      await flushCommands();
      expect(session.state.item, second);
      expect(session.state.status, PlaybackStatus.playing);
    },
  );

  test(
    'unsupported commands never reach the backend or alter the session',
    () async {
      final unsupported = ControlledPlayback(
        capabilities: const PlaybackCapabilities(
          supportsPause: false,
          supportsSeek: false,
          supportsVolume: false,
          supportsDrm: false,
          supportsLiveStreams: false,
        ),
      );
      final guarded = PlaybackSession(unsupported);
      addTearDown(guarded.dispose);
      await guarded.load(first);
      final previous = guarded.state;
      for (final command in [
        guarded.pause,
        () => guarded.seek(Duration.zero),
        () => guarded.setVolume(50),
        () => guarded.selectAudioTrack('1'),
        () => guarded.selectSubtitleTrack('off'),
        () => guarded.load(
          const ContentItem(
            id: 'live',
            title: 'Live',
            type: ContentType.live,
            streamUrl: 'https://example.com/live',
            group: 'Tests',
          ),
        ),
      ]) {
        await expectLater(command(), throwsUnsupportedError);
        expect(guarded.state, same(previous));
      }
      expect(unsupported.calls, ['load:first']);
      await guarded.stop();
      await guarded.play();
      expect(guarded.state.status, PlaybackStatus.playing);
      expect(unsupported.calls, ['load:first', 'stop', 'load:first']);
    },
  );

  test('advertised tracks require the optional track interface', () async {
    final invalid = _InvalidTrackBackend();
    addTearDown(invalid.dispose);
    expect(() => PlaybackSession(invalid), throwsArgumentError);
  });

  test('explicit resume loads first and seeks once', () async {
    expect(
      await session.loadAtPosition(first, const Duration(seconds: 35)),
      isTrue,
    );
    expect(backend.calls, ['load:first', 'seek']);
    expect(session.state.position, const Duration(seconds: 35));
  });

  test(
    'a state listener can replace a load without reentrant delivery',
    () async {
      Future<void>? replacement;
      final observed = <String>[];
      final subscription = session.states.listen((state) {
        if (state.status != PlaybackStatus.loading) return;
        observed.add(state.item!.id);
        if (state.item == first) replacement = session.load(second);
      });
      addTearDown(subscription.cancel);

      await session.load(first);
      await replacement;
      expect(observed.take(2), ['first', 'second']);
      expect(observed.skip(1), everyElement('second'));
      expect(backend.calls, ['load:second']);
      expect(session.state.item, second);
    },
  );

  test(
    'a state listener can stop a load before it reaches the backend',
    () async {
      Future<void>? stopping;
      final subscription = session.states.listen((state) {
        if (state.status == PlaybackStatus.loading) stopping = session.stop();
      });
      addTearDown(subscription.cancel);

      await session.load(first);
      await stopping;
      expect(backend.calls, ['stop']);
      expect(session.state.status, PlaybackStatus.stopped);
    },
  );

  test('superseded reentrant loading states are not delivered', () async {
    final observed = <String>[];
    Future<void>? lastLoad;
    final subscription = session.states.listen((state) {
      if (state.status != PlaybackStatus.loading) return;
      observed.add(state.item!.id);
      if (state.item == first) {
        unawaited(session.load(second));
        lastLoad = session.load(third);
      }
    });
    addTearDown(subscription.cancel);

    await session.load(first);
    await lastLoad;
    expect(observed.take(2), ['first', 'third']);
    expect(observed.skip(1), everyElement('third'));
    expect(backend.calls, ['load:third']);
  });

  test('reentrant replacement prevents an obsolete resume seek', () async {
    Future<void>? replacement;
    final subscription = session.states.listen((state) {
      if (state.status == PlaybackStatus.loading && state.item == first) {
        replacement = session.load(second);
      }
    });
    addTearDown(subscription.cancel);

    expect(
      await session.loadAtPosition(first, const Duration(seconds: 30)),
      isFalse,
    );
    await replacement;
    expect(backend.calls, ['load:second']);
    expect(session.state.item, second);
  });

  test('resume rejects invalid input and unsupported seeking', () async {
    await expectLater(
      session.loadAtPosition(first, const Duration(seconds: 29)),
      throwsArgumentError,
    );
    expect(backend.calls, isEmpty);
    final unsupported = ControlledPlayback(
      capabilities: const PlaybackCapabilities(
        supportsPause: true,
        supportsSeek: false,
        supportsVolume: false,
        supportsDrm: false,
        supportsLiveStreams: true,
      ),
    );
    final other = PlaybackSession(unsupported);
    addTearDown(other.dispose);
    await expectLater(
      other.loadAtPosition(first, const Duration(seconds: 30)),
      throwsUnsupportedError,
    );
    expect(unsupported.calls, isEmpty);
  });

  test('replacement cancels pending resume without seeking', () async {
    backend.loadGate = Completer<void>();
    final resume = session.loadAtPosition(first, const Duration(seconds: 30));
    await flushCommands();
    final replacement = session.load(second);
    expect(await resume, isFalse);
    await replacement;
    expect(backend.calls, ['load:first', 'stop', 'load:second']);
  });

  test('resume refuses a position at or past a known duration', () async {
    final boundedBackend = _BoundedPlayback();
    final bounded = PlaybackSession(boundedBackend);
    addTearDown(bounded.dispose);
    await expectLater(
      bounded.loadAtPosition(first, const Duration(seconds: 100)),
      throwsArgumentError,
    );
    expect(boundedBackend.calls, ['load:first']);
  });

  test('resume reports a failed seek and does not retry implicitly', () async {
    final failing = _SeekFailurePlayback();
    final guarded = PlaybackSession(failing);
    addTearDown(guarded.dispose);
    await expectLater(
      guarded.loadAtPosition(first, const Duration(seconds: 30)),
      throwsStateError,
    );
    expect(failing.calls, ['load:first', 'seek']);
  });

  test('resume refuses a load that has not reached readiness', () async {
    final notReady = _NotReadyPlayback();
    final guarded = PlaybackSession(notReady);
    addTearDown(guarded.dispose);
    await expectLater(
      guarded.loadAtPosition(first, const Duration(seconds: 30)),
      throwsStateError,
    );
    expect(notReady.calls, ['load:first']);
  });

  test('same item replacement invalidates pending resume', () async {
    backend.loadGate = Completer<void>();
    final resume = session.loadAtPosition(first, const Duration(seconds: 30));
    await flushCommands();
    final replacement = session.load(first);
    expect(await resume, isFalse);
    await replacement;
    expect(backend.calls, ['load:first', 'stop', 'load:first']);
  });

  test('raw ends follow session generations and remain unclassified', () async {
    final events = <ContentItem>[];
    final subscription = session.rawEndEvents.listen(events.add);
    addTearDown(subscription.cancel);
    await session.load(first);
    backend.emitRawEnd(first);
    backend.emitRawEnd(first);
    expect(events, [first, first]);

    final replacing = session.load(second);
    backend.emitRawEnd(first);
    await replacing;
    backend.emitRawEnd(first);
    backend.emitRawEnd(second);
    expect(events, [first, first, second]);

    final stopping = session.stop();
    backend.emitRawEnd(second);
    await stopping;
    backend.emitRawEnd(second);
    expect(events, [first, first, second]);
    await session.play();
    backend.emitRawEnd(second);
    expect(events, [first, first, second, second]);
    final disposing = session.dispose();
    backend.emitRawEnd(second);
    await disposing;
    expect(events, [first, first, second, second]);
  });

  test('Play reopens an interrupted live stream', () async {
    await session.load(live);
    backend.emitRawEnd(live);
    backend.emit(backend.state.copyWith(status: PlaybackStatus.paused));
    expect(backend.calls, ['load:live']);

    await session.play();

    expect(backend.calls, ['load:live', 'load:live']);
    expect(session.state.status, PlaybackStatus.playing);
  });

  test(
    'Play resumes a manually paused live stream without reloading',
    () async {
      await session.load(live);
      await session.pause();
      await session.play();

      expect(backend.calls, ['load:live', 'pause', 'play']);
      expect(session.state.status, PlaybackStatus.playing);
    },
  );

  test('a movie raw end does not turn Play into a Live reconnect', () async {
    await session.load(first);
    backend.emitRawEnd(first);
    backend.emit(backend.state.copyWith(status: PlaybackStatus.paused));
    await session.play();

    expect(backend.calls, ['load:first', 'play']);
  });

  test('stop cancels an in-flight Live reconnect', () async {
    await session.load(live);
    backend.emitRawEnd(live);
    backend.emit(backend.state.copyWith(status: PlaybackStatus.paused));
    final gate = backend.loadGate = Completer<void>();
    final reconnecting = session.play();
    await flushCommands();
    final stopping = session.stop();
    await Future.wait([reconnecting, stopping]);

    expect(gate.isCompleted, isFalse);
    expect(backend.calls, ['load:live', 'load:live', 'stop', 'stop']);
    expect(session.state.status, PlaybackStatus.stopped);
  });

  test('an obsolete Live end does not reload the replacement item', () async {
    await session.load(live);
    final replacement = session.load(second);
    backend.emitRawEnd(live);
    await replacement;
    backend.emitRawEnd(live);
    await session.pause();
    await session.play();

    expect(backend.calls, ['load:live', 'load:second', 'pause', 'play']);
    expect(session.state.item, second);
  });

  test(
    'surface lookup observes replacement and invalidation within the same item',
    () async {
      await session.load(first);
      expect(session.buildVideoView(), isNull);
      backend.view = const SizedBox(key: ValueKey('native-first'));
      backend.emit(backend.state.copyWith());
      final old = session.buildVideoView();
      expect(old, same(backend.view));
      expect(session.buildVideoView(), same(old));
      backend.view = const SizedBox(key: ValueKey('native-second'));
      backend.emit(backend.state.copyWith());
      expect(session.buildVideoView(), same(backend.view));
      expect(session.buildVideoView(), isNot(same(old)));
      backend.view = null;
      backend.emit(backend.state.copyWith());
      expect(session.buildVideoView(), isNull);
      await session.dispose();
      expect(session.buildVideoView(), isNull);
    },
  );

  test(
    'only the latest queued replacement reaches the native backend',
    () async {
      backend.loadGate = Completer<void>();
      final opening = session.load(first);
      await flushCommands();
      final skipped = session.load(second);
      final replacement = session.load(third);
      await Future.wait([opening, skipped, replacement]);
      expect(backend.calls, ['load:first', 'stop', 'load:third']);
      expect(session.state.item, third);
    },
  );

  test(
    'stop retains the requested item even when its queued load was cancelled',
    () async {
      backend.view = const SizedBox();
      await session.load(first);
      expect(session.buildVideoView(), same(backend.view));
      final opening = session.load(second);
      final stopping = session.stop();
      await Future.wait([opening, stopping]);
      expect(backend.calls, ['load:first', 'stop']);
      expect(session.state.item, second);
      expect(session.buildVideoView(), isNull);
      backend.emit(backend.state.copyWith(status: PlaybackStatus.paused));
      expect(session.state.item, second);
      expect(session.state.status, PlaybackStatus.stopped);
      await session.play();
      expect(backend.calls, ['load:first', 'stop', 'load:second']);
      expect(session.state.item, second);
      expect(session.state.status, PlaybackStatus.playing);
    },
  );

  test(
    'stop invalidates queued loads and prevents autoplay immediately',
    () async {
      backend.loadGate = Completer<void>();
      final opening = session.load(first);
      await flushCommands();
      final replacement = session.load(second);
      final stopping = session.stop();
      expect(session.state.status, PlaybackStatus.stopped);
      expect(session.buildVideoView(), isNull);
      await Future.wait([opening, replacement, stopping]);
      expect(backend.calls, isNot(contains('load:second')));
      expect(session.state.status, PlaybackStatus.stopped);
    },
  );

  test(
    'a replacement overtakes a queued stop but waits for cancellation',
    () async {
      backend.loadGate = Completer<void>();
      final cancellation = backend.stopGate = Completer<void>();
      final opening = session.load(first);
      await flushCommands();
      final stopping = session.stop();
      final replacement = session.load(second);
      await flushCommands();
      expect(backend.calls, ['load:first', 'stop']);
      cancellation.complete();
      await Future.wait([opening, stopping, replacement]);
      expect(backend.calls, ['load:first', 'stop', 'load:second']);
      expect(session.state.status, PlaybackStatus.playing);
    },
  );

  for (final fail in [false, true]) {
    test(
      'late command ${fail ? 'failure' : 'completion'} cannot overwrite a replacement',
      () async {
        await session.load(first);
        final command = backend.commandGate = Completer<void>();
        final pausing = session.pause();
        await flushCommands();
        final replacement = session.load(second);
        final obsoleteSeek = session.seek(const Duration(seconds: 5));
        final latest = session.load(third);
        expect(session.state.item, third);
        expect(session.state.status, PlaybackStatus.loading);
        expect(backend.calls, ['load:first', 'pause']);
        if (fail) {
          command.completeError(StateError('Obsolete pause'));
        } else {
          command.complete();
        }

        await Future.wait([pausing, replacement, obsoleteSeek, latest]);
        expect(backend.calls, ['load:first', 'pause', 'load:third']);
        expect(session.state.item, third);
        expect(session.state.status, PlaybackStatus.playing);
      },
    );
  }

  test('commands including track requests are serialized', () async {
    await session.load(first);
    final command = backend.commandGate = Completer<void>();
    final pausing = session.pause();
    final seeking = session.seek(const Duration(seconds: 5));
    final volume = session.setVolume(30);
    final audio = session.selectAudioTrack('1');
    final subtitle = session.selectSubtitleTrack('off');
    await flushCommands();
    expect(backend.calls, ['load:first', 'pause']);
    command.complete();
    await Future.wait([pausing, seeking, volume, audio, subtitle]);
    expect(backend.calls, [
      'load:first',
      'pause',
      'seek',
      'volume',
      'audio:1',
      'subtitle:off',
    ]);
    expect(session.state.position, const Duration(seconds: 5));
    expect(session.state.volume, 30);
  });

  test(
    'current command errors are observable without poisoning the queue',
    () async {
      await session.load(first);
      final command = backend.commandGate = Completer<void>();
      final pausing = session.pause();
      final failure = expectLater(pausing, throwsStateError);
      await flushCommands();
      command.completeError(StateError('Pause failed'));
      await failure;
      await session.load(second);
      expect(session.state.item, second);
      expect(session.state.status, PlaybackStatus.playing);
    },
  );

  test(
    'obsolete load errors and events cannot overwrite a new session',
    () async {
      backend.cancelLoads = false;
      final initialization = backend.loadGate = Completer<void>();
      final opening = session.load(first);
      await flushCommands();
      final replacement = session.load(second);
      backend.emit(PlaybackState(status: PlaybackStatus.error, item: first));
      expect(session.state.item, second);
      expect(session.state.status, PlaybackStatus.loading);
      initialization.completeError(StateError('Old load failed'));
      await Future.wait([opening, replacement]);
      expect(session.state.item, second);
      expect(session.state.status, PlaybackStatus.playing);
    },
  );

  test(
    'cancellation failures are observable and later loads can recover',
    () async {
      backend.loadGate = Completer<void>();
      final opening = session.load(first);
      await flushCommands();
      backend.stopError = StateError('Stop failed');
      final replacement = session.load(second);
      await expectLater(replacement, throwsStateError);
      await opening;
      expect(backend.calls, isNot(contains('load:second')));
      backend.stopError = null;
      await session.load(third);
      expect(session.state.item, third);
    },
  );

  test(
    'explicit restart after stop is interruptible during initialization',
    () async {
      await session.load(first);
      await session.stop();
      backend.loadGate = Completer<void>();
      final restarting = session.play();
      await flushCommands();
      expect(session.state.status, PlaybackStatus.loading);
      final replacement = session.load(second);
      await Future.wait([restarting, replacement]);
      expect(session.state.item, second);
      expect(session.state.status, PlaybackStatus.playing);
    },
  );

  test(
    'disposal cancels loading, suppresses events and awaits native cleanup once',
    () async {
      backend.loadGate = Completer<void>();
      final nativeCleanup = backend.disposalGate = Completer<void>();
      final opening = session.load(first);
      await flushCommands();
      final observed = <PlaybackState>[];
      var closed = false;
      final subscription = session.states.listen(
        observed.add,
        onDone: () => closed = true,
      );
      var cleaned = false;
      final disposal = session.dispose();
      final completion = disposal.then((_) => cleaned = true);
      expect(session.dispose(), same(disposal));
      backend.emit(PlaybackState(status: PlaybackStatus.error, item: first));
      await session.load(second);
      await session.play();
      await opening;
      await flushCommands();
      expect(observed, isEmpty);
      expect(backend.calls.where((call) => call == 'dispose'), hasLength(1));
      expect(cleaned, isFalse);
      expect(closed, isFalse);
      nativeCleanup.complete();
      await completion;
      expect(closed, isTrue);
      await subscription.cancel();
    },
  );

  test('disposal drains an in-flight command and skips queued work', () async {
    await session.load(first);
    final command = backend.commandGate = Completer<void>();
    final pausing = session.pause();
    await flushCommands();
    final seeking = session.seek(Duration.zero);
    final disposal = session.dispose();
    await flushCommands();
    expect(backend.calls, ['load:first', 'pause']);
    command.completeError(StateError('Obsolete pause'));
    await Future.wait([pausing, seeking, disposal]);
    expect(backend.calls, ['load:first', 'pause', 'dispose']);
  });

  test(
    'native disposal failure is observable and repeated calls do not retry',
    () async {
      backend.disposalError = StateError('Native cleanup failed');
      disposalFailureExpected = true;
      final disposal = session.dispose();
      expect(session.dispose(), same(disposal));
      await expectLater(disposal, throwsStateError);
      expect(backend.calls, ['dispose']);
    },
  );

  test(
    'cancellation failure still releases the backend during disposal',
    () async {
      backend.loadGate = Completer<void>();
      final opening = session.load(first);
      await flushCommands();
      backend.stopError = StateError('Cancellation failed');
      disposalFailureExpected = true;
      await expectLater(session.dispose(), throwsStateError);
      await opening;
      expect(backend.calls.last, 'dispose');
    },
  );
}

class _BoundedPlayback extends ControlledPlayback {
  @override
  Future<void> load(ContentItem item) async {
    await super.load(item);
    emit(state.copyWith(duration: const Duration(seconds: 100)));
  }
}

class _SeekFailurePlayback extends ControlledPlayback {
  @override
  Future<void> seek(Duration position) async {
    calls.add('seek');
    throw StateError('seek failed');
  }
}

class _NotReadyPlayback extends ControlledPlayback {
  @override
  Future<void> load(ContentItem item) async {
    calls.add('load:${item.id}');
    emit(PlaybackState(status: PlaybackStatus.loading, item: item));
  }
}

class _InvalidTrackBackend extends VideoPlayerPlaybackAdapter {
  @override
  PlaybackCapabilities get capabilities => const PlaybackCapabilities(
    supportsSeek: true,
    supportsPause: true,
    supportsVolume: true,
    supportsDrm: false,
    supportsLiveStreams: true,
    supportsAudioTracks: true,
  );
}
