//
//  chat_floating_topic_test.dart
//
//  In the all-topics view of a forum (a supergroup forum or a topics bot),
//  the reference client pins the topmost visible message's TOPIC under the
//  floating date while scrolling, and tapping it opens that topic. Mithka
//  only pinned the date. The plate fades out when the topmost message loses
//  its topic or the scroll stops — it is never popped off the tree while
//  still opaque.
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

/// The bot-topic chat used by the topic-loss test: a topics bot whose mixed
/// transcript has topicless messages (no `topic_id`) above the topic runs.
const _botChatId = 770777;
const _botPeerId = 78;

Map<String, dynamic> _botMessage(int id, int? topicId) => {
  '@type': 'message',
  'id': id,
  'chat_id': _botChatId,
  'date': 1700000000 + id * 21600,
  'is_outgoing': false,
  'sender_id': {'@type': 'messageSenderUser', 'user_id': _botPeerId},
  if (topicId != null)
    'topic_id': {'@type': 'messageTopicForum', 'forum_topic_id': topicId},
  'content': {
    '@type': 'messageText',
    'text': {'@type': 'formattedText', 'text': 'message $id'},
  },
};

var _useBotChat = false;

Future<void> _pumpChat(
  WidgetTester tester, {
  required int chatId,
  required String title,
}) async {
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
        ChangeNotifierProvider<TranslationController>.value(value: translation),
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
        home: ChatView(chatId: chatId, title: title),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 400));
  }
}

Map<String, dynamic> _chatPayload() => _useBotChat
    ? {
        '@type': 'chat',
        'id': _botChatId,
        'type': {'@type': 'chatTypePrivate', 'user_id': _botPeerId},
        'title': 'Topics Bot',
        'unread_count': 0,
      }
    : {
        '@type': 'chat',
        'id': _chatId,
        'type': {'@type': 'chatTypeSupergroup', 'supergroup_id': 42},
        'title': 'Forum',
        'view_as_topics': true,
        'unread_count': 0,
      };

Map<String, dynamic> _historyPayload(Map<String, dynamic> request) =>
    request['only_local'] == true
    ? <String, dynamic>{'@type': 'messages', 'messages': []}
    : _useBotChat
    ? {
        '@type': 'messages',
        // Topic runs at the bottom, then a topicless tail above: scrolling
        // up crosses from a topic message to a topicless one.
        'messages': [
          for (var id = 40; id >= 21; id--) _botMessage(id, 20),
          for (var id = 20; id >= 11; id--) _botMessage(id, 10),
          for (var id = 10; id >= 1; id--) _botMessage(id, null),
        ],
      }
    : {
        '@type': 'messages',
        'messages': [
          for (var id = 40; id >= 1; id--) _message(id, id > 20 ? 20 : 10),
        ],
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
          'getChat' => _chatPayload(),
          'getUser' =>
            _useBotChat
                ? {
                    '@type': 'user',
                    'id': _botPeerId,
                    'first_name': 'Topics Bot',
                    'type': const {
                      '@type': 'userTypeBot',
                      'has_topics': true,
                      'allows_users_to_create_topics': true,
                    },
                  }
                : {
                    '@type': 'user',
                    'id': _peerId,
                    'first_name': 'Peer',
                    'type': const {'@type': 'userTypeRegular'},
                  },
          'getChatHistory' => _historyPayload(request),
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

  setUp(() {
    _useBotChat = false;
  });

  testWidgets('the all-topics view pins the topmost topic under the date', (
    tester,
  ) async {
    await _pumpChat(tester, chatId: _chatId, title: 'Forum');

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
      reason: 'the plate survives the linger window',
    );

    // The drag above is a flick; iOS bouncing physics can keep the list
    // ballistic for over a second. Give the scroll end (and then the 1200 ms
    // linger + fade) room to run before reading the target opacity.
    await tester.pump(const Duration(milliseconds: 6000));
    await tester.pump(const Duration(milliseconds: 1500));
    expect(
      tester
          .widget<AnimatedOpacity>(
            find.byKey(const ValueKey('chat-floating-topic-animation')),
          )
          .opacity,
      0,
      reason: 'the topic plate fades out with the date',
    );
    // The plate faded out through opacity, not by being ripped out of the
    // tree: the slot stays mounted so the fade owns the exit.
    expect(
      find.byKey(const ValueKey('chat-floating-topic-animation')),
      findsOneWidget,
      reason: 'the topic slot stays mounted after the fade',
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets(
    'the topic plate fades out when the topmost message loses its topic',
    (tester) async {
      _useBotChat = true;
      await _pumpChat(tester, chatId: _botChatId, title: 'Topics Bot');

      AnimatedOpacity topicPlate() => tester.widget<AnimatedOpacity>(
        find.byKey(const ValueKey('chat-floating-topic-animation')),
      );
      final topicPill = find.byKey(const ValueKey('chat-floating-topic'));

      // Scroll up from the newest message (topic 20) toward the topicless tail
      // (ids 10..1): once the topmost message has no topic, the plate must fade
      // out while the last topic stays rendered — never a pop.
      final transcript = find.byType(CustomScrollView);
      final gesture = await tester.startGesture(tester.getCenter(transcript));
      await tester.pump(const Duration(milliseconds: 16));
      // The pill appears (opaque), then the scroll crosses into the
      // topicless tail. The plate must hide by fading — the pill never
      // leaves the tree while it was the visible topic plate. A pop (the
      // conditional-removal behavior) unmounts it here instead.
      var reachedOpaquePlate = false;
      var unmountedWhileShown = false;
      var sawFadedTopicLoss = false;
      for (var step = 0; step < 120; step++) {
        await gesture.moveBy(const Offset(0, 36));
        await tester.pump(const Duration(milliseconds: 16));
        final anim = find.byKey(
          const ValueKey('chat-floating-topic-animation'),
        );
        final mounted = anim.evaluate().isNotEmpty;
        final target = mounted ? topicPlate().opacity : null;
        if (target == 1) {
          reachedOpaquePlate = true;
        } else if (reachedOpaquePlate && !mounted) {
          unmountedWhileShown = true;
        } else if (reachedOpaquePlate &&
            mounted &&
            target == 0 &&
            topicPill.evaluate().isNotEmpty) {
          sawFadedTopicLoss = true;
        }
      }
      expect(reachedOpaquePlate, isTrue, reason: 'the plate must appear first');
      expect(
        unmountedWhileShown,
        isFalse,
        reason:
            'the topic plate must not be removed from the tree while it is '
            'the shown plate — it fades instead',
      );
      expect(
        sawFadedTopicLoss,
        isTrue,
        reason: 'the topic plate fades out when the topic is lost',
      );

      await gesture.up();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 6));
    },
  );
}
