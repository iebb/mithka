// Jump navigation from inside a chat: message links, the page-down arrow's
// return target, and settling at the newest edge.
//
// Four user-visible contracts live here:
//
//   * a message link that points into the SAME chat lands like a tapped reply
//     marker (the destination row gets the landing sweep);
//   * the page-down arrow returns to the message that carried the reply
//     marker even when the jump replaced the loaded history window and the
//     source row is no longer in memory;
//   * once the reader stands on the newest message, the arrow retires even
//     when the window is an anchored one that happens to contain the newest
//     message, and nothing keeps paging below the newest row.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/chat/chat_unread_progress.dart';
import 'package:mithka/chat/chat_view.dart';
import 'package:mithka/chat/message_navigation_glow.dart';
import 'package:mithka/chat/messages/message_bubble.dart';
import 'package:mithka/l10n/app_locale_controller.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/ai_translation/translation_controller.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_image_loader.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _arrowKey = ValueKey('chat-jump-to-bottom');

/// A chat the fake TDLib can serve: `replies` maps a message to the one it
/// quotes, `links` maps a message to the one its text links to.
class _Chat {
  const _Chat({
    required this.slug,
    required this.newest,
    this.replies = const {},
    this.links = const {},
    this.lines = 1,
    this.unread = 0,
    this.lastReadInbox = 0,
    this.album = const {},
  });

  /// The `c/<slug>` number a message link uses; TDLib addresses the chat as
  /// `-100<slug>`.
  final int slug;
  final int newest;

  int get id => int.parse('-100$slug');
  final Map<int, int> replies;
  final Map<int, int> links;

  /// Lines per message. A one-line chat is "short" — the client keeps paging
  /// older history in and parks at the newest edge — so only a tall fixture can
  /// hold a mid-transcript viewport.
  final int lines;

  /// Unread state served for this chat; a positive count opens the chat on the
  /// first unread row instead of the newest one.
  final int unread;

  final int lastReadInbox;

  /// Message ids that form one photo album — a single transcript entry keyed
  /// by its LAST message id, while the album's reply marker carries its FIRST.
  final Set<int> album;
}

/// Short chat for the link and anchored-edge contracts. 55 → 20 is far enough
/// that the around-page drops 55; 30 → 50 is the newest row of the window that
/// jump loads. 59 → 57 sits one row above the tail without quoting a row that
/// carries a link's own text (a quote copies that text into a second widget).
const _short = _Chat(
  slug: 10077,
  newest: 60,
  replies: {55: 20, 58: 45, 59: 57},
  links: {58: 5, 30: 50},
);

/// Long chat for the return target: opening at 350 leaves it mid-screen, and
/// its quote of 20 is far enough behind to replace the whole window.
const _long = _Chat(slug: 10088, newest: 400, replies: {350: 20});

/// `mid` quotes 20 (the mid-screen jump) while 397 — visible the moment the
/// chat opens at the newest message — quotes 300 from far behind.
const _bottom = _Chat(slug: 10099, newest: 400, replies: {397: 300});

/// The reported shape: a chat with unread messages, so it opens mid-transcript
/// rather than at the newest row.
const _unreadChat = _Chat(
  slug: 10122,
  newest: 400,
  replies: {396: 300},
  lines: 9,
  unread: 6,
  lastReadInbox: 394,
);

/// Tall rows for the motion contract: opening at 396 leaves its quote (390)
/// six tall rows above the viewport — inside the loaded window, but far enough
/// that the sweep must take longer than a short hop.
const _edge = _Chat(slug: 10133, newest: 400, replies: {396: 390}, lines: 9);

/// The newest message itself carries the reply marker: the return is a plain
/// return to the bottom edge, and it must still mark the row.
const _newestReply = _Chat(slug: 10111, newest: 400, replies: {400: 300});

/// A photo album (395..397) whose reply marker carries the album's FIRST
/// message id while the transcript entry is keyed by its LAST one.
const _albumChat = _Chat(
  slug: 10113,
  newest: 400,
  replies: {395: 300},
  album: {395, 396, 397},
);

