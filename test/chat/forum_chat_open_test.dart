//
//  forum_chat_open_test.dart
//
//  A forum group must open straight into its transcript (no intermediate
//  topic-selection page); on narrow layouts the header carries the topic
//  tab strip for inline topic switching.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/app/app_navigator.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/channels/topic_navigation.dart';
import 'package:mithka/chat/chat_view.dart';
import 'package:mithka/chat/chat_view_model.dart';
import 'package:mithka/chats/chat_list_view.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/ai_translation/translation_controller.dart';
import 'package:mithka/tdlib/forum_topic_index.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_image_loader.dart';
import 'package:mithka/theme/app_motion.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _forumChatId = -1001234;

/// When set, topic 50's last message is a photo forwarded into the forum with
/// no caption — the shape that used to leave the row's preview empty.
var _photoLast = false;

Map<String, dynamic> _photoContent() => {
  '@type': 'messagePhoto',
  'photo': {
    '@type': 'photo',
    'id': 9001,
    'sizes': [
      {
        '@type': 'photoSize',
        'type': 'm',
        'width': 320,
        'height': 240,
        'photo': {'@type': 'file', 'id': 9002},
      },
    ],
  },
  'caption': {'@type': 'formattedText', 'text': ''},
};

Map<String, dynamic> _topic(int id, String name) => {
  '@type': 'forumTopic',
  'info': {
    '@type': 'forumTopicInfo',
    'forum_topic_id': id,
    'name': name,
    'icon': {'@type': 'forumTopicIcon', 'color': 0x6FB9F0},
  },
  'unread_count': 0,
  'is_pinned': false,
  'last_message': {
    '@type': 'message',
    'id': id * 10,
    'chat_id': _forumChatId,
    'date': 1700000000,
    'is_outgoing': false,
    'sender_id': {'@type': 'messageSenderUser', 'user_id': 5},
    'content': _photoLast && id == 50
        ? _photoContent()
        : {
            '@type': 'messageText',
            'text': {'@type': 'formattedText', 'text': 'last in $name'},
          },
    if (_photoLast && id == 50)
      'forward_info': {
        '@type': 'messageForwardInfo',
        'origin': {'@type': 'messageOriginChannel', 'chat_id': -100999},
        'date': 1699999999,
      },
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final updates = StreamController<Map<String, dynamic>>.broadcast();
  final sent = <Map<String, dynamic>>[];
  var includeTopic42 = false;

  setUp(() {
    sent.clear();
    includeTopic42 = false;
    _photoLast = false;
  });

  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async {
          sent.add(request);
          switch (request['@type']) {
            case 'getChat':
              return {
                '@type': 'chat',
                'id': _forumChatId,
                'type': {'@type': 'chatTypeSupergroup', 'supergroup_id': 1234},
                'title': 'Forum Group',
                'unread_count': 0,
                'permissions': {'can_send_basic_messages': true},
              };
            case 'getSupergroup':
              return {
                '@type': 'supergroup',
                'id': 1234,
                'is_forum': true,
                'status': {'@type': 'chatMemberStatusMember'},
              };
            case 'getSupergroupFullInfo':
              return {'@type': 'supergroupFullInfo', 'member_count': 8};
            case 'getForumTopic':
              if (request['forum_topic_id'] == 42) {
                return _topic(42, 'Unread topic')
                  ..['unread_count'] = 120
                  ..['last_read_inbox_message_id'] = 200;
              }
              return {'@type': 'ok'};
            case 'getForumTopics':
              return {
                '@type': 'forumTopics',
                'topics': [
                  _topic(1, 'General'),
                  if (includeTopic42) _topic(42, 'Unread topic'),
                  _topic(50, 'Announcements'),
                ],
                'total_count': 3,
              };
            case 'sendMessage':
              // TDLib normally returns a pending local echo; the positive id
              // arrives later through updateMessageSendSucceeded.
              return {
                '@type': 'message',
                'id': -900,
                'chat_id': _forumChatId,
                'date': 1700000100,
                'is_outgoing': true,
                'topic_id': {
                  '@type': 'messageTopicForum',
                  'forum_topic_id': 42,
                },
                'sending_state': {'@type': 'messageSendingStatePending'},
                'content': request['input_message_content'],
              };
            case 'getMe':
              return {'@type': 'user', 'id': 1, 'first_name': 'Test'};
            default:
              return {'@type': 'ok'};
          }
        },
        send: (_) async {},
        updates: updates.stream,
      ),
    );
    // These fixtures exercise the server topic snapshot; declare the
    // connection ready so the header may read it (an unknown state is treated
    // as offline and the cached topic page wins instead).
    updates.add({
      '@type': 'updateConnectionState',
      'state': {'@type': 'connectionStateReady'},
    });
  });
  tearDownAll(() async {
    await TdClient.shared.closeProxy();
    await updates.close();
  });

  testWidgets('a single topic does not capture a chat-wide summary range', (
    tester,
  ) async {
    final model = ChatViewModel(
      chatId: _forumChatId,
      title: 'Forum Group',
      markReadOnOpen: false,
      forumTopicId: 42,
    );
    addTearDown(model.dispose);
    model.onAppear();
    await tester.pump();

    expect(model.unreadCount, 120);
    expect(model.lastReadInboxId, 200);
    expect(model.unreadSummarySnapshot, isNull);
  });

  testWidgets('sending inside a topic scopes the send and folds the echo', (
    tester,
  ) async {
    final model = ChatViewModel(
      chatId: _forumChatId,
      title: 'Forum Group',
      markReadOnOpen: false,
      forumTopicId: 42,
    );
    addTearDown(model.dispose);
    model.onAppear();
    await tester.pump();

    model.setDraft('hello topic');
    expect(await model.send(), isTrue);
    final request = sent.lastWhere(
      (request) => request['@type'] == 'sendMessage',
    );
    expect(
      request['topic_id'],
      {'@type': 'messageTopicForum', 'forum_topic_id': 42},
      reason: 'an in-topic send must not fall back to General',
    );

    updates.add({
      '@type': 'updateNewMessage',
      'message': {
        '@type': 'message',
        'id': 501,
        'chat_id': _forumChatId,
        'date': 1700000100,
        'is_outgoing': true,
        'topic_id': {'@type': 'messageTopicForum', 'forum_topic_id': 42},
        'sender_id': {'@type': 'messageSenderUser', 'user_id': 1},
        'content': {
          '@type': 'messageText',
          'text': {'@type': 'formattedText', 'text': 'hello topic'},
        },
      },
    });
    await tester.pump();
    expect(
      model.messages.map((message) => message.text),
      contains('hello topic'),
      reason: 'the echo belongs to the open topic transcript',
    );
  });

  testWidgets('a captionless forwarded photo names its kind in the topic row', (
    tester,
  ) async {
    _photoLast = true;
    final model = ChatViewModel(
      chatId: _forumChatId,
      title: 'Forum Group',
      markReadOnOpen: false,
      forumTopicId: 42,
    );
    addTearDown(model.dispose);
    model.onAppear();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final row = model.forumTopics.firstWhere((topic) => topic.id == 50);
    expect(
      row.lastPreview,
      AppStrings.t(AppStringKeys.composerImagePreview),
      reason:
          'a photo with no caption still names its kind, never an empty row',
    );
  });

  testWidgets('a live captionless photo updates the topic preview', (
    tester,
  ) async {
    // A photo row asks TDLib for its file; without a transport that wait
    // outlives the test.
    TdFileCenter.pathWaitTimeout = const Duration(milliseconds: 1);
    addTearDown(
      () => TdFileCenter.pathWaitTimeout = const Duration(seconds: 180),
    );
    includeTopic42 = true;
    final model = ChatViewModel(
      chatId: _forumChatId,
      title: 'Forum Group',
      markReadOnOpen: false,
      forumTopicId: 42,
    );
    addTearDown(model.dispose);
    model.onAppear();
    await tester.pump();

    updates.add({
      '@type': 'updateNewMessage',
      'message': {
        '@type': 'message',
        'id': 777,
        'chat_id': _forumChatId,
        'date': 1700000300,
        'is_outgoing': false,
        'topic_id': {'@type': 'messageTopicForum', 'forum_topic_id': 42},
        'sender_id': {'@type': 'messageSenderUser', 'user_id': 5},
        'content': _photoContent(),
      },
    });
    await tester.pump();

    final row = model.forumTopics.firstWhere((topic) => topic.id == 42);
    expect(row.lastMessageId, 777);
    expect(row.lastPreview, AppStrings.t(AppStringKeys.composerImagePreview));
    // The index is app-wide; leave the next test a clean slate.
    addTearDown(ForumTopicIndex.shared.clear);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a settled topic send moves the topic row and the index', (
    tester,
  ) async {
    includeTopic42 = true;
    final model = ChatViewModel(
      chatId: _forumChatId,
      title: 'Forum Group',
      markReadOnOpen: false,
      forumTopicId: 42,
    );
    addTearDown(model.dispose);
    model.onAppear();
    await tester.pump();

    model.setDraft('settled in topic');
    expect(await model.send(), isTrue);
    updates.add({
      '@type': 'updateMessageSendSucceeded',
      'old_message_id': -900,
      'message': {
        '@type': 'message',
        'id': 502,
        'chat_id': _forumChatId,
        'date': 1700000200,
        'is_outgoing': true,
        'topic_id': {'@type': 'messageTopicForum', 'forum_topic_id': 42},
        'sender_id': {'@type': 'messageSenderUser', 'user_id': 1},
        'content': {
          '@type': 'messageText',
          'text': {'@type': 'formattedText', 'text': 'settled in topic'},
        },
      },
    });
    await tester.pump();

    final row = model.forumTopics.firstWhere((topic) => topic.id == 42);
    expect(row.lastMessageId, 502);
    expect(row.lastPreview, 'settled in topic');
    expect(
      ForumTopicIndex.shared
          .topicsFor(0, _forumChatId)
          .firstWhere((entry) => entry.id == 42)
          .lastMessageId,
      502,
      reason: 'the topic index owns the next offline page anchor',
    );
  });

  testWidgets('chat list opens a forum group straight into its transcript', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({'communitiesEnabled': false});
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
          ChangeNotifierProvider<AccountStore>.value(value: accounts),
          ChangeNotifierProvider<AuthManager>.value(value: auth),
          ChangeNotifierProvider<TranslationController>.value(
            value: translation,
          ),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: const [AppLocalizations.delegate],
          supportedLocales: AppLocalizations.supportedLocales,
          theme: ThemeData(extensions: [AppColors.light]),
          home: const Scaffold(body: ChatListView()),
        ),
      ),
    );

    updates.add({
      '@type': 'updateConnectionState',
      'state': {'@type': 'connectionStateReady'},
    });
    updates.add({
      '@type': 'updateNewChat',
      'chat': {
        '@type': 'chat',
        'id': _forumChatId,
        'type': {'@type': 'chatTypeSupergroup', 'supergroup_id': 1234},
        'title': 'Forum Group',
        'is_forum': true,
        'positions': [
          {
            '@type': 'chatPosition',
            'list': {'@type': 'chatListMain'},
            'order': 100,
          },
        ],
      },
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Forum Group'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    // No intermediate page: the transcript itself opened.
    expect(find.byType(ChatView), findsOneWidget);
    // The topic tab strip is pinned under the header with All + topics.
    expect(find.byType(TopicTabStrip), findsOneWidget);
    expect(find.byKey(const ValueKey('topic-tab-all')), findsOneWidget);
    expect(find.byKey(const ValueKey('topic-tab-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('topic-tab-50')), findsOneWidget);

    // Tapping a tab swaps the transcript in place: a content-swap route
    // crossfades the conversation while the header and tab strip stay pinned,
    // so the chrome never slides and the strip keeps its scroll offset.
    await tester.tap(find.byKey(const ValueKey('topic-tab-50')));
    await tester.pumpAndSettle();
    expect(find.byType(ChatView), findsOneWidget);
    final route = ModalRoute.of(tester.element(find.byType(ChatView)));
    expect(route, isA<AppChatPageRoute<void>>());
    final chatRoute = route as AppChatPageRoute<void>;
    expect(
      chatRoute.contentSwap,
      isTrue,
      reason: 'a topic switch must fade its content, not slide the page',
    );
    expect(chatRoute.transitionDuration, AppMotion.swap);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
  });
}
