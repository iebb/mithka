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

/// A bounded, single-video-track WebM. Byte views borrow the original buffer.
final class StickerClip {
  StickerClip._(this.width, this.height, this.vp9, this.frames, this.duration);

  final int width, height;
  final bool vp9;
  final List<StickerPacket> frames;
  final Duration duration;
  static const maxBytes = 2 * 1024 * 1024;

  Duration hold(int index) =>
      (index + 1 < frames.length ? frames[index + 1].time : duration) -
      frames[index].time;

  factory StickerClip.parse(Uint8List bytes) {
    if (bytes.isEmpty || bytes.length > maxBytes) {
      throw const FormatException('Sticker size');
    }
    var budget = 8192;
    Iterable<(int, Uint8List)> elements(Uint8List data) sync* {
      final c = _Cursor(data, 0, data.length);
      while (c.offset < c.end) {
        final id = c.readId();
        final size = c.readSize();
        if (--budget < 0 ||
            id == null ||
            size == null ||
            (size < 0 && id != _segmentId && id != 0x1f43b675)) {
          throw const FormatException('Invalid WebM element');
        }
        final end = size < 0 ? c.end : c.offset + size;
        if (end > c.end) throw const FormatException('Truncated WebM');
        yield (id, Uint8List.sublistView(data, c.offset, end));
        c.offset = end;
      }
    }

    int number(Uint8List data) =>
        _readUint(data, 0, data.length) ??
        (throw const FormatException('Invalid integer'));
    final segment = elements(bytes).where((e) => e.$1 == _segmentId).single.$2;
    final header = webmHeaderInfo(bytes);
    int track = 0, width = 0, height = 0, scale = 1000000;
    String codec = '';
    final clusters = <Uint8List>[];
    for (final (id, body) in elements(segment)) {
      if (id == _infoId) {
        for (final (key, value) in elements(body)) {
          if (key == _timecodeScaleId) scale = number(value);
        }
      } else if (id == _tracksId) {
        for (final (key, entry) in elements(body)) {
          if (key != _trackEntryId) continue;
          for (final (key, value) in elements(entry)) {
            switch (key) {
              case 0xd7:
                if (track != 0) throw const FormatException('Multiple tracks');
                track = number(value);
              case 0x86:
                if (value.length > 8) {
                  throw const FormatException('Invalid codec');
                }
                codec = String.fromCharCodes(value);
              case _videoId:
                for (final (key, v) in elements(value)) {
                  if (key == 0xb0) width = number(v);
                  if (key == 0xba) height = number(v);
                }
            }
          }
        }
      } else if (id == 0x1f43b675) {
        clusters.add(body);
      }
    }
    if (track <= 0 ||
        width <= 0 ||
        height <= 0 ||
        width > 1024 ||
        height > 1024 ||
        scale <= 0 ||
        scale > 1000000000 ||
        !{'V_VP8', 'V_VP9'}.contains(codec)) {
      throw const FormatException('Unsupported sticker');
    }
    final frames = <StickerPacket>[];
    for (final cluster in clusters) {
      int base = 0;
      for (final (key, body) in elements(cluster)) {
        Uint8List? block, alpha;
        if (key == 0xe7) {
          base = number(body);
          if (base < 0 || base > 10000000000) {
            throw const FormatException('Timestamp');
          }
        } else if (key == 0xa3) {
          block = body;
        } else if (key == 0xa0) {
          for (final (id, value) in elements(body)) {
            if (id == 0xa1) block = value;
            if (id != 0x75a1) continue;
            for (final (id, more) in elements(value)) {
              if (id != 0xa6) continue;
              var addId = 1;
              Uint8List? extra;
              for (final (id, part) in elements(more)) {
                if (id == 0xee) addId = number(part);
                if (id == 0xa5) extra = part;
              }
              if (addId == 1) alpha = extra;
            }
          }
        }
        if (block == null) continue;
        final c = _Cursor(block, 0, block.length);
        if (c.readSize() != track ||
            c.offset + 3 >= block.length ||
            block[c.offset + 2] & 6 != 0) {
          throw const FormatException('Invalid sticker block');
        }
        final ticks = base + ByteData.sublistView(block).getInt16(c.offset);
        if (ticks < 0 || ticks > 10000000000 ~/ scale) {
          throw const FormatException('Timestamp');
        }
        final time = Duration(microseconds: ticks * scale ~/ 1000);
        if (frames.length >= 180 ||
            (frames.length + 1) * width * height > 48000000 ||
            (frames.isNotEmpty && time <= frames.last.time) ||
            (alpha != null && alpha.isEmpty)) {
          throw const FormatException('Invalid sticker frame');
        }
        frames.add(
          StickerPacket(
            time,
            Uint8List.sublistView(block, c.offset + 3),
            alpha,
          ),
        );
      }
    }
    if (frames.isEmpty) throw const FormatException('Empty sticker');
    final duration =
        header.duration ??
        frames.last.time +
            (header.frameDuration ?? const Duration(milliseconds: 33));
    if (duration <= frames.last.time ||
        duration > const Duration(seconds: 10)) {
      throw const FormatException('Sticker duration');
    }
    return StickerClip._(width, height, codec == 'V_VP9', frames, duration);
  }
}

final class StickerPacket {
  const StickerPacket(this.time, this.color, this.alpha);
  final Duration time;
  final Uint8List color;
  final Uint8List? alpha;
}
