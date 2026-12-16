import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/media/sticker_frames.dart';
import 'package:mithka_sticker/mithka_sticker.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Synthetic lossless red VP9. The opaque region expands six pixels/frame.
  const path = 'test/fixtures/sticker_alpha.webm';
  test('VP9 alpha follows the colour frames for playback and export', () async {
    final clip = await openSticker(path);
    expect(clip.frames, hasLength(12));
    expect(clip.vp9, isTrue);
    for (final playback in [false, true]) {
      final decoder = StickerDecoder(
        vp9: clip.vp9,
        width: clip.width,
        height: clip.height,
      );
      try {
        for (final (i, frame) in clip.frames.indexed) {
          final pixels = decoder.frame(
            frame.color,
            frame.alpha,
            premultiply: playback,
          );
          final edge = (32 + 6 * i) * 4;
          expect(pixels[edge - 4], greaterThan(245));
          expect(pixels[edge - 1], 255);
          expect(pixels[edge + 3], 0);
          expect(pixels[edge], playback ? 0 : greaterThan(245));
        }
      } finally {
        decoder.close();
      }
    }
  });

  test(
    'the worker loops and shuts down during an outstanding decode',
    () async {
      final worker = StickerFrames();
      await worker.start(path);
      try {
        for (var i = 0; i < 13; i++) {
          final (image, duration) = (await worker.next())!;
          expect(image.width, 128);
          expect(duration.inMilliseconds, inInclusiveRange(82, 85));
          image.dispose();
        }
        final frame = worker.next();
        await worker.close();
        expect(await frame, isNull);
      } finally {
        await worker.close();
      }
    },
  );
}
