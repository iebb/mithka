//
//  desktop_audio_backend.dart
//
//  flutter_sound ships native players for Android, iOS and the web only — its
//  pubspec declares no Windows, Linux or macOS plugin, and none of those three
//  generated registrants contains it. Every audio path in the app (voice
//  messages, the music player) goes through FlutterSoundPlayer, so on a desktop
//  the method channel has no receiver: openPlayer never completes, the load
//  times out, and nothing ever plays.
//
//  iOS also uses this path. Its native flutter_sound player cannot open
//  Ogg/Opus on older iOS versions. Cineplay tries the platform decoder
//  first and can fall back to the bundled software decoder.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:cineplay/video_player.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_sound/flutter_sound.dart' show PlayerState;
import 'package:flutter_sound_platform_interface/flutter_sound_platform_interface.dart';
import 'package:flutter_sound_platform_interface/flutter_sound_player_platform_interface.dart';
import 'package:logger/logger.dart' show Level;

/// Whether [platform] has no flutter_sound native player of its own.
///
/// Android and iOS ship one; HarmonyOS is answered by `OhosFlutterSoundPlayer`.
/// The three desktop targets are the ones this backend serves.
bool desktopNeedsAudioPlayerFallback(TargetPlatform platform) =>
    platform == TargetPlatform.windows ||
    platform == TargetPlatform.linux ||
    platform == TargetPlatform.macOS;

/// Install after the Cineplay codecs. Only playback is replaced. Recording
/// keeps its own platform plugin, including the native iOS recorder.
void registerDesktopAudioPlayerFallback({TargetPlatform? platform}) {
  final target = platform ?? defaultTargetPlatform;
  if (kIsWeb) return;
  if (target != TargetPlatform.iOS &&
      !desktopNeedsAudioPlayerFallback(target)) {
    return;
  }
  FlutterSoundPlayerPlatform.instance = DesktopFlutterSoundPlayer();
}

/// A flutter_sound player backed by Cineplay on iOS and desktop.
class DesktopFlutterSoundPlayer extends FlutterSoundPlayerPlatform {
  DesktopFlutterSoundPlayer({
    this.finishPollInterval = const Duration(milliseconds: 200),
    VideoPlayerController Function(Uri uri)? controllerFactory,
  }) : _controllerFactory = controllerFactory ?? _defaultController;

  /// How often a session without a progress subscription checks for the end of
  /// the clip, so `whenFinished` still fires.
  final Duration finishPollInterval;

  final VideoPlayerController Function(Uri uri) _controllerFactory;
  final _sessions = <FlutterSoundPlayerCallback, _DesktopAudioSession>{};

  static VideoPlayerController _defaultController(Uri uri) =>
      uri.scheme == 'http' || uri.scheme == 'https'
      ? VideoPlayerController.networkUrl(uri)
      : VideoPlayerController.file(File(uri.toFilePath()));

  /// TDLib hands out plain filesystem paths, not URIs. Reading one as a URI
  /// loses it: a Windows drive letter parses as a scheme (`C:\…` → scheme
  /// `c`), and `#`, `?` or `%` in a file name parse as fragment, query or
  /// escapes, so `toFilePath` either throws or names a different file. Only
  /// real URLs parse as URIs; every other source is a path, which [Uri.file]
  /// carries losslessly into `toFilePath`.
  static Uri _sourceUri(String source) {
    final lower = source.toLowerCase();
    final isUrl =
        lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        lower.startsWith('file:');
    return isUrl ? Uri.parse(source) : Uri.file(source);
  }

  _DesktopAudioSession _session(FlutterSoundPlayerCallback callback) =>
      _sessions[callback] ??
      (throw PlatformException(
        code: 'desktop_audio',
        message: 'player is not open',
      ));

  int _report(_DesktopAudioSession session) => session.state.index;

  @override
  Future<void>? setLogLevel(
    FlutterSoundPlayerCallback callback,
    Level loglevel,
  ) => null;

