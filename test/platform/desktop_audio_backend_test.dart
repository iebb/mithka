//
//  desktop_audio_backend_test.dart
//
//  flutter_sound declares native players for Android, iOS and the web only.
//  Windows, Linux and macOS have no receiver for its method channel, so every
//  audio path in the app — voice messages and the music player — used to time
//  out on openPlayer and never play. These tests pin the fallback that answers
//  flutter_sound with the media engine the desktop already bundles for video,
//  and the platform gate that decides where it takes over.
//

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_sound/flutter_sound.dart'
    show Codec, FlutterSoundPlayer, PlayerState;
import 'package:flutter_sound_platform_interface/flutter_sound_player_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart' show Level;
import 'package:mithka/platform/desktop_audio_backend.dart';
// Used only to install a deterministic fake for the public video_player API.
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// A media engine that initializes, plays and reports a position without a
/// decoder, so the backend's own contract is what is under test.
class _FakeEngine extends VideoPlayerPlatform {
  static const duration = Duration(seconds: 158);

  final Map<int, StreamController<VideoEvent>> _events = {};
  final Map<int, Duration> _positions = {};
  var _next = 1;
  var createCalls = 0;
  var playCalls = 0;
  var pauseCalls = 0;
  var disposeCalls = 0;
  final seeks = <Duration>[];
  final volumes = <double>[];
  final speeds = <double>[];
  final sources = <String>[];

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    createCalls++;
    sources.add(options.dataSource.uri ?? options.dataSource.asset ?? '');
    final id = _next++;
    _events[id] = StreamController<VideoEvent>.broadcast();
    _positions[id] = Duration.zero;
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    // ignore: close_sinks
    final controller = _events[playerId]!;
    scheduleMicrotask(() {
      if (!controller.isClosed) {
        controller.add(
          VideoEvent(
            eventType: VideoEventType.initialized,
            duration: duration,
            size: const Size(0, 0),
          ),
        );
      }
    });
    return controller.stream;
  }

  @override
  Future<void> play(int playerId) async => playCalls++;

  @override
  Future<void> pause(int playerId) async => pauseCalls++;

  @override
  Future<void> setVolume(int playerId, double volume) async =>
      volumes.add(volume);

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async =>
      speeds.add(speed);

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    seeks.add(position);
    _positions[playerId] = position;
  }

  @override
  Future<Duration> getPosition(int playerId) async =>
      _positions[playerId] ?? Duration.zero;

  @override
  Future<void> dispose(int playerId) async {
    disposeCalls++;
    await _events.remove(playerId)?.close();
    _positions.remove(playerId);
  }

  @override
  Widget buildView(int playerId) => const SizedBox.shrink();

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      buildView(options.playerId);

  /// Reports the last frame, the way a decoder ends a clip.
  void completeAll() {
    for (final controller in _events.values) {
      if (!controller.isClosed) {
        controller.add(VideoEvent(eventType: VideoEventType.completed));
      }
    }
  }

  /// Moves the playhead without ending the clip.
  void advanceAll(Duration to) {
    for (final id in _positions.keys.toList()) {
      _positions[id] = to;
    }
  }
}

/// Records everything the backend reports back to flutter_sound.
class _Recorder implements FlutterSoundPlayerCallback {
  final opened = <bool>[];
  final started = <int>[];
  final finished = <int>[];
  final progress = <MapEntry<int, int>>[];
  final paused = <int>[];
  final resumed = <int>[];
  final stopped = <int>[];

  @override
  void openPlayerCompleted(int state, bool success) => opened.add(success);

  @override
  void startPlayerCompleted(int state, bool success, int duration) =>
      started.add(duration);

  @override
  void audioPlayerFinished(int state) => finished.add(state);

  @override
  void updateProgress({int duration = 0, int position = 0}) =>
      progress.add(MapEntry(position, duration));

  @override
  void pausePlayerCompleted(int state, bool success) => paused.add(state);

  @override
  void resumePlayerCompleted(int state, bool success) => resumed.add(state);

  @override
  void stopPlayerCompleted(int state, bool success) => stopped.add(state);

  @override
  void updatePlaybackState(int state) {}

  @override
  void needSomeFood(int ln) {}

