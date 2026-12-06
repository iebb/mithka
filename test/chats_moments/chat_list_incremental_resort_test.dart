import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chats/chat_list_view_model.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_models.dart';

// A scheduled resort that names its chats moves only those rows. It must land
// on exactly the order a full re-sort of the account produces.

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async => {'@type': 'ok'},
        send: (_) async {},
        updates: const Stream.empty(),
      ),
    );
  });
  tearDownAll(() async {
    await TdClient.shared.closeProxy();
  });

  ChatSummary chat(int id, {required int order, int date = 1}) => ChatSummary(
    id: id,
    title: 'C$id',
    lastMessage: '',
    lastMessageId: 1,
    date: date,
    unreadCount: 0,
    order: order,
    isPinned: false,
    isMuted: false,
  );

  Map<String, dynamic> position(
    String list,
    int order, {
    bool pinned = false,
  }) => {
    '@type': 'chatPosition',
    'list': {'@type': list},
    'order': order,
    'is_pinned': pinned,
  };

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 80));

  List<int> ids(List<ChatSummary> chats) => [for (final c in chats) c.id];

  test('random bursts land on the full-sort order', () async {
    final model = ChatListViewModel();
    addTearDown(model.dispose);
    final random = math.Random(7);
    model.debugIngestChatsForTest([
      for (var id = 1; id <= 200; id++)
        chat(id, order: 1000 + random.nextInt(5000), date: random.nextInt(50)),
    ]);

    for (var round = 0; round < 40; round++) {
      final burst = 1 + random.nextInt(6);
      for (var i = 0; i < burst; i++) {
        final id = 1 + random.nextInt(200);
        final roll = random.nextInt(10);
        final Map<String, dynamic> update = switch (roll) {
          0 => {
            '@type': 'updateChatRemovedFromList',
            'chat_id': id,
            'chat_list': {'@type': 'chatListMain'},
          },
          1 || 2 => {
            '@type': 'updateChatPosition',
            'chat_id': id,
            'position': position(
              'chatListArchive',
              random.nextInt(3) == 0 ? 0 : 1 + random.nextInt(9000),
            ),
          },
          3 => {
            '@type': 'updateChatPosition',
            'chat_id': id,
            'position': position(
              'chatListMain',
              9000 + random.nextInt(500),
              pinned: true,
            ),
          },
          _ => {
            '@type': 'updateChatLastMessage',
            'chat_id': id,
            'last_message': null,
            'positions': [
              position('chatListMain', 1000 + random.nextInt(9000)),
            ],
          },
        };
        model.applyUpdateForTesting(update);
      }
      await settle();
      final chats = ids(model.chats);
      final archived = ids(model.archived);
      // A direct ingest re-sorts the whole account.
      model.debugIngestChatsForTest(const []);
      expect(chats, ids(model.chats), reason: 'main list, round $round');
      expect(archived, ids(model.archived), reason: 'archive, round $round');
    }
    expect(model.incrementalResortsForTesting, greaterThan(30));
  });

  test(
    'a key changed without naming its chat falls back to a full sort',
    () async {
      final model = ChatListViewModel();
      addTearDown(model.dispose);
      final a = chat(1, order: 300);
      final b = chat(2, order: 200);
      final c = chat(3, order: 100);
      model.debugIngestChatsForTest([a, b, c]);

      // Mutated in place with no signal, then an unrelated named update.
      c.order = 400;
      model.applyUpdateForTesting({
        '@type': 'updateChatPosition',
        'chat_id': 2,
        'position': position('chatListMain', 250),
      });
      await settle();

      expect(ids(model.chats), [3, 1, 2]);
      expect(model.incrementalResortsForTesting, 0);
    },
  );
}