  @override
  Future<void>? resetPlugin(FlutterSoundPlayerCallback callback) => null;

  @override
  Future<int> openPlayer(
    FlutterSoundPlayerCallback callback, {
    required Level logLevel,
  }) async {
    _sessions[callback] ??= _DesktopAudioSession();
    callback.openPlayerCompleted(PlayerState.isStopped.index, true);
    return PlayerState.isStopped.index;
  }

  @override
  Future<int> closePlayer(FlutterSoundPlayerCallback callback) async {
    final session = _sessions.remove(callback);
    if (session != null) await session.dispose();
    return PlayerState.isStopped.index;
  }

  @override
  Future<int> getPlayerState(FlutterSoundPlayerCallback callback) async =>
      _report(_session(callback));

  @override
  Future<Map<String, Duration>> getProgress(
    FlutterSoundPlayerCallback callback,
  ) async {
    final session = _session(callback);
    return {'progress': session.position, 'duration': session.duration};
  }

  @override
  Future<bool> isDecoderSupported(
    FlutterSoundPlayerCallback callback, {
    required Codec codec,
  }) async => true;

  @override
  Future<int> setSubscriptionDuration(
    FlutterSoundPlayerCallback callback, {
    Duration? duration,
  }) async {
    final session = _session(callback);
    session.subscription = duration ?? const Duration(milliseconds: 500);
    if (session.state == PlayerState.isPlaying) _startTicker(callback, session);
    return _report(session);
  }

  @override
  Future<int> startPlayer(
    FlutterSoundPlayerCallback callback, {
    bool interleaved = true,
    Codec? codec,
    Uint8List? fromDataBuffer,
    String? fromURI,
    int? numChannels,
    int? sampleRate,
    int bufferSize = 8189,
  }) async {
    final session = _session(callback);
    final source = fromURI;
    if (source == null || source.isEmpty || fromDataBuffer != null) {
      throw PlatformException(
        code: 'desktop_audio',
        message: 'the desktop player plays files and URLs only',
      );
    }
    await session.dispose();
    if (_sessions[callback] != session) return PlayerState.isStopped.index;
    final controller = _controllerFactory(_sourceUri(source));
    session.controller = controller;
    try {
      await controller.initialize();
      // A timed out open can finish after VoicePlayer retired the session.
      if (session.controller != controller) return PlayerState.isStopped.index;
      // A track the reader left mid-way resumes from the app's own bookkeeping,
      // which seeks right after the start completes.
      await controller.play();
      if (session.controller != controller) return PlayerState.isStopped.index;
    } catch (_) {
      if (session.controller != controller) return PlayerState.isStopped.index;
      await session.dispose();
      throw PlatformException(
        code: 'desktop_audio',
        message: 'could not start audio playback',
      );
    }
    session
      ..state = PlayerState.isPlaying
      ..duration = controller.value.duration
      ..position = Duration.zero
      ..lastPosition = 0;
    callback.startPlayerCompleted(
      _report(session),
      true,
      session.duration.inMilliseconds,
    );
    _startTicker(callback, session);
    return _report(session);
  }

  @override
  Future<int> startPlayerFromStream(
    FlutterSoundPlayerCallback callback, {
    Codec codec = Codec.pcm16,
    bool interleaved = true,
    int numChannels = 1,
    int sampleRate = 16000,
    int bufferSize = 8192,
  }) => throw PlatformException(
    code: 'desktop_audio',
    message: 'the desktop player plays files and URLs only',
  );

  @override
  Future<int> stopPlayer(FlutterSoundPlayerCallback callback) async {
    final session = _sessions[callback];
    if (session == null) {
      callback.stopPlayerCompleted(PlayerState.isStopped.index, true);
      return PlayerState.isStopped.index;
    }
    await session.dispose();
    session.state = PlayerState.isStopped;
    callback.stopPlayerCompleted(_report(session), true);
    return _report(session);
  }

