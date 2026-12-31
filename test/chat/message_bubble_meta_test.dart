//
//  message_bubble_meta_test.dart
//
//  The send time reads OUTSIDE the surface, the pre-1.14 way: a floating label
//  58dp in from the row's trailing edge and 5dp past its bottom, armed by the
//  theme setting, a tap or hover; a leading slot on the chip band when the
//  bubble has one. It never rides the sender-name line, in either direction.
//  This suite pins those placements, the clock-only label, and the channel
//  post's button/reaction order.
//

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/messages/image_media_album_bubble.dart';
import 'package:mithka/chat/messages/message_bubble.dart';
import 'package:mithka/chat/messages/message_reaction_chips.dart';
import 'package:mithka/components/photo_avatar.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late StreamController<Map<String, dynamic>> updates;

  setUpAll(() {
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
          _ => throw StateError('Unexpected TDLib request: $request'),
        },
        send: (_) async {},
        updates: updates.stream,
      ),
    );
  });

  tearDownAll(() => updates.close());

  setUp(() => SharedPreferences.setMockInitialValues(const {}));

  Future<void> pumpBubble(
    WidgetTester tester,
    ChatMessage message, {
    bool outgoing = true,
    bool forceShowTimestamp = true,
    bool isGroup = false,
    bool showSenderName = true,
    bool showAvatar = true,
    TdFileRef? peerPhoto,
    ValueChanged<int>? onOpenReply,
    void Function(int chatId, int messageId, String? title)? onOpenReplyInChat,
  }) async {
    final preferences = await SharedPreferences.getInstance();
    final theme = ThemeController(preferences);
    addTearDown(theme.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: MessageBubble(
                message: message,
                peerTitle: 'Channel',
                peerPhoto: peerPhoto,
                isGroup: isGroup,
                meId: 1,
                forceShowTimestamp: forceShowTimestamp,
                showChannelPostStats: true,
                showSenderName: showSenderName,
                showAvatar: showAvatar,
                onOpenReply: onOpenReply == null
                    ? null
                    : (messageId, _) => onOpenReply(messageId),
                onOpenReplyInChat: onOpenReplyInChat,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }

  ChatMessage message({
    int id = 9,
    bool outgoing = true,
    int viewCount = 0,
    String text = 'A post',
  }) => ChatMessage(
    id: id,
    isOutgoing: outgoing,
    text: text,
    date: 1700000000,
    contentType: 'messageText',
    senderId: outgoing ? 1 : 2,
    senderName: outgoing ? null : 'Alice',
    viewCount: viewCount,
  );

  testWidgets('an armed time floats under the bubble, 58dp in', (tester) async {
    // No band chips on this message, so the floating label carries the time.
    await pumpBubble(tester, message());
    final time = find.byKey(const ValueKey('messageTappedTimestamp'));
    final bubble = tester.getRect(
      find.byKey(const ValueKey('messageTextBubble-9')),
    );
    final row = tester.getRect(find.byType(MessageBubble));
    expect(time, findsOneWidget);
    final timeRect = tester.getRect(time);
    // Its pre-1.14 place: 58dp in from the row's trailing side, and now in flow
    // 4dp under the bubble so it can never be drawn over a picture.
    expect((row.right - timeRect.right - 58).abs(), lessThan(3));
    expect((timeRect.top - bubble.bottom - 4).abs(), lessThan(3));
    // Clock only, never a date.
    final label = tester.widget<Text>(time).data ?? '';
    expect(
      RegExp(r'^\d{2}:\d{2}:\d{2}$').hasMatch(label),
      isTrue,
      reason: 'the label reads $label',
    );
  });

  testWidgets('an outgoing bubble with a band leads it with the time', (
    tester,
  ) async {
    await pumpBubble(tester, message(viewCount: 42));
    final bubble = tester.getRect(
      find.byKey(const ValueKey('messageTextBubble-9')),
    );
    final views = tester.getRect(find.byKey(const ValueKey('messageViews-9')));
    final time = find.byKey(const ValueKey('messageTappedTimestamp'));
    expect(time, findsOneWidget);
    final timeRect = tester.getRect(time);
    // The band row hangs under the bubble; the time leads it, left of the chip.
    expect(timeRect.top, greaterThanOrEqualTo(bubble.bottom - 1));
    expect(timeRect.right, lessThanOrEqualTo(views.left));
    expect((views.center.dy - timeRect.center.dy).abs(), lessThan(6));
  });

  testWidgets('without the setting and without hover no time shows', (
    tester,
  ) async {
    await pumpBubble(tester, message(), forceShowTimestamp: false);
    expect(find.byKey(const ValueKey('messageTappedTimestamp')), findsNothing);
    // Hover brings it in.
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(
      tester.getCenter(find.byKey(const ValueKey('messageTextBubble-9'))),
    );
    await tester.pump();
    final time = find.byKey(const ValueKey('messageTappedTimestamp'));
    expect(time, findsOneWidget);
    // The overlay it lives in is as large as the window; its plate is not.
    final plate = find.ancestor(of: time, matching: find.byType(Stack)).first;
    expect(tester.getSize(plate).width, lessThan(120));
    expect(tester.getSize(plate).height, lessThan(24));
  });

  testWidgets('a captioned album keeps the time inside the card corner', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'alwaysShowMessageTime': true});
    final preferences = await SharedPreferences.getInstance();
    final theme = ThemeController(preferences);
    addTearDown(theme.dispose);
    ChatMessage tile(int id, String text) => ChatMessage(
      id: id,
      isOutgoing: false,
      text: text,
      date: 1700000000,
      contentType: 'messageDocument',
      senderId: 2,
      senderName: 'Alice',
      document: MessageDocument(
        fileName: '$id.pdf',
        size: 10,
        ext: 'pdf',
        file: TdFileRef(id: id),
      ),
    );
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: ImageMediaAlbumBubble(
                messages: [tile(31, 'Caption'), tile(32, '')],
                peerTitle: 'Channel',
                isGroup: true,
                meId: 1,
                onOpenImage: (message) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    final header = tester.getRect(
      find.byKey(const ValueKey('messageSenderHeader-31')),
    );
    final time = tester.getRect(
      find.byKey(const ValueKey('messageTappedTimestamp')).first,
    );
    final card = tester.getRect(
      find.byKey(const ValueKey('messageImageAlbumCard-31')),
    );
    // The time no longer shares the sender's line: a captioned album keeps it
    // INSIDE the card, in the same bottom-right corner a text bubble uses.
    expect(header.contains(time.center), isFalse);
    expect(time.top, greaterThan(card.center.dy));
    expect(time.bottom, lessThanOrEqualTo(card.bottom + 0.5));
    expect(time.left, greaterThan(card.center.dx));
    expect(
      (card.right - time.right).abs(),
      lessThan(9),
      reason: 'the clock closes on the card\'s own right edge',
    );
    expect(header.bottom, lessThanOrEqualTo(card.top + 1));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('an album without a sender row keeps the clock on the band', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'alwaysShowMessageTime': true});
    final preferences = await SharedPreferences.getInstance();
    final theme = ThemeController(preferences);
    addTearDown(theme.dispose);
    ChatMessage tile(int id) => ChatMessage(
      id: id,
      isOutgoing: false,
      text: '',
      date: 1700000000,
      contentType: 'messageDocument',
      senderId: 2,
      document: MessageDocument(
        fileName: '$id.pdf',
        size: 10,
        ext: 'pdf',
        file: TdFileRef(id: id),
      ),
    );
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: ImageMediaAlbumBubble(
                messages: [tile(41), tile(42)],
                peerTitle: 'Peer',
                isGroup: false,
                meId: 1,
                onOpenImage: (message) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    final time = find.byKey(const ValueKey('messageTappedTimestamp'));
    final card = tester.getRect(
      find.byKey(const ValueKey('messageImageAlbumCard-41')),
    );
    expect(time, findsOneWidget);
    final timeRect = tester.getRect(time);
    // The clock rides the album's outside band (the same line the reply /
    // forward / views chips use) and closes it on the card's own right edge —
    // never on the photos, never on a line of its own.
    expect(timeRect.top, greaterThanOrEqualTo(card.bottom - 1));
    expect(timeRect.bottom, lessThanOrEqualTo(card.bottom + 19));
    expect((timeRect.right - card.right).abs(), lessThan(1.5));
    final label = tester.widget<Text>(time).data ?? '';
    expect(RegExp(r'^\d{2}:\d{2}:\d{2}$').hasMatch(label), isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('hover arms an album time with the setting off', (tester) async {
    final preferences = await SharedPreferences.getInstance();
    final theme = ThemeController(preferences);
    addTearDown(theme.dispose);
    ChatMessage tile(int id) => ChatMessage(
      id: id,
      isOutgoing: false,
      text: '',
      date: 1700000000,
      contentType: 'messageDocument',
      senderId: 2,
      document: MessageDocument(
        fileName: '$id.pdf',
        size: 10,
        ext: 'pdf',
        file: TdFileRef(id: id),
      ),
    );
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: ImageMediaAlbumBubble(
                messages: [tile(51), tile(52)],
                peerTitle: 'Peer',
                isGroup: false,
                meId: 1,
                onOpenImage: (message) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('messageTappedTimestamp')), findsNothing);

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(
      tester.getCenter(find.byKey(const ValueKey('messageImageAlbumCard-51'))),
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey('messageTappedTimestamp')),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('an album reply quote spans the grid, not the card edge', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(const {});
    final preferences = await SharedPreferences.getInstance();
    final theme = ThemeController(preferences);
    addTearDown(theme.dispose);
    ChatMessage tile(int id, String text, {bool reply = false}) =>
        ChatMessage(
            id: id,
            isOutgoing: false,
            text: text,
            date: 1700000000,
            contentType: 'messageDocument',
            senderId: 2,
            senderName: 'Alice',
            document: MessageDocument(
              fileName: '$id.pdf',
              size: 10,
              ext: 'pdf',
              file: TdFileRef(id: id),
            ),
          )
          ..replyToMessageId = reply ? 12 : null
          ..replyToSender = reply ? 'Bob' : null
          ..replyToPreview = reply ? 'the quoted message' : null;
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: ImageMediaAlbumBubble(
                messages: [tile(41, 'Caption', reply: true), tile(42, '')],
                peerTitle: 'Channel',
                isGroup: true,
                meId: 1,
                onOpenImage: (message) {},
                onOpenReply: (id, _) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    final card = tester.getRect(
      find.byKey(const ValueKey('messageImageAlbumCard-41')),
    );
    final quote = tester.getRect(
      find.byKey(const ValueKey('messageAlbumReplyQuote-41')),
    );
    expect(quote.width, closeTo(card.width - 8, 1.5));
    expect(quote.left, closeTo(card.left + 4, 1.5));
    expect(quote.top, greaterThan(card.top));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets(
    'a channel post keeps its buttons on the bubble, reactions below',
    (tester) async {
      final post = message()
        ..isEdited = true
        ..reactions = const [
          MessageReaction(emoji: '👍', count: 1, chosen: false),
        ]
        ..buttonRows = const [
          [
            MessageButton(
              text: 'Open',
              type: 'inlineKeyboardButtonTypeCallback',
              data: 'open',
            ),
          ],
        ];
      await pumpBubble(tester, post, outgoing: false);

      final bubble = tester.getRect(
        find.byKey(const ValueKey('messageTextBubble-9')),
      );
      final button = tester.getRect(
        find.byKey(const ValueKey('message-button-Open')),
      );
      final reactions = tester.getRect(
        find.byKey(const ValueKey('reactionChip-9-emoji:👍')),
      );
      expect(button.top, greaterThanOrEqualTo(bubble.bottom - 1));
      expect(
        button.bottom,
        lessThanOrEqualTo(reactions.top + 1),
        reason: 'the keyboard hugs the bubble, reactions move underneath it',
      );
      // And the counter band (the edited pen here, views in a channel) closes
      // the post, below the keyboard — sharing its line with the reactions,
      // which sit to its right while they fit.
      final pen = tester.getRect(
        find.byKey(const ValueKey('messageDeliveryEdited')),
      );
      expect(
        pen.top,
        greaterThanOrEqualTo(button.bottom - 1),
        reason: 'the band closes the post, below the buttons',
      );
      expect(
        reactions.right,
        lessThan(pen.left + 1),
        reason: 'the reaction leads the line, the marks close it',
      );
    },
  );

  testWidgets('a replied sticker keeps the outside clock on its own edge', (
    tester,
  ) async {
    // The reply marker keeps a readable 150dp floor, so a 120dp sticker sits
    // inside a 150dp block. The clock must still close on the ARTWORK: the band
    // under a background-less message is told the picture's own width.
    for (final outgoing in [true, false]) {
      final sticker = message(outgoing: outgoing)
        ..contentType = 'messageSticker'
        ..stickerFileId = 4242
        ..image = TdFileRef(id: 42, localPath: 'assets/app_icon.png')
        ..imageWidth = 200
        ..imageHeight = 200
        ..replyToPreview = 'the quoted line'
        ..replyToSender = 'Alice'
        ..replyToMessageId = 4;
      await pumpBubble(tester, sticker, outgoing: outgoing);

      final art = tester.getRect(
        find.byKey(const ValueKey('messageStaticStickerPaint-9')),
      );
      final marker = tester.getRect(
        find.byKey(const ValueKey('messageReplyQuote')),
      );
      final clock = tester.getRect(
        find.byKey(const ValueKey('messageTappedTimestamp')),
      );
      expect(art.width, 120);
      expect(
        marker.width,
        moreOrLessEquals(150, epsilon: 1),
        reason: 'the reply marker keeps its readable floor (out=$outgoing)',
      );
      expect(
        outgoing ? marker.right : marker.left,
        moreOrLessEquals(outgoing ? art.right : art.left, epsilon: 1),
        reason: 'the marker shares the artwork\'s own edge (out=$outgoing)',
      );
      expect(
        clock.right,
        moreOrLessEquals(art.right, epsilon: 1),
        reason:
            'the clock closes on the artwork, not the marker '
            '(out=$outgoing)',
      );
      expect(
        clock.top,
        greaterThanOrEqualTo(art.bottom),
        reason: 'the clock hangs under the artwork (out=$outgoing)',
      );
    }
  });

  testWidgets('an inline keyboard hangs outside the post card, above the band', (
    tester,
  ) async {
    final preferences = await SharedPreferences.getInstance();
    final theme = ThemeController(preferences);
    addTearDown(theme.dispose);
    final post = message(viewCount: 12)
      ..commentCount = 3
      ..reactions = const [
        MessageReaction(emoji: '👍', count: 1, chosen: false),
      ]
      ..buttonRows = const [
        [
          MessageButton(
            text: 'Open',
            type: 'inlineKeyboardButtonTypeCallback',
            data: 'open',
          ),
        ],
      ];
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: MessageBubble(
                message: post,
                peerTitle: 'Channel',
                isGroup: false,
                meId: 1,
                showChannelPostStats: true,
                showCommentAttachment: true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    // The comment row turns the post into a combined card; the inline keyboard
    // must hang UNDER that card, never inside it.
    final card = tester.getRect(
      find.byKey(const ValueKey('messageCombinedBubble-9')),
    );
    final button = tester.getRect(
      find.byKey(const ValueKey('message-button-Open')),
    );
    final reactions = tester.getRect(
      find.byKey(const ValueKey('reactionChip-9-emoji:👍')),
    );
    expect(
      card.contains(button.center),
      isFalse,
      reason: 'the keyboard is outside the bubble and its comment card',
    );
    expect(button.top, greaterThanOrEqualTo(card.bottom - 0.5));
    expect(
      reactions.top,
      greaterThanOrEqualTo(button.bottom - 0.5),
      reason: 'reactions and the counter band hang under the keyboard',
    );
  });

  testWidgets('an incoming post keeps its reactions in the outside band', (
    tester,
  ) async {
    final post =
        message(
            outgoing: false,
            viewCount: 1200,
            // A full-width bubble: the band must close on its own right edge.
            text: 'A channel post long enough to fill the whole bubble width',
          )
          ..isEdited = true
          ..reactions = const [
            MessageReaction(emoji: '👍', count: 1, chosen: false),
          ];
    await pumpBubble(tester, post, outgoing: false);

    final bubble = tester.getRect(
      find.byKey(const ValueKey('messageTextBubble-9')),
    );
    final reactions = tester.getRect(find.byType(MessageReactionChips));
    final pen = tester.getRect(
      find.byKey(const ValueKey('messageDeliveryEdited')),
    );

    // The band sits outside the surface, never inside it.
    expect(reactions.top, greaterThanOrEqualTo(bubble.bottom - 1));
    final clock = tester.getRect(
      find.byKey(const ValueKey('messageTappedTimestamp')),
    );
    final views = tester.getRect(find.byKey(const ValueKey('messageViews-9')));
    // The reaction opens the band at the message's left edge; the clock, the
    // counters and the pen close it on the message's right edge.
    expect((reactions.left - bubble.left).abs(), lessThan(1.5));
    expect(clock.right, lessThan(views.left + 1));
    expect(views.right, lessThan(pen.left + 1));
    expect(
      (pen.right - bubble.right).abs(),
      lessThan(1.5),
      reason: 'the marks close on the bubble edge, not the chat edge',
    );
    expect(
      (views.top - reactions.top).abs(),
      lessThan(1.5),
      reason: 'the counters share the band top edge with the reaction',
    );
  });

  testWidgets('a narrow band keeps the marks whole and starts them at the left', (
    tester,
  ) async {
    const reactions = [
      MessageReaction(emoji: '👍', count: 3, chosen: false),
      MessageReaction(emoji: '🔥', count: 2, chosen: false),
      MessageReaction(emoji: '❤️', count: 2, chosen: false),
      MessageReaction(emoji: '😁', count: 1, chosen: false),
      MessageReaction(emoji: '🤔', count: 1, chosen: false),
      MessageReaction(emoji: '👏', count: 1, chosen: false),
    ];
    // The clock's natural width, measured on a bubble wide enough for the
    // whole band.
    await pumpBubble(
      tester,
      message(
          outgoing: false,
          viewCount: 8300,
          text: 'A channel post long enough to fill the whole bubble width',
        )
        ..isEdited = true
        ..reactions = const [
          MessageReaction(emoji: '👍', count: 3, chosen: false),
        ],
    );
    final naturalClock = tester.getSize(
      find.byKey(const ValueKey('messageTappedTimestamp')),
    );

    final post = message(outgoing: false, viewCount: 8300, text: 'x')
      ..isEdited = true
      ..reactions = reactions;
    // A narrow phone: the one-character bubble is narrower than the marks.
    tester.view.physicalSize = const Size(260, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpBubble(tester, post, outgoing: false);

    final bubble = tester.getRect(
      find.byKey(const ValueKey('messageTextBubble-9')),
    );
    final clock = tester.getRect(
      find.byKey(const ValueKey('messageTappedTimestamp')),
    );
    final views = tester.getRect(find.byKey(const ValueKey('messageViews-9')));
    final pen = tester.getRect(
      find.byKey(const ValueKey('messageDeliveryEdited')),
    );

    // Priority one: the marks keep their natural size — a reaction never
    // shrinks the clock.
    expect(clock.width, closeTo(naturalClock.width, 0.5));
    // The bubble is narrower than the marks, so they cannot close on its right
    // edge and start at its LEFT edge instead.
    expect((clock.left - bubble.left).abs(), lessThan(1.5));
    expect(views.left, greaterThan(clock.right));
    expect(pen.right, greaterThan(views.right));

    final chips = [
      for (final key in ['👍', '🔥', '❤️', '😁', '🤔', '👏'])
        tester.getRect(find.byKey(ValueKey('reactionChip-9-emoji:$key'))),
    ];
    // Priority two: the reactions flow from the message's left edge, and every
    // line below starts there too — never drifting to the right.
    expect(chips.first.top, greaterThan(clock.bottom));
    final lineLeaders = <Rect>[];
    for (final chip in chips) {
      if (lineLeaders.isEmpty || chip.top > lineLeaders.last.top + 1) {
        lineLeaders.add(chip);
      }
    }
    expect(
      lineLeaders.length,
      greaterThan(1),
      reason: 'six reactions cannot share the one-character bubble',
    );
    for (final chip in lineLeaders) {
      expect((chip.left - bubble.left).abs(), lessThan(1.5));
    }
  });

  testWidgets('an incoming group name line never carries the clock', (
    tester,
  ) async {
    await pumpBubble(
      tester,
      message(id: 19, outgoing: false),
      outgoing: false,
      isGroup: true,
    );
    final header = tester.getRect(
      find.byKey(const ValueKey('messageSenderHeader-19')),
    );
    final time = tester.getRect(
      find.byKey(const ValueKey('messageTappedTimestamp')),
    );
    final bubble = tester.getRect(
      find.byKey(const ValueKey('messageTextBubble-19')),
    );
    expect(header.contains(time.center), isFalse);
    expect(time.top, greaterThan(bubble.bottom - 6));
  });

  testWidgets('a run without an avatar keeps the incoming bubble lane', (
    tester,
  ) async {
    await pumpBubble(
      tester,
      message(id: 31, outgoing: false),
      outgoing: false,
      isGroup: true,
    );
    final withAvatar = tester.getRect(
      find.byKey(const ValueKey('messageTextBubble-31')),
    );
    await pumpBubble(
      tester,
      message(id: 32, outgoing: false),
      outgoing: false,
      isGroup: true,
      showSenderName: false,
      showAvatar: false,
    );
    final withoutAvatar = tester.getRect(
      find.byKey(const ValueKey('messageTextBubble-32')),
    );
    expect(
      withoutAvatar.left,
      closeTo(withAvatar.left, 0.5),
      reason: 'the hidden avatar must not let the bubble slide to the edge',
    );
  });

  testWidgets('a run without an avatar keeps the outgoing bubble lane', (
    tester,
  ) async {
    await pumpBubble(tester, message(id: 33));
    final withAvatar = tester.getRect(
      find.byKey(const ValueKey('messageTextBubble-33')),
    );
    await pumpBubble(
      tester,
      message(id: 34),
      showSenderName: false,
      showAvatar: false,
    );
    final withoutAvatar = tester.getRect(
      find.byKey(const ValueKey('messageTextBubble-34')),
    );
    expect(
      withoutAvatar.right,
      closeTo(withAvatar.right, 0.5),
      reason: 'the hidden trailing avatar must not move the bubble edge',
    );
  });

  testWidgets('a member without a photo never wears the group photo', (
    tester,
  ) async {
    // A group portrait must not stand in for a member who has none: with a
    // face on every message the old fallback painted the GROUP's photo onto
    // every photoless sender.
    final member = ChatMessage(
      id: 61,
      isOutgoing: false,
      text: 'no pic here',
      date: 1700000000,
      contentType: 'messageText',
      senderId: 7,
      senderName: 'Bob',
    );
    await pumpBubble(
      tester,
      member,
      outgoing: false,
      isGroup: true,
      peerPhoto: TdFileRef(id: 999),
    );

    final avatar = tester.widget<PhotoAvatar>(find.byType(PhotoAvatar).first);
    expect(avatar.photo, isNull);
    expect(avatar.title, 'Bob');
  });

  testWidgets('a reply quoting another chat opens THAT chat, not the local id', (
    tester,
  ) async {
    // A channel post can quote a message elsewhere; TDLib still hands over the
    // origin chat. The quoted number almost always exists in the open chat too,
    // and scrolling there landed on an unrelated row.
    final opened = <(int, int, String?)>[];
    final localJumps = <int>[];
    final crossChat =
        ChatMessage(
            id: 71,
            isOutgoing: false,
            text: 'see above',
            date: 1700000000,
            contentType: 'messageText',
            chatId: 500,
            senderId: 2,
            senderName: 'HAT',
            replyToMessageId: 6239,
            replyToChatId: 900,
            replyToDate: 1699990000,
          )
          ..replyToSender = 'Source channel'
          ..replyToPreview = 'the quoted line';
    await pumpBubble(
      tester,
      crossChat,
      outgoing: false,
      isGroup: true,
      onOpenReply: localJumps.add,
      onOpenReplyInChat: (chatId, messageId, title) =>
          opened.add((chatId, messageId, title)),
    );
    await tester.tap(find.byKey(const ValueKey('messageReplyOpenOriginal')));
    await tester.pump();
    expect(opened, [(900, 6239, 'Source channel')]);
    expect(localJumps, isEmpty);

    // Same chat: the jump stays local.
    final local =
        ChatMessage(
            id: 72,
            isOutgoing: false,
            text: 'see above',
            date: 1700000000,
            contentType: 'messageText',
            chatId: 500,
            senderId: 2,
            senderName: 'HAT',
            replyToMessageId: 6239,
            replyToChatId: 500,
            replyToDate: 1699990000,
          )
          ..replyToSender = 'HAT'
          ..replyToPreview = 'the quoted line';
    await pumpBubble(
      tester,
      local,
      outgoing: false,
      isGroup: true,
      onOpenReply: localJumps.add,
      onOpenReplyInChat: (chatId, messageId, title) =>
          opened.add((chatId, messageId, title)),
    );
    await tester.tap(find.byKey(const ValueKey('messageReplyOpenOriginal')));
    await tester.pump();
    expect(localJumps, [6239]);
  });

  testWidgets('hover time fits the gap above the next message', (tester) async {
    // A tight run: the next bubble starts 10dp below this one, while the
    // timestamp label is 12dp tall. The label lives in the overlay anchored
    // to the row, so the bubble below can never paint over it.
    SharedPreferences.setMockInitialValues(const {});
    final theme = ThemeController(await SharedPreferences.getInstance());
    addTearDown(theme.dispose);
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    ChatMessage incoming(int id, String text) => ChatMessage(
      id: id,
      isOutgoing: false,
      text: text,
      date: 1700000000,
      contentType: 'messageText',
      senderId: 2,
      senderName: 'Alice',
    );
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
        child: MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                MessageBubble(
                  message: incoming(1, '127.0.0.1:7890'),
                  peerTitle: 'Peer',
                  isGroup: false,
                  meId: 1,
                ),
                MessageBubble(
                  message: incoming(2, '用户名和密码空着'),
                  peerTitle: 'Peer',
                  isGroup: false,
                  meId: 1,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    final timeFinder = find.byKey(const ValueKey('messageTappedTimestamp'));
    expect(timeFinder, findsNothing);
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(
      tester.getCenter(find.byKey(const ValueKey('messageTextBubble-1'))),
    );
    await tester.pump();

    expect(timeFinder, findsOneWidget);
    final first = tester.getRect(
      find.byKey(const ValueKey('messageTextBubble-1')),
    );
    final second = tester.getRect(
      find.byKey(const ValueKey('messageTextBubble-2')),
    );
    final time = tester.getRect(timeFinder);
    // The label sits inside the gap between the two bubbles instead of
    // disappearing under the second one.
    expect(time.top, greaterThanOrEqualTo(first.bottom - 1.5));
    expect(time.bottom, lessThanOrEqualTo(second.top + 0.5));
    // The label is drawn in the overlay above every row, so the bubble below
    // can never paint over it.
    final hoverPortal = tester.widget<OverlayPortal>(
      find.ancestor(of: timeFinder, matching: find.byType(OverlayPortal)).first,
    );
    expect(hoverPortal.controller.isShowing, isTrue);

    await gesture.moveTo(const Offset(5, 700));
    await tester.pump();
    expect(timeFinder, findsNothing);

    // Tapping while hovering arms the in-flow label; the hover overlay
    // stands down instead of doubling it, and leaving does not remove the
    // tapped label.
    await gesture.moveTo(
      tester.getCenter(find.byKey(const ValueKey('messageTextBubble-1'))),
    );
    await tester.pump();
    expect(timeFinder, findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('messageTextBubble-1')));
    await tester.pump();
    expect(timeFinder, findsOneWidget);
    expect(
      find.ancestor(of: timeFinder, matching: find.byType(MessageBubble)),
      findsOneWidget,
    );
    await gesture.moveTo(const Offset(5, 700));
    await tester.pump();
    expect(timeFinder, findsOneWidget);
  });

  for (final outgoing in [false, true]) {
    testWidgets('the hover time background hugs its text, outgoing=$outgoing', (
      tester,
    ) async {
      // The overlay hands its child the whole window. The label must keep
      // its own size there: stretched, its background covered the chat, and
      // an outgoing label hung from the wrong end of the window.
      await pumpBubble(
        tester,
        message(outgoing: outgoing),
        outgoing: outgoing,
        forceShowTimestamp: false,
      );
      final time = find.byKey(const ValueKey('messageTappedTimestamp'));
      expect(time, findsNothing);
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);
      await gesture.moveTo(
        tester.getCenter(find.byKey(const ValueKey('messageTextBubble-9'))),
      );
      await tester.pump();

      final text = tester.getRect(time);
      final background = tester.getRect(
        find.descendant(
          of: find.ancestor(of: time, matching: find.byType(Stack)).first,
          matching: find.byType(DecoratedBox),
        ),
      );
      expect(background.left, moreOrLessEquals(text.left - 4));
      expect(background.right, moreOrLessEquals(text.right + 4));
      expect(background.top, moreOrLessEquals(text.top));
      expect(background.bottom, moreOrLessEquals(text.bottom));

      // 58dp in from the row's own side, like the tapped label.
      final row = tester.getRect(find.byType(MessageBubble));
      final inset = outgoing ? row.right - text.right : text.left - row.left;
      expect(inset, moreOrLessEquals(58, epsilon: 3));
    });
  }
}
