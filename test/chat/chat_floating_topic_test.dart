//
//  chat_floating_topic_test.dart
//
//  In the all-topics view of a forum (a supergroup forum or a topics bot),
//  the reference client pins the topmost visible message's TOPIC under the
//  floating date while scrolling, and tapping it opens that topic. Mithka
//  only pinned the date.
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

const _chatId = -1005150;
const _peerId = 777;

Map<String, dynamic> _message(int id, int topicId) => {
  '@type': 'message',
  'id': id,
  'chat_id': _chatId,
  'date': 1700000000 + id * 21600,
  'is_outgoing': false,
  'sender_id': {'@type': 'messageSenderUser', 'user_id': _peerId},
  'topic_id': {'@type': 'messageTopicForum', 'forum_topic_id': topicId},
  'content': {
    '@type': 'messageText',
    'text': {'@type': 'formattedText', 'text': 'message $id'},
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final updates = StreamController<Map<String, dynamic>>.broadcast();

  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async => switch (request['@type']) {
          'getMe' => {'@type': 'user', 'id': 1, 'first_name': 'Me'},
          'getChat' => {
            '@type': 'chat',
            'id': _chatId,
            'type': {'@type': 'chatTypeSupergroup', 'supergroup_id': 42},
            'title': 'Forum',
            'view_as_topics': true,
            'unread_count': 0,
          },
          'getUser' => {
            '@type': 'user',
            'id': _peerId,
            'first_name': 'Peer',
            'type': {'@type': 'userTypeRegular'},
          },
          'getChatHistory' =>
            request['only_local'] == true
                ? <String, dynamic>{'@type': 'messages', 'messages': []}
                : {
                    '@type': 'messages',
                    'messages': [
                      for (var id = 40; id >= 1; id--)
                        _message(id, id > 20 ? 20 : 10),
                    ],
                  },
          'getForumTopics' => {
            '@type': 'forumTopics',
            'topics': [
              {
                '@type': 'forumTopic',
                'info': {
                  '@type': 'forumTopicInfo',
                  'forum_topic_id': 10,
                  'name': 'Alpha',
                },
              },
              {
                '@type': 'forumTopic',
                'info': {
                  '@type': 'forumTopicInfo',
                  'forum_topic_id': 20,
                  'name': 'Beta',
                },
              },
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

  testWidgets('the all-topics view pins the topmost topic under the date', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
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
          home: const ChatView(chatId: _chatId, title: 'Forum'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 400));
    }

    expect(
      find.byKey(const ValueKey('chat-floating-topic')),
      findsNothing,
      reason: 'no topic plate before the transcript has been scrolled',
    );

    final transcript = find.byType(CustomScrollView);
    final gesture = await tester.startGesture(tester.getCenter(transcript));
    await tester.pump(const Duration(milliseconds: 16));
    await gesture.moveBy(const Offset(0, 90));
    await tester.pump(const Duration(milliseconds: 16));
    await gesture.moveBy(const Offset(0, 260));
    await tester.pump(const Duration(milliseconds: 16));

    final plate = find.byKey(const ValueKey('chat-floating-topic'));
    expect(plate, findsOneWidget);
    final label = tester.widget<Text>(
      find.byKey(const ValueKey('chat-floating-topic-label')),
    );
    expect(label.data, anyOf('Alpha', 'Beta'));
    expect(
      find.byKey(const ValueKey('chat-floating-topic-animation')),
      findsOneWidget,
      reason: 'the topic plate animates in with the date',
    );

    await gesture.up();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      tester
          .widget<AnimatedOpacity>(
            find.byKey(const ValueKey('chat-floating-topic-animation')),
          )
          .opacity,
      1,
      reason: 'the plate survives the 500 ms grace',
    );

    // The drag above is a flick; iOS bouncing physics can keep the list
    // ballistic for over a second. Give the scroll end (and then the 500 ms
    // grace + fade) room to run before reading the target opacity.
    await tester.pump(const Duration(milliseconds: 6000));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      tester
          .widget<AnimatedOpacity>(
            find.byKey(const ValueKey('chat-floating-topic-animation')),
          )
          .opacity,
      0,
      reason: 'the topic plate fades out with the date',
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
  });
}
