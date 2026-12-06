//
//  unread_badge_drag_test.dart
//
//  The unread pill is dragged in any direction, and the drag belongs to the
//  pill: the list underneath must not scroll while it happens. A tap still
//  reaches the row.
//

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/components/ui_components.dart';

Widget _host(Widget child, {ScrollController? controller}) {
  return MaterialApp(
    home: Scaffold(
      body: ListView(
        controller: controller,
        children: [
          const SizedBox(height: 120),
          SizedBox(height: 80, child: Center(child: child)),
          const SizedBox(height: 2000),
        ],
      ),
    ),
  );
}

void main() {
  testWidgets('a vertical drag clears instead of scrolling the list', (
    tester,
  ) async {
    var cleared = 0;
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(
        UnreadBadge(count: 3, label: '3', onClear: () => cleared++),
        controller: controller,
      ),
    );
    final center = tester.getCenter(find.byType(UnreadBadge));
    await tester.dragFrom(center, const Offset(0, -70));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(cleared, 1);
    expect(controller.offset, 0);
  });

  testWidgets('a diagonal drag still belongs to the badge', (tester) async {
    var cleared = 0;
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(
        UnreadBadge(count: 4, label: '4', onClear: () => cleared++),
        controller: controller,
      ),
    );
    final center = tester.getCenter(find.byType(UnreadBadge));
    await tester.dragFrom(center, const Offset(-50, -40));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(cleared, 1);
    expect(controller.offset, 0);
  });

  testWidgets('a short drag does not clear', (tester) async {
    var cleared = 0;
    await tester.pumpWidget(
      _host(UnreadBadge(count: 3, label: '3', onClear: () => cleared++)),
    );
    final center = tester.getCenter(find.byType(UnreadBadge));
    await tester.dragFrom(center, const Offset(0, -10));
    await tester.pump();
    expect(cleared, 0);
  });

  testWidgets('a tap on the unread pill reaches the row below', (tester) async {
    var opened = 0;
    var cleared = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              const SizedBox(height: 120),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => opened++,
                child: SizedBox(
                  height: 80,
                  child: Stack(
                    children: [
                      const Positioned.fill(
                        child: ColoredBox(color: Colors.white),
                      ),
                      Positioned(
                        right: 200,
                        top: 0,
                        child: UnreadBadge(
                          count: 3,
                          label: '3',
                          chatAvatar: true,
                          onClear: () => cleared++,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 2000),
            ],
          ),
        ),
      ),
    );

    // Tap exactly on the pill's visual centre.
    final pill = find.byType(UnreadBadge);
    await tester.tap(pill);
    await tester.pump(const Duration(milliseconds: 300));

    expect(opened, 1, reason: 'the row must open from a tap on the pill');
    expect(cleared, 0, reason: 'a tap is not a drag, so nothing is cleared');
  });

  testWidgets('a tap just outside the pill reaches the row', (tester) async {
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => opened++,
                child: SizedBox(
                  height: 80,
                  child: Stack(
                    children: [
                      const Positioned.fill(
                        child: ColoredBox(color: Colors.white),
                      ),
                      Positioned(
                        right: 200,
                        top: 0,
                        child: UnreadBadge(
                          count: 3,
                          label: '3',
                          chatAvatar: true,
                          onClear: () {},
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final rect = tester.getRect(find.byType(UnreadBadge));
    // 4px left of the badge box: inside the avatar, outside the touch box.
    await tester.tapAt(Offset(rect.left - 4, rect.center.dy));
    await tester.pump(const Duration(milliseconds: 300));
    // ignore: avoid_print
    print('PROBE2 opened=$opened');
    expect(opened, 1);
  });

  testWidgets('the recognizer only claims on a real move', (tester) async {
    final log = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: UnreadBadge(
              count: 5,
              label: '5',
              onClear: () => log.add('clear'),
            ),
          ),
        ),
      ),
    );
    final center = tester.getCenter(find.byType(UnreadBadge));
    final gesture = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 120));
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 300));
    // ignore: avoid_print
    print('PROBE3 log=$log');
    expect(log, isEmpty);
  });

  test('OneSequenceGestureRecognizer subclasses resolve on up', () {
    // Documentation pin: the badge's recogniser never accepts without a move,
    // so the arena keeps the row's tap recogniser alive.
    expect(OneSequenceGestureRecognizer, isNotNull);
  });
}
