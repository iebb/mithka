// The page-down arrow's return target, the reference client's `returnToMessageId`.
//
// Tapping a reply marker jumps to the quoted message; the reference client then remembers
// the message the reader TAPPED (`fromMessageId` → `returnToMessageId`), and
// `onPageDownClicked` scrolls back to it with `select = true`. Two properties
// keep that honest and both were missing here:
//
//   * the target is that exact message and the RETURN marks it on arrival —
//     an offset anchor landed the reader next to it with no confirmation;
//   * every jump ASSIGNS the target (`returnToMessageId = fromMessageId`), so a
//     second jump replaces it instead of walking back to the first one;
//   * the arrow appears when the jump lands (`canShowPagedownButton = true;
//     updatePagedownButtonVisibility(true)`), not only after a later scroll.
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/chat/chat_view.dart';
import 'package:mithka/chat/message_navigation_glow.dart';
import 'package:mithka/chat/messages/message_bubble.dart';
import 'package:mithka/l10n/app_locale_controller.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/ai_translation/translation_controller.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _chatId = 77;
const _newest = 40;
const _arrowKey = ValueKey('chat-jump-to-bottom');

Map<String, dynamic> _message(int id, {int? replyTo}) => {
  '@type': 'message',
  'id': id,
  'chat_id': _chatId,
  'date': 1700000000 + id,
  'is_outgoing': false,
  if (replyTo != null)
    'reply_to': {
      '@type': 'messageReplyToMessage',
      'message_id': replyTo,
      'chat_id': _chatId,
    },
  'content': {
    '@type': 'messageText',
    'text': {'@type': 'formattedText', 'text': 'm $id'},
  },
};

