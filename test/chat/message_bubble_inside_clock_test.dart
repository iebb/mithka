//
//  message_bubble_inside_clock_test.dart
//
//  "Always show message time" paints the clock INSIDE the bubble, the way the
//  reference client does: on the last text line when it fits, on a strip of
//  its own when the line is full, and never on a sticker or caption-less media
//  that has no bubble to sit in. A one-character message must stay flush left
//  and one line tall instead of growing a second line for the clock.
//

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/messages/message_bubble.dart';
import 'package:mithka/chat/stickers/animated_sticker_view.dart';
import 'package:mithka/components/app_icons.dart';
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
    scratch = Directory.systemTemp.createTempSync('inside_clock');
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
        query: (request) async => switch (request['@type']) {
          'getCustomEmojiStickers' => <String, dynamic>{
            '@type': 'stickers',
            'stickers': const <Map<String, dynamic>>[],
          },
          'downloadFile' => <String, dynamic>{'@type': 'ok'},
          _ => <String, dynamic>{'@type': 'ok'},
        },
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
    bool outgoing = false,
    bool isGroup = false,
    bool showSenderName = true,
    bool groupCaptions = false,
    bool alwaysShowTime = true,
    bool isRead = false,
    Color? fill,
    Color? ink,
  }) async {
    SharedPreferences.setMockInitialValues({
      'alwaysShowMessageTime': alwaysShowTime,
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
                  isRead: isRead,
                  outgoingBubbleColor: fill,
                  outgoingBubbleTextColor: ink,
                  peerTitle: 'Mithka',
                  isGroup: isGroup,
                  meId: 1,
                  showSenderName: showSenderName,
                  showChannelPostStats: true,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }

  ChatMessage textMessage({
    String text = 'a',
    bool outgoing = false,
    bool edited = false,
    String? senderName,
  }) => ChatMessage(
    id: 9,
    isOutgoing: outgoing,
    text: text,
    date: 1700000000,
    contentType: 'messageText',
    senderId: outgoing ? 1 : 2,
    senderName: senderName,
    isEdited: edited,
  );

  Rect rectOf(WidgetTester tester, Finder finder) => tester.getRect(finder);

  for (final clock in [false, true]) {
    testWidgets(
      'outgoing checks keep their width and blend the bubble colors (clock: $clock)',
      (tester) async {
        const fill = Color(0xFF204060);
        const ink = Color(0xFFE0F0FC);
        final text = textMessage(outgoing: true);
        for (final read in [false, true]) {
          await pumpBubble(
            tester,
            text,
            alwaysShowTime: clock,
            isRead: read,
            fill: fill,
            ink: ink,
          );
          final finder = find.byType(AppDeliveryChecks);
          final checks = tester.widget<AppDeliveryChecks>(finder);
          expect(checks.isRead, read);
          expect(checks.color, Color.lerp(fill, ink, 0.5));
          expect(tester.getSize(finder), const Size(15, 10));
        }
      },
    );
  }

  testWidgets('a one-character message keeps one flush-left line with the clock '
      'on it', (tester) async {
    await pumpBubble(tester, textMessage());

    final bubble = rectOf(
      tester,
      find.byKey(const ValueKey('messageTextBubble-9')),
    );
    final clock = rectOf(
      tester,
      find.byKey(const ValueKey('messageTappedTimestamp')),
    );
    final text = rectOf(
      tester,
      find
          .descendant(
            of: find.byKey(const ValueKey('messageTextBubble-9')),
            matching: find.byType(RichText),
          )
          .first,
    );

    expect(
      clock.top,
      greaterThan(bubble.top),
      reason: 'the clock is in the bubble, not under the row',
    );
    expect(
      clock.bottom,
      lessThan(bubble.bottom),
      reason: 'the clock is in the bubble, not under the row',
    );
    // One line: the text is not pushed onto a line of its own above the clock.
    expect(
      bubble.height,
      lessThan(44),
      reason: 'one line + padding, no reserved clock strip below the text',
    );
    expect(text.left - bubble.left, closeTo(11, 1));
    // The clock inks the corner: 4dp past the content box, i.e. ~7dp in from
    // the bubble's edge (the reference client's ~5dp, not the 11dp padding).
    expect(bubble.right - clock.right, closeTo(7, 1));
    // The clock shares the text's line, i.e. it is NOT under the paragraph.
    // It inks the bottom corner (3dp into the padding), so its centre rides a
    // few dp below the line's centre.
    expect(clock.center.dy, moreOrLessEquals(text.center.dy, epsilon: 9));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a long message keeps the clock inside and adds at most one line',
    (tester) async {
      final long = textMessage(
        text:
            'This message keeps going well past one line so its last line can '
            'run out of room for the clock at the end of the paragraph.',
      );
      await pumpBubble(tester, long, alwaysShowTime: false);
      final plain = rectOf(
        tester,
        find.byKey(const ValueKey('messageTextBubble-9')),
      );

      await pumpBubble(tester, long);
      final bubble = rectOf(
        tester,
        find.byKey(const ValueKey('messageTextBubble-9')),
      );
      final clock = rectOf(
        tester,
        find.byKey(const ValueKey('messageTappedTimestamp')),
      );
      expect(clock.top, greaterThan(bubble.top));
      expect(clock.bottom, lessThan(bubble.bottom));
      expect(clock.right, closeTo(bubble.right - 7, 1));
      // It either rides the last line or reserves one 12dp strip — never more.
      expect(
        bubble.height - plain.height,
        lessThanOrEqualTo(12.5),
        reason: 'the clock never costs a long message more than its strip',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('an edited bubble keeps the pen OUTSIDE, not in the clock', (
    tester,
  ) async {
    await pumpBubble(tester, textMessage(outgoing: true, edited: true));

    // The corner clock carries the time only: an edited own message shows no
    // delivery tick, and the pen is not squeezed in beside it.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('messageTextBubble-9')),
        matching: find.byKey(const ValueKey('messageDeliveryEdited')),
      ),
      findsNothing,
    );
    final bubble = rectOf(
      tester,
      find.byKey(const ValueKey('messageTextBubble-9')),
    );
    final pen = rectOf(
      tester,
      find.byKey(const ValueKey('messageDeliveryEdited')),
    );
    // The pen is the band's chip, below the bubble's own edge.
    expect(pen.top, greaterThanOrEqualTo(bubble.bottom - 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a sticker keeps the floating time outside its artwork', (
    tester,
  ) async {
    final sticker = ChatMessage(
      id: 21,
      isOutgoing: false,
      text: '[Sticker 🌟]',
      date: 1700000000,
      contentType: 'messageSticker',
      stickerFileId: 500,
      image: TdFileRef(id: 500, localPath: photoPath),
    );
    await pumpBubble(tester, sticker);

    final clock = rectOf(
      tester,
      find.byKey(const ValueKey('messageTappedTimestamp')),
    );
    final bubbleRow = rectOf(tester, find.byType(MessageBubble));
    // Below the artwork, in flow, and the label closes the row: nothing is
    // reserved under it, the gap to the next message is the list's spacing.
    expect(clock.top, greaterThan(bubbleRow.top + 60));
    expect(
      bubbleRow.bottom - clock.bottom,
      closeTo(0, 1.5),
      reason: 'the label is the last thing in the row',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a monospaced message renders instead of breaking the row', (
    tester,
  ) async {
    // A message carrying a code block used to come back as an unlabelled grey
    // box; the guard here is simply that the bubble builds and lays out.
    final message = ChatMessage(
      id: 9,
      isOutgoing: false,
      text: 'run this\ncd /root/foo && ls -la\nthen read the log',
      date: 1700000000,
      contentType: 'messageText',
      senderId: 2,
      textEntities: const [
        MessageTextEntity(
          offset: 9,
          length: 23,
          type: 'textEntityTypePreCode',
          language: 'bash',
        ),
      ],
    );
    await pumpBubble(tester, message);

    expect(tester.takeException(), isNull);
    expect(
      find.byKey(const ValueKey('messageTextBubble-9')),
      findsOneWidget,
      reason: 'the bubble still builds with monospace ink in it',
    );
  });

  testWidgets('an inline code pill survives the clock fit measurement', (
    tester,
  ) async {
    // The fit check lays the message out in a bare TextPainter to find its last
    // line. Inline code is a WidgetSpan, and a painter with no placeholder
    // dimensions throws on one — an assertion in a debug build, a null check in
    // a release build, which is what turned monospace messages into grey boxes.
    await pumpBubble(
      tester,
      ChatMessage(
        id: 9,
        isOutgoing: false,
        text: 'run `flutter test` then\nflutter build --release',
        textEntities: const [
          MessageTextEntity(offset: 5, length: 13, type: 'textEntityTypeCode'),
          MessageTextEntity(
            offset: 23,
            length: 23,
            type: 'textEntityTypePreCode',
          ),
        ],
        date: 1700000000,
        contentType: 'messageText',
        senderId: 2,
        senderName: 'Ann',
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('messageTextBubble-9')), findsOneWidget);
    expect(find.byKey(const ValueKey('message-inline-code')), findsOneWidget);
  });

  testWidgets('the sticker clock leaves a hair of air above it', (
    tester,
  ) async {
    final sticker = ChatMessage(
      id: 22,
      isOutgoing: false,
      text: '[Sticker (animated)]',
      date: 1700000000,
      contentType: 'messageSticker',
      stickerFileId: 501,
      animatedSticker: TdFileRef(id: 501, localPath: '/nonexistent/tgs'),
      image: TdFileRef(id: 501, localPath: photoPath),
    );
    await pumpBubble(tester, sticker);

    final art = rectOf(tester, find.byType(AnimatedStickerView));
    final clock = rectOf(
      tester,
      find.byKey(const ValueKey('messageTappedTimestamp')),
    );
    // Not touching the artwork, and not floating a row away either.
    expect(
      clock.top,
      greaterThan(art.bottom),
      reason: 'the clock must clear the sticker',
    );
    // 2px of air under the artwork — the outside time of a bare sticker keeps
    // the same tight gap a bare album does — and nothing reserved under the
    // label: the gap to the next message is the list's own spacing.
    expect(
      clock.top - art.bottom,
      closeTo(2, 1.5),
      reason: 'the time hangs 2px under the sticker',
    );
    expect(
      rectOf(tester, find.byType(MessageBubble)).bottom - clock.bottom,
      closeTo(0, 1.5),
      reason: 'nothing is reserved under the label',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('caption-less media keeps the floating time too', (tester) async {
    final photo = ChatMessage(
      id: 22,
      isOutgoing: false,
      text: '',
      date: 1700000000,
      contentType: 'messagePhoto',
      image: TdFileRef(id: 22, localPath: photoPath),
      imageWidth: 800,
      imageHeight: 600,
    );
    await pumpBubble(tester, photo);
    final clock = rectOf(
      tester,
      find.byKey(const ValueKey('messageTappedTimestamp')),
    );
    final clip = rectOf(
      tester,
      find.byKey(const ValueKey('messageMediaClip-22')),
    );
    // Never on the picture: 2px of air under its bottom edge.
    expect(clock.top, closeTo(clip.bottom + 2, 1.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a captioned photo carries the clock inside its card', (
    tester,
  ) async {
    final photo = ChatMessage(
      id: 23,
      isOutgoing: false,
      text: 'a caption',
      date: 1700000000,
      contentType: 'messagePhoto',
      image: TdFileRef(id: 23, localPath: photoPath),
      imageWidth: 800,
      imageHeight: 600,
      senderName: 'Ada',
    );
    await pumpBubble(tester, photo, isGroup: true, groupCaptions: true);
    final clock = rectOf(
      tester,
      find.byKey(const ValueKey('messageTappedTimestamp')),
    );
    final row = rectOf(tester, find.byType(MessageBubble));
    final card = rectOf(
      tester,
      find.byKey(const ValueKey('messageMediaClip-23')),
    );
    final caption = rectOf(
      tester,
      find
          .byWidgetPredicate(
            (widget) =>
                widget is RichText &&
                widget.text.toPlainText().contains('a caption'),
          )
          .first,
    );
    expect(clock.bottom, lessThan(row.bottom));
    // The clock sits in the card's bottom-right corner — the SAME place a text
    // bubble keeps it, instead of trailing the caption's last word at the
    // card's bottom-left.
    expect(clock.left, greaterThan(card.center.dx));
    expect(
      (card.right - clock.right).abs(),
      lessThan(9),
      reason: 'the clock closes on the card\'s right edge',
    );
    // A text bubble's clock rides its last line; a caption whose line has room
    // does the same, so the card grows by nothing.
    expect(
      clock.center.dy,
      moreOrLessEquals(caption.center.dy, epsilon: 9),
      reason: 'the clock shares the caption line',
    );
    expect(tester.takeException(), isNull);

    await pumpBubble(
      tester,
      photo,
      isGroup: true,
      groupCaptions: true,
      alwaysShowTime: false,
    );
    final plainCard = rectOf(
      tester,
      find.byKey(const ValueKey('messageMediaClip-23')),
    );
    expect(
      card.height - plainCard.height,
      lessThan(1.5),
      reason: 'the shared line costs the card no strip',
    );
  });

  testWidgets('the edited pen hangs outside the bubble with the clock off', (
    tester,
  ) async {
    await pumpBubble(tester, textMessage(edited: true), alwaysShowTime: false);

    final bubble = rectOf(
      tester,
      find.byKey(const ValueKey('messageTextBubble-9')),
    );
    final pen = rectOf(
      tester,
      find.byKey(const ValueKey('messageDeliveryEdited')),
    );
    expect(
      bubble.contains(pen.center),
      isFalse,
      reason: 'the edited pen is an outside chip, never ink on the bubble',
    );
    expect(pen.top, greaterThanOrEqualTo(bubble.bottom - 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a full last line takes a tight strip, not a whole line', (
    tester,
  ) async {
    await pumpBubble(
      tester,
      textMessage(text: 'abcdefghijklmnop', outgoing: true),
    );

    final text = rectOf(tester, find.byType(RichText).first);
    final clock = rectOf(
      tester,
      find.byKey(const ValueKey('messageTappedTimestamp')),
    );
    final bubble = rectOf(
      tester,
      find.byKey(const ValueKey('messageTextBubble-9')),
    );
    // The reservation cannot fit beside the text, so the clock takes the
    // strip: the words stay one line and the strip is 12dp + the overhang,
    // never a full text line under a short message.
    expect(text.height, lessThan(30), reason: 'the text stays one line');
    expect(clock.top, greaterThan(text.bottom));
    expect(
      clock.top - text.bottom,
      lessThanOrEqualTo(6),
      reason: 'the strip hugs the last line',
    );
    expect(
      bubble.bottom - clock.bottom,
      closeTo(4, 1),
      reason: 'the time keeps its distance from the bubble edge',
    );
    expect(tester.takeException(), isNull);
  });
}
