//
//  sticker_frame_cache.dart
//
//  Bounded cache of rasterized Lottie frames for small stickers and custom
//  emoji.
//
//  Re-evaluating a Lottie composition for every visible emoji on every frame
//  is the CPU half of the "many emoji" jank. A custom emoji is at most a few
//  dozen logical pixels on screen, so its frames fit in a small bitmap. The
//  first pass draws the vector; the next pass of the same loop rasterizes each
//  frame once, and later passes blit the cached image, exactly like a decoded
//  sticker frame cache. The store has a hard byte budget, evicts the oldest
//  frames first and simply reports a miss when even one frame would not fit,
//  so a pathological sticker cannot grow the heap without bound.
//

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

class StickerFrameCache {
  StickerFrameCache({int maxBytes = 24 * 1024 * 1024})
    : _maxBytes = math.max(0, maxBytes);

  static final StickerFrameCache shared = StickerFrameCache();

  final int _maxBytes;
  final Map<_FrameKey, ui.Image> _frames = <_FrameKey, ui.Image>{};
  final Set<_FrameKey> _pending = <_FrameKey>{};
  int _bytes = 0;

  @visibleForTesting
  int get currentBytes => _bytes;

  @visibleForTesting
  int get length => _frames.length;

  /// Returns a rasterized [frame] of [composition] at [logicalSize], or null
  /// when the frame is not cached and cannot fit the budget.
  ///
  /// A frame is rasterized on its second visit, not its first: the first pass
  /// draws the vector directly, so a sticker briefly scrolled through never
  /// pays for textures nobody will see again. From then on the loop blits the
  /// cached image.
  ///
  /// [draw] paints one frame into a canvas whose units are logical pixels.
  ui.Image? frameFor({
    required Object composition,
    required ui.Size logicalSize,
    required double devicePixelRatio,
    required int frame,
    required int frameCount,
    required void Function(ui.Canvas canvas, ui.Size size) draw,
  }) {
    final ratio = devicePixelRatio.isFinite && devicePixelRatio > 0
        ? devicePixelRatio
        : 1.0;
    final width = (logicalSize.width * ratio).ceil();
    final height = (logicalSize.height * ratio).ceil();
    if (width <= 0 || height <= 0) return null;
    final key = _FrameKey(composition, width, height, frame, frameCount);

    final existing = _frames.remove(key);
    if (existing != null) {
      // A hit refreshes the entry's position in the insertion-order map.
      _frames[key] = existing;
      return existing;
    }

    final bytes = width * height * 4;
    if (bytes > _maxBytes || bytes > _maxBytes ~/ 3) return null;
    // First sight paints the vector in the caller and is not worth a texture;
    // the next visit records it.
    if (_pending.add(key)) {
      if (_pending.length > 4096) _pending.clear();
      return null;
    }
    _pending.remove(key);
    while (_bytes + bytes > _maxBytes && _frames.isNotEmpty) {
      final oldest = _frames.keys.first;
      final image = _frames.remove(oldest);
      if (image != null) {
        _bytes -= image.width * image.height * 4;
        image.dispose();
      }
    }
    if (_bytes + bytes > _maxBytes) return null;

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.scale(ratio);
    draw(canvas, logicalSize);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(width, height);
    picture.dispose();
    _frames[key] = image;
    _bytes += bytes;
    return image;
  }

  void clear() {
    _pending.clear();
    for (final image in _frames.values) {
      image.dispose();
    }
    _frames.clear();
    _bytes = 0;
  }

  @visibleForTesting
  void clearForTesting() => clear();
}

@immutable
class _FrameKey {
  const _FrameKey(
    this.composition,
    this.width,
    this.height,
    this.frame,
    this.frameCount,
  );

  final Object composition;
  final int width;
  final int height;
  final int frame;
  final int frameCount;

  @override
  int get hashCode =>
      Object.hash(composition, width, height, frame, frameCount);

  @override
  bool operator ==(Object other) =>
      other is _FrameKey &&
      other.composition == composition &&
      other.width == width &&
      other.height == height &&
      other.frame == frame &&
      other.frameCount == frameCount;
}