  @override
  Future<int> pausePlayer(FlutterSoundPlayerCallback callback) async {
    final session = _session(callback);
    if (session.state == PlayerState.isPlaying) {
      await session.controller?.pause();
      session
        ..stopTicker()
        ..state = PlayerState.isPaused;
    }
    callback.pausePlayerCompleted(_report(session), true);
    return _report(session);
  }

  @override
  Future<int> resumePlayer(FlutterSoundPlayerCallback callback) async {
    final session = _session(callback);
    if (session.state == PlayerState.isPaused) {
      await session.controller?.play();
      session.state = PlayerState.isPlaying;
      _startTicker(callback, session);
    }
    callback.resumePlayerCompleted(_report(session), true);
    return _report(session);
  }

  @override
  Future<int> seekToPlayer(
    FlutterSoundPlayerCallback callback, {
    Duration? duration,
  }) async {
    final session = _session(callback);
    final target = duration ?? Duration.zero;
    await session.controller?.seekTo(target);
    session
      ..position = target
      ..lastPosition = target.inMilliseconds;
    return _report(session);
  }

  @override
  Future<int> setVolume(
    FlutterSoundPlayerCallback callback, {
    required double volume,
  }) async {
    final session = _session(callback);
    await session.controller?.setVolume(volume.clamp(0.0, 1.0));
    return _report(session);
  }

  @override
  Future<int> setSpeed(
    FlutterSoundPlayerCallback callback, {
    required double speed,
  }) async {
    final session = _session(callback);
    await session.controller?.setPlaybackSpeed(speed);
    return _report(session);
  }

  @override
  Future<String> getResourcePath(FlutterSoundPlayerCallback callback) async =>
      '';

  void _startTicker(
    FlutterSoundPlayerCallback callback,
    _DesktopAudioSession session,
  ) {
    session.stopTicker();
    session.ticker = Timer.periodic(
      session.subscription ?? finishPollInterval,
      (_) => _poll(callback, session),
    );
  }

  Future<void> _poll(
    FlutterSoundPlayerCallback callback,
    _DesktopAudioSession session,
  ) async {
    if (session.polling) return;
    final controller = session.controller;
    if (controller == null) return;
    session.polling = true;
    try {
      final value = controller.value;
      final live =
          identical(_sessions[callback], session) &&
          session.state == PlayerState.isPlaying &&
          session.ticker != null;
      if (!live) return;
      final duration = value.duration;
      session.duration = duration;
      final completed =
          !value.isPlaying &&
          (value.isCompleted ||
              (duration > Duration.zero && value.position >= duration));
      if (completed) {
        session
          ..stopTicker()
          ..state = PlayerState.isStopped
          ..position = duration;
        callback.audioPlayerFinished(PlayerState.isStopped.index);
        return;
      }
      if (session.subscription == null) return;
      // Progress never runs backwards between seeks.
      final position = math.max(
        value.position.inMilliseconds,
        session.lastPosition,
      );
      session
        ..lastPosition = position
        ..position = Duration(milliseconds: position);
      callback.updateProgress(
        duration: math.max(duration.inMilliseconds, position),
        position: position,
      );
    } catch (_) {
      // A missed sample only delays one progress update.
    } finally {
      session.polling = false;
    }
  }
}

class _DesktopAudioSession {
  VideoPlayerController? controller;
  PlayerState state = PlayerState.isStopped;
  Duration? subscription;
  Duration duration = Duration.zero;
  Duration position = Duration.zero;
  Timer? ticker;
  bool polling = false;
  int lastPosition = 0;

  void stopTicker() {
    ticker?.cancel();
    ticker = null;
  }

  Future<void> dispose() async {
    stopTicker();
    final old = controller;
    controller = null;
    if (old != null) {
      try {
        await old.dispose();
      } catch (_) {
        // A controller whose native side already went away has nothing left
        // to release; the session is dropped either way.
      }
    }
  }
}
