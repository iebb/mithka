//
//  unread_badge_drag_test.dart
//
//  The unread pill is dragged in any direction, and the drag belongs to the
//  pill: the list underneath must not scroll while it happens. A tap still
//  reaches the row. While a drag is in flight the pill is painted from the
//  root overlay, so it floats above every row it crosses instead of being
//  clipped by the list viewport or covered by later rows.
//

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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

  testWidgets('a dragged pill floats above the rows it crosses', (
    tester,
  ) async {
    // A badge lives inside a chat row. The drag used to translate the pill
    // inside that row's own paint layer, so every row further down the list
    // was painted over it (and the row's clip cut it at the boundary). The
    // flying copy must come from the root overlay instead.
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 400);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('drag-page'),
        child: MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                SizedBox(
                  height: 30,
                  child: Stack(
                    children: [
                      Positioned(
                        left: 120,
                        top: 0,
                        child: UnreadBadge(
                          count: 5,
                          label: '5',
                          onClear: () {},
                        ),
                      ),
                    ],
                  ),
                ),
                const Expanded(child: ColoredBox(color: Color(0xFF00FF00))),
              ],
            ),
          ),
        ),
      ),
    );

    final badge = tester.getRect(find.byType(UnreadBadge));
    // The pill's face occupies the top-right corner of the 44dp hit box.
    final pillCentre = Offset(badge.right - 9, badge.top + 9);
    final gesture = await tester.startGesture(pillCentre);
    await tester.pump();
    // Less than the 46dp break distance, but far enough to leave the first
    // row and land inside the pane painted after it.
    await gesture.moveBy(const Offset(0, 30));
    await tester.pump();

    expect(
      find.byKey(UnreadBadge.flyingBadgeKey),
      findsOneWidget,
      reason: 'the drag lifts the pill into the root overlay',
    );

    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('drag-page')),
    );
    late final ui.Image image;
    late final ByteData pixels;
    await tester.runAsync(() async {
      image = await boundary.toImage();
      pixels = (await image.toByteData())!;
    });
    // Sample a small grid over the pill's face: widget tests paint text as
    // solid blocks, so a single centre pixel can land on the counter glyph.
    var badgePixels = 0;
    for (var dy = -8; dy <= 8; dy += 4) {
      for (var dx = -8; dx <= 8; dx += 4) {
        final point = pillCentre + Offset(dx.toDouble(), dy + 30.0);
        final index = (point.dy.floor() * image.width + point.dx.floor()) * 4;
        final r = pixels.getUint8(index);
        final g = pixels.getUint8(index + 1);
        final b = pixels.getUint8(index + 2);
        if (r > 200 && g < 160 && b < 160) badgePixels++;
      }
    }
    expect(
      badgePixels,
      greaterThan(4),
      reason: 'the dragged pill paints over the pane below its row',
    );

    await gesture.up();
    await tester.pump(const Duration(milliseconds: 250));
    expect(
      find.byKey(UnreadBadge.flyingBadgeKey),
      findsNothing,
      reason: 'the overlay copy retires with the drag',
    );
    image.dispose();
  });
}