/// Message ids whose replies point at a different message: 30 → 4, 8 → 2.
/// Both are reachable from the reader's positions below, which is what lets a
/// second jump happen before the first one's target is spent.
const _replies = {30: 4, 8: 2};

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
              return {
                '@type': 'chat',
                'id': _chatId,
                'type': {'@type': 'chatTypePrivate', 'user_id': 77},
                'title': 'Chat',
                'unread_count': 0,
              };
            case 'getChatHistory':
              if ((request['offset'] as num? ?? 0) > 0) {
                return {'@type': 'messages', 'messages': []};
              }
              return {
                '@type': 'messages',
                'messages': [
                  for (var i = _newest; i >= 1; i--)
                    _message(i, replyTo: _replies[i]),
                ],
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
    WidgetTester tester, {
    int? initialMessageId,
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
            chatId: _chatId,
            title: 'Chat',
            initialMessageId: initialMessageId,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(seconds: 1));
    // A real finger scroll is what finishes the entrance (the transcript only
    // accepts pointers once its initial pivot has settled).
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 120));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(seconds: 1));
    // Re-read on every call: a re-pivot swaps the Scrollable's position, so a
    // cached ScrollPosition keeps stale metrics.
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

  // The marker is a sibling of the text bubble inside the same MessageBubble.
  Finder replyQuoteOf(int messageId) => find.descendant(
    of: find.byWidgetPredicate(
      (widget) => widget is MessageBubble && widget.message.id == messageId,
    ),
    matching: find.byKey(const ValueKey('messageReplyOpenOriginal')),
  );

  // The landing sweep is painted on the transcript entry that holds the
  // message, so the glow itself is the mark; the row's position below says
  // which message it landed on.
  Finder landingGlow() => find.byType(MessageNavigationGlow);

  /// Pumps until the landing sweep shows up (the return finishes on an awaited
  /// jump, so the frame it paints is not a fixed number of pumps away).
  Future<bool> pumpUntilLandingGlow(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 150));
      if (landingGlow().evaluate().isNotEmpty) return true;
    }
    return false;
  }

  /// Pumps until the transcript stops moving. A jump lands and then a
  /// correction pass (session anchor maintenance / initial positioning) can
  /// still shift the viewport, so "where the reader stands" is only meaningful
  /// once the pixels are stable.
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

  double rowTopOf(WidgetTester tester, int messageId) {
    final finder = find.byKey(ValueKey('messageTextBubble-$messageId'));
    return finder.evaluate().isEmpty ? double.nan : tester.getRect(finder).top;
  }

  testWidgets('the arrow returns to the message whose reply was tapped', (
    tester,
  ) async {
    // Open the chat ON message 30 — the row whose reply is tapped — so the
    // reader stands mid-history: returning to it and going to the newest
    // message are different pages.
    final readPos = await pumpChat(tester, initialMessageId: 30);
    await settleTranscript(tester, readPos);
    final topBeforeJump = rowTopOf(tester, 30);
    expect(topBeforeJump, greaterThan(-1), reason: 'opened on the source row');

    // The reader taps the reply marker on message 30.
    await tester.tap(replyQuoteOf(30));
    await tester.pump();
    await settleTranscript(tester, readPos);
    expect(
      readPos().pixels,
      lessThan(readPos().maxScrollExtent - 100),
      reason: 'the reply jump left the newest edge',
    );
    // The reference client refreshes the arrow inside `scrollToMessageId`.
    expect(
      find.byKey(_arrowKey),
      findsOneWidget,
      reason: 'the way back exists as soon as the jump lands',
    );

    await tester.tap(find.byKey(_arrowKey));
    await tester.pump();
    // The landing mark is short-lived: catch it while it is on screen.
    expect(
      await pumpUntilLandingGlow(tester),
      isTrue,
      reason:
          'the reference client returns with select = true and marks the row',
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(seconds: 1));

    // Back on the message that carried the marker — NOT the newest message and
    // not the quoted one: it sits exactly where the reader left it.
    expect(
      rowTopOf(tester, 30),
      moreOrLessEquals(topBeforeJump, epsilon: 2),
      reason: 'the return put the tapped message back where it was',
    );
    expect(
      readPos().pixels,
      lessThan(readPos().maxScrollExtent - 100),
      reason: 'the return did not fall through to the newest message',
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
  });

  testWidgets('a second jump replaces the return target', (tester) async {
    final readPos = await pumpChat(tester);
    await settleTranscript(tester, readPos);

    // First jump: the reply on 30, from the newest edge. Its target is 30.
    await tester.tap(replyQuoteOf(30));
    await tester.pump();
    await settleTranscript(tester, readPos);
    expect(readPos().pixels, lessThan(readPos().maxScrollExtent - 100));

    // Second jump without spending the first one: 8 → 2, tapped from the page
    // the first jump landed on. The reference client ASSIGNS the target on every jump, so
    // the arrow must follow this one instead of the first.
    for (var i = 0; i < 6; i++) {
      debugPrint(
        'DBG[$i] hit=${replyQuoteOf(8).hitTestable().evaluate().length} '
        'bubbleHit=${find.byKey(const ValueKey('messageTextBubble-8')).hitTestable().evaluate().length} '
        'rect=${tester.getRect(replyQuoteOf(8))} pixels=${readPos().pixels}',
      );
      await tester.pump(const Duration(milliseconds: 400));
    }
    // The frame the reader actually tapped from: the first jump's sweep may
    // still be settling when the row is first measured above.
    final topBeforeSecondJump = rowTopOf(tester, 8);
    expect(topBeforeSecondJump, greaterThan(-1));
    await tester.tap(replyQuoteOf(8), warnIfMissed: false);
    await tester.pump();
    debugPrint(
      'DBG after tap pixels=${readPos().pixels} target=${readPos().maxScrollExtent}',
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(seconds: 1));

    await tester.tap(find.byKey(_arrowKey));
    await tester.pump();
    expect(
      await pumpUntilLandingGlow(tester),
      isTrue,
      reason: 'the arrow returns to the most recent jump source',
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(seconds: 1));
    // 8 comes back to exactly where the reader left it. Keeping the FIRST
    // target would have taken the arrow back to 30's page instead.
    expect(
      rowTopOf(tester, 8),
      moreOrLessEquals(topBeforeSecondJump, epsilon: 2),
      reason: 'the return follows the latest jump source',
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
  });
}