/// A mid-transcript album (350..352) whose marker (on 350) quotes 20 far
/// outside the loaded window: the jump replaces the cache before the return.
const _albumAway = _Chat(
  slug: 10114,
  newest: 400,
  replies: {350: 20},
  album: {350, 351, 352},
);

/// The newest transcript entry is an album (398..400); its reply marker sits
/// on the FIRST message (398) while the entry is keyed by the LAST (400).
const _newestAlbum = _Chat(
  slug: 10115,
  newest: 400,
  replies: {398: 300},
  album: {398, 399, 400},
);

const _roster = [
  _short,
  _long,
  _bottom,
  _unreadChat,
  _edge,
  _newestReply,
  _albumChat,
  _albumAway,
  _newestAlbum,
];

_Chat _chatOf(int id) => _roster.firstWhere((chat) => chat.id == id);

String _linkTextFor(_Chat chat, int id) => 'jump-$id';
String _linkUrlFor(_Chat chat, int id) =>
    'https://t.me/c/${chat.slug}/${chat.links[id]}';

/// The chat and message a `t.me/c/<chat>/<id>` link names.
(int, int) _linkTarget(String url) {
  final parts = url.split('/');
  return (int.parse('-100${parts[parts.length - 2]}'), int.parse(parts.last));
}

Map<String, dynamic> _message(_Chat chat, int id) {
  final inAlbum = chat.album.contains(id);
  return {
    '@type': 'message',
    'id': id,
    'chat_id': chat.id,
    'date': 1700000000 + id,
    'is_outgoing': false,
    if (inAlbum) 'media_album_id': 77,
    if (chat.replies[id] != null)
      'reply_to': {
        '@type': 'messageReplyToMessage',
        'message_id': chat.replies[id],
        'chat_id': chat.id,
      },
    'content': inAlbum
        ? {
            '@type': 'messagePhoto',
            'photo': {
              '@type': 'photo',
              'sizes': [
                {
                  '@type': 'photoSize',
                  'type': 'x',
                  'width': 320,
                  'height': 240,
                  'photo': {
                    '@type': 'file',
                    'id': _albumFileId(id),
                    'unique_id': 'u${_albumFileId(id)}',
                  },
                },
              ],
            },
          }
        : {
            '@type': 'messageText',
            'text': {
              '@type': 'formattedText',
              'text': chat.lines > 1
                  ? List.filled(chat.lines, 'm $id line').join('\n')
                  : chat.links[id] == null
                  ? 'm $id'
                  : _linkTextFor(chat, id),
              if (chat.links[id] != null)
                'entities': [
                  {
                    '@type': 'textEntity',
                    'offset': 0,
                    'length': _linkTextFor(chat, id).length,
                    'type': {
                      '@type': 'textEntityTypeTextUrl',
                      'url': _linkUrlFor(chat, id),
                    },
                  },
                ],
            },
          },
  };
}

int _albumFileId(int messageId) => 9000 + messageId;

