//
//  bot_topic_island_state_test.dart
//
//  The bot forum All view's "new topic" island: the tall card is docked under
//  the newest message, the compact corner plus replaces it whenever the
//  transcript does not rest at the newest edge (including an opening that
//  parks elsewhere), the shared plus badge flies between the two slots inside
//  the overlay, and the landed circle lines up with the jump button beside it.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/channels/bot_topic_prompt.dart';
import 'package:mithka/chat/chat_unread_progress.dart';
import 'package:mithka/chat/chat_view.dart';
import 'package:mithka/l10n/app_locale_controller.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/ai_translation/translation_controller.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _chatId = 777;
const _peerId = 777;
const _cardKey = ValueKey('bot-topic-new-topic-button');
const _cornerKey = ValueKey('chat-new-topic-corner-button');
const _plusKey = ValueKey('chat-new-topic-flying-plus');
const _jumpKey = ValueKey('chat-jump-to-bottom');

Map<String, dynamic> _message(int id) => {
  '@type': 'message',
  'id': id,
  'chat_id': _chatId,
  'date': 1700000000 + id * 21600,
  'is_outgoing': false,
  'sender_id': {'@type': 'messageSenderUser', 'user_id': _peerId},
  'content': {
    '@type': 'messageText',
    'text': {'@type': 'formattedText', 'text': 'message $id'},
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final updates = StreamController<Map<String, dynamic>>.broadcast();
  var unreadCount = 0;
  var messageCount = 12;

  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async => switch (request['@type']) {
          'getMe' => {'@type': 'user', 'id': 1, 'first_name': 'Me'},
          'getChat' => {
            '@type': 'chat',
            'id': _chatId,
            'type': {'@type': 'chatTypePrivate', 'user_id': _peerId},
            'title': 'Topics Bot',
            'unread_count': unreadCount,
            'last_read_inbox_message_id': messageCount - unreadCount,
          },
          'getUser' => {
            '@type': 'user',
            'id': _peerId,
            'first_name': 'Topics Bot',
            'type': {
              '@type': 'userTypeBot',
              'has_topics': true,
              'allows_users_to_create_topics': true,
            },
          },
          'getChatHistory' =>
            request['only_local'] == true
                ? <String, dynamic>{'@type': 'messages', 'messages': []}
                : {
                    '@type': 'messages',
                    'messages': [
                      for (var id = messageCount; id >= 1; id--) _message(id),
                    ],
                  },
          'getConnectionState' => {'@type': 'connectionStateReady'},
          _ => {'@type': 'ok'},
        },
        send: (_) async {},
        updates: updates.stream,
      ),
    );
  });

  tearDownAll(() async {
    await TdClient.shared.closeProxy();
    await updates.close();
  });

  setUp(() {
    clearChatMemoryCaches();
    unreadCount = 0;
    messageCount = 12;
  });

  Future<void> pumpChat(WidgetTester tester, {bool settle = true}) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    tester.view.viewInsets = FakeViewPadding.zero;
    FocusManager.instance.primaryFocus?.unfocus();
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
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
          home: const ChatView(chatId: _chatId, title: 'Topics Bot'),
        ),
      ),
    );
    await tester.pump();
    if (!settle) return;
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  ScrollPosition transcript(WidgetTester tester) {
    final states = tester
        .stateList<ScrollableState>(
          find.descendant(
            of: find.byType(ChatView),
            matching: find.byType(Scrollable),
          ),
        )
        .where((s) => s.position.axis == Axis.vertical)
        .toList();
    final scrolled = states.where((s) => s.position.maxScrollExtent > 0);
    return (scrolled.isNotEmpty ? scrolled : states).first.position;
  }

  Future<void> scrollUp(WidgetTester tester) async {
    final gesture = await tester.startGesture(const Offset(195, 300));
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(const Offset(0, 40));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pump();
    for (var i = 0; i < 16; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> teardownChat(WidgetTester tester) async {
    while (tester.takeException() != null) {}
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
  }

  testWidgets('the tail reserves the measured card height on its first frame', (
    tester,
  ) async {
    // A large text scale makes the card taller than the constant the tail used
    // to reserve before the card had laid out; the first frame with the card
    // must already park the newest message one gap above it.
    unreadCount = 5;
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpChat(tester, settle: false);
    double? firstGap;
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 30));
      final cardFinder = find.byKey(_cardKey);
      final msgFinder = find.byKey(ValueKey('message-$messageCount'));
      if (firstGap == null &&
          cardFinder.evaluate().isNotEmpty &&
          msgFinder.evaluate().isNotEmpty) {
        final opacity = tester
            .widget<Opacity>(
              find
                  .ancestor(of: cardFinder, matching: find.byType(Opacity))
                  .first,
            )
            .opacity;
        if (opacity > 0) {
          firstGap =
              tester.getRect(cardFinder).top - tester.getRect(msgFinder).bottom;
        }
      }
    }
    expect(firstGap, isNotNull);
    expect(
      firstGap,
      moreOrLessEquals(botTopicIslandGap, epsilon: 2),
      reason: 'the card appeared overlapping the newest message',
    );
    await teardownChat(tester);
  }, skip: false);

  testWidgets('opening away from the newest edge shows the compact plus', (
    tester,
  ) async {
    messageCount = 60;
    await pumpChat(tester);
    await tester.pumpAndSettle();
    await scrollUp(tester);
    expect(
      transcript(tester).pixels,
      lessThan(transcript(tester).maxScrollExtent),
    );
    await teardownChat(tester);

    // Reopen: the session scroll snapshots restore the scrolled-up position.
    await pumpChat(tester);
    await tester.pumpAndSettle();
    expect(
      transcript(tester).pixels,
      lessThan(transcript(tester).maxScrollExtent - 50),
      reason: 'the reopened chat must restore the scrolled-up position',
    );
    final cardOpacity = tester
        .widget<Opacity>(
          find
              .ancestor(
                of: find.byKey(_cardKey),
                matching: find.byType(Opacity),
              )
              .first,
        )
        .opacity;
    expect(cardOpacity, 0, reason: 'the tall card belongs to the newest edge');
    expect(find.byKey(_cornerKey), findsOneWidget);
    expect(find.byKey(_jumpKey), findsOneWidget);
    final plus = tester.getRect(find.byKey(_plusKey));
    final corner = tester.getRect(find.byKey(_cornerKey));
    expect(plus.width, moreOrLessEquals(botTopicCornerBadgeSize, epsilon: 0.5));
    expect(plus.center.dx, moreOrLessEquals(corner.center.dx, epsilon: 0.5));
    expect(plus.center.dy, moreOrLessEquals(corner.center.dy, epsilon: 0.5));
    await teardownChat(tester);
  });

  testWidgets('the landed circle aligns with the jump button and its shadow', (
    tester,
  ) async {
    messageCount = 60;
    await pumpChat(tester);
    await tester.pumpAndSettle();
    // At rest the shared badge sits on the card glyph's corner (the small
    // badge in the card's upper half), not on the corner slot.
    final card = tester.getRect(find.byKey(_cardKey));
    final badge = tester.getRect(find.byKey(_plusKey));
    expect(
      badge.width,
      moreOrLessEquals(botTopicCardBadgeSize, epsilon: 0.5),
      reason: 'the resting badge must be the card glyph badge',
    );
    expect(badge.center.dx, greaterThan(card.left));
    expect(badge.center.dx, lessThan(card.right));
    expect(badge.center.dy, greaterThan(card.top));
    expect(
      badge.center.dy,
      lessThan(card.top + botTopicCardGlyphSize + 2 * AppSpacing.lg),
      reason: 'the resting badge belongs to the card glyph, not the corner',
    );

    await scrollUp(tester);
    final jump = tester.getRect(find.byKey(_jumpKey));
    final corner = tester.getRect(find.byKey(_cornerKey));
    final plus = tester.getRect(find.byKey(_plusKey));
    expect(plus.width, moreOrLessEquals(jump.width, epsilon: 0.5));
    expect(plus.height, moreOrLessEquals(jump.height, epsilon: 0.5));
    expect(plus.bottom, moreOrLessEquals(jump.bottom, epsilon: 0.5));
    expect(plus.center.dx, moreOrLessEquals(corner.center.dx, epsilon: 0.5));
    expect(plus.center.dy, moreOrLessEquals(corner.center.dy, epsilon: 0.5));
    expect(
      corner.right,
      lessThanOrEqualTo(jump.left),
      reason: 'the plus rides left of the jump button',
    );
    expect(
      jump.left - plus.right,
      moreOrLessEquals(8, epsilon: 0.5),
      reason: 'the jump circle keeps its original gap and position',
    );
    // Same shadow recipe as the jump button (alpha .12, blur 8, offset 0,2).
    final plusBox = tester.widget<Container>(
      find
          .descendant(
            of: find.byKey(_plusKey),
            matching: find.byType(Container),
          )
          .first,
    );
    final plusShadow = (plusBox.decoration! as BoxDecoration).boxShadow!.single;
    final jumpBox = tester.widget<Container>(
      find
          .descendant(
            of: find.byKey(_jumpKey),
            matching: find.byType(Container),
          )
          .first,
    );
    final jumpShadow = (jumpBox.decoration! as BoxDecoration).boxShadow!.single;
    expect(
      plusShadow.color.a,
      moreOrLessEquals(jumpShadow.color.a, epsilon: 0.01),
    );
    expect(plusShadow.blurRadius, jumpShadow.blurRadius);
    expect(plusShadow.offset, jumpShadow.offset);
    await teardownChat(tester);
  });

  testWidgets('the flight between the two slots stays inside the overlay', (
    tester,
  ) async {
    messageCount = 60;
    await pumpChat(tester);
    await tester.pumpAndSettle();
    final overlay = tester.getRect(find.byType(ChatView));
    final gesture = await tester.startGesture(const Offset(195, 300));
    var sawMidFlight = false;
    for (var i = 0; i < 14; i++) {
      await gesture.moveBy(const Offset(0, 45));
      await tester.pump(const Duration(milliseconds: 16));
      final finder = find.byKey(_plusKey);
      if (finder.evaluate().isEmpty) continue;
      final rect = tester.getRect(finder);
      expect(rect.left, greaterThanOrEqualTo(overlay.left - 0.5));
      expect(rect.top, greaterThanOrEqualTo(overlay.top - 0.5));
      expect(rect.right, lessThanOrEqualTo(overlay.right + 0.5));
      expect(rect.bottom, lessThanOrEqualTo(overlay.bottom + 0.5));
      if (rect.width > botTopicCardBadgeSize + 1 &&
          rect.width < botTopicCornerBadgeSize - 1) {
        sawMidFlight = true;
      }
    }
    await gesture.up();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      final finder = find.byKey(_plusKey);
      if (finder.evaluate().isEmpty) continue;
      final rect = tester.getRect(finder);
      expect(rect.left, greaterThanOrEqualTo(overlay.left - 0.5));
      expect(rect.top, greaterThanOrEqualTo(overlay.top - 0.5));
      expect(rect.right, lessThanOrEqualTo(overlay.right + 0.5));
      expect(rect.bottom, lessThanOrEqualTo(overlay.bottom + 0.5));
    }
    expect(sawMidFlight, isTrue, reason: 'the badge should morph mid-flight');
    await teardownChat(tester);
  });

  testWidgets('the compact plus hugs the unread-messages pill', (tester) async {
    messageCount = 60;
    await pumpChat(tester);
    await tester.pumpAndSettle();
    await scrollUp(tester);
    updates.add({'@type': 'updateNewMessage', 'message': _message(61)});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    final badge = find.byKey(ChatNewMessagesControlShell.unreadBadgeKey);
    expect(badge, findsOneWidget);
    final plus = tester.getRect(find.byKey(_plusKey));
    final pill = tester.getRect(badge);
    expect(
      pill.left - plus.right,
      moreOrLessEquals(8, epsilon: 0.8),
      reason: 'the unread pill keeps the same gap as the jump circle',
    );
    await teardownChat(tester);
  });
}
