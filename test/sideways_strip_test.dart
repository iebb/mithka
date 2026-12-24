import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/components/strip_arrows.dart';
import 'package:mithka/theme/app_motion.dart';

void main() {
  Widget strip(ScrollController controller) => SizedBox(
    height: 40,
    child: StripArrows(
      color: Colors.white,
      child: ListView.builder(
        controller: controller,
        scrollDirection: Axis.horizontal,
        itemCount: 40,
        itemBuilder: (_, index) => SizedBox(width: 60, child: Text('$index')),
      ),
    ),
  );

  Future<void> wheel(WidgetTester tester, Offset at, double dy) async {
    final mouse = TestPointer(1, PointerDeviceKind.mouse)..hover(at);
    await tester.sendEventToBinding(mouse.scroll(Offset(0, dy)));
    await tester.pumpAndSettle();
  }

  testWidgets('a mouse reaches the end of a sideways strip', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        scrollBehavior: const AppScrollBehavior(),
        home: Scaffold(body: strip(controller)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Previous'), findsNothing);

    await wheel(tester, const Offset(200, 20), 120);
    expect(controller.offset, 120);
    expect(find.bySemanticsLabel('Previous'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Next'));
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(120));

    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Next'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('the wheel still scrolls the page around a strip', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final controller = ScrollController();
    final page = ScrollController();
    addTearDown(controller.dispose);
    addTearDown(page.dispose);
    await tester.pumpWidget(
      MaterialApp(
        scrollBehavior: const AppScrollBehavior(),
        home: Scaffold(
          body: ListView(
            controller: page,
            children: [strip(controller), const SizedBox(height: 2000)],
          ),
        ),
      ),
    );
    await wheel(tester, const Offset(200, 20), 30);
    expect((controller.offset, page.offset), (0, 30));
    debugDefaultTargetPlatformOverride = null;
  });
}
