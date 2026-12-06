//
//  webm_header.dart
//
//  Just enough EBML parsing to tell the two kinds of Telegram video sticker
//  apart and to read the frame hold MDK drops at the loop seam.
//
//  An alpha sticker carries AlphaMode = 1 on its video track and only decodes
//  with MDK's software decoder, which loops a video-only clip at its last
//  frame's timestamp — dropping that frame's hold every pass, 25% of a
//  five-frame 0.4 s sticker but 1% of a three-second one, which is why only
//  short, low-frame-rate stickers were reported as racing.
//
//  A sticker without alpha has no such constraint: the platform player decodes
//  it and loops it at the container duration, so it needs none of MDK's
//  workarounds. Reading AlphaMode is what lets the app route each file to the
//  player that handles it correctly.
//
//  For the alpha path the header also carries DefaultDuration, the authored
//  hold of each frame. The caller keeps MDK's own loop and pauses it at the
//  boundary for exactly that hold, which restores the container duration
//  without a per-loop seek (a seek flushes the decoder and can flash a corrupt
//  frame on device).
//

import 'dart:typed_data';

const int _segmentId = 0x18538067;
const int _infoId = 0x1549A966;
const int _tracksId = 0x1654AE6B;
const int _trackEntryId = 0xAE;
const int _videoId = 0xE0;
const int _alphaModeId = 0x53C0;
const int _defaultDurationId = 0x23E383;
const int _durationId = 0x4489;
const int _timecodeScaleId = 0x2AD7B1;

/// The parts of a WebM header a video sticker cares about.
class WebmHeaderInfo {
  const WebmHeaderInfo({
    required this.hasAlpha,
    this.frameDuration,
    this.duration,
  });

  static const WebmHeaderInfo unknown = WebmHeaderInfo(hasAlpha: true);

  final bool hasAlpha;

  /// The track's authored per-frame hold (`DefaultDuration`), when declared.
  final Duration? frameDuration;

  /// The container's declared duration (`Segment > Info > Duration`).
  final Duration? duration;
}

/// Reads AlphaMode, DefaultDuration and Duration from a WebM file.
WebmHeaderInfo webmHeaderInfo(Uint8List bytes) {
  final probe = _Probe();
  _walk(bytes, 0, bytes.length, 0, probe);
  Duration? duration;
  final ticks = probe.durationTicks;
  if (ticks != null && ticks.isFinite && ticks > 0) {
    final micros = ticks * probe.timecodeScaleNs / 1000;
    if (micros.isFinite && micros > 0) {
      duration = Duration(microseconds: micros.round());
    }
  }
  return WebmHeaderInfo(
    hasAlpha: probe.hasAlpha,
    frameDuration: probe.defaultDuration,
    duration: duration,
  );
}

/// Whether the file's video track declares an alpha channel.
bool webmHasAlpha(Uint8List bytes) => webmHeaderInfo(bytes).hasAlpha;

class _Probe {
  bool hasAlpha = false;
  Duration? defaultDuration;
  double? durationTicks;
  int timecodeScaleNs = 1000000;
}

void _walk(Uint8List bytes, int start, int end, int depth, _Probe probe) {
  if (depth > 5) return;
  final cursor = _Cursor(bytes, start, end);
  while (cursor.offset < end) {
    final id = cursor.readId();
    if (id == null) return;
    final size = cursor.readSize();
    if (size == null) return;
    final payloadStart = cursor.offset;
    // An unknown-size master element runs to the end of its parent.
    final payloadEnd = size < 0 || payloadStart + size > end
        ? end
        : payloadStart + size;
    switch (id) {
      case _segmentId:
      case _infoId:
      case _tracksId:
      case _trackEntryId:
      case _videoId:
        _walk(bytes, payloadStart, payloadEnd, depth + 1, probe);
      case _alphaModeId:
        if (_readUint(bytes, payloadStart, payloadEnd) == 1) {
          probe.hasAlpha = true;
        }
      case _defaultDurationId:
        final nanoseconds = _readUint(bytes, payloadStart, payloadEnd);
        if (nanoseconds != null && nanoseconds > 0) {
          probe.defaultDuration = Duration(
            microseconds: (nanoseconds / 1000).round(),
          );
        }
      case _durationId:
        probe.durationTicks = _readFloat(bytes, payloadStart, payloadEnd);
      case _timecodeScaleId:
        final scale = _readUint(bytes, payloadStart, payloadEnd);
        if (scale != null && scale > 0) probe.timecodeScaleNs = scale;
    }
    if (payloadEnd <= payloadStart) return;
    cursor.offset = payloadEnd;
  }
}

int? _readUint(Uint8List bytes, int start, int end) {
  final length = end - start;
  if (length <= 0 || length > 8) return null;
  var value = 0;
  for (var i = start; i < end; i++) {
    value = (value << 8) | bytes[i];
  }
  return value;
}

double? _readFloat(Uint8List bytes, int start, int end) {
  final length = end - start;
  final data = ByteData.sublistView(bytes, start, end);
  return switch (length) {
    4 => data.getFloat32(0),
    8 => data.getFloat64(0),
    _ => null,
  };
}

class _Cursor {
  _Cursor(this.bytes, this.offset, this.end);

  final Uint8List bytes;
  int offset;
  final int end;

  /// EBML ids keep their length marker, so the raw bytes are the id.
  int? readId() {
    final length = _vintLength(_peek());
    if (length < 0 || length > 4 || offset + length > end) return null;
    var value = 0;
    for (var i = 0; i < length; i++) {
      value = (value << 8) | bytes[offset + i];
    }
    offset += length;
    return value;
  }

  /// Sizes drop their marker bit. A value of -1 means "unknown".
  int? readSize() {
    final first = _peek();
    final length = _vintLength(first);
    if (length < 0 || offset + length > end) return null;
    var value = first & (0xff >> length);
    var allOnes = value == (0xff >> length);
    for (var i = 1; i < length; i++) {
      final byte = bytes[offset + i];
      if (byte != 0xff) allOnes = false;
      value = (value << 8) | byte;
    }
    offset += length;
    return allOnes ? -1 : value;
  }

  int _peek() => offset < end ? bytes[offset] : 0;

  static int _vintLength(int first) {
    if (first == 0) return -1;
    for (var length = 1; length <= 8; length++) {
      if (first & (0x80 >> (length - 1)) != 0) return length;
    }
    return -1;
  }
}
