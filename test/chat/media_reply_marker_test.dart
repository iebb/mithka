//
//  media_reply_marker_test.dart
//
//  A photo, video or GIF that answers another message keeps the filled media
//  bubble, and the reply marker inside it spans the picture exactly: a reply
//  panel narrower (or wider) than the media read as a separate card. A sticker
//  keeps its own treatment (marker above the sticker, no bubble).
//

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/messages/message_bubble.dart';
import 'package:mithka/chat/messages/stretchable_message_bubble_background.dart';
import 'package:mithka/components/photo_avatar.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late StreamController<Map<String, dynamic>> updates;
  late Directory scratch;
  late String photoPath;

  setUpAll(() {
    // A real local file keeps TDImage's resolver synchronous: a bare file id
    // parks a download waiter that flutter_test reports as a pending timer.
    scratch = Directory.systemTemp.createTempSync('media_reply_marker');
    photoPath = '${scratch.path}/photo.png';
    File(photoPath).writeAsBytesSync(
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

  Future<void> pumpBubble(
    WidgetTester tester,
    ChatMessage message, {
    bool groupCaptions = true,
  }) async {
    SharedPreferences.setMockInitialValues({
      'groupImageMessages': groupCaptions,
    });
    final theme = ThemeController(await SharedPreferences.getInstance());
    addTearDown(theme.dispose);
    tester.view
      ..physicalSize = const Size(1260, 2736)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
        child: MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                MessageBubble(
                  message: message,
                  peerTitle: 'Ada',
                  isGroup: false,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }

  ChatMessage photo({required String text}) =>
      ChatMessage(
          id: 61,
          isOutgoing: false,
          text: text,
          date: 10,
          contentType: 'messagePhoto',
          image: TdFileRef(id: 61, localPath: photoPath),
          imageWidth: 800,
          imageHeight: 600,
          replyToMessageId: 12,
          replyToDate: 9,
        )
        ..replyToSender = 'Ada'
        ..replyToPreview = 'the message being answered';

  testWidgets('a caption-less photo reply keeps the marker inside the bubble', (
    tester,
  ) async {
    await pumpBubble(tester, photo(text: ''));

    final bubble = find.byKey(const ValueKey('messageRepliedMedia-61'));
    expect(bubble, findsOneWidget);
    final quote = find.byKey(const ValueKey('messageReplyQuote'));
    expect(quote, findsOneWidget);
    expect(find.descendant(of: bubble, matching: quote), findsOneWidget);
    expect(
      find.ancestor(
        of: quote,
        matching: find.byType(StretchableMessageBubbleBackground),
      ),
      findsOneWidget,
      reason: 'the reply marker lives in the media bubble',
    );

    // The quoted line is really rendered inside the marker.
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

    // The marker shares the bubble's 6dp content inset.
    final media = find.byKey(const ValueKey('messageMediaClip-61'));
    expect(media, findsOneWidget);
    final quoteRect = tester.getRect(quote);
    final mediaRect = tester.getRect(media);
    expect(
      quoteRect.width,
      moreOrLessEquals(mediaRect.width - 12),
      reason: 'the marker keeps the bubble content inset on both sides',
    );
    expect(quoteRect.left, moreOrLessEquals(mediaRect.left + 6));
    expect(quoteRect.right, moreOrLessEquals(mediaRect.right - 6));
    expect(quoteRect.top, lessThan(mediaRect.top));
    expect(quoteRect.bottom, lessThanOrEqualTo(mediaRect.top));

    expect(tester.takeException(), isNull);
  });

  testWidgets('a captioned photo reply keeps the filled bubble', (
    tester,
  ) async {
    // Captions grouped onto the picture take the other branch; disabling the
    // grouping exercises the same branch this fix touches, where a caption
    // still needs the bubble that holds the marker.
    await pumpBubble(tester, photo(text: 'a caption'), groupCaptions: false);

    final bubble = find.byKey(const ValueKey('messageRepliedMedia-61'));
    expect(bubble, findsOneWidget);
    final quote = find.byKey(const ValueKey('messageReplyQuote'));
    expect(quote, findsOneWidget);
    expect(find.descendant(of: bubble, matching: quote), findsOneWidget);
    expect(
      find.ancestor(
        of: quote,
        matching: find.byType(StretchableMessageBubbleBackground),
      ),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is RichText &&
            widget.text.toPlainText().contains('a caption'),
      ),
      findsOneWidget,
    );
    final media = find.byKey(const ValueKey('messageMediaClip-61'));
    final quoteRect = tester.getRect(quote);
    final mediaRect = tester.getRect(media);
    expect(quoteRect.width, moreOrLessEquals(mediaRect.width - 12));
    expect(quoteRect.left, moreOrLessEquals(mediaRect.left + 6));
    expect(quoteRect.right, moreOrLessEquals(mediaRect.right - 6));
    final captionBubble = tester.getRect(
      find.byKey(const ValueKey('messageTextBubble-61')),
    );
    expect(
      captionBubble.width,
      closeTo(mediaRect.width, 1.5),
      reason: 'the caption shares the media bubble width',
    );

    expect(tester.takeException(), isNull);
  });

  testWidgets('a grouped captioned photo reply spans the picture too', (
    tester,
  ) async {
    // The default grouped branch (the caption lives in the media card) used to
    // give the quote its intrinsic width, so the marker read as a small second
    // card instead of the reply line across the photo.
    await pumpBubble(tester, photo(text: 'a caption'));

    final quote = find.byKey(const ValueKey('messageReplyQuote'));
    expect(quote, findsOneWidget);
    final media = find.byKey(const ValueKey('messageMediaClip-61'));
    expect(media, findsOneWidget);
    final quoteRect = tester.getRect(quote);
    final mediaRect = tester.getRect(media);
    expect(quoteRect.width, moreOrLessEquals(mediaRect.width - 12, epsilon: 1));
    expect(quoteRect.left, moreOrLessEquals(mediaRect.left + 6, epsilon: 1));
    expect(quoteRect.right, moreOrLessEquals(mediaRect.right - 6, epsilon: 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a sticker reply keeps its marker above the sticker', (
    tester,
  ) async {
    final sticker =
        ChatMessage(
            id: 71,
            isOutgoing: false,
            text: '',
            date: 10,
            contentType: 'messageSticker',
            stickerFileId: 500,
            image: TdFileRef(id: 500, localPath: photoPath),
            replyToMessageId: 12,
            replyToDate: 9,
          )
          ..replyToSender = 'Ada'
          ..replyToPreview = 'the message being answered';
    await pumpBubble(tester, sticker);

    final quote = find.byKey(const ValueKey('messageReplyQuote'));
    expect(quote, findsOneWidget);
    expect(
      find.ancestor(
        of: quote,
        matching: find.byType(StretchableMessageBubbleBackground),
      ),
      findsNothing,
    );
    final stickerImage = find.byType(TDImage).first;
    expect(
      tester.getRect(quote).bottom,
      lessThanOrEqualTo(tester.getRect(stickerImage).top),
    );

    expect(tester.takeException(), isNull);
  });
}
