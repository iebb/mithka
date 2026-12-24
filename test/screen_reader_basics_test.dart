import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/app/chat_pane.dart';
import 'package:mithka/app/scaled_app_view.dart';
import 'package:mithka/components/toast.dart';

void main() {
  testWidgets('a chat pane leaves the list beside it to screen readers', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: Row(
          children: [
            const SizedBox(width: 200, child: Text('Chat list')),
            Expanded(
              child: ChatPane(
                controller: ChatPaneController(),
                child: const Text('Open chat'),
              ),
            ),
          ],
        ),
      ),
    );
    expect(find.semantics.byLabel('Open chat'), findsOne);
    expect(find.semantics.byLabel('Chat list'), findsOne);
    handle.dispose();
  });

  testWidgets('the reduced motion setting of iOS turns animations off', (
    tester,
  ) async {
    late bool still;
    Widget app() => MaterialApp(
      home: ScaledAppView(
        textScale: 1,
        interfaceScale: 1,
        child: Builder(
          builder: (context) {
            still = MediaQuery.disableAnimationsOf(context);
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pumpWidget(app());
    expect(still, isFalse);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(reduceMotion: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pump();
    expect(still, isTrue);
  });

  test('a longer toast stays longer, in any script', () {
    const least = Duration(milliseconds: 1400);
    expect(toastReadingTime('Copied', least), least);
    final sentence = toastReadingTime('x' * 60, least);
    expect(sentence, greaterThan(least));
    expect(toastReadingTime('字' * 30, least), sentence);
    expect(toastReadingTime('x' * 900, least).inSeconds, lessThanOrEqualTo(6));
  });
}
