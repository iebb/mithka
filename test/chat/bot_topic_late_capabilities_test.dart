//
//  bot_topic_late_capabilities_test.dart
//
//  The bot-topic flags (userTypeBot.has_topics /
//  allows_users_to_create_topics) arrive asynchronously with the chat
//  header, while the transcript can already be live — a restored session
//  paints immediately, and even a cold open interleaves the header's
//  getUser with the history load. The new-topic island card must still
//  appear whenever a manageable bot-topic All view rests at the newest
//  edge, and a partial first getUser (no topic flags) must be corrected
//  by a later refresh.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/chat/chat_view.dart';
import 'package:mithka/l10n/app_locale_controller.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/ai_translation/translation_controller.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _chatId = 778;
const _peerId = 778;
const _cardKey = ValueKey('bot-topic-new-topic-button');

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

Map<String, dynamic> _user({required bool topics}) => {
  '@type': 'user',
  'id': _peerId,
  'first_name': 'Topics Bot',
  'type': {
    '@type': 'userTypeBot',
    if (topics) 'has_topics': true,
    if (topics) 'allows_users_to_create_topics': true,
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final updates = StreamController<Map<String, dynamic>>.broadcast();

  // The user object the first getUser serves, and the one later refreshes
  // see. The first answer can be partial (a legacy cached user without the
  // topic flags); a later getUser (or an updateUser) carries the real ones.
  var firstUserHasTopics = true;
  var refreshedUserHasTopics = true;
  var userRefreshCount = 0;

  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async {
          final type = request['@type'] as String? ?? '';
          if (type == 'getUser') userRefreshCount++;
          return switch (type) {
            'getMe' => {'@type': 'user', 'id': 1, 'first_name': 'Me'},
            'getChat' => {
              '@type': 'chat',
              'id': _chatId,
              'type': {'@type': 'chatTypePrivate', 'user_id': _peerId},
              'title': 'Topics Bot',
              'unread_count': 0,
            },
            'getUser' => _user(
              topics: userRefreshCount <= 1
                  ? firstUserHasTopics
                  : refreshedUserHasTopics,
            ),
            'getUserFullInfo' => {'@type': 'userFullInfo'},
            'getChatHistory' =>
              request['only_local'] == true
                  ? <String, dynamic>{'@type': 'messages', 'messages': []}
                  : {
                      '@type': 'messages',
                      'messages': [
                        for (var id = 12; id >= 1; id--) _message(id),
                      ],
                    },
            'getConnectionState' => {'@type': 'connectionStateReady'},
            _ => {'@type': 'ok'},
          };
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
    firstUserHasTopics = true;
    refreshedUserHasTopics = true;
    userRefreshCount = 0;
    clearChatMemoryCaches();
  });

  Future<void> pumpChat(WidgetTester tester) async {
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
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  double cardOpacity(WidgetTester tester) => tester
      .widget<Opacity>(
        find
            .ancestor(of: find.byKey(_cardKey), matching: find.byType(Opacity))
            .first,
      )
      .opacity;

  testWidgets('a live updateUser that grants the topic flags mounts the card', (
    tester,
  ) async {
    // The first getUser answers with the flags already true, but the
    // flags then flip off and back on through the live update path —
    // the exact sequence a partial cached user followed by TDLib's
    // refreshed user produces.
    firstUserHasTopics = true;
    await pumpChat(tester);
    expect(find.byKey(_cardKey), findsOneWidget);
    expect(cardOpacity(tester), 1);

    // TDLib refreshes the peer: a partial user object (the cached user
    // predates the bot's topics) arrives first and would hide the card
    // until some later change — the reported intermittent miss.
    updates.add({'@type': 'updateUser', 'user': _user(topics: false)});
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byKey(_cardKey), findsNothing);

    // The refreshed user restores the real capabilities.
    updates.add({'@type': 'updateUser', 'user': _user(topics: true)});
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byKey(_cardKey), findsOneWidget);
    expect(cardOpacity(tester), 1);
    while (tester.takeException() != null) {}
  });

  testWidgets(
    'a partial first getUser is corrected by a later getUser refresh',
    (tester) async {
      // The first getUser returns a user object without the topic flags
      // (a stale TDLib cache); a later getUser serves the real bot.
      firstUserHasTopics = false;
      refreshedUserHasTopics = true;
      await pumpChat(tester);
      await tester.pumpAndSettle();
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byKey(_cardKey), findsOneWidget);
      expect(cardOpacity(tester), 1);
      while (tester.takeException() != null) {}
    },
  );

  testWidgets(
    'late-arriving capabilities still dock the card under the newest message',
    (tester) async {
      // The chat opens against a partial cached user: the transcript goes
      // live and rests at the newest edge with no island footprint (the
      // refresh finds nothing to change either). The capabilities then
      // arrive (a live updateUser carrying the refreshed bot), so the
      // island's footprint is applied to a transcript that already rests
      // at the old bottom. The feed must re-dock and the tall card — not
      // the compact corner circle — must own the newest edge.
      firstUserHasTopics = false;
      refreshedUserHasTopics = false;
      await pumpChat(tester);
      expect(find.byKey(_cardKey), findsNothing);
      final newest = find.byKey(const ValueKey('message-12'));
      expect(newest, findsOneWidget);

      updates.add({'@type': 'updateUser', 'user': _user(topics: true)});
      await tester.pump();
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();
      expect(find.byKey(_cardKey), findsOneWidget);
      expect(cardOpacity(tester), 1);
      // The re-dock parks the newest message one breathing gap above the
      // card's top instead of stranding it above a blank tail.
      final cardRect = tester.getRect(find.byKey(_cardKey));
      final messageBottom = tester.getRect(newest).bottom;
      expect(messageBottom, lessThan(cardRect.top + 1));
      expect(messageBottom, greaterThan(cardRect.top - 16));
      while (tester.takeException() != null) {}
    },
  );

  testWidgets('a plain bot without topics never mounts the card', (
    tester,
  ) async {
    firstUserHasTopics = false;
    refreshedUserHasTopics = false;
    await pumpChat(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(_cardKey), findsNothing);
    while (tester.takeException() != null) {}
  });
}
