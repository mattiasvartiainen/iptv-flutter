import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_flutter/app/navigation/navigation_controller.dart';
import 'package:iptv_flutter/features/player/player_controller.dart';
import 'package:iptv_flutter/models/content_item.dart';
import 'package:iptv_flutter/services/playback/playback_contract.dart';
import 'package:iptv_flutter/services/settings/app_preferences.dart';

import '../support/controlled_playback.dart';
import '../support/in_memory_settings_repository.dart';

const _movie = ContentItem(
  id: 'movie',
  title: 'Movie',
  type: ContentType.vod,
  streamUrl: 'https://example.test/movie',
  group: 'Movies',
  isMovie: true,
);
const _episode = ContentItem(
  id: 'episode',
  title: 'Episode',
  type: ContentType.vod,
  streamUrl: 'https://example.test/episode',
  group: 'Series',
);
const _live = ContentItem(
  id: 'live',
  title: 'Live',
  type: ContentType.live,
  streamUrl: 'https://example.test/live',
  group: 'Live',
);
const _tracks = [
  PlaybackTrack(id: 'no', label: 'Off', isOff: true),
  PlaybackTrack(id: '1', label: 'Swedish', language: 'swe'),
  PlaybackTrack(id: '2', label: 'English', language: 'eng'),
];

Future<void> _flush() => Future<void>.delayed(Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _SubtitleSettings settings;
  late AppPreferences preferences;
  late NavigationController navigation;
  late _SubtitlesPlayback backend;
  late PlayerController player;

  setUp(() {
    settings = _SubtitleSettings();
    preferences = AppPreferences(settingsRepository: settings);
    navigation = NavigationController();
    backend = _SubtitlesPlayback();
    player = PlayerController(
      playbackAdapter: backend,
      navigationController: navigation,
      preferences: preferences,
    );
  });
  tearDown(() async {
    player.dispose();
    await player.disposalComplete;
    navigation.dispose();
  });

  test(
    'last-used language survives recreation and different track IDs',
    () async {
      await player.openPlayer(_movie);
      await _flush();
      expect(backend.state.mediaInfo.selectedSubtitleId, 'no');
      expect(await player.selectTrack('1', subtitle: true), isTrue);
      expect((await preferences.subtitlePreferences()).lastLanguage, 'sv');
      player.dispose();
      await player.disposalComplete;
      backend = _SubtitlesPlayback()
        ..tracks = const [
          PlaybackTrack(id: 'off', label: 'Off', isOff: true),
          PlaybackTrack(id: '9', label: 'Swedish', language: 'sv-SE'),
        ];
      player = PlayerController(
        playbackAdapter: backend,
        navigationController: navigation,
        preferences: AppPreferences(settingsRepository: settings),
      );
      await player.open(_movie, resumePosition: const Duration(minutes: 5));
      await _flush();
      expect(backend.state.mediaInfo.selectedSubtitleId, '9');
    },
  );

  test(
    'preferred language wins without changing the last-used language',
    () async {
      await preferences.setLastSubtitleLanguage('swe');
      await preferences.setPreferredSubtitleLanguage('en');
      await player.openPlayer(_episode);
      await _flush();
      expect(backend.state.mediaInfo.selectedSubtitleId, '2');
      expect((await preferences.subtitlePreferences()).lastLanguage, 'sv');
    },
  );

  test(
    'missing preferred language falls back to last-used, then off',
    () async {
      await preferences.setPreferredSubtitleLanguage('fi');
      await preferences.setLastSubtitleLanguage('sv');
      await player.openPlayer(_movie);
      await _flush();
      expect(backend.state.mediaInfo.selectedSubtitleId, '1');
      await preferences.setLastSubtitleLanguage('de');
      await player.openPlayer(_episode);
      await _flush();
      expect(backend.state.mediaInfo.selectedSubtitleId, 'no');
    },
  );

  test(
    'automatic off permits manual choice but starts the next movie off',
    () async {
      await preferences.setAutomaticSubtitles(false);
      await preferences.setPreferredSubtitleLanguage('sv');
      await player.openPlayer(_movie);
      await _flush();
      expect(backend.state.mediaInfo.selectedSubtitleId, 'no');
      await player.selectTrack('1', subtitle: true);
      backend.emit(
        backend.state.copyWith(position: const Duration(seconds: 5)),
      );
      await _flush();
      expect(backend.state.mediaInfo.selectedSubtitleId, '1');
      await player.open(_movie);
      await _flush();
      expect(backend.state.mediaInfo.selectedSubtitleId, 'no');
    },
  );

  test(
    'late track discovery and preferred language upgrades apply once',
    () async {
      await preferences.setPreferredSubtitleLanguage('sv');
      backend.tracks = const [];
      await player.openPlayer(_movie);
      await _flush();
      expect(
        backend.calls.where((call) => call.startsWith('subtitle:')),
        isEmpty,
      );
      backend.showTracks(const [
        PlaybackTrack(id: 'no', label: 'Off', isOff: true),
      ]);
      await _flush();
      backend.showTracks(_tracks);
      await _flush();
      backend.emit(
        backend.state.copyWith(position: const Duration(seconds: 5)),
      );
      await _flush();
      expect(backend.calls.where((call) => call.startsWith('subtitle:')), [
        'subtitle:no',
        'subtitle:1',
      ]);
    },
  );

  test(
    'manual selection overrides automatic matching for this session',
    () async {
      await preferences.setPreferredSubtitleLanguage('sv');
      await player.openPlayer(_movie);
      await _flush();
      await player.selectTrack('2', subtitle: true);
      backend.showTracks(_tracks);
      await _flush();
      expect(backend.state.mediaInfo.selectedSubtitleId, '2');
      await player.openPlayer(_episode);
      await _flush();
      expect(backend.state.mediaInfo.selectedSubtitleId, '1');
    },
  );

  test('manual Off clears the last-used language', () async {
    await preferences.setLastSubtitleLanguage('sv');
    await player.openPlayer(_movie);
    await _flush();
    await player.selectTrack('no', subtitle: true);
    expect((await preferences.subtitlePreferences()).lastLanguage, isNull);
    await player.openPlayer(_episode);
    await _flush();
    expect(backend.state.mediaInfo.selectedSubtitleId, 'no');
  });

  test(
    'live playback neither applies nor remembers subtitle preferences',
    () async {
      await preferences.setLastSubtitleLanguage('sv');
      await player.openPlayer(_live);
      await _flush();
      expect(
        backend.calls.where((call) => call.startsWith('subtitle:')),
        isEmpty,
      );
      await player.selectTrack('2', subtitle: true);
      expect((await preferences.subtitlePreferences()).lastLanguage, 'sv');
    },
  );

  test(
    'automatic selection failure is visible and manual retry works',
    () async {
      await preferences.setLastSubtitleLanguage('sv');
      backend.failSelection = true;
      await player.openPlayer(_movie);
      await _flush();
      expect(player.controlError, contains('Could not select subtitles'));
      expect(player.playbackState.value.status, PlaybackStatus.playing);
      backend.failSelection = false;
      expect(await player.selectTrack('1', subtitle: true), isTrue);
      expect(player.controlError, isNull);
    },
  );

  test(
    'a pending automatic selection cannot affect replacement playback',
    () async {
      await preferences.setLastSubtitleLanguage('sv');
      final gate = backend.commandGate = Completer<void>();
      await player.openPlayer(_movie);
      await _flush();
      expect(backend.calls, contains('subtitle:1'));
      final replacement = player.openPlayer(_live);
      gate.complete();
      await replacement;
      await _flush();
      expect(backend.state.item, _live);
      expect(backend.state.mediaInfo.selectedSubtitleId, 'auto');
    },
  );

  test('failed language persistence is visible and can be retried', () async {
    await player.openPlayer(_movie);
    await _flush();
    settings.failWrites = true;
    expect(await player.selectTrack('1', subtitle: true), isFalse);
    expect(backend.state.mediaInfo.selectedSubtitleId, '1');
    expect(player.controlError, contains('could not be remembered'));
    settings.failWrites = false;
    expect(await player.selectTrack('1', subtitle: true), isTrue);
    expect((await preferences.subtitlePreferences()).lastLanguage, 'sv');
    expect(player.controlError, isNull);
  });

  test(
    'failed preference read starts subtitles off with a visible error',
    () async {
      settings.failReads = true;
      await player.openPlayer(_movie);
      await _flush();
      expect(backend.state.mediaInfo.selectedSubtitleId, 'no');
      expect(player.controlError, contains('Could not load subtitle settings'));
      expect(player.playbackState.value.status, PlaybackStatus.playing);
    },
  );

  test(
    'stale preference read cannot load a replaced same-item session',
    () async {
      final gate = settings.readGate = Completer<void>();
      final started = settings.readStarted = Completer<void>();
      final original = player.openPlayer(_movie);
      await started.future;
      await player.open(_movie);
      await _flush();
      gate.complete();
      await original;
      expect(backend.calls.where((call) => call == 'load:movie'), hasLength(1));
      expect(backend.state.mediaInfo.selectedSubtitleId, 'no');
    },
  );
}

