import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/stickers/sticker_loop_pacing.dart';
import 'package:mithka/chat/stickers/video_sticker_view.dart';

void main() {
  group('shouldDriveWebmStickerLoop', () {
    test('Android only hands alpha files to MDK', () {
      expect(
        shouldDriveWebmStickerLoop(
          platform: TargetPlatform.android,
          hasAlpha: true,
        ),
        isTrue,
      );
      expect(
        shouldDriveWebmStickerLoop(
          platform: TargetPlatform.android,
          hasAlpha: false,
        ),
        isFalse,
      );
    });

    test('the other platforms decode WebM through the same backend', () {
      expect(
        shouldDriveWebmStickerLoop(
          platform: TargetPlatform.iOS,
          hasAlpha: false,
        ),
        isTrue,
      );
    });
  });

  group('stickerLoopSegments', () {
    test('splits a six-frame 0.48s clip into pass and last-frame hold', () {
      final segments = stickerLoopSegments(
        const Duration(milliseconds: 480),
        const Duration(milliseconds: 80),
      );
      expect(segments, isNotNull);
      expect(segments!.pass, const Duration(milliseconds: 400));
      expect(segments.hold, const Duration(milliseconds: 80));
      expect(segments.total, const Duration(milliseconds: 480));
    });

    test('a frame hold longer than the cap is trimmed', () {
      final segments = stickerLoopSegments(
        const Duration(seconds: 3),
        const Duration(seconds: 1),
      );
      expect(segments!.hold, const Duration(milliseconds: 250));
      expect(segments.pass, const Duration(milliseconds: 2750));
    });

    test('an unknown or impossible hold leaves the native loop alone', () {
      expect(
        stickerLoopSegments(const Duration(milliseconds: 480), null),
        isNull,
      );
      expect(
        stickerLoopSegments(
          const Duration(milliseconds: 480),
          const Duration(milliseconds: 480),
        ),
        isNull,
      );
      expect(
        stickerLoopSegments(Duration.zero, const Duration(milliseconds: 80)),
        isNull,
      );
    });
  });

  group('stickerLoopHold', () {
    test('a pass that ends early holds the missing time', () {
      // A six-frame, 0.48s sticker whose decoder stops at the last frame's
      // timestamp after 0.40s needs an 80ms hold on every pass.
      expect(
        stickerLoopHold(
          const Duration(milliseconds: 480),
          const Duration(milliseconds: 400),
        ),
        const Duration(milliseconds: 80),
      );
    });

    test('a pass that matches the file adds no hold', () {
      expect(
        stickerLoopHold(
          const Duration(milliseconds: 480),
          const Duration(milliseconds: 480),
        ),
        Duration.zero,
      );
      expect(
        stickerLoopHold(
          const Duration(milliseconds: 480),
          const Duration(milliseconds: 520),
        ),
        Duration.zero,
      );
    });

    test('an absurd measurement is capped instead of freezing the sticker', () {
      expect(
        stickerLoopHold(
          const Duration(seconds: 3),
          const Duration(milliseconds: 40),
        ),
        const Duration(milliseconds: 250),
      );
    });

    test('an unknown duration or pass adds no hold', () {
      expect(
        stickerLoopHold(Duration.zero, const Duration(milliseconds: 400)),
        Duration.zero,
      );
      expect(
        stickerLoopHold(const Duration(milliseconds: 480), Duration.zero),
        Duration.zero,
      );
    });
  });
}
