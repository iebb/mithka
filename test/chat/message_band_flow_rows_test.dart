//
//  message_band_flow_rows_test.dart
//
//  The band's one rule: the reactions share the clock's line only when the
//  whole set fits beside it. A partial fit — one pill beside the clock, the
//  rest below — is what the greedy line filling used to produce, and it reads
//  as a misalignment.
//

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/messages/message_band_flow.dart';

Widget _box(String key, double width, double height) => SizedBox(
  key: ValueKey(key),
  width: width,
  height: height,
  child: const ColoredBox(color: Color(0xFF2196F3)),
);

Future<void> _pumpBand(
  WidgetTester tester, {
  required double width,
  required int chips,
  double chipWidth = 40,
}) async {
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: width,
          child: MessageBandFlow(
            marks: _box('marks', 60, 14),
            chips: [
              for (var i = 0; i < chips; i++) _box('chip$i', chipWidth, 12),
            ],
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('a set that fits shares the clock line', (tester) async {
    // 3 × 40 + 2 × 4 = 128; the marks leave 200 − 60 − 4 = 136.
    await _pumpBand(tester, width: 200, chips: 3);

    final marks = tester.getRect(find.byKey(const ValueKey('marks')));
    expect(marks.right, 200, reason: 'the marks close on the band right edge');
    for (var i = 0; i < 3; i++) {
      final chip = tester.getRect(find.byKey(ValueKey('chip$i')));
      expect(
        chip.top,
        marks.top,
        reason: 'chip $i shares the marks row when the whole set fits',
      );
      expect(chip.bottom, lessThanOrEqualTo(marks.bottom + 0.01));
    }
  });

  testWidgets('a set that does not fit takes a row of its own', (tester) async {
    // The same 128 needs 136, so at 180 the room is 116: not even the first
    // pill may sit beside the clock — the whole set starts the next row.
    await _pumpBand(tester, width: 180, chips: 3);

    final marks = tester.getRect(find.byKey(const ValueKey('marks')));
    expect(marks.right, 180);
    for (var i = 0; i < 3; i++) {
      final chip = tester.getRect(find.byKey(ValueKey('chip$i')));
      expect(
        chip.top,
        greaterThanOrEqualTo(marks.bottom + 4 - 0.01),
        reason: 'chip $i starts below the marks row, never beside it',
      );
    }
    final first = tester.getRect(find.byKey(const ValueKey('chip0')));
    final second = tester.getRect(find.byKey(const ValueKey('chip1')));
    expect(second.top, first.top, reason: 'the set stays on one row');
    expect(first.left, 0, reason: 'the wrapped row starts at the leading edge');
  });

  testWidgets('a wrapped set still wraps inside its own row', (tester) async {
    // 6 × 40 + 5 × 4 = 260 on a 180 band: the set cannot share the clock's
    // line, and it cannot fit on one row either.
    await _pumpBand(tester, width: 180, chips: 6);

    final marks = tester.getRect(find.byKey(const ValueKey('marks')));
    final tops = [
      for (var i = 0; i < 6; i++)
        tester.getRect(find.byKey(ValueKey('chip$i'))),
    ];
    expect(tops.first.top, greaterThanOrEqualTo(marks.bottom + 4 - 0.01));
    // Four fit per row at 180 (4 × 40 + 3 × 4 = 172), so the fifth wraps.
    expect(tops[3].top, tops[0].top);
    expect(tops[4].top, greaterThan(tops[3].top));
    expect(tops[4].left, 0);
  });

  testWidgets('marks wider than the band start at its leading edge', (
    tester,
  ) async {
    await _pumpBand(tester, width: 50, chips: 2);

    final marks = tester.getRect(find.byKey(const ValueKey('marks')));
    expect(marks.left, 0);
    expect(marks.right, greaterThan(50));
    final chip = tester.getRect(find.byKey(const ValueKey('chip0')));
    expect(chip.top, greaterThanOrEqualTo(marks.bottom + 4 - 0.01));
    expect(chip.left, 0);
  });
}
