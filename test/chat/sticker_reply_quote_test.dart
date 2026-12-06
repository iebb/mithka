//
//  sticker_reply_quote_test.dart
//
//  A sticker that answers another message must show WHICH message it answers.
//  The reference client draws the reply panel above the sticker's empty bubble; the
//  fork used to skip the quote for every background-less sticker, so the
//  reply was invisible. The quote keeps a readable floor width instead of
//  shrinking to the sticker's 120pt side.
//

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/messages/message_bubble.dart';
import 'package:mithka/chat/stickers/custom_emoji.dart';
import 'package:mithka/components/photo_avatar.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late StreamController<Map<String, dynamic>> updates;
  late Directory scratch;
  late String stickerPath;

  setUpAll(() {
    // A real local file keeps TDImage's resolver synchronous: a bare file id
    // parks a three-minute download waiter that flutter_test reports as a
    // pending timer.
    scratch = Directory.systemTemp.createTempSync('sticker_reply_quote');
    stickerPath = '${scratch.path}/sticker.png';
    File(stickerPath).writeAsBytesSync(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk'
        'YAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
      ),
    );
    updates = StreamController<Map<String, dynamic>>.broadcast();
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 1,
        accountUserId: 1,
        query: (request) async => <String, dynamic>{'@type': 'ok'},
        send: (_) async {},
        updates: updates.stream,
      ),
    );
  });

  tearDownAll(() {
    updates.close();
    scratch.deleteSync(recursive: true);
  });

  Future<void> pumpSticker(
    WidgetTester tester, {
    required bool withReply,
    bool alwaysShowTime = false,
  }) async {
    SharedPreferences.setMockInitialValues({
      'alwaysShowMessageTime': alwaysShowTime,
    });
    final theme = ThemeController(await SharedPreferences.getInstance());
    addTearDown(theme.dispose);
    tester.view
      ..physicalSize = const Size(1260, 2736)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final message =
        ChatMessage(
            id: 77,
            isOutgoing: false,
            text: '',
            date: 10,
            contentType: 'messageSticker',
            stickerFileId: 500,
            image: TdFileRef(id: 500, localPath: stickerPath),
            replyToMessageId: withReply ? 12 : null,
            replyToDate: withReply ? 9 : null,
            replyToSenderBackgroundEmojiId: withReply ? 700 : 0,
          )
          ..replyToSender = withReply ? 'Ada' : null
          ..replyToPreview = withReply ? 'the message being answered' : null;
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
        child: MaterialApp(
          home: Scaffold(
            body: MessageBubble(
              message: message,
              peerTitle: 'Ada',
              isGroup: false,
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('a replying sticker shows the reply quote above it', (
    tester,
  ) async {
    await pumpSticker(tester, withReply: true);

    final quote = find.byKey(const ValueKey('messageReplyQuote'));
    expect(quote, findsOneWidget);
    // The quoted message's text is really rendered inside the panel.
    expect(
      find.descendant(
        of: quote,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is RichText &&
              widget.text.toPlainText().contains('the message being answered'),
        ),
      ),
      findsOneWidget,
    );

    // The quote hangs above the sticker, not beside or below it.
    final quoteRect = tester.getRect(quote);
    final stickerRect = tester.getRect(find.byType(TDImage).first);
    expect(quoteRect.bottom, lessThanOrEqualTo(stickerRect.top));

    // A 120pt sticker would make a 120pt quote unreadable; the marker keeps its
    // readable floor. It is a thin rule + author/preview, not the filled reply
    // card, and it may hang past a narrow sticker — the band is the part that
    // must stay on the artwork.
    expect(
      quoteRect.width,
      moreOrLessEquals(150, epsilon: 1),
      reason: 'the reply marker keeps its readable floor width',
    );
    expect(quoteRect.width, greaterThan(stickerRect.width));
    // The sticker marker carries the same reply-header emoji scatter as the
    // filled quote panel: seven glyphs for a plain reply, clipped to the
    // panel and never changing its size.
    final watermark = find.byKey(
      const ValueKey('messageReplySenderEmojiStatus'),
    );
    expect(watermark, findsOneWidget);
    // The scatter fills the panel's interior: the 3dp rule is the border of
    // the Container, so the Stack it draws in is three points narrower.
    final watermarkSize = tester.getSize(watermark);
    expect(watermarkSize.height, quoteRect.height);
    expect(watermarkSize.width, quoteRect.width - 3);
    expect(
      find.descendant(of: watermark, matching: find.byType(CustomEmojiView)),
      findsNWidgets(7),
    );
    expect(
      find.byKey(const ValueKey('messageReplyStickerAuthor')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('messageReplyNavigateUpIcon')),
      findsNothing,
    );

    // Over an arbitrary sticker a translucent accent wash is not enough. The
    // marker must carry its own OPAQUE plate (the service plate) and the
    // reference client's sticker ink, so white-on-sticker and bright-photo
    // cases stay readable.
    final panel = tester.widget<Container>(quote);
    final decoration = panel.decoration! as BoxDecoration;
    expect(decoration.color!.a, 1.0, reason: 'the plate is opaque');
    expect(decoration.color, AppColors.light.bubbleIncoming);
    final author = tester.widget<RichText>(
      find.descendant(
        of: find.byKey(const ValueKey('messageReplyStickerAuthor')),
        matching: find.byType(RichText),
      ),
    );
    expect(author.text.style?.color, AppColors.light.linkBlue);
  });

  testWidgets('a replying sticker closes its outside clock on the artwork', (
    tester,
  ) async {
    await pumpSticker(tester, withReply: true, alwaysShowTime: true);

    final quoteRect = tester.getRect(
      find.byKey(const ValueKey('messageReplyQuote')),
    );
    final stickerRect = tester.getRect(find.byType(TDImage).first);
    final clock = find.byKey(const ValueKey('messageTappedTimestamp'));
    expect(clock, findsOneWidget, reason: 'the band carries the outside clock');
    final clockRect = tester.getRect(clock);

    // The marker is wider than the sticker, so the block is too. The clock
    // must still close on the PICTURE's right edge rather than the marker's.
    expect(
      clockRect.right,
      moreOrLessEquals(stickerRect.right, epsilon: 1),
      reason: 'the outside clock hangs under the sticker, not the reply marker',
    );
    expect(
      clockRect.right,
      lessThan(quoteRect.right - 1),
      reason: 'the clock did not stretch to the marker above the sticker',
    );
    expect(clockRect.top, greaterThan(stickerRect.bottom));
  });

  testWidgets('a sticker without a reply reserves no quote', (tester) async {
    await pumpSticker(tester, withReply: false);
    expect(find.byKey(const ValueKey('messageReplyQuote')), findsNothing);
  });
}
