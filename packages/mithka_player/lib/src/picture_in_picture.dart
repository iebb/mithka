import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

typedef MithkaVideoPictureInPictureStopped =
    FutureOr<void> Function(Duration? finalPosition);
typedef MithkaVideoPictureInPictureRestoreRequested =
    FutureOr<bool> Function(MithkaVideoPictureInPictureSnapshot snapshot);
typedef MithkaVideoPictureInPictureLifecycleCallback =
    FutureOr<void> Function(MithkaVideoPictureInPictureSnapshot snapshot);
typedef MithkaVideoPictureInPictureActionCallback =
    FutureOr<void> Function(MithkaVideoPictureInPictureAction action);

enum MithkaVideoPictureInPictureAction { play, pause }

@immutable
final class MithkaVideoPictureInPictureSnapshot {
  const MithkaVideoPictureInPictureSnapshot({
    required this.position,
    required this.playing,
    required this.speed,
    required this.volume,
    required this.muted,
  });

  final Duration position;
  final bool playing;
  final double speed;

  /// Normalized player gain in the inclusive range from 0 to 1.
  ///
  /// [muted] remains separate so a muted session can remember the gain that
  /// should be restored when it is unmuted.
  final double volume;
  final bool muted;
}

final class _MithkaVideoPictureInPictureSession {
  _MithkaVideoPictureInPictureSession({
    this.onStop,
    this.onRestoreRequested,
    this.onEntered,
    this.onRestored,
    this.onActionRequested,
  });

  final MithkaVideoPictureInPictureStopped? onStop;
  final MithkaVideoPictureInPictureRestoreRequested? onRestoreRequested;
  final MithkaVideoPictureInPictureLifecycleCallback? onEntered;
  final MithkaVideoPictureInPictureLifecycleCallback? onRestored;
  final MithkaVideoPictureInPictureActionCallback? onActionRequested;
  bool active = false;
  bool restoreAttempted = false;
  bool stopping = false;
}

enum _PictureInPictureBackend { activePlayer, nativePlatform }

class MithkaVideoPictureInPicture {
  MithkaVideoPictureInPicture._();

  static const MethodChannel _channel = MethodChannel(
    'mithka/player/picture_in_picture',
  );
  static final Map<String, _MithkaVideoPictureInPictureSession> _sessionsById =
      {};
  static final Map<String, _PictureInPictureBackend> _backendById = {};
  static bool _handlerAttached = false;

  static bool get isSupportedPlatform =>
      !kIsWeb &&
      switch (defaultTargetPlatform) {
        TargetPlatform.android ||
        TargetPlatform.iOS ||
        TargetPlatform.macOS => true,
        _ => false,
      };

