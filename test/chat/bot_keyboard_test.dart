import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/bot_keyboard.dart';
import 'package:mithka/tdlib/td_models.dart';

Map<String, dynamic> _raw(
  Map<String, dynamic>? markup, {
  Map<String, dynamic>? content,
}) => {
  '@type': 'message',
  'id': 1,
  'chat_id': 5,
  'date': 1,
  'content':
      content ??
      {
        '@type': 'messageText',
        'text': {'@type': 'formattedText', 'text': 'Pick one'},
      },
  'reply_markup': markup,
};

const _keys = {
  '@type': 'replyMarkupShowKeyboard',
  'one_time': true,
  'rows': [
    [
      {
        '@type': 'keyboardButton',
        'text': 'Yes',
        'type': {'@type': 'keyboardButtonTypeText'},
      },
    ],
  ],
};

void main() {
  test('keys for the composer are not buttons of the message', () {
    final raw = _raw(_keys);
    final message = TDParse.message(raw)!;
    expect(message.buttonRows, isEmpty);
    final keyboard = BotKeyboard.parse(raw, message)!;
    expect(keyboard.rows.single.single.text, 'Yes');
    expect(keyboard.isOneTime, isTrue);
  });

  test('a bot can ask for a reply without any keys', () {
    final raw = _raw({'@type': 'replyMarkupForceReply'});
    final keyboard = BotKeyboard.parse(raw, TDParse.message(raw)!)!;
    expect(keyboard.asksForReply, isTrue);
    expect(keyboard.rows, isEmpty);
    final plain = _raw(null);
    expect(BotKeyboard.parse(plain, TDParse.message(plain)!), isNull);
  });

  test('an unpaid bill always has a button to pay it', () {
    Map<String, dynamic> bill(int receipt) => {
      '@type': 'messageInvoice',
      'currency': 'USD',
      'total_amount': 1950,
      'receipt_message_id': receipt,
    };
    final open = TDParse.message(_raw(null, content: bill(0)))!;
    expect(open.buttonRows.single.single.isBuy, isTrue);
    final paid = TDParse.message(_raw(null, content: bill(7)))!;
    expect(paid.buttonRows.single.single.isBuy, isFalse);
  });
}
