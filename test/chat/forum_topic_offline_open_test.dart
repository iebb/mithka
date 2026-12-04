//
//  forum_topic_offline_open_test.dart
//
//  Opening a bot topic offline must not depend on getForumTopic or either
//  server-side topic-history search: those requests are queued by TDLib while
//  the connection is down and never answer. The transcript paints from the
//  cached topic page and TDLib's local chat history, starting the walk at the
//  topic's own newest message.
//

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/chat_view_model.dart';
import 'package:mithka/tdlib/forum_topic_index.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _chatId = -1009911;
const _botUserId = 4242;
const _topicId = 77;
const _otherTopicId = 78;

Map<String, dynamic> _rawMessage(int id, int? topicId, String text) => {
  '@type': 'message',
  'id': id,
  'chat_id': _chatId,
  'date': 1700000000 + id,
  'is_outgoing': false,
  'sender_id': {'@type': 'messageSenderUser', 'user_id': _botUserId},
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
  late List<int> localFromMessageIds;
  final topicRequest = Completer<Map<String, dynamic>>();
  final topicRequests = <String>[];

  final history = [
    _rawMessage(400, _otherTopicId, 'other topic newest'),
    _rawMessage(300, _topicId, 'newest in topic'),
    _rawMessage(250, _otherTopicId, 'other topic'),
    _rawMessage(200, _topicId, 'middle in topic'),
    _rawMessage(150, null, 'unattributed'),
    _rawMessage(100, _topicId, 'oldest in topic'),
  ];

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
                'id': _chatId,
                'title': 'Topic bot',
                'type': {'@type': 'chatTypePrivate', 'user_id': _botUserId},
                'permissions': {
                  '@type': 'chatPermissions',
                  'can_send_basic_messages': true,
                },
              };
            case 'getUser':
              return {
                '@type': 'user',
                'id': _botUserId,
                'first_name': 'TopicBot',
                'type': {'@type': 'userTypeBot', 'has_topics': true},
              };
            case 'getMe':
              return {'@type': 'user', 'id': 1, 'first_name': 'Me'};
            case 'getForumTopics':
              throw Exception('offline');
            case 'getForumTopic':
              // A real TDLib server read while offline is queued, not failed:
              // the model must not wait for it.
              return topicRequest.future;
            case 'getForumTopicHistory':
            case 'getMessageThreadHistory':
              topicRequests.add(type);
              if (type == 'getForumTopicHistory') {
                return {
                  '@type': 'messages',
                  'messages': [
                    _rawMessage(500, _topicId, 'server newest in topic'),
                  ],
                };
              }
              throw Exception('offline');
            case 'getChatHistory':
              if (request['only_local'] == true) {
                localFromMessageIds.add(
                  (request['from_message_id'] as num?)?.toInt() ?? 0,
                );
                final from = (request['from_message_id'] as num?)?.toInt() ?? 0;
                final offset = (request['offset'] as num?)?.toInt() ?? 0;
                final limit = (request['limit'] as num?)?.toInt() ?? 100;
                // TDLib returns newest-first. A negative offset asks for the
                // anchor plus newer rows; zero asks for the anchor and older.
                final page = offset < 0
                    ? history.where((raw) => (raw['id'] as int) >= from)
                    : history.where(
                        (raw) => from == 0 || (raw['id'] as int) <= from,
                      );
                return {
                  '@type': 'messages',
                  'messages': page.take(limit).toList(),
                };
              }
              throw Exception('offline');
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
    localFromMessageIds = <int>[];
    topicRequests.clear();
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    ForumTopicIndex.shared.initialize(prefs);
    ForumTopicIndex.shared.clear();
    ForumTopicIndex.shared.initialize(prefs);
    ForumTopicIndex.shared.storeAll(0, _chatId, const [
      ForumTopicIndexEntry(
        id: _topicId,
        name: 'Releases',
        lastMessageId: 300,
        lastReadInboxMessageId: 100,
      ),
    ]);
  });

  test('opening a bot topic offline paints its cached messages', () async {
    final model = ChatViewModel(
      chatId: _chatId,
      title: 'Topic bot',
      markReadOnOpen: true,
      forumTopicId: _topicId,
    );
    addTearDown(model.dispose);

    model.onAppear();
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (!model.initialLoaded && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }

    expect(model.initialLoaded, isTrue, reason: 'the transcript must open');
    expect(
      model.messages.map((message) => message.id),
      [100, 200, 300],
      reason: 'only this topic, painted from the local database',
    );
    expect(model.forumTopicName, 'Releases');
    expect(
      topicRequests,
      isEmpty,
      reason: 'no server-side topic search while offline',
    );
    expect(
      localFromMessageIds.first,
      300,
      reason: 'the cached topic page anchors the local walk',
    );
    expect(requestedTypes, isNot(contains('getForumTopic')));
  });

  test(
    'an offline latest page skips the doomed topic-history search',
    () async {
      final model = ChatViewModel(
        chatId: _chatId,
        title: 'Topic bot',
        markReadOnOpen: false,
        forumTopicId: _topicId,
      );
      addTearDown(model.dispose);
      model.isForum = false;

      final loaded = await model.loadLatestHistory();
      expect(loaded, isTrue);
      expect(model.messages.map((message) => message.id), [100, 200, 300]);
      expect(topicRequests, isEmpty);
      expect(localFromMessageIds, isNotEmpty);
    },
  );

  test('an offline page around a message walks toward newer rows', () async {
    final model = ChatViewModel(
      chatId: _chatId,
      title: 'Topic bot',
      markReadOnOpen: false,
      forumTopicId: _topicId,
    );
    addTearDown(model.dispose);
    model.isForum = false;

    final loaded = await model.loadAroundMessage(
      200,
      onlyLocal: true,
      scrollToTarget: false,
    );
    expect(loaded, isTrue);
    final ids = model.messages.map((message) => message.id).toList();
    expect(
      ids,
      containsAll([200, 300]),
      reason: 'a negative offset asks for the anchor and newer rows',
    );
    expect(
      ids,
      isNot(contains(100)),
      reason: 'a newer-page request must not walk back past the anchor',
    );
  });

  test('live topic state lands on disk for the next offline launch', () async {
    updates.add({
      '@type': 'updateNewMessage',
      'message': _rawMessage(350, _topicId, 'live in topic'),
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final live = ForumTopicIndex.shared.entryFor(0, _chatId, _topicId);
    expect(live?.lastMessageId, 350);
    expect(live?.unreadCount, 1);

    // Simulate a restart: drop memory, reload only from SharedPreferences.
    final prefs = await SharedPreferences.getInstance();
    ForumTopicIndex.shared.clear();
    ForumTopicIndex.shared.initialize(prefs);
    // Opening a chat hydrates its page from disk; entryFor reads that page.
    ForumTopicIndex.shared.topicsFor(0, _chatId);
    final restored = ForumTopicIndex.shared.entryFor(0, _chatId, _topicId);
    expect(
      restored?.lastMessageId,
      350,
      reason: 'a live arrival must not wait for the next topic page to persist',
    );
    expect(restored?.unreadCount, 1);
  });

  test('an online latest page still uses the server topic history', () async {
    updates.add({
      '@type': 'updateConnectionState',
      'state': {'@type': 'connectionStateReady'},
    });
    await Future<void>.delayed(const Duration(milliseconds: 20));

    final model = ChatViewModel(
      chatId: _chatId,
      title: 'Topic bot',
      markReadOnOpen: false,
      forumTopicId: _topicId,
    );
    addTearDown(model.dispose);
    model.isForum = false;

    final loaded = await model.loadLatestHistory();
    expect(loaded, isTrue);
    expect(topicRequests, contains('getForumTopicHistory'));
    expect(model.messages.map((message) => message.id), [500]);
  });
}
