//
//  topic_reply_accent_test.dart
//
//  A reply that quotes one of MY messages in a forum topic must carry MY
//  name colour on its reply marker. A topic switch restores the transcript
//  from a session snapshot and resolves its replies immediately; getMe is
//  still in flight at that point, so the marker used to keep the theme
//  fallback for ever. The identity must be patched in when getMe lands.
//

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/chat_view_model.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _chatId = -1004242;
const _topicId = 77;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Completer<Map<String, dynamic>> meGate;
  final updates = StreamController<Map<String, dynamic>>.broadcast();

  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async {
          switch (request['@type']) {
            case 'getMe':
              return meGate.future;
            case 'getChat':
              return {
                '@type': 'chat',
                'id': _chatId,
                'title': 'Topic forum',
                'type': {'@type': 'chatTypeSupergroup', 'supergroup_id': 1},
                'permissions': {
                  '@type': 'chatPermissions',
                  'can_send_basic_messages': true,
                },
                'view_as_topics': true,
              };
            case 'getChatHistory':
              return {'@type': 'messages', 'messages': <Object>[]};
            case 'getMessages':
              return {
                '@type': 'messages',
                'messages': [
                  {
                    '@type': 'message',
                    'id': 30,
                    'chat_id': _chatId,
                    'date': 99,
                    'is_outgoing': false,
                    'sender_id': {'@type': 'messageSenderUser', 'user_id': 1},
                    'content': {
                      '@type': 'messageText',
                      'text': {
                        '@type': 'formattedText',
                        'text': 'my old message',
                      },
                    },
                  },
                ],
              };
            case 'getForumTopics':
              return {'@type': 'forumTopics', 'topics': <Object>[]};
            default:
              return {'@type': 'ok'};
          }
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

  test('a topic reply quoting me takes my accent once getMe lands', () async {
    SharedPreferences.setMockInitialValues({});
    await SharedPreferences.getInstance();
    meGate = Completer<Map<String, dynamic>>();

    final mine = ChatMessage(
      id: 10,
      isOutgoing: true,
      text: 'my message',
      date: 100,
      chatId: _chatId,
      forumTopicId: _topicId,
      senderName: 'Me',
    );
    final reply = ChatMessage(
      id: 11,
      isOutgoing: false,
      text: 'replying to you',
      date: 101,
      chatId: _chatId,
      forumTopicId: _topicId,
      replyToMessageId: 10,
      replyToChatId: _chatId,
    );
    final viewModel = ChatViewModel(
      chatId: _chatId,
      forumTopicId: _topicId,
      title: 'Topic forum',
      markReadOnOpen: false,
      sessionMessages: [reply, mine],
      sessionAnchoredHistory: true,
    );
    addTearDown(viewModel.dispose);

    viewModel.onAppear();
    await Future<void>.delayed(const Duration(milliseconds: 40));
    // The restored transcript has already resolved the quote while getMe was
    // still unanswered: that is the reported topic-only window.
    expect(
      viewModel.messageForId(11)!.replyToSenderAccentColorId,
      0,
      reason: 'before getMe, the id-derived default colour is already set',
    );

    meGate.complete({
      '@type': 'user',
      'id': 1,
      'first_name': 'Me',
      'accent_color_id': 5,
      'background_custom_emoji_id': 99,
    });
    await Future<void>.delayed(const Duration(milliseconds: 40));

    final anchor = viewModel.messageForId(11)!;
    expect(
      anchor.replyToSenderAccentColorId,
      5,
      reason: 'a reply quoting me must use my name colour',
    );
    expect(
      anchor.replyToSenderBackgroundEmojiId,
      99,
      reason: 'and my reply-header emoji',
    );
  });

  test(
    'a bot-topic reply quoting me takes my accent once getMe lands',
    () async {
      SharedPreferences.setMockInitialValues({});
      await SharedPreferences.getInstance();
      meGate = Completer<Map<String, dynamic>>();

      final mine = ChatMessage(
        id: 20,
        isOutgoing: true,
        text: 'my message',
        date: 100,
        chatId: _chatId,
        forumTopicId: _topicId,
        senderName: 'Me',
      );
      final reply = ChatMessage(
        id: 21,
        isOutgoing: false,
        text: 'replying to you',
        date: 101,
        chatId: _chatId,
        forumTopicId: _topicId,
        replyToMessageId: 20,
        replyToChatId: _chatId,
      );
      final viewModel =
          ChatViewModel(
              chatId: _chatId,
              forumTopicId: _topicId,
              title: 'Topic bot',
              markReadOnOpen: false,
              sessionMessages: [reply, mine],
              sessionAnchoredHistory: true,
            )
            ..isForumForTesting(false)
            ..supportsBotTopicsForTesting(true);
      addTearDown(viewModel.dispose);

      viewModel.onAppear();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      meGate.complete({
        '@type': 'user',
        'id': 1,
        'first_name': 'Me',
        'accent_color_id': 5,
        'background_custom_emoji_id': 99,
      });
      await Future<void>.delayed(const Duration(milliseconds: 40));

      final anchor = viewModel.messageForId(21)!;
      expect(anchor.replyToIsOwnMessage, isTrue);
      expect(anchor.replyToSenderAccentColorId, 5);
      expect(anchor.replyToSenderBackgroundEmojiId, 99);
    },
  );

  test(
    'a bot-topic quote stripped of its outgoing flag still takes my accent',
    () async {
      SharedPreferences.setMockInitialValues({});
      await SharedPreferences.getInstance();
      meGate = Completer<Map<String, dynamic>>();

      final reply = ChatMessage(
        id: 31,
        isOutgoing: false,
        text: 'replying to my older message',
        date: 101,
        chatId: _chatId,
        forumTopicId: _topicId,
        replyToMessageId: 30,
        replyToChatId: _chatId,
      );
      final viewModel =
          ChatViewModel(
              chatId: _chatId,
              forumTopicId: _topicId,
              title: 'Topic bot',
              markReadOnOpen: false,
              sessionMessages: [reply],
              sessionAnchoredHistory: true,
            )
            ..isForumForTesting(false)
            ..supportsBotTopicsForTesting(true);
      addTearDown(viewModel.dispose);

      viewModel.onAppear();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      meGate.complete({
        '@type': 'user',
        'id': 1,
        'first_name': 'Me',
        'accent_color_id': 5,
        'background_custom_emoji_id': 99,
      });
      await Future<void>.delayed(const Duration(milliseconds: 40));

      final anchor = viewModel.messageForId(31)!;
      expect(anchor.replyToSenderId, 1);
      expect(anchor.replyToIsOwnMessage, isTrue);
      expect(anchor.replyToSenderAccentColorId, 5);
      expect(anchor.replyToSenderBackgroundEmojiId, 99);
    },
  );
}