  @override
  void log(Level logLevel, String msg) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the desktop targets are the ones with no native flutter_sound', () {
    for (final platform in [
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.macOS,
    ]) {
      expect(desktopNeedsAudioPlayerFallback(platform), isTrue);
    }
    for (final platform in [
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.fuchsia,
    ]) {
      expect(desktopNeedsAudioPlayerFallback(platform), isFalse);
    }
  });

  test('the fallback takes over on Windows and leaves Android alone', () {
    final previous = FlutterSoundPlayerPlatform.instance;
    addTearDown(() => FlutterSoundPlayerPlatform.instance = previous);

    registerDesktopAudioPlayerFallback(platform: TargetPlatform.android);
    expect(
      FlutterSoundPlayerPlatform.instance,
      same(previous),
      reason: 'Android ships its own native player',
    );

    registerDesktopAudioPlayerFallback(platform: TargetPlatform.windows);
    expect(
      FlutterSoundPlayerPlatform.instance,
      isA<DesktopFlutterSoundPlayer>(),
    );
  });

  test(
    'iOS plays voice notes through the codec-capable media engine',
    () async {
      final previous = FlutterSoundPlayerPlatform.instance;
      final host = VideoPlayerPlatform.instance;
      final engine = _FakeEngine();
      VideoPlayerPlatform.instance = engine;
      addTearDown(() {
        FlutterSoundPlayerPlatform.instance = previous;
        VideoPlayerPlatform.instance = host;
      });
      registerDesktopAudioPlayerFallback(platform: TargetPlatform.iOS);
      expect(
        FlutterSoundPlayerPlatform.instance,
        isA<DesktopFlutterSoundPlayer>(),
      );
      final player = FlutterSoundPlayer(logLevel: Level.warning);
      await player.openPlayer();
      try {
        await player.startPlayer(
          fromURI: File('voice #1.ogg').absolute.path,
          codec: Codec.opusOGG,
        );
        expect(engine.sources.single, endsWith('voice%20%231.ogg'));
        expect(engine.playCalls, 1);
        await player.pausePlayer();
        await player.seekToPlayer(const Duration(seconds: 1));
        await player.resumePlayer();
        expect(engine.playCalls, 2);
        expect(engine.seeks, contains(const Duration(seconds: 1)));
      } finally {
        await player.closePlayer();
      }
      expect(engine.disposeCalls, 1);
    },
  );

  test('the generated desktop registrants really have no flutter_sound', () {
    // The root cause, pinned: if a future flutter_sound release adds a desktop
    // plugin this fails and the fallback can be retired.
    for (final path in [
      'windows/flutter/generated_plugin_registrant.cc',
      'linux/flutter/generated_plugin_registrant.cc',
      'macos/Flutter/GeneratedPluginRegistrant.swift',
    ]) {
      final text = File(path).readAsStringSync();
      expect(
        text.toLowerCase().contains('flutter_sound'),
        isFalse,
        reason: '$path must not gain a native flutter_sound silently',
      );
      expect(
        text.toLowerCase().contains(
          path.startsWith('linux') ? 'cineplay_linux' : 'video_player',
        ),
        isTrue,
        reason: '$path must keep the media engine the fallback plays through',
      );
    }
  });

  group('the backend answers flutter_sound', () {
    late _FakeEngine engine;
    late DesktopFlutterSoundPlayer backend;
    late _Recorder recorder;
    late VideoPlayerPlatform previous;

    setUp(() {
      previous = VideoPlayerPlatform.instance;
      engine = _FakeEngine();
      VideoPlayerPlatform.instance = engine;
      backend = DesktopFlutterSoundPlayer(
        finishPollInterval: const Duration(milliseconds: 10),
      );
      recorder = _Recorder();
    });

    tearDown(() async {
      await backend.closePlayer(recorder);
      VideoPlayerPlatform.instance = previous;
    });

    Future<void> open() async {
      final state = await backend.openPlayer(recorder, logLevel: Level.warning);
      expect(state, PlayerState.isStopped.index);
      expect(recorder.opened, [true]);
    }

    test('a file starts, reports its duration and plays', () async {
      await open();
      final path = File('pubspec.yaml').absolute.path;
      final state = await backend.startPlayer(recorder, fromURI: path);
      expect(state, PlayerState.isPlaying.index);
      expect(engine.createCalls, 1);
      expect(engine.playCalls, 1);
      expect(recorder.started, [_FakeEngine.duration.inMilliseconds]);
      expect(engine.sources.single, contains('pubspec.yaml'));
    });

    test(
      'progress, pause, resume, seek, volume and speed reach the engine',
      () async {
        await open();
        await backend.setSubscriptionDuration(
          recorder,
          duration: const Duration(milliseconds: 10),
        );
        await backend.startPlayer(
          recorder,
          fromURI: File('pubspec.yaml').absolute.path,
        );
        engine.advanceAll(const Duration(seconds: 30));
        // video_player polls the engine's playhead on its own 100ms tick and
        // the backend's subscription reports what that poll read; wait for the
        // round trip instead of guessing how many ticks it takes.
        for (
          var attempt = 0;
          attempt < 200 && !recorder.progress.any((e) => e.key >= 30000);
          attempt++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        expect(
          recorder.progress.any((e) => e.key >= 30000),
          isTrue,
          reason: 'the subscription drives updateProgress',
        );

        expect(await backend.pausePlayer(recorder), PlayerState.isPaused.index);
        expect(engine.pauseCalls, greaterThanOrEqualTo(1));
        expect(
          await backend.resumePlayer(recorder),
          PlayerState.isPlaying.index,
        );
        expect(engine.playCalls, greaterThanOrEqualTo(2));

        await backend.seekToPlayer(
          recorder,
          duration: const Duration(seconds: 90),
        );
        expect(engine.seeks, contains(const Duration(seconds: 90)));
        await backend.setVolume(recorder, volume: 0.4);
        expect(engine.volumes, contains(0.4));
        await backend.setSpeed(recorder, speed: 1.5);
        expect(engine.speeds, contains(1.5));

        final progress = await backend.getProgress(recorder);
        expect(progress['duration'], _FakeEngine.duration);
      },
    );

    test('the end of a clip fires whenFinished exactly once', () async {
      await open();
      await backend.startPlayer(
        recorder,
        fromURI: File('pubspec.yaml').absolute.path,
      );
      engine.completeAll();
      for (
        var attempt = 0;
        attempt < 60 && recorder.finished.isEmpty;
        attempt++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(recorder.finished, [PlayerState.isStopped.index]);
      expect(
        await backend.getPlayerState(recorder),
        PlayerState.isStopped.index,
      );
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(recorder.finished, hasLength(1));
    });

    test('stop and close release the engine', () async {
      await open();
      await backend.startPlayer(
        recorder,
        fromURI: File('pubspec.yaml').absolute.path,
      );
      expect(await backend.stopPlayer(recorder), PlayerState.isStopped.index);
      expect(engine.disposeCalls, 1);
      expect(recorder.stopped, [PlayerState.isStopped.index]);
      await backend.closePlayer(recorder);
      expect(
        () => backend.getPlayerState(recorder),
        throwsA(isA<PlatformException>()),
      );
    });

    test('a URL is handed to the engine as a network source', () async {
      await open();
      await backend.startPlayer(
        recorder,
        fromURI: 'http://127.0.0.1:8099/audio.mp3',
      );
      expect(engine.sources.single, 'http://127.0.0.1:8099/audio.mp3');
    });

    test('a Windows drive-letter path plays, not parses as a URI', () async {
      await open();
      // TDLib on Windows hands out `C:\…` paths. Read as a URI the drive
      // letter becomes a scheme and toFilePath throws before playback.
      const path = r'C:\Users\listener\Music\clip.ogg';
      final state = await backend.startPlayer(recorder, fromURI: path);
      expect(state, PlayerState.isPlaying.index);
      expect(engine.createCalls, 1);
      expect(engine.sources.single, contains('clip.ogg'));
    });

    test('file names with #, ? and % reach the engine verbatim', () async {
      await open();
      // Uri.parse reads `#`/`?` as fragment/query (toFilePath throws) and
      // decodes a literal `%20` into a space, naming a different file.
      for (final path in ['/tmp/Mix #1?.ogg', '/tmp/a%20b.ogg']) {
        final state = await backend.startPlayer(recorder, fromURI: path);
        expect(state, PlayerState.isPlaying.index);
        expect(
          Uri.parse(engine.sources.last).toFilePath(),
          path,
          reason: 'the engine must receive exactly the path TDLib gave',
        );
      }
    });

    test('a file: URI still resolves to its path', () async {
      await open();
      const path = '/tmp/clip.ogg';
      await backend.startPlayer(recorder, fromURI: Uri.file(path).toString());
      expect(Uri.parse(engine.sources.single).toFilePath(), path);
    });
  });
}
