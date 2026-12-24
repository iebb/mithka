import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/components/app_interactive_surface.dart';

void main() {
  for (final (platform, expected) in [
    (TargetPlatform.macOS, 1),
    (TargetPlatform.iOS, 0),
  ]) {
    testWidgets('a right-click on ${platform.name} runs the long-press action '
        '$expected times', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      var taps = 0;
      var longPresses = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: AppInteractiveSurface(
              onTap: () => taps += 1,
              onLongPress: () => longPresses += 1,
              child: const SizedBox.square(dimension: 60),
            ),
          ),
        ),
      );
      await tester.tap(
        find.byType(AppInteractiveSurface),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect((taps, longPresses), (0, expected));
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
