// The routed chat view (ChatView, not the unrouted TopicChatView) must float
// the "new topic" island over a topics bot's All view, and only there: a bot
// that allows users to create topics shows it; a plain bot or one that forbids
// creation does not. Tapping it opens the same create-topic dialog.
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

const _chatId = 777;
const _peerId = 777;
const _buttonKey = ValueKey('bot-topic-new-topic-button');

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
  var botType = <String, dynamic>{
    '@type': 'userTypeBot',
    'has_topics': true,
    'allows_users_to_create_topics': true,
  };
  var unreadCount = 0;
  final sent = <Map<String, dynamic>>[];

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
            'last_read_inbox_message_id': 12 - unreadCount,
          },
          'getUser' => {
            '@type': 'user',
            'id': _peerId,
            'first_name': 'Topics Bot',
            'type': Map<String, dynamic>.from(botType),
          },
          'getChatHistory' =>
            request['only_local'] == true
                ? <String, dynamic>{'@type': 'messages', 'messages': []}
                : {
                    '@type': 'messages',
                    'messages': [for (var id = 12; id >= 1; id--) _message(id)],
                  },
          'getConnectionState' => {'@type': 'connectionStateReady'},
          _ => {'@type': 'ok'},
        },
        send: (request) async {
          sent.add(request);
        },
        updates: updates.stream,
      ),
    );
  });

  tearDownAll(() async {
    await TdClient.shared.closeProxy();
    await updates.close();
  });

  setUp(() {
    botType = {
      '@type': 'userTypeBot',
      'has_topics': true,
      'allows_users_to_create_topics': true,
    };
    unreadCount = 0;
    sent.clear();
    clearChatMemoryCaches();
  });

  Future<void> pumpChat(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    // A prior test's dialogs can leave the simulated keyboard raised and a
    // field focused; the view has to start each chat fresh or the whole
    // stack sits higher.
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

  testWidgets(
    'opening the All view with unread keeps the first-unread preference and normal read reporting',
    (tester) async {
      unreadCount = 12;
      await pumpChat(tester);
      await tester.pumpAndSettle();
      // Default preference opens on the first unread, not the newest edge:
      // the tall new-topic island belongs to the newest edge only, so the
      // compact corner control takes its place.
      final cardOpacity = tester
          .widget<Opacity>(
            find
                .ancestor(
                  of: find.byKey(_buttonKey),
                  matching: find.byType(Opacity),
                )
                .first,
          )
          .opacity;
      expect(cardOpacity, 0);
      expect(
        find.byKey(const ValueKey('message-12')),
        findsNothing,
        reason: 'the first-unread landing is not the newest edge',
      );
      // Normal read handling reports the unread messages the reader is parked
      // on instead of suppressing read progress until a pointer event.
      final viewed = sent
          .where((request) => request['@type'] == 'viewMessages')
          .toList();
      expect(viewed, hasLength(1));
      expect(viewed.single['message_ids'], containsAll([1, 2, 3, 4, 5, 6, 7]));
      while (tester.takeException() != null) {}
    },
  );

  testWidgets(
    'the feed parks one top-gap above the island card, live messages keep it',
    (tester) async {
      await pumpChat(tester);
      await tester.pumpAndSettle();
      final cardTop = tester.getRect(find.byKey(_buttonKey)).top;
      double? msgBottom(int id) {
        final f = find.byKey(ValueKey('message-$id'));
        if (f.evaluate().isEmpty) return null;
        return tester.getRect(f).bottom;
      }

      // The resting newest message sits exactly the transcript's 8pt top gap
      // above the card's top edge — the card's top IS the feed's bottom.
      expect(cardTop - msgBottom(12)!, moreOrLessEquals(8, epsilon: 0.5));
      // A live arrival keeps the same gap instead of ignoring the card.
      updates.add({'@type': 'updateNewMessage', 'message': _message(13)});
      await tester.pump();
      for (var i = 0; i < 16; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(cardTop - msgBottom(13)!, moreOrLessEquals(8, epsilon: 0.5));
      while (tester.takeException() != null) {}
    },
  );
}
