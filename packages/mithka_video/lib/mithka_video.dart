import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

class MithkaVideo extends VideoPlayerPlatform {
  static void registerWith() => VideoPlayerPlatform.instance = MithkaVideo();
  static const _channel = MethodChannel('mithka/video');
  final _events = <int, StreamController<VideoEvent>>{};

  @override
  Future<void> init() async {
    _channel.setMethodCallHandler((call) async {
      final args = call.arguments as Map;
      // Owned by the player and closed in dispose.
      // ignore: close_sinks
      final events = _events[args['id']];
      if (events == null) return;
      switch (call.method) {
        case 'ready':
          events.add(
            VideoEvent(
              eventType: VideoEventType.initialized,
              duration: Duration(milliseconds: args['duration'] as int),
              size: Size(
                (args['width'] as int).toDouble(),
                (args['height'] as int).toDouble(),
              ),
            ),
          );
        case 'completed':
          events.add(VideoEvent(eventType: VideoEventType.completed));
        case 'error':
          events.addError(
            PlatformException(
              code: 'playback',
              message: 'GStreamer could not decode this media.',
            ),
          );
      }
    });
    await _channel.invokeMethod<void>('init');
  }

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final data = options.dataSource;
    final uri = Uri.parse(data.uri ?? '');
    if (!{'file', 'http', 'https'}.contains(uri.scheme) ||
        data.httpHeaders.isNotEmpty) {
      throw UnsupportedError('Unsupported playback source');
    }
    final id = await _channel.invokeMethod<int>('create', uri.toString());
    if (id == null) throw PlatformException(code: 'create');
    _events[id] = StreamController<VideoEvent>();
    return id;
  }

  @override
  Future<void> dispose(int playerId) async {
    unawaited(_events.remove(playerId)?.close());
    await _channel.invokeMethod<void>('dispose', [playerId]);
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => _events[playerId]!.stream;
  @override
  Future<void> setLooping(int playerId, bool looping) =>
      _channel.invokeMethod<void>('loop', [playerId, looping]);
  @override
  Future<void> play(int playerId) =>
      _channel.invokeMethod<void>('play', [playerId]);
  @override
  Future<void> pause(int playerId) =>
      _channel.invokeMethod<void>('pause', [playerId]);
  @override
  Future<void> setVolume(int playerId, double volume) =>
      _channel.invokeMethod<void>('volume', [playerId, volume]);
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) =>
      _channel.invokeMethod<void>('rate', [playerId, speed]);
  @override
  Future<void> seekTo(int playerId, Duration position) =>
      _channel.invokeMethod<void>('seek', [playerId, position.inMilliseconds]);
  @override
  Future<Duration> getPosition(int playerId) async => Duration(
    milliseconds: await _channel.invokeMethod<int>('position', [playerId]) ?? 0,
  );
  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      Texture(textureId: options.playerId);
  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}
  @override
  Future<void> setAllowBackgroundPlayback(bool allowBackgroundPlayback) async {}
}
