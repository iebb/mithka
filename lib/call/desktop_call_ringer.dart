//
//  desktop_call_ringer.dart
//
//  Phones ring through the system's call screen. A desktop has none, so the app
//  plays its own tone, made here rather than shipped as a file.
//

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cineplay/video_player.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'call_manager.dart';

class DesktopCallRinger {
  DesktopCallRinger(
    this._calls, {
    Future<VideoPlayerController> Function()? open,
  }) : _open = open ?? _defaultOpen {
    _calls.addListener(_update);
  }

  final CallManager _calls;
  final Future<VideoPlayerController> Function() _open;
  VideoPlayerController? _player;
  bool _ringing = false;

  void _update() {
    final ringing =
        _calls.call?.phase == CallPhase.ringingIncoming &&
        _calls.supportsMediaCalls;
    if (ringing == _ringing) return;
    _ringing = ringing;
    unawaited(ringing ? _start() : _stop());
  }

  Future<void> _start() async {
    try {
      final player = await _open();
      if (!_ringing || _player != null) {
        await player.dispose();
        return;
      }
      _player = player;
      await player.setLooping(true);
      await player.play();
      if (!_ringing) await _stop();
    } catch (error) {
      // The call is still on screen; it just makes no sound.
      debugPrint('Ringtone unavailable: $error');
    }
  }

  Future<void> _stop() async {
    final player = _player;
    _player = null;
    await player?.dispose();
  }

  void dispose() {
    _calls.removeListener(_update);
    _ringing = false;
    unawaited(_stop());
  }

  static Future<VideoPlayerController> _defaultOpen() async {
    final folder = await getTemporaryDirectory();
    final file = File('${folder.path}/mithka-ringtone-1.wav');
    if (!file.existsSync()) await file.writeAsBytes(ringtoneWav(), flush: true);
    final player = VideoPlayerController.file(file);
    await player.initialize();
    return player;
  }
}

/// Two soft notes, twice, then a pause: 3 seconds of 16-bit mono at 22.05 kHz.
@visibleForTesting
Uint8List ringtoneWav() {
  const rate = 22050;
  const seconds = 3;
  const notes = [(0.0, 659.26), (0.22, 783.99), (0.8, 659.26), (1.02, 783.99)];
  const length = 0.45;
  final samples = Int16List(rate * seconds);
  for (final (start, frequency) in notes) {
    final first = (start * rate).round();
    for (var i = 0; i < length * rate; i++) {
      final t = i / rate;
      final envelope = math.min(1.0, t / 0.01) * math.exp(-t * 7);
      final wave =
          math.sin(2 * math.pi * frequency * t) +
          0.3 * math.sin(4 * math.pi * frequency * t);
      final mixed = samples[first + i] + wave * envelope * 9000;
      samples[first + i] = mixed.round().clamp(-32768, 32767);
    }
  }
  final data = samples.buffer.asUint8List();
  final header = ByteData(44);
  void text(int offset, String value) {
    for (var i = 0; i < 4; i++) {
      header.setUint8(offset + i, value.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  header.setUint32(4, 36 + data.length, Endian.little);
  text(8, 'WAVE');
  text(12, 'fmt ');
  header
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  text(36, 'data');
  header.setUint32(40, data.length, Endian.little);
  return (BytesBuilder()
        ..add(header.buffer.asUint8List())
        ..add(data))
      .toBytes();
}
