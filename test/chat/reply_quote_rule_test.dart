//
//  reply_quote_rule_test.dart
//
//  A collectible accent's extra colours belong in the reply rule: a 3dp bar
//  of drifting 45-degree stripes, not a gradient behind the text or a
//  gradient name. Geometry follows the reference implementation
//  (ReplyMessageLine + draw_reply_line_pattern).
//

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/messages/reply_quote_rule.dart';

void main() {
  test('a tile is 6.33dp of the first colour plus 6.33dp per extra colour', () {
    expect(ReplyQuoteRulePainter.periodFor(2), closeTo(12.66, 0.001));
    expect(ReplyQuoteRulePainter.periodFor(3), closeTo(18.99, 0.001));

    final two = ReplyQuoteRulePainter.bands(const [
      Color(0xFFCC5049),
      Color(0xFF368AD1),
    ]);
    expect(two.map((band) => band.$1).toList(), [
      closeTo(6.33, 0.001),
      closeTo(6.33, 0.001),
    ]);

    final three = ReplyQuoteRulePainter.bands(const [
      Color(0xFFCC5049),
      Color(0xFF368AD1),
      Color(0xFF955CDB),
    ]);
    expect(three.map((band) => band.$1).toList(), [
      closeTo(6.33, 0.001),
      closeTo(6.33, 0.001),
      closeTo(6.33, 0.001),
    ]);
  });

  test('one colour is a flat rule', () {
    final bands = ReplyQuoteRulePainter.bands(const [Color(0xFFCC5049)]);
    expect(bands, hasLength(1));
    expect(bands.single.$2, const Color(0xFFCC5049));
  });

  testWidgets('two colours paint stripes that stand still when idle', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 3,
              height: 60,
              child: ReplyQuoteRule(
                colors: [Color(0xFFCC5049), Color(0xFF368AD1)],
              ),
            ),
          ),
        ),
      ),
    );
    // A resting rule must settle: no ticker, so the phase never moves.
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final idle = tester.widget<CustomPaint>(
      find.descendant(
        of: find.byType(ReplyQuoteRule),
        matching: find.byType(CustomPaint),
      ),
    );
    expect((idle.painter! as ReplyQuoteRulePainter).scroll, 0);
    await tester.pump(const Duration(milliseconds: 200));
    final still = tester.widget<CustomPaint>(
      find.descendant(
        of: find.byType(ReplyQuoteRule),
        matching: find.byType(CustomPaint),
      ),
    );
    expect((still.painter! as ReplyQuoteRulePainter).scroll, 0);
  });

  testWidgets('two colours march only while the message is sending', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 3,
              height: 60,
              child: ReplyQuoteRule(
                colors: [Color(0xFFCC5049), Color(0xFF368AD1)],
                loading: true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.takeException(), isNull);
    final paint = tester.widget<CustomPaint>(
      find.descendant(
        of: find.byType(ReplyQuoteRule),
        matching: find.byType(CustomPaint),
      ),
    );
    expect(paint.painter, isA<ReplyQuoteRulePainter>());
    // The controller keeps animating: a later frame carries a new phase.
    final first = (paint.painter! as ReplyQuoteRulePainter).scroll;
    await tester.pump(const Duration(milliseconds: 100));
    final next =
        tester
                .widget<CustomPaint>(
                  find.descendant(
                    of: find.byType(ReplyQuoteRule),
                    matching: find.byType(CustomPaint),
                  ),
                )
                .painter!
            as ReplyQuoteRulePainter;
    expect(next.scroll, isNot(first));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('an outgoing rule starts 3dp down the tile', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 3,
              height: 60,
              child: ReplyQuoteRule(
                colors: [Color(0xFFCC5049), Color(0xFF368AD1)],
                reversed: true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final paint = tester.widget<CustomPaint>(
      find.descendant(
        of: find.byType(ReplyQuoteRule),
        matching: find.byType(CustomPaint),
      ),
    );
    expect(
      (paint.painter! as ReplyQuoteRulePainter).baseDp,
      ReplyQuoteRulePainter.reversedOffset,
    );
  });

  testWidgets('a single colour never starts a ticker', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 3,
              height: 60,
              child: ReplyQuoteRule(colors: [Color(0xFFCC5049)]),
            ),
          ),
        ),
      ),
    );
    // pumpAndSettle would hang on a repeating controller; it must settle.
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
