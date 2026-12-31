import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/mini_apps/payment_receipt.dart';
import 'package:mithka/chat/pending_bot_reply.dart';
import 'package:mithka/tdlib/td_models.dart';

Map<String, dynamic> _piece(String text, {bool stays = false}) => {
  '@type': 'updatePendingMessage',
  'chat_id': 5,
  'forum_topic_id': 0,
  'draft_id': '77',
  'can_stop': true,
  'keep_on_stop': stays,
  'content': {
    '@type': 'messageText',
    'text': {'@type': 'formattedText', 'text': text},
  },
};

void main() {
  test('a reply being written is never taken for a real message', () {
    final reply = PendingBotReply.parse(_piece('Hi'), botUserId: 5, date: 1)!;
    expect(reply.message.id, isNegative);
    expect(reply.message.text, 'Hi');
    expect(reply.message.senderId, 5);
    final empty = PendingBotReply.parse(_piece(''), botUserId: 5, date: 1)!;
    expect(empty.message.text, isNotEmpty);
  });

  testWidgets('a reply without news goes after the time Telegram set', (
    tester,
  ) async {
    final controller = PendingBotReplyController()..period = 10;
    addTearDown(controller.dispose);
    controller.show(
      PendingBotReply.parse(_piece('Hi'), botUserId: 5, date: 1)!,
    );
    await tester.pump(const Duration(seconds: 9));
    controller.show(
      PendingBotReply.parse(_piece('Hi there'), botUserId: 5, date: 1)!,
    );
    await tester.pump(const Duration(seconds: 9));
    expect(controller.value?.message.text, 'Hi there');
    await tester.pump(const Duration(seconds: 2));
    expect(controller.value, isNull);
  });

  test('a paid bill shows its receipt instead of asking for money', () {
    final bill = TDParse.message({
      '@type': 'message',
      'id': 1,
      'chat_id': 5,
      'date': 1,
      'content': {
        '@type': 'messageInvoice',
        'currency': 'USD',
        'total_amount': 1950,
        'receipt_message_id': 7,
      },
      'reply_markup': {
        '@type': 'replyMarkupInlineKeyboard',
        'rows': [
          [
            {
              '@type': 'inlineKeyboardButton',
              'text': 'Pay',
              'type': {'@type': 'inlineKeyboardButtonTypeBuy'},
            },
          ],
        ],
      },
    })!;
    final button = bill.buttonRows.single.single;
    expect(button.isBuy, isFalse);
    expect(button.receiptMessageId, 7);
  });

  test('the receipt adds up goods, shipping and tip', () {
    final details = paymentReceiptDetails({
      'type': {
        '@type': 'paymentReceiptTypeRegular',
        'tip_amount': 100,
        'invoice': {
          'currency': 'USD',
          'price_parts': [
            {'label': 'Coffee', 'amount': 1450},
            {'label': 'Discount', 'amount': -200},
          ],
        },
        'shipping_option': {
          'title': 'Post',
          'price_parts': [
            {'label': 'Post', 'amount': 500},
          ],
        },
      },
    });
    expect(details.last.value, contains('18.50'));
  });
}
