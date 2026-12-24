//
//  bot_topic_new_thread_prompt_test.dart
//
//  Pins the bot-forum "start a new thread" guidance: the informational service
//  bubble at the top of the All feed and the floating "new topic" island, both
//  gated to a bot topic chat that may create topics, in the aggregated All
//  view only. The gate is also exercised as a pure decision so every arm of it
//  is covered without a render.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/channels/topic_chat_view.dart';
import 'package:mithka/components/photo_avatar.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/tdlib/forum_topic_index.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _promptKey = ValueKey('bot-topic-new-thread-prompt');
const _buttonKey = ValueKey('bot-topic-new-topic-button');

ChatSummary _chat({bool bot = true, bool forum = false}) => ChatSummary(
  id: 700,
  title: 'Topic Bot',
  lastMessage: 'hello',
  lastMessageId: 10,
  date: 1700000000,
  unreadCount: 0,
  order: 1,
  isMuted: false,
  isForum: forum,
  supportsBotTopics: bot,
);

Map<String, dynamic> _message(int id, int topicId) => {
  '@type': 'message',
  'id': id,
  'chat_id': 700,
  'date': 1700000000 + id,
  'is_outgoing': false,
  'sender_id': {'@type': 'messageSenderUser', 'user_id': 42},
  'topic_id': {'@type': 'messageTopicForum', 'forum_topic_id': topicId},
  'content': {
    '@type': 'messageText',
    'text': {'@type': 'formattedText', 'text': 'hello'},
  },
};

Map<String, dynamic> _topic(int id, String name) => {
  '@type': 'forumTopic',
  'forum_topic_id': id,
  'info': {'@type': 'forumTopicInfo', 'forum_topic_id': id, 'name': name},
  'last_message': _message(10, id),
};

/// Answers the surface's own queries; the topic page varies per test.
ForumTopicMessageQuery _query(
  List<Map<String, dynamic>> topics,
) => (request) async {
  switch (request['@type']) {
    case 'getForumTopics':
      return {'@type': 'forumTopics', 'topics': topics};
    case 'getForumTopicHistory':
    case 'getMessageThreadHistory':
      final tid = (request['forum_topic_id'] ?? request['message_id']) as int;
      return {
        '@type': 'messages',
        'messages': [_message(10, tid)],
      };
    case 'getChat':
      return {
        '@type': 'chat',
        'id': request['chat_id'],
        'type': {'@type': 'chatTypeSupergroup', 'supergroup_id': 1},
        'permissions': {'@type': 'chatPermissions', 'can_create_topics': true},
      };
    case 'getSupergroup':
      return {'@type': 'supergroup', 'id': 1, 'has_forum_tabs': false};
    case 'getMe':
      return {'@type': 'user', 'id': 1, 'first_name': 'Me'};
    case 'getChatMember':
      return {
        '@type': 'chatMember',
        'status': {'@type': 'chatMemberStatusCreator'},
      };
    case 'createForumTopic':
      return {'@type': 'forumTopic', 'forum_topic_id': 999};
    default:
      return {'@type': 'ok'};
  }
};

