import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/components/reorder_drag.dart';

void main() {
  testWidgets(
    'a mouse drags at once, a finger has to hold first',
    (tester) async {
      var started = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: ReorderDraggable<int>(
              data: 1,
              onDragStarted: () => started++,
              feedback: const SizedBox.square(dimension: 40),
              child: const ColoredBox(
                color: Colors.red,
                child: SizedBox.square(dimension: 40),
              ),
            ),
          ),
        ),
      );
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(ReorderDraggable<int>)),
      );
      await gesture.moveBy(const Offset(60, 0));
      await tester.pump();
      expect(started, defaultTargetPlatform == TargetPlatform.macOS ? 1 : 0);
      await gesture.up();
      await tester.pump();
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.android,
    }),
  );
}
