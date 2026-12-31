import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/mini_apps/telegram_invoice_checkout_view.dart';

void main() {
  test('a card expiry date can be typed without a slash key', () {
    String typed(String text) => const CardExpiryFormatter()
        .formatEditUpdate(TextEditingValue.empty, TextEditingValue(text: text))
        .text;

    expect(typed('1'), '1');
    expect(typed('12'), '12');
    expect(typed('123'), '12/3');
    expect(typed('1230'), '12/30');
    expect(typed('12/30'), '12/30');
    expect(typed('3/30'), '03/30');
    expect(typed('12/2030'), '12/30');
    // Deleting back over the slash leaves the month.
    expect(typed('12/'), '12');
  });
}