  /// Android PiP hosts the existing Activity, including its Flutter texture.
  /// Apple platforms instead transfer playback to
  /// AVPictureInPictureController.
  static bool get keepsFlutterPlayerInActivity =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<bool> isSupported() async {
    if (!isSupportedPlatform) return false;
    _attachHandler();
    try {
      return await _channel.invokeMethod<bool>('isSupported') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> start({
    required String id,
    required Uri uri,
    required Duration position,
    required double speed,
    required double volume,
    required bool muted,
    required bool playing,
    required Size videoSize,
    Rect? sourceRect,
    String? playLabel,
    String? pauseLabel,
    MithkaVideoPictureInPictureStopped? onStop,
    MithkaVideoPictureInPictureRestoreRequested? onRestoreRequested,
    MithkaVideoPictureInPictureLifecycleCallback? onEntered,
    MithkaVideoPictureInPictureLifecycleCallback? onRestored,
    MithkaVideoPictureInPictureActionCallback? onActionRequested,
  }) async {
    if (!isSupportedPlatform) return false;
    final prepared = await prepare(
      id: id,
      uri: uri,
      position: position,
      speed: speed,
      volume: volume,
      muted: muted,
      playing: playing,
      videoSize: videoSize,
      sourceRect: sourceRect,
      playLabel: playLabel,
      pauseLabel: pauseLabel,
      onStop: onStop,
      onRestoreRequested: onRestoreRequested,
      onEntered: onEntered,
      onRestored: onRestored,
      onActionRequested: onActionRequested,
    );
    if (!prepared) return false;
    final started = await startPrepared(
      id: id,
      position: position,
      speed: speed,
      volume: volume,
      muted: muted,
      playing: playing,
      videoSize: videoSize,
      sourceRect: sourceRect,
      playLabel: playLabel,
      pauseLabel: pauseLabel,
    );
    if (!started) {
      await cancelPrepared(id);
      return false;
    }
    return true;
  }

  static Future<bool> prepare({
    required String id,
    required Uri uri,
    required Duration position,
    required double speed,
    required double volume,
    required bool muted,
    required bool playing,
    required Size videoSize,
    Rect? sourceRect,
    String? playLabel,
    String? pauseLabel,
    MithkaVideoPictureInPictureStopped? onStop,
    MithkaVideoPictureInPictureRestoreRequested? onRestoreRequested,
    MithkaVideoPictureInPictureLifecycleCallback? onEntered,
    MithkaVideoPictureInPictureLifecycleCallback? onRestored,
    MithkaVideoPictureInPictureActionCallback? onActionRequested,
  }) async {
    if (!isSupportedPlatform) return false;
    _attachHandler();
    _sessionsById[id] = _MithkaVideoPictureInPictureSession(
      onStop: onStop,
      onRestoreRequested: onRestoreRequested,
      onEntered: onEntered,
      onRestored: onRestored,
      onActionRequested: onActionRequested,
    );
    final arguments = _playbackArguments(
      id: id,
      uri: uri,
      position: position,
      speed: speed,
      volume: volume,
      muted: muted,
      playing: playing,
      videoSize: videoSize,
      sourceRect: sourceRect,
      playLabel: playLabel,
      pauseLabel: pauseLabel,
    );
    try {
      final prepared =
          await _channel.invokeMethod<bool>('prepare', arguments) ?? false;
      if (prepared) {
        _backendById[id] = _PictureInPictureBackend.nativePlatform;
      } else {
        _sessionsById.remove(id);
      }
      return prepared;
    } catch (_) {
      _sessionsById.remove(id);
      return false;
    }
  }

  static Future<bool> startPrepared({
    required String id,
    required Duration position,
    required double speed,
    required double volume,
    required bool muted,
    required bool playing,
    required Size videoSize,
    Rect? sourceRect,
    String? playLabel,
    String? pauseLabel,
  }) async {
    if (!isSupportedPlatform) return false;
    _attachHandler();
    try {
      return await _channel.invokeMethod<bool>(
            'startPrepared',
            _playbackArguments(
              id: id,
              position: position,
              speed: speed,
              volume: volume,
              muted: muted,
              playing: playing,
              videoSize: videoSize,
              sourceRect: sourceRect,
              playLabel: playLabel,
              pauseLabel: pauseLabel,
            ),
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> updatePrepared({
    required String id,
    required Duration position,
    required double speed,
    required double volume,
    required bool muted,
    required bool playing,
    required Size videoSize,
    Rect? sourceRect,
    String? playLabel,
    String? pauseLabel,
  }) async {
    if (!isSupportedPlatform) return;
    _attachHandler();
    try {
      await _channel.invokeMethod<void>(
        'update',
        _playbackArguments(
          id: id,
          position: position,
          speed: speed,
          volume: volume,
          muted: muted,
          playing: playing,
          videoSize: videoSize,
          sourceRect: sourceRect,
          playLabel: playLabel,
          pauseLabel: pauseLabel,
        ),
      );
    } catch (_) {}
  }

  static Future<void> cancelPrepared(String id) async {
    if (!isSupportedPlatform) return;
    _backendById.remove(id);
    _sessionsById.remove(id);
    _attachHandler();
    try {
      await _channel.invokeMethod<void>('cancel', {'id': id});
    } catch (_) {}
  }

  static Future<void> stop() async {
    if (!isSupportedPlatform) return;
    _attachHandler();
    try {
      await _channel.invokeMethod<void>('stop');
    } catch (_) {}
  }

  static bool usesActivePlayer(String id) =>
      _backendById[id] == _PictureInPictureBackend.activePlayer;

  static void _attachHandler() {
    if (_handlerAttached) return;
    _handlerAttached = true;
    _channel.setMethodCallHandler(
      (call) => _handleNativeCallback(
        call,
        sourceBackend: _PictureInPictureBackend.nativePlatform,
      ),
    );
  }

  static Future<Object?> _handleNativeCallback(
    MethodCall call, {
    _PictureInPictureBackend? sourceBackend,
  }) async {
    final args = call.arguments as Map?;
    final id = args?['id'] as String?;
    if (id == null) {
      return call.method == 'restoreRequested' ? false : null;
    }
    final registeredBackend = _backendById[id];
    if (sourceBackend != null &&
        registeredBackend != null &&
        registeredBackend != sourceBackend) {
      return call.method == 'restoreRequested' ? false : null;
    }
    final position = _positionFromArguments(args);
    switch (call.method) {
      case 'didStart':
        final session = _sessionsById[id];
        if (session == null || session.stopping || session.active) return null;
        session.active = true;
        try {
          await Future<void>.value(
            session.onEntered?.call(_snapshotFromArguments(args)),
          );
        } catch (_) {}
        return null;
      case 'didRestore':
        final session = _sessionsById[id];
        if (session == null || session.stopping || !session.active) return null;
        session.active = false;
        session.restoreAttempted = false;
        try {
          await Future<void>.value(
            session.onRestored?.call(_snapshotFromArguments(args)),
          );
        } catch (_) {}
        return null;
      case 'actionRequested':
        final session = _sessionsById[id];
        if (session == null || session.stopping) return null;
        final action = switch (args?['action']) {
          'play' => MithkaVideoPictureInPictureAction.play,
          'pause' => MithkaVideoPictureInPictureAction.pause,
          _ => null,
        };
        if (action == null) return null;
        try {
          await Future<void>.value(session.onActionRequested?.call(action));
        } catch (_) {}
        return null;
      case 'restoreRequested':
        final session = _sessionsById[id];
        final callback = session?.onRestoreRequested;
        if (session == null ||
            callback == null ||
            session.restoreAttempted ||
            session.stopping) {
          return false;
        }
        session.restoreAttempted = true;
        try {
          return await Future<bool>.value(
            callback(_snapshotFromArguments(args)),
          );
        } catch (_) {
          return false;
        }
      case 'didStop':
        final session = _sessionsById[id];
        if (session == null || session.stopping) return null;
        session.stopping = true;
        try {
          await Future<void>.value(session.onStop?.call(position));
        } catch (_) {}
        if (identical(_sessionsById[id], session)) {
          _sessionsById.remove(id);
          _backendById.remove(id);
        }
        return null;
      default:
        return null;
    }
  }

  static Duration? _positionFromArguments(Map<dynamic, dynamic>? arguments) {
    final value = arguments?['positionMs'];
    if (value is! num || !value.isFinite || value < 0) return null;
    return Duration(milliseconds: value.round());
  }

  static Map<String, Object> _playbackArguments({
    required String id,
    Uri? uri,
    required Duration position,
    required double speed,
    required double volume,
    required bool muted,
    required bool playing,
    required Size videoSize,
    Rect? sourceRect,
    String? playLabel,
    String? pauseLabel,
  }) {
    final validSourceRect =
        sourceRect != null &&
        sourceRect.left.isFinite &&
        sourceRect.top.isFinite &&
        sourceRect.right.isFinite &&
        sourceRect.bottom.isFinite &&
        sourceRect.width > 0 &&
        sourceRect.height > 0;
    return <String, Object>{
      'id': id,
      if (uri != null) 'url': uri.toString(),
      'positionMs': position.inMilliseconds,
      'speed': speed,
      'volume': _normalizedVolume(volume, muted: muted),
      'muted': muted,
      'playing': playing,
      'width': videoSize.width,
      'height': videoSize.height,
      if (validSourceRect) ...{
        'sourceLeft': sourceRect.left.round(),
        'sourceTop': sourceRect.top.round(),
        'sourceRight': sourceRect.right.round(),
        'sourceBottom': sourceRect.bottom.round(),
      },
      if (playLabel != null && playLabel.isNotEmpty) 'playLabel': playLabel,
      if (pauseLabel != null && pauseLabel.isNotEmpty) 'pauseLabel': pauseLabel,
    };
  }

  static MithkaVideoPictureInPictureSnapshot _snapshotFromArguments(
    Map<dynamic, dynamic>? arguments,
  ) {
    final rawSpeed = arguments?['speed'];
    final speed = rawSpeed is num && rawSpeed.isFinite && rawSpeed > 0
        ? rawSpeed.toDouble()
        : 1.0;
    final muted = arguments?['muted'] is bool
        ? arguments!['muted'] as bool
        : false;
    return MithkaVideoPictureInPictureSnapshot(
      position: _positionFromArguments(arguments) ?? Duration.zero,
      playing: arguments?['playing'] is bool
          ? arguments!['playing'] as bool
          : true,
      speed: speed,
      volume: _normalizedVolume(arguments?['volume'], muted: muted),
      muted: muted,
    );
  }

  static double _normalizedVolume(Object? value, {required bool muted}) {
    if (value is num && value.isFinite) {
      return value.toDouble().clamp(0.0, 1.0);
    }
    // Older native implementations only reported the mute flag. Preserve
    // their binary behavior while newer implementations retain exact gain.
    return muted ? 0.0 : 1.0;
  }

  @visibleForTesting
  static void debugRegisterSession({
    required String id,
    bool? usesActivePlayer,
    MithkaVideoPictureInPictureStopped? onStop,
    MithkaVideoPictureInPictureRestoreRequested? onRestoreRequested,
    MithkaVideoPictureInPictureLifecycleCallback? onEntered,
    MithkaVideoPictureInPictureLifecycleCallback? onRestored,
    MithkaVideoPictureInPictureActionCallback? onActionRequested,
  }) {
    _sessionsById[id] = _MithkaVideoPictureInPictureSession(
      onStop: onStop,
      onRestoreRequested: onRestoreRequested,
      onEntered: onEntered,
      onRestored: onRestored,
      onActionRequested: onActionRequested,
    );
    if (usesActivePlayer != null) {
      _backendById[id] = usesActivePlayer
          ? _PictureInPictureBackend.activePlayer
          : _PictureInPictureBackend.nativePlatform;
    }
  }

  @visibleForTesting
  static Future<Object?> debugHandleNativeCallback(
    MethodCall call, {
    bool? fromActivePlayer,
  }) => _handleNativeCallback(
    call,
    sourceBackend: fromActivePlayer == null
        ? null
        : fromActivePlayer
        ? _PictureInPictureBackend.activePlayer
        : _PictureInPictureBackend.nativePlatform,
  );

  @visibleForTesting
  static void debugClearSessions() {
    _sessionsById.clear();
    _backendById.clear();
  }
}
