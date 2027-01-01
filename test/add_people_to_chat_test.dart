import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/contacts/contact_pick_list.dart';

void main() {
  late List<Map<String, dynamic>> sent;

  Future<Map<String, dynamic>> Function(Map<String, dynamic>) telegram(
    Map<String, dynamic> type, {
    Set<int> refuses = const {},
  }) => (request) async {
    if (request['@type'] == 'getChat') return {'@type': 'chat', 'type': type};
    sent.add(request);
    final ids = request['user_ids'] as List? ?? [request['user_id']];
    return {
      '@type': 'failedToAddMembers',
      'failed_to_add_members': [
        for (final id in ids)
          if (refuses.contains(id))
            {'@type': 'failedToAddMember', 'user_id': id},
      ],
    };
  };

  setUp(() => sent = []);

  test('a basic group takes one person at a time', () async {
    final refused = await addPeopleToChat(
      telegram({'@type': 'chatTypeBasicGroup'}, refuses: {2}),
      chatId: 1,
      userIds: [1, 2, 3],
    );
    expect(refused, 1);
    expect(sent.map((r) => (r['@type'], r['user_id'])), [
      ('addChatMember', 1),
      ('addChatMember', 2),
      ('addChatMember', 3),
    ]);
  });

  test('a supergroup takes twenty and a channel a hundred', () async {
    final people = [for (var id = 1; id <= 45; id++) id];
    await addPeopleToChat(
      telegram({'@type': 'chatTypeSupergroup', 'is_channel': false}),
      chatId: 1,
      userIds: people,
    );
    expect(sent.map((r) => (r['user_ids'] as List).length), [20, 20, 5]);
    sent.clear();
    await addPeopleToChat(
      telegram({'@type': 'chatTypeSupergroup', 'is_channel': true}),
      chatId: 1,
      userIds: people,
    );
    expect(sent.map((r) => (r['user_ids'] as List).length), [45]);
  });

  test('throws when nobody could be added', () {
    expect(
      addPeopleToChat(
        (request) async => request['@type'] == 'getChat'
            ? {
                'type': {'@type': 'chatTypeBasicGroup'},
              }
            : throw StateError('no right'),
        chatId: 1,
        userIds: [1],
      ),
      throwsStateError,
    );
  });
}