Widget _harness(ThemeController theme, Widget child) =>
    ChangeNotifierProvider<ThemeController>.value(
      value: theme,
      child: MaterialApp(
        theme: ThemeData(extensions: [AppColors.light]),
        locale: const Locale('en'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: child,
      ),
    );

Future<ThemeController> _theme() async {
  SharedPreferences.setMockInitialValues(const {});
  final prefs = await SharedPreferences.getInstance();
  final theme = ThemeController(prefs);
  addTearDown(theme.dispose);
  return theme;
}

Future<void> _pump(
  WidgetTester tester,
  ThemeController theme,
  Widget view,
) async {
  tester.view.physicalSize = const Size(1800, 2700);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(_harness(theme, view));
  await tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 5),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final updates = StreamController<Map<String, dynamic>>.broadcast();

  setUpAll(() async {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async {
          switch (request['@type']) {
            case 'getUser':
              return {
                '@type': 'user',
                'id': request['user_id'],
                'first_name': 'Sender',
              };
            case 'getChat':
              return {
                '@type': 'chat',
                'id': request['chat_id'],
                'title': 'Chat',
              };
            default:
              return {'@type': 'ok'};
          }
        },
        send: (_) async {},
        updates: updates.stream,
      ),
    );
    await AppStrings.ensureLoaded(const Locale('en'));
  });

  tearDownAll(() async {
    await TdClient.shared.closeProxy();
    await updates.close();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues(const {});
    ForumTopicIndex.shared.clear();
  });

  group('showsBotTopicNewThreadPrompt decision', () {
    test('bot forum All view with the create right shows the prompt', () {
      expect(
        showsBotTopicNewThreadPrompt(
          chat: _chat(),
          canCreateTopics: true,
          selectedThreadId: null,
        ),
        isTrue,
      );
    });

    test('a single topic transcript never shows the prompt', () {
      expect(
        showsBotTopicNewThreadPrompt(
          chat: _chat(),
          canCreateTopics: true,
          selectedThreadId: 77,
        ),
        isFalse,
      );
    });

    test('without the create right the prompt stays hidden', () {
      expect(
        showsBotTopicNewThreadPrompt(
          chat: _chat(),
          canCreateTopics: false,
          selectedThreadId: null,
        ),
        isFalse,
      );
    });

    test('a forum supergroup keeps its own affordances', () {
      expect(
        showsBotTopicNewThreadPrompt(
          chat: _chat(bot: false, forum: true),
          canCreateTopics: true,
          selectedThreadId: null,
        ),
        isFalse,
      );
    });

    test('a plain private chat never shows the prompt', () {
      expect(
        showsBotTopicNewThreadPrompt(
          chat: _chat(bot: false),
          canCreateTopics: true,
          selectedThreadId: null,
        ),
        isFalse,
      );
    });
  });

  testWidgets('bot All view draws the bubble above the feed and the island', (
    tester,
  ) async {
    final theme = await _theme();
    await _pump(
      tester,
      theme,
      TopicChatView(chat: _chat(), query: _query([_topic(77, 'General')])),
    );

    expect(find.byKey(_promptKey), findsOneWidget);
    expect(find.byKey(_buttonKey), findsOneWidget);
    // The guidance bubble and the island card share the same title/body copy
    // now that the island carries the full card layout.
    expect(find.text('New thread'), findsNWidgets(2));
    expect(
      find.text('Type any message to create a new thread.'),
      findsNWidgets(2),
    );

    // The guidance sits at the top of the message list, the island at the
    // bottom — never the other way around, never overlapping. The post feed is
    // the vertical ListView; the topic tab strip is a horizontal one.
    final postList = find.byWidgetPredicate(
      (w) => w is ListView && w.scrollDirection == Axis.vertical,
    );
    final bubble = tester.getRect(find.byKey(_promptKey));
    final island = tester.getRect(find.byKey(_buttonKey));
    final list = tester.getRect(postList);
    expect(bubble.bottom, lessThanOrEqualTo(list.top + 1));
    expect(bubble.top, lessThan(island.top));
    expect(bubble.bottom, lessThanOrEqualTo(island.top));
  });

  testWidgets('the header title centers on the avatar line', (tester) async {
    final theme = await _theme();
    await _pump(
      tester,
      theme,
      TopicChatView(chat: _chat(), query: _query([_topic(77, 'General')])),
    );
    final avatarRect = tester.getRect(find.byType(PhotoAvatar).first);
    final titleRect = tester.getRect(find.text('Topic Bot'));
    // The title's line box and the avatar share one centerline: neither
    // floats high nor low next to the other, and the stack stays inside the
    // toolbar.
    expect(
      (titleRect.top + titleRect.bottom) / 2,
      closeTo((avatarRect.top + avatarRect.bottom) / 2, 0.5),
    );
    final toolbarTop = avatarRect.top - 8; // 48 toolbar, avatar inset 8.
    final toolbarBottom = avatarRect.bottom + 8;
    expect(titleRect.top, greaterThanOrEqualTo(toolbarTop));
    expect(titleRect.bottom, lessThanOrEqualTo(toolbarBottom));
  });

  testWidgets('without a subtitle the title line centers in the toolbar', (
    tester,
  ) async {
    final theme = await _theme();
    await _pump(
      tester,
      theme,
      TopicChatView(chat: _chat(), query: _query(const [])),
    );
    final avatarRect = tester.getRect(find.byType(PhotoAvatar).first);
    final titleRect = tester.getRect(find.text('Topic Bot'));
    // No topic count is drawn, so nothing anchors the stack low: the
    // single title line sits on the toolbar's midline, the avatar's
    // centerline.
    expect(
      (titleRect.top + titleRect.bottom) / 2,
      closeTo((avatarRect.top + avatarRect.bottom) / 2, 0.5),
    );
    final toolbarTop = avatarRect.top - 8;
    final toolbarBottom = avatarRect.bottom + 8;
    expect(titleRect.top, greaterThanOrEqualTo(toolbarTop));
    expect(titleRect.bottom, lessThanOrEqualTo(toolbarBottom));
  });

  testWidgets(
    'the bubble survives an empty bot forum (first thread guidance)',
    (tester) async {
      final theme = await _theme();
      await _pump(
        tester,
        theme,
        TopicChatView(chat: _chat(), query: _query(const [])),
      );

      expect(find.byKey(_promptKey), findsOneWidget);
      expect(find.byKey(_buttonKey), findsOneWidget);
      expect(find.text('New thread'), findsNWidgets(2));
    },
  );

  testWidgets('a single topic transcript hides both affordances', (
    tester,
  ) async {
    final theme = await _theme();
    await _pump(
      tester,
      theme,
      TopicChatView(
        chat: _chat(),
        initialThreadId: 77,
        query: _query([_topic(77, 'General')]),
      ),
    );

    expect(find.byKey(_promptKey), findsNothing);
    expect(find.byKey(_buttonKey), findsNothing);
    expect(find.text('New thread'), findsNothing);
  });

  testWidgets('a forum supergroup never draws the bot prompt', (tester) async {
    final theme = await _theme();
    await _pump(
      tester,
      theme,
      TopicChatView(
        chat: _chat(bot: false, forum: true),
        query: _query([_topic(77, 'General')]),
      ),
    );

    expect(find.byKey(_promptKey), findsNothing);
    expect(find.byKey(_buttonKey), findsNothing);
  });

  testWidgets('the island opens the existing create-topic dialog', (
    tester,
  ) async {
    final theme = await _theme();
    await _pump(
      tester,
      theme,
      TopicChatView(chat: _chat(), query: _query([_topic(77, 'General')])),
    );

    await tester.tap(find.byKey(_buttonKey));
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 5),
    );

    expect(find.byKey(const ValueKey('topic-draft-name')), findsOneWidget);
  });
}
