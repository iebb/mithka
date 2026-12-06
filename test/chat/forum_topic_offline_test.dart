//
//  forum_topic_offline_test.dart
//
//  A forum topic must stay usable without a connection: the tab strip comes
//  from the cached topic page, and the transcript is built from TDLib's local
//  chat history (both getForumTopicHistory and getMessageThreadHistory are
//  server-side searches).
//

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/chat_view_model.dart';
import 'package:mithka/chat/forum_topic_transcript.dart';
import 'package:mithka/tdlib/forum_topic_index.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _forumChatId = -1007788;
const _topicId = 50;
const _otherTopicId = 60;

Map<String, dynamic> _rawMessage(int id, int? topicId, String text) => {
  '@type': 'message',
  'id': id,
  'chat_id': _forumChatId,
  'date': 1700000000 + id,
  'is_outgoing': false,
  'sender_id': {'@type': 'messageSenderUser', 'user_id': 5},
  'content': {
    '@type': 'messageText',
    'text': {'@type': 'formattedText', 'text': text},
  },
  if (topicId != null)
    'topic_id': {'@type': 'messageTopicForum', 'forum_topic_id': topicId},
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final updates = StreamController<Map<String, dynamic>>.broadcast();
  late List<String> requestedTypes;

  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async {
          final type = request['@type'] as String? ?? '';
          requestedTypes.add(type);
          switch (type) {
            case 'getChat':
              return {
                '@type': 'chat',
                'id': _forumChatId,
                'title': 'Offline forum',
                'type': {'@type': 'chatTypeSupergroup', 'supergroup_id': 1234},
                'view_as_topics': true,
                'permissions': {
                  '@type': 'chatPermissions',
                  'can_send_basic_messages': true,
                },
              };
            case 'getSupergroup':
              return {
                '@type': 'supergroup',
                'id': 1234,
                'is_forum': true,
                'status': {'@type': 'chatMemberStatusMember'},
              };
            case 'getSupergroupFullInfo':
              return {'@type': 'supergroupFullInfo', 'member_count': 3};
            // Every topic-history path is a network search; offline they all
            // fail, which is what the local fallback has to absorb.
            case 'getForumTopics':
            case 'getForumTopic':
            case 'getForumTopicHistory':
            case 'getMessageThreadHistory':
              throw Exception('offline');
            case 'getChatHistory':
              if (request['only_local'] == true) {
                return {
                  '@type': 'messages',
                  'messages': [
                    _rawMessage(100, _topicId, 'newest in topic'),
                    _rawMessage(90, _otherTopicId, 'another topic'),
                    _rawMessage(80, null, 'general topic'),
                    _rawMessage(70, _topicId, 'older in topic'),
                  ],
                };
              }
              throw Exception('offline');
            case 'getMe':
              return {'@type': 'user', 'id': 1, 'first_name': 'Me'};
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

  setUp(() async {
    requestedTypes = <String>[];
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    ForumTopicIndex.shared.initialize(prefs);
    ForumTopicIndex.shared.clear();
    ForumTopicIndex.shared.initialize(prefs);
  });

  test('a local chat-history page keeps only the topic it is scoped to', () {
    final raws = [
      _rawMessage(100, _topicId, 'mine'),
      _rawMessage(90, _otherTopicId, 'other'),
      _rawMessage(80, null, 'general'),
    ];

    final forum = topicMessagesInHistoryPage(
      raws,
      forumTopicId: _topicId,
      isForum: true,
    );
    expect(forum.map((raw) => raw['id']), [100]);

    // A bot-topic chat has no General topic: an unattributed row belongs
    // nowhere, not to topic 1.
    final botGeneral = topicMessagesInHistoryPage(
      raws,
      forumTopicId: 1,
      isForum: false,
    );
    expect(botGeneral, isEmpty);
    // ...while a real forum still maps an untagged row to General.
    final forumGeneral = topicMessagesInHistoryPage(
      raws,
      forumTopicId: 1,
      isForum: true,
    );
    expect(forumGeneral.map((raw) => raw['id']), [80]);
  });

  test('the topic page survives a restart without the network', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    ForumTopicIndex.shared.initialize(prefs);

    ForumTopicIndex.shared.storeAll(0, _forumChatId, const [
      ForumTopicIndexEntry(id: 1, name: 'General', isPinned: true),
      ForumTopicIndexEntry(id: _topicId, name: 'Announcements'),
    ]);
    expect(ForumTopicIndex.shared.knowsTopics(0, _forumChatId), isTrue);

    // Simulate a fresh process: memory is gone, the preference remains.
    ForumTopicIndex.shared.clear();
    ForumTopicIndex.shared.initialize(prefs);

    expect(ForumTopicIndex.shared.knowsTopics(0, _forumChatId), isTrue);
    expect(
      ForumTopicIndex.shared.topicsFor(0, _forumChatId).map((t) => t.name),
      ['General', 'Announcements'],
    );

    // A later authoritative empty page removes the cache again.
    ForumTopicIndex.shared.storeAll(0, _forumChatId, const []);
    ForumTopicIndex.shared.clear();
    ForumTopicIndex.shared.initialize(prefs);
    expect(ForumTopicIndex.shared.knowsTopics(0, _forumChatId), isFalse);
  });

  test('an offline topic transcript reads the local chat history', () async {
    final model = ChatViewModel(
      chatId: _forumChatId,
      title: 'Offline forum',
      markReadOnOpen: false,
      forumTopicId: _topicId,
    );
    addTearDown(model.dispose);
    model.isForum = true;

    final loaded = await model.loadLatestHistory();
    expect(loaded, isTrue);
    // An offline transcript must not even issue the server-side topic search:
    // TDLib queues it while the connection is down and it never answers.
    expect(requestedTypes, isNot(contains('getForumTopicHistory')));
    expect(requestedTypes, contains('getChatHistory'));
    expect(
      model.messages.map((message) => message.id),
      [70, 100],
      reason: 'only the topic rows, in the transcript order',
    );
  });
}
