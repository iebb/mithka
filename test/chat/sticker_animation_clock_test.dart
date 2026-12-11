import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/stickers/sticker_animation_clock.dart';
import 'package:mithka/chat/stickers/sticker_frame_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('StickerPlayback', () {
    test('advances on the wall clock and loops at its duration', () {
      final playback = StickerPlayback(
        duration: const Duration(seconds: 1),
        frameRate: 60,
      );
      addTearDown(playback.dispose);

      playback.debugAdvance(Duration.zero);
      expect(playback.progress, 0);
      playback.debugAdvance(const Duration(milliseconds: 500));
      expect(playback.progress, closeTo(0.5, 1e-9));
      expect(playback.frame, 30);
      playback.debugAdvance(const Duration(milliseconds: 1500));
      expect(playback.progress, closeTo(0.5, 1e-9));
    });

    test('an invisible playback freezes and resumes where it stopped', () {
      final playback = StickerPlayback(
        duration: const Duration(seconds: 2),
        frameRate: 60,
      );
      addTearDown(playback.dispose);

      playback.debugAdvance(Duration.zero);
      playback.debugAdvance(const Duration(milliseconds: 500));
      expect(playback.progress, closeTo(0.25, 1e-9));

      playback.setVisible(false);
      playback.debugAdvance(const Duration(seconds: 4));
      expect(playback.progress, closeTo(0.25, 1e-9));

      playback.setVisible(true);
      playback.debugAdvance(const Duration(seconds: 5));
      expect(playback.progress, closeTo(0.25, 1e-9));
      playback.debugAdvance(const Duration(milliseconds: 5500));
      expect(playback.progress, closeTo(0.5, 1e-9));
    });

    test('turning playback off rewinds to the first frame', () {
      final playback = StickerPlayback(
        duration: const Duration(seconds: 2),
        frameRate: 60,
      );
      addTearDown(playback.dispose);

      playback.debugAdvance(Duration.zero);
      playback.debugAdvance(const Duration(milliseconds: 1000));
      expect(playback.progress, closeTo(0.5, 1e-9));

      playback.setPlaybackEnabled(false);
      expect(playback.progress, 0);
      expect(playback.isRunning, isFalse);
    });

    test('visibility is re-read through the provider', () {
      final playback = StickerPlayback(
        duration: const Duration(seconds: 1),
        frameRate: 30,
      );
      addTearDown(playback.dispose);

      var visible = false;
      playback.visibilityProvider = () => visible;
      playback.updateVisibility();
      expect(playback.isRunning, isFalse);
      visible = true;
      playback.updateVisibility();
      expect(playback.isRunning, isTrue);
    });
  });

  group('StickerFrameCache', () {
    test('renders a frame once and reuses the image', () {
      final cache = StickerFrameCache(maxBytes: 1 << 20);
      addTearDown(cache.clearForTesting);
      var draws = 0;
      void draw(ui.Canvas canvas, Size size) {
        draws++;
        canvas.drawRect(
          Offset.zero & size,
          Paint()..color = const Color(0xFF00FF00),
        );
      }

      final composition = Object();
      final first = cache.frameFor(
        composition: composition,
        logicalSize: const Size(10, 10),
        devicePixelRatio: 2,
        frame: 0,
        frameCount: 60,
        draw: draw,
      );
      final second = cache.frameFor(
        composition: composition,
        logicalSize: const Size(10, 10),
        devicePixelRatio: 2,
        frame: 0,
        frameCount: 60,
        draw: draw,
      );
      final third = cache.frameFor(
        composition: composition,
        logicalSize: const Size(10, 10),
        devicePixelRatio: 2,
        frame: 0,
        frameCount: 60,
        draw: draw,
      );

      expect(first, isNull, reason: 'the first visit paints the vector');
      expect(second, isNotNull);
      expect(second, same(third));
      expect(draws, 1);
      expect(cache.length, 1);
      expect(cache.currentBytes, 20 * 20 * 4);
    });

    test('a full budget evicts the oldest frame', () {
      final cache = StickerFrameCache(maxBytes: 20 * 20 * 4 * 4);
      addTearDown(cache.clearForTesting);
      void draw(ui.Canvas canvas, Size size) {}

      final composition = Object();
      // Each frame is visited twice: the first visit only marks it, the second
      // rasterizes it.
      for (var pass = 0; pass < 2; pass++) {
        for (var frame = 0; frame < 6; frame++) {
          cache.frameFor(
            composition: composition,
            logicalSize: const Size(20, 20),
            devicePixelRatio: 1,
            frame: frame,
            frameCount: 60,
            draw: draw,
          );
        }
      }

      expect(cache.length, lessThanOrEqualTo(4));
      expect(cache.currentBytes, lessThanOrEqualTo(20 * 20 * 4 * 4));
    });
  });
}
