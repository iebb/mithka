//
//  brand_mark_test.dart
//
//  Every in-app logo placement paints Mithka's penguin: the mark is the same
//  transparent `assets/penguin.png` the launcher catalogue ships, so the
//  cold-start page, the login lane, the terms sheet and the About header all
//  show the one mascot. The square constructor keeps the box the layout asks
//  for; the ink constructor hugs the artwork.
//

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/components/brand_mark.dart';

void main() {
  testWidgets('the square mark paints the penguin at the requested size', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Center(child: BrandMark(size: 100))),
    );

    expect(tester.getSize(find.byType(BrandMark)), const Size(100, 100));
    final image = tester.widget<Image>(
      find.byKey(const ValueKey('brandMarkInk')),
    );
    expect((image.image as AssetImage).assetName, 'assets/penguin.png');
    expect(image.width, 100);
    expect(image.height, 100);
    expect(image.fit, BoxFit.contain);
  });

  testWidgets('the ink constructor sizes the box to the artwork', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Center(child: BrandMark.ink(ink: 84))),
    );

    expect(tester.getSize(find.byType(BrandMark)), const Size(84, 84));
  });

  testWidgets('opacity carries the watermark placements', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(child: BrandMark(size: 96, opacity: 0.04)),
      ),
    );

    final opacity = tester.widget<Opacity>(
      find.ancestor(
        of: find.byKey(const ValueKey('brandMarkInk')),
        matching: find.byType(Opacity),
      ),
    );
    expect(opacity.opacity, 0.04);
  });
}