/// A paged TDLib history: `from_message_id` + a negative `offset` starts
/// `|offset|` messages newer and walks backwards for `limit` rows.
Map<String, dynamic> _history(Map<String, dynamic> request) {
  final chat = _chatOf((request['chat_id'] as num).toInt());
  final from = (request['from_message_id'] as num? ?? 0).toInt();
  final offset = (request['offset'] as num? ?? 0).toInt();
  final limit = (request['limit'] as num? ?? 30).toInt();
  final start = from == 0 ? chat.newest : (from - offset).clamp(1, chat.newest);
  return {
    '@type': 'messages',
    'messages': [
      for (var id = start; id >= 1 && id > start - limit; id--)
        _message(chat, id),
    ],
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async {
          switch (request['@type']) {
            case 'getChat':
              final chat = _chatOf((request['chat_id'] as num).toInt());
              return {
                '@type': 'chat',
                'id': chat.id,
                // A chat with live unread: opening it lands on the first
                // unread message, not at the newest one.
                'unread_count': chat.unread,
                'last_read_inbox_message_id': chat.lastReadInbox,
                'type': {
                  '@type': 'chatTypeSupergroup',
                  'supergroup_id': chat.slug,
                  'is_channel': false,
                },
                'title': 'Chat ${chat.id}',
              };
            case 'getChatHistory':
              return _history(request);
            case 'getMessages':
              final chat = _chatOf((request['chat_id'] as num).toInt());
              return {
                '@type': 'messages',
                'messages': [
                  for (final raw in (request['message_ids'] as List? ?? []))
                    if ((raw as num).toInt() >= 1 && raw.toInt() <= chat.newest)
                      _message(chat, raw.toInt()),
                ],
              };
            case 'getMessage':
              final chat = _chatOf((request['chat_id'] as num).toInt());
              return _message(chat, (request['message_id'] as num).toInt());
            case 'getInternalLinkType':
              final link = '${request['link'] ?? request['url']}';
              if (link.startsWith('https://t.me/c/')) {
                return {'@type': 'internalLinkTypeMessage', 'url': link};
              }
              return {'@type': 'internalLinkTypeUnknown'};
            case 'getMessageLinkInfo':
              final (chatId, messageId) = _linkTarget(
                '${request['url'] ?? request['link']}',
              );
              return {
                '@type': 'messageLinkInfo',
                'chat_id': chatId,
                'message': _message(_chatOf(chatId), messageId),
              };
            default:
              return {'@type': 'ok'};
          }
        },
        send: (_) async {},
        updates: const Stream.empty(),
      ),
    );
  });
  tearDownAll(() async {
    await TdClient.shared.closeProxy();
  });

  Future<ScrollPosition Function()> pumpChat(
    WidgetTester tester,
    _Chat chat, {
    int? initialMessageId,
    int settleMilliseconds = 1400,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    clearChatMemoryCaches();

    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    final accounts = AccountStore(prefs);
    final auth = AuthManager();
    final translation = TranslationController(prefs);
    addTearDown(theme.dispose);
    addTearDown(accounts.dispose);
    addTearDown(auth.dispose);
    addTearDown(translation.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ThemeController>.value(value: theme),
          ChangeNotifierProvider<AppLocaleController>.value(
            value: AppLocaleController(prefs),
          ),
          ChangeNotifierProvider<AccountStore>.value(value: accounts),
          ChangeNotifierProvider<AuthManager>.value(value: auth),
          ChangeNotifierProvider<TranslationController>.value(
            value: translation,
          ),
        ],
        child: MaterialApp(
          theme: ThemeData(
            brightness: Brightness.light,
            extensions: [AppColors.light],
            platform: TargetPlatform.iOS,
          ),
          locale: const Locale('en'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: ChatView(
            chatId: chat.id,
            initialMessageId: initialMessageId,
            title: 'Chat ${chat.id}',
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(Duration(milliseconds: settleMilliseconds));
    await tester.drag(
      find.byType(Scrollable).first,
      const Offset(0, 120),
      warnIfMissed: false,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(Duration(milliseconds: settleMilliseconds));
    return () {
      final vertical = tester
          .stateList<ScrollableState>(
            find.descendant(
              of: find.byType(ChatView),
              matching: find.byType(Scrollable),
            ),
          )
          .where((state) => state.position.axis == Axis.vertical)
          .toList();
      final scrolled = vertical
          .where((state) => state.position.maxScrollExtent > 0)
          .toList();
      return (scrolled.isNotEmpty ? scrolled : vertical).first.position;
    };
  }

  Finder replyQuoteOf(int messageId) => find.descendant(
    of: find.byWidgetPredicate(
      (widget) => widget is MessageBubble && widget.message.id == messageId,
    ),
    matching: find.byKey(const ValueKey('messageReplyOpenOriginal')),
  );

  double rowTopOf(WidgetTester tester, int messageId) {
    final finder = find.byKey(ValueKey('messageTextBubble-$messageId'));
    return finder.evaluate().isEmpty ? double.nan : tester.getRect(finder).top;
  }

  Future<void> settleTranscript(
    WidgetTester tester,
    ScrollPosition Function() readPos,
  ) async {
    double? last;
    var stable = 0;
    for (var i = 0; i < 30 && stable < 3; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      final pixels = readPos().pixels;
      stable = pixels == last ? stable + 1 : 0;
      last = pixels;
    }
  }

  Future<bool> pumpUntilGlow(WidgetTester tester) async {
    for (var i = 0; i < 24; i++) {
      await tester.pump(const Duration(milliseconds: 150));
      if (find.byType(MessageNavigationGlow).evaluate().isNotEmpty) return true;
    }
    return false;
  }

  /// Drags toward the newest message until the position stops moving.
  Future<void> dragToNewestEdge(
    WidgetTester tester,
    ScrollPosition Function() readPos,
  ) async {
    double? last;
    for (var i = 0; i < 8; i++) {
      final before = readPos().pixels;
      if (before == last) break;
      last = before;
      await tester.drag(
        find.byType(Scrollable).first,
        const Offset(0, -600),
        warnIfMissed: false,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(seconds: 1));
    }
  }

  Future<void> disposeChat(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
  }

  testWidgets('a jump\'s sweep scales with the ground it covers', (
    tester,
  ) async {
    final readPos = await pumpChat(tester, _edge, initialMessageId: 396);
    await settleTranscript(tester, readPos);

    await tester.tap(replyQuoteOf(396));
    await tester.pump();
    await settleTranscript(tester, readPos);
    expect(find.byKey(const ValueKey('messageTextBubble-390')), findsOneWidget);

    // The way back forces its alignment, so the sweep is measurable.
    debugChatJumpScrollDuration = Duration.zero;
    debugChatJumpScrollDistance = 0;
    await tester.tap(find.byKey(_arrowKey));
    await tester.pump();
    await settleTranscript(tester, readPos);

    final distance = debugChatJumpScrollDistance;
    expect(distance, greaterThan(0));
    expect(
      debugChatJumpRowTravel,
      lessThan(0),
      reason:
          'the reply source is newer than the quoted row, so the way back '
          'sweeps down the transcript (the row rises), not up it',
    );
    expect(
      debugChatJumpScrollDuration,
      Duration(milliseconds: (distance / 1.6).clamp(160.0, 460.0).round()),
      reason: 'the motion scales with the distance, not one fixed sweep',
    );
    expect(
      debugChatJumpScrollDuration,
      lessThanOrEqualTo(const Duration(milliseconds: 460)),
    );

    await disposeChat(tester);
  });

  testWidgets('a same-chat message link lands with the reply jump sweep', (
    tester,
  ) async {
    final readPos = await pumpChat(tester, _short);
    await settleTranscript(tester, readPos);

    await tester.tap(find.text(_linkTextFor(_short, 58), findRichText: true));
    await tester.pump();
    expect(
      await pumpUntilGlow(tester),
      isTrue,
      reason: 'a message link inside the chat marks its destination',
    );
    // The link names message 5, which lives outside the loaded window.
    expect(find.byKey(const ValueKey('messageTextBubble-5')), findsOneWidget);

    await disposeChat(tester);
  });

  testWidgets('a reply tap during the opening settle keeps its way back', (
    tester,
  ) async {
    // `_completeInitialScroll` runs a frame after the transcript's first page
    // and used to clear the jump origin outright. A reader who taps a reply
    // marker before that settle finished lost the target on the FIRST jump of
    // a visit — the reported "first tap goes to the newest message".
    final readPos = await pumpChat(
      tester,
      _long,
      initialMessageId: 350,
      settleMilliseconds: 120,
    );
    final sourceTop = rowTopOf(tester, 350);
    await tester.tap(replyQuoteOf(350));
    await tester.pump();
    await settleTranscript(tester, readPos);
    expect(find.byKey(_arrowKey), findsOneWidget);

    await tester.tap(find.byKey(_arrowKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(seconds: 1));
    await settleTranscript(tester, readPos);

    expect(
      rowTopOf(tester, 350),
      moreOrLessEquals(sourceTop, epsilon: 2),
      reason: 'the first arrow tap returns to the tapped reply source',
    );

    await disposeChat(tester);
  });

  testWidgets('the arrow returns to a reply source outside the jumped window', (
    tester,
  ) async {
    // Opening at 350 puts the source mid-screen; the quoted message 20 is far
    // enough behind that jumping there replaces the whole loaded window.
    final readPos = await pumpChat(tester, _long, initialMessageId: 350);
    await settleTranscript(tester, readPos);

    final sourceTop = rowTopOf(tester, 350);
    expect(sourceTop, greaterThan(60), reason: 'the source row is on screen');
    await tester.tap(replyQuoteOf(350));
    await tester.pump();
    await settleTranscript(tester, readPos);
    expect(
      find.byKey(const ValueKey('messageTextBubble-20')),
      findsOneWidget,
      reason: 'the jump reached the quoted message',
    );
    expect(find.byKey(_arrowKey), findsOneWidget);

    await tester.tap(find.byKey(_arrowKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(seconds: 1));
    await settleTranscript(tester, readPos);

    expect(
      rowTopOf(tester, 350),
      moreOrLessEquals(sourceTop, epsilon: 2),
      reason: 'the arrow returns to the row that carried the reply marker',
    );

    await disposeChat(tester);
  });

  testWidgets('the arrow retires at the newest edge of an anchored window', (
    tester,
  ) async {
    final readPos = await pumpChat(tester, _short);
    await settleTranscript(tester, readPos);

    // 55 quotes 20; the jump lands mid-window, and walking down to the newest
    // row then has to retire the arrow like any other arrival at the edge.
    await tester.tap(replyQuoteOf(55));
    await tester.pump();
    await settleTranscript(tester, readPos);
    expect(find.byKey(_arrowKey), findsOneWidget);

    await dragToNewestEdge(tester, readPos);
    expect(
      find.byKey(_arrowKey),
      findsNothing,
      reason: 'standing on the newest message retires the arrow',
    );
    expect(
      readPos().pixels,
      moreOrLessEquals(readPos().maxScrollExtent, epsilon: 0.5),
      reason: 'no empty scrollable room is left below the newest message',
    );

    await disposeChat(tester);
  });

  testWidgets(
    'an anchored window hands its newest edge back to the live tail',
    (tester) async {
      final readPos = await pumpChat(tester, _short);
      await settleTranscript(tester, readPos);

      // The jump to 20 loads the rows around it (50..1). Message 30, on screen,
      // links to 50 — the newest row that window holds — so the link lands the
      // reader at the loaded bottom while the window is still anchored.
      await tester.tap(replyQuoteOf(55));
      await tester.pump();
      await settleTranscript(tester, readPos);
      await tester.tap(find.text(_linkTextFor(_short, 30), findRichText: true));
      await tester.pump();
      await settleTranscript(tester, readPos);
      expect(
        find.byKey(const ValueKey('messageTextBubble-50')),
        findsOneWidget,
      );

      // Walk to the actual newest message, which pages 51..60 in behind the
      // anchored window.
      await dragToNewestEdge(tester, readPos);
      await tester.pump(const Duration(seconds: 1));
      expect(
        find.byKey(const ValueKey('messageTextBubble-60')),
        findsOneWidget,
      );
      expect(
        find.byKey(_arrowKey),
        findsNothing,
        reason: 'the arrow retires once the newest row is on screen',
      );

      await disposeChat(tester);
    },
  );
  testWidgets('a jump landing next to the tail still leaves the arrow up', (
    tester,
  ) async {
    // 59 quotes 57: the landing sits one row above the newest message, which a
    // center-keyed sliver still reports as "at the newest edge" through its
    // clamped extent. Vetoing the arrow on that made the `!show` branch drop
    // the return target the jump had just recorded, so the tap fell through to
    // the newest message — and only the FIRST jump of a visit, because nothing
    // re-armed the origin afterwards.
    final readPos = await pumpChat(tester, _short);
    await settleTranscript(tester, readPos);
    final sourceTop = rowTopOf(tester, 59);
    expect(sourceTop, greaterThan(0), reason: 'the source row is on screen');

    await tester.tap(replyQuoteOf(59));
    await tester.pump();
    await settleTranscript(tester, readPos);
    expect(find.byKey(const ValueKey('messageTextBubble-57')), findsOneWidget);
    expect(
      find.byKey(_arrowKey),
      findsOneWidget,
      reason: 'a jump always leaves the arrow up',
    );

    await tester.tap(find.byKey(_arrowKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(seconds: 1));
    await settleTranscript(tester, readPos);

    expect(
      rowTopOf(tester, 59),
      moreOrLessEquals(sourceTop, epsilon: 2),
      reason: 'the arrow returns to the row that carried the reply marker',
    );

    await disposeChat(tester);
  });

  testWidgets(
    'the unread pill returns to the reply jump origin, not the newest row',
    (tester) async {
      // A chat with unread messages shows the NEW-MESSAGES PILL at the bottom
      // right instead of the bare arrow. The pill used to send every tap to
      // the newest message, dropping the return target a reply jump had just
      // recorded — the reported "tap the reply marker, then the jump button,
      // and it lands on the newest message".
      final readPos = await pumpChat(tester, _unreadChat);
      await settleTranscript(tester, readPos);

      final sourceTop = rowTopOf(tester, 396);
      expect(
        sourceTop,
        greaterThan(0),
        reason: 'the reply source is on screen',
      );
      await tester.tap(replyQuoteOf(396));
      await tester.pump();
      await settleTranscript(tester, readPos);
      expect(
        find.byKey(const ValueKey('messageTextBubble-300')),
        findsOneWidget,
        reason: 'the reply jump reached the quoted message',
      );
      final pill = find.byKey(ChatNewMessagesControlShell.unreadBadgeKey);
      expect(
        pill,
        findsOneWidget,
        reason: 'unread messages leave the pill as the page-down control',
      );

      await tester.tap(pill);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(seconds: 1));
      await settleTranscript(tester, readPos);

      expect(
        rowTopOf(tester, 396),
        moreOrLessEquals(sourceTop, epsilon: 2),
        reason: 'the first tap returns to the reply source, not the newest row',
      );
      expect(
        rowTopOf(tester, _unreadChat.newest),
        isNaN,
        reason: 'the newest message must not be mounted by that tap',
      );

      await disposeChat(tester);
    },
  );

  /// Whether the landing sweep is painted on the entry that holds [messageId].
  bool glowOn(int messageId) => find
      .byWidgetPredicate((widget) {
        if (widget is! MessageNavigationGlow) return false;
        final key = widget.key;
        return key is ValueKey<String> &&
            key.value.startsWith('messageNavigationGlow-$messageId-');
      })
      .evaluate()
      .isNotEmpty;

  /// A real 1x1 PNG per album member, so the photo tiles resolve a local path
  /// instead of arming download timers this fixture's transport cannot serve.
  void seedAlbumImages() {
    const pngBase64 =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';
    for (final id in {
      ..._albumChat.album,
      ..._albumAway.album,
      ..._newestAlbum.album,
    }) {
      final file = File('/tmp/mithka-jump-album-$id.png')
        ..writeAsBytesSync(base64Decode(pngBase64));
      addTearDown(() {
        if (file.existsSync()) file.deleteSync();
      });
      TdFileCenter.shared.rememberForTest(0, _albumFileId(id), file.path);
    }
  }

  testWidgets(
    'the arrow returns to the bottom edge and marks the reply source',
    (tester) async {
      // The reader stands at the newest edge and taps a reply marker on a row
      // near the bottom (397 quotes 300 from far behind). The return must land
      // back on the bottom edge — the row where it was — and mark it, without
      // the restore-then-reanchor double motion.
      final readPos = await pumpChat(tester, _bottom);
      await settleTranscript(tester, readPos);
      final sourceTop = rowTopOf(tester, 397);
      expect(
        sourceTop,
        greaterThan(0),
        reason: 'the reply source is on screen',
      );

      await tester.tap(replyQuoteOf(397));
      await tester.pump();
      await settleTranscript(tester, readPos);
      expect(
        find.byKey(const ValueKey('messageTextBubble-300')),
        findsOneWidget,
        reason: 'the reply jump reached the quoted message',
      );
      expect(find.byKey(_arrowKey), findsOneWidget);

      await tester.tap(find.byKey(_arrowKey));
      await tester.pump();
      // The return must not flash the row at the top of the viewport on its
      // way back: the old restore-then-reanchor path staged the row at the
      // transcript centre (the top of the screen) for a frame before
      // animating it down, then re-anchored the tail — a visible flicker.
      var minTop = double.infinity;
      var sawGlow = false;
      var glowOnSource = false;
      for (var i = 0; i < 24; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        final top = rowTopOf(tester, 397);
        if (!top.isNaN) minTop = math.min(minTop, top);
        if (glowOn(397)) {
          sawGlow = true;
          glowOnSource = true;
        } else if (find.byType(MessageNavigationGlow).evaluate().isNotEmpty) {
          sawGlow = true;
        }
      }
      expect(
        minTop,
        greaterThan(sourceTop - 120),
        reason: 'the return never flashes the row at the top of the screen',
      );
      expect(
        sawGlow,
        isTrue,
        reason: 'the return marks the row that carried the reply marker',
      );
      expect(
        glowOnSource,
        isTrue,
        reason: 'the mark sits on the reply source, not the newest row',
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(seconds: 1));
      await settleTranscript(tester, readPos);

      expect(
        rowTopOf(tester, 397),
        moreOrLessEquals(sourceTop, epsilon: 2),
        reason: 'the return lands where the reader left',
      );
      expect(
        readPos().pixels,
        moreOrLessEquals(readPos().maxScrollExtent, epsilon: 12),
        reason: 'the return lands flush with the newest edge',
      );
      expect(
        find.byKey(_arrowKey),
        findsNothing,
        reason: 'standing on the newest edge retires the arrow',
      );

      await disposeChat(tester);
    },
  );

  testWidgets('the newest message reply returns to the bottom and marks it', (
    tester,
  ) async {
    // The newest message itself carries the reply marker: the return is a
    // plain return to the bottom edge, and it must still mark the row.
    final readPos = await pumpChat(tester, _newestReply);
    await settleTranscript(tester, readPos);
    final sourceTop = rowTopOf(tester, 400);
    expect(sourceTop, greaterThan(0), reason: 'the reply source is on screen');

    await tester.tap(replyQuoteOf(400));
    await tester.pump();
    await settleTranscript(tester, readPos);
    expect(find.byKey(_arrowKey), findsOneWidget);

    await tester.tap(find.byKey(_arrowKey));
    await tester.pump();
    expect(
      await pumpUntilGlow(tester),
      isTrue,
      reason: 'the return marks the newest row that carried the marker',
    );
    expect(glowOn(400), isTrue);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(seconds: 1));
    await settleTranscript(tester, readPos);

    expect(
      rowTopOf(tester, 400),
      moreOrLessEquals(sourceTop, epsilon: 2),
      reason: 'the return lands where the reader left',
    );
    expect(
      readPos().pixels,
      moreOrLessEquals(readPos().maxScrollExtent, epsilon: 12),
      reason: 'the return lands flush with the newest edge',
    );

    await disposeChat(tester);
  });

  testWidgets(
    'an album reply marker returns to the album, not the newest row',
    (tester) async {
      // The album's reply marker carries the album's FIRST message id (395),
      // while the transcript entry is keyed by its LAST one (397). Looking the
      // raw id up in the mounted-entry maps found nothing, so the return fell
      // through to the newest message instead of the album.
      seedAlbumImages();
      final readPos = await pumpChat(tester, _albumChat);
      await settleTranscript(tester, readPos);
      final marker = find.byKey(const ValueKey('messageAlbumReplyQuote-395'));
      expect(
        marker,
        findsOneWidget,
        reason: 'the album reply marker is on screen',
      );
      final markerTop = tester.getRect(marker).top;

      await tester.tap(marker);
      await tester.pump();
      await settleTranscript(tester, readPos);
      expect(
        find.byKey(const ValueKey('messageTextBubble-300')),
        findsOneWidget,
        reason: 'the reply jump reached the quoted message',
      );
      expect(find.byKey(_arrowKey), findsOneWidget);

      await tester.tap(find.byKey(_arrowKey));
      await tester.pump();
      expect(
        await pumpUntilGlow(tester),
        isTrue,
        reason: 'the return marks the album that carried the marker',
      );
      expect(
        glowOn(397),
        isTrue,
        reason: 'the mark sits on the album entry (keyed by its last message)',
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(seconds: 1));
      await settleTranscript(tester, readPos);

      expect(
        tester.getRect(marker).top,
        moreOrLessEquals(markerTop, epsilon: 2),
        reason: 'the return lands on the album, not the newest message',
      );
      expect(
        readPos().pixels,
        moreOrLessEquals(readPos().maxScrollExtent, epsilon: 12),
        reason: 'the return lands flush with the newest edge',
      );

      await disposeChat(tester);
    },
  );

  testWidgets(
    'an album reply marker joins its entry key across a window-replacing jump',
    (tester) async {
      // The marker on album member 350 carries the album's first id while the
      // entry is keyed by its last (352). Jumping to 20 replaces the loaded
      // window; the return must still recognize the reloaded album entry and
      // land there instead of falling through to the newest message.
      seedAlbumImages();
      final readPos = await pumpChat(tester, _albumAway, initialMessageId: 350);
      await settleTranscript(tester, readPos);
      final marker = find.byKey(const ValueKey('messageAlbumReplyQuote-350'));
      expect(marker, findsOneWidget);
      final markerTop = tester.getRect(marker).top;

      await tester.tap(marker);
      await tester.pump();
      await settleTranscript(tester, readPos);
      expect(
        find.byKey(const ValueKey('messageTextBubble-20')),
        findsOneWidget,
        reason: 'the jump reached the quoted message outside the window',
      );
      expect(find.byKey(_arrowKey), findsOneWidget);

      await tester.tap(find.byKey(_arrowKey));
      await tester.pump();
      expect(
        await pumpUntilGlow(tester),
        isTrue,
        reason: 'the return marks the reloaded album entry',
      );
      expect(
        glowOn(352),
        isTrue,
        reason: 'the mark sits on the entry keyed by its last message',
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(seconds: 1));
      await settleTranscript(tester, readPos);
      expect(
        tester.getRect(marker).top,
        moreOrLessEquals(markerTop, epsilon: 2),
        reason: 'the return lands back on the album',
      );

      await disposeChat(tester);
    },
  );

  testWidgets(
    'a newest-album reply marker returns to the bottom from slightly off-edge',
    (tester) async {
      // Origin is the first message of the newest album (398) and the reader
      // starts slightly off the newest edge, so atBottom is false. The entry's
      // last id (400) is the newest message; the return must still hand the
      // window back to the live tail and retire the arrow.
      seedAlbumImages();
      final readPos = await pumpChat(tester, _newestAlbum);
      await settleTranscript(tester, readPos);
      await tester.drag(
        find.byType(Scrollable).first,
        const Offset(0, 100),
        warnIfMissed: false,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await settleTranscript(tester, readPos);
      expect(
        readPos().pixels,
        lessThan(readPos().maxScrollExtent - 20),
        reason: 'the reader starts slightly off the newest edge',
      );

      final marker = find.byKey(const ValueKey('messageAlbumReplyQuote-398'));
      expect(marker, findsOneWidget);
      await tester.tap(marker);
      await tester.pump();
      await settleTranscript(tester, readPos);
      expect(
        find.byKey(const ValueKey('messageTextBubble-300')),
        findsOneWidget,
      );
      expect(find.byKey(_arrowKey), findsOneWidget);

      await tester.tap(find.byKey(_arrowKey));
      await tester.pump();
      expect(
        await pumpUntilGlow(tester),
        isTrue,
        reason: 'the return marks the album entry',
      );
      expect(glowOn(400), isTrue);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(seconds: 1));
      await settleTranscript(tester, readPos);

      expect(
        readPos().pixels,
        moreOrLessEquals(readPos().maxScrollExtent, epsilon: 12),
        reason: 'the return lands flush with the newest edge',
      );
      expect(
        find.byKey(_arrowKey),
        findsNothing,
        reason: 'standing on the newest edge retires the arrow',
      );

      await disposeChat(tester);
    },
  );
}
