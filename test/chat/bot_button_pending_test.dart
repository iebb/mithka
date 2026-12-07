//
//  bot_button_pending_test.dart
//
//  A callback keyboard button waits on the bot's answer (`getCallbackQueryAnswer`
//  is a server round trip). While it waits the button dims its label and runs a
//  hairline comet along its bottom edge, refuses a second tap, and keeps the
//  indicator up for a minimum beat so a fast answer does not flash it.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/messages/bot_button_pending.dart';

Widget _host({required Widget child}) => MaterialApp(
  home: Scaffold(body: Center(child: child)),
);

Finder _rail() => find.byWidgetPredicate(
  (widget) =>
      widget is CustomPaint &&
      widget.painter.runtimeType.toString() == '_PendingRailPainter',
);

double _labelOpacity(WidgetTester tester) {
  final opacity = tester.widget<AnimatedOpacity>(
    find.byType(AnimatedOpacity).first,
  );
  return opacity.opacity;
}

void main() {
  testWidgets('a callback button shows the rail until the answer lands', (
    tester,
  ) async {
    final answer = Completer<void>();
    var taps = 0;
    await tester.pumpWidget(
      _host(
        child: BotAnswerPendingButton(
          height: 36,
          borderRadius: 8,
          background: const Color(0xFFEFEFEF),
          foreground: const Color(0xFF3388FF),
          border: const Color(0xFFDDDDDD),
          awaitsAnswer: true,
          onTap: () {
            taps++;
            return answer.future;
          },
          child: const Text('Confirm'),
        ),
      ),
    );
    expect(_rail(), findsNothing);
    expect(_labelOpacity(tester), 1);

    await tester.tap(find.text('Confirm'));
    await tester.pump();
    expect(_rail(), findsOneWidget);
    expect(_labelOpacity(tester), 0.45);

    // A second tap while the first answer travels must not send it again.
    await tester.tap(find.text('Confirm'));
    await tester.pump();
    expect(taps, 1);

    answer.complete();
    await tester.pump();
    // The minimum beat keeps the indicator from flashing for one frame.
    expect(_rail(), findsOneWidget);
    await tester.pump(botButtonPendingMinimum);
    await tester.pump();
    expect(_rail(), findsNothing);
    expect(_labelOpacity(tester), 1);
  });

  testWidgets('a local button never shows the rail', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      _host(
        child: BotAnswerPendingButton(
          height: 36,
          borderRadius: 8,
          background: const Color(0xFFEFEFEF),
          foreground: const Color(0xFF3388FF),
          border: const Color(0xFFDDDDDD),
          onTap: () async {
            taps++;
          },
          child: const Text('Open'),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pump();
    expect(taps, 1);
    expect(_rail(), findsNothing);
  });

  testWidgets('the rail is inert once the button is gone', (tester) async {
    final answer = Completer<void>();
    await tester.pumpWidget(
      _host(
        child: BotAnswerPendingButton(
          height: 36,
          borderRadius: 8,
          background: const Color(0xFFEFEFEF),
          foreground: const Color(0xFF3388FF),
          border: const Color(0xFFDDDDDD),
          awaitsAnswer: true,
          onTap: () => answer.future,
          child: const Text('Retry'),
        ),
      ),
    );
    await tester.tap(find.text('Retry'));
    await tester.pump();
    // The keyboard is replaced while the answer is still in flight.
    await tester.pumpWidget(_host(child: const SizedBox.shrink()));
    answer.complete();
    await tester.pump(botButtonPendingMinimum);
    expect(tester.takeException(), isNull);
  });
}
