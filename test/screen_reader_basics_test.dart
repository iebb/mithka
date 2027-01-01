import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/app/chat_pane.dart';
import 'package:mithka/app/scaled_app_view.dart';
import 'package:mithka/components/app_interactive_surface.dart';
import 'package:mithka/components/connection_notice.dart';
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

  testWidgets('a button inside a row is told apart from the row', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: AppInteractiveSurface(
          onTap: () {},
          child: Row(
            children: [
              const Text('student.c'),
              AppInteractiveSurface(
                semanticLabel: 'Download',
                onTap: () {},
                child: const SizedBox.square(dimension: 40),
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.semantics.byLabel('student.c'), findsOne);
    expect(find.semantics.byLabel('Download'), findsOne);
    handle.dispose();
  });

  test('a missing network is told apart from a slow one', () {
    expect(connectionProblemFor(null), isNull);
    expect(connectionProblemFor('connectionStateReady'), isNull);
    expect(
      connectionProblemFor('connectionStateReady', hasAddress: false),
      isNull,
    );
    expect(
      connectionProblemFor('connectionStateConnecting'),
      ConnectionProblem.connecting,
    );
    expect(
      connectionProblemFor('connectionStateConnecting', hasAddress: false),
      ConnectionProblem.offline,
    );
    expect(
      connectionProblemFor('connectionStateWaitingForNetwork'),
      ConnectionProblem.offline,
    );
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