class _SubtitleSettings extends InMemorySettingsRepository {
  bool failWrites = false;
  bool failReads = false;
  Completer<void>? readGate;
  Completer<void>? readStarted;

  @override
  Future<String?> getAppSetting(String key) async {
    if (failReads) throw StateError('Storage unavailable');
    final gate = readGate;
    if (key == 'automatic_subtitles' && gate != null) {
      readGate = null;
      readStarted!.complete();
      await gate.future;
    }
    return super.getAppSetting(key);
  }

  @override
  Future<void> setAppSetting(String key, String value) {
    if (failWrites) throw StateError('Storage unavailable');
    return super.setAppSetting(key, value);
  }
}

class _SubtitlesPlayback extends ControlledPlayback {
  List<PlaybackTrack> tracks = _tracks;
  bool failSelection = false;

  @override
  Future<void> load(ContentItem item) async {
    await super.load(item);
    showTracks(tracks, selected: 'auto');
  }

  void showTracks(List<PlaybackTrack> value, {String? selected}) {
    emit(
      state.copyWith(
        mediaInfo: PlaybackMediaInfo(
          subtitleTracks: value,
          selectedSubtitleId: selected ?? state.mediaInfo.selectedSubtitleId,
        ),
      ),
    );
  }

  @override
  Future<void> selectSubtitleTrack(String id) async {
    if (failSelection) throw StateError('Selection failed');
    await super.selectSubtitleTrack(id);
    emit(
      state.copyWith(
        mediaInfo: state.mediaInfo.withSelectedTrack(id, subtitle: true),
      ),
    );
  }
}
