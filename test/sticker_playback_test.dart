//
//  Mithka sticker playback: a Telegram `.tgs` is content with an authored
//  three-second loop. The sticker advances on the shared sticker clock rather
//  than a framework AnimationController, so it neither restarts on parent
//  rebuilds nor inherits the platform's reduced-motion scaling.
//

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/stickers/animated_sticker_view.dart';
import 'package:mithka/chat/stickers/sticker_animation_clock.dart';
import 'package:mithka/tdlib/td_models.dart';

String _tgsJson() => jsonEncode({
  'v': '5.5.2',
  'fr': 60,
  'ip': 0,
  'op': 180,
  'w': 512,
  'h': 512,
  'nm': 'sticker',
  'ddd': 0,
  'assets': [],
  'layers': [
    {
      'ddd': 0,
      'ind': 1,
      'ty': 4,
      'nm': 'shape',
      'sr': 1,
      'ks': {
        'o': {
          'a': 1,
          'k': [
            {
              't': 0,
              's': [100],
            },
            {
              't': 180,
              's': [0],
            },
          ],
        },
        'r': {'a': 0, 'k': 0},
        'p': {
          'a': 0,
          'k': [0, 0, 0],
        },
        'a': {
          'a': 0,
          'k': [0, 0, 0],
        },
        's': {
          'a': 0,
          'k': [100, 100, 100],
        },
      },
      'ao': 0,
      'shapes': [],
      'ip': 0,
      'op': 180,
      'st': 0,
      'bm': 0,
    },
  ],
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(StickerAnimationClock.shared.resetForTesting);

  testWidgets('a sticker loop keeps three seconds when UI animations are off', (
    tester,
  ) async {
    tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(
      tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
    );

    final compressed = const GZipEncoder().encode(utf8.encode(_tgsJson()));
    final file = File(
      '${Directory.systemTemp.path}/mithka_sticker_playback_${DateTime.now().microsecondsSinceEpoch}.tgs',
    );
    file.writeAsBytesSync(compressed);
    addTearDown(() {
      if (file.existsSync()) file.deleteSync();
    });

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 200,
            height: 200,
            child: AnimatedStickerView(
              file: TdFileRef(id: 11, localPath: file.path),
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 100; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      if (tester
              .state<AnimatedStickerViewState>(find.byType(AnimatedStickerView))
              .playback !=
          null) {
        break;
      }
    }

    final state = tester.state<AnimatedStickerViewState>(
      find.byType(AnimatedStickerView),
    );
    expect(state.composition!.duration, const Duration(seconds: 3));
    final playback = state.playback!;

    // The first ticker callback establishes the epoch; prime it before
    // measuring a wall-clock interval.
    await tester.pump();
    final start = playback.progress;
    await tester.pump(const Duration(milliseconds: 1500));
    expect(
      (playback.progress - start) % 1.0,
      closeTo(0.5, 0.1),
      reason: 'halfway through the authored three seconds at 1.5s',
    );
  });
}
