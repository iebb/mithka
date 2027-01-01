import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/chat_view_model.dart';
import 'package:mithka/chat/instant_view/instant_view_models.dart';
import 'package:mithka/components/natural_layout_builder.dart';
import 'package:mithka/tdlib/td_models.dart';

void main() {
  test(
    'votes, ticks and moved locations are read again, plain text is not',
    () {
      bool rereads(String type, {String? shown}) =>
          mediaContentUpdateNeedsRefresh(
            contentType: type,
            isSending: false,
            shownType: shown ?? type,
          );
      for (final type in [
        'messagePoll',
        'messageChecklist',
        'messageLiveLocation',
        'messagePaidMedia',
        'messageInvoice',
      ]) {
        expect(rereads(type), isTrue, reason: type);
      }
      expect(rereads('messageText'), isFalse);
      expect(rereads('messageText', shown: 'messageAnimatedEmoji'), isTrue);
    },
  );

  test('a live location has a place and an end', () {
    Map<String, dynamic> live(int left, int period) => {
      '@type': 'messageLiveLocation',
      'location': {
        '@type': 'liveLocation',
        'location': {'@type': 'location', 'latitude': 35.5, 'longitude': 139.5},
        'live_period': period,
      },
      'expires_in': left,
    };
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final moving = TDParse.locationAttachment(live(600, 900))!;
    expect(moving.latitude, 35.5);
    expect(moving.liveUntil, closeTo(now + 600, 2));
    expect(TDParse.locationAttachment(live(9, 0x7FFFFFFF))!.liveUntil, 0);
    expect(
      TDParse.locationAttachment(live(0, 0x7FFFFFFF))!.liveUntil,
      closeTo(now, 2),
    );
  });

  test('a paid reaction is not taken for an emoji', () {
    final reaction = TDParse.reactionsFrom({
      'interaction_info': {
        'reactions': {
          'reactions': [
            {
              'type': {'@type': 'reactionTypePaid'},
              'total_count': 12,
              'is_chosen': false,
            },
          ],
        },
      },
    }).single;
    expect(reaction.isPaid, isTrue);
    expect(reaction.type, {'@type': 'reactionTypePaid'});
  });

  test('an article button has formatted text', () {
    final button = parseIvButton({
      '@type': 'inlineButton',
      'text': {'@type': 'richTextPlain', 'text': 'Open the map'},
      'type': {
        '@type': 'inlineKeyboardButtonTypeUrl',
        'url': 'https://example.com',
      },
    });
    expect(button.text, 'Open the map');
    expect(button.isActionable, isTrue);
  });

  testWidgets('content that builds from its size can sit above a comment row', (
    tester,
  ) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: IntrinsicWidth(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                NaturalLayoutBuilder(
                  height: 22,
                  builder: (_, box) =>
                      SizedBox(key: const Key('body'), width: box.maxWidth),
                ),
                const SizedBox(width: 180, height: 40),
              ],
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byKey(const Key('body'))).width, 180);
  });
}
