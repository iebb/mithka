//
//  pangu_apostrophe_test.dart
//
//  A CJK-first font draws U+2019 as a full-width quote, so "don’t" looked like
//  "don’ t" in every font the appearance list offers. Latin words get an ASCII
//  apostrophe for display; Chinese quotes and protected runs are untouched.
//

import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/messages/pangu_spacing.dart';
import 'package:mithka/tdlib/td_models.dart';

void main() {
  test('a curly apostrophe inside a Latin word becomes ASCII', () {
    expect(
      PanguSpacing.normalizeApostrophes('Don’t miss out, haven’t you?'),
      "Don't miss out, haven't you?",
    );
  });

  test('the full-width and modifier forms close up too', () {
    expect(PanguSpacing.normalizeApostrophes('rock＇n＇roll'), "rock'n'roll");
    expect(PanguSpacing.normalizeApostrophes('OʼNeill'), "O'Neill");
  });

  test('Chinese quotes and edge punctuation stay as written', () {
    expect(PanguSpacing.normalizeApostrophes('他说‘你好’，然后走了'), '他说‘你好’，然后走了');
    expect(PanguSpacing.normalizeApostrophes('’quoted’'), '’quoted’');
  });

  test('a protected code run keeps its typographic apostrophe', () {
    const text = 'run don’t now';
    final display = PanguSpacing.display(text, [
      const MessageTextEntity(offset: 4, length: 6, type: 'textEntityTypeCode'),
    ]);
    expect(display.text, contains('don’t'));
  });
}
