//
//  chat_view_model_transcript_revision_test.dart
//
//  A full ChatView notification used to rebuild every visible bubble. The
//  model now says what a notification owes the message rows: nothing, one new
//  neighbour at the end, or everything. Everything is the default, so these
//  pin both the narrowed cases and the ones that must stay wide.
//

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/chat_view_model.dart';
import 'package:mithka/settings/privacy_security/keyword_blocker.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _chatId = -100420;
const _alice = 7;
const _bob = 8;

ChatMessage _message(int id, int senderId, {bool isOutgoing = false}) =>
    ChatMessage(
      id: id,
      chatId: _chatId,
      isOutgoing: isOutgoing,
      senderId: senderId,
      text: 'message $id',
      date: 1700000000 + id,
    );

Map<String, dynamic> _user(int id, String name) => {
  '@type': 'user',
  'id': id,
  'first_name': name,
  'type': {'@type': 'userTypeRegular'},
  'status': {'@type': 'userStatusOffline', 'was_online': 1},
};

Map<String, dynamic> _online(int userId) => {
  '@type': 'updateUserStatus',
  'user_id': userId,
  'status': {'@type': 'userStatusOnline', 'expires': 2000000000},
};

Map<String, dynamic> _newMessage(
  int id,
  int senderId, {
  Map<String, dynamic>? content,
}) => {
  '@type': 'updateNewMessage',
  'message': {
    '@type': 'message',
    'id': id,
    'chat_id': _chatId,
    'date': 1700000000 + id,
    'is_outgoing': false,
    'sender_id': {'@type': 'messageSenderUser', 'user_id': senderId},
    'content':
        content ??
        {
          '@type': 'messageText',
          'text': {'@type': 'formattedText', 'text': 'message $id'},
        },
  },
};

/// What one stretch of updates did to the model.
class _Watch {
  _Watch(this.vm) {
    vm.addListener(_count);
    for (final message in vm.messages) {
      vm
          .messageRevisionListenable(message.id)
          .addListener(() => bumped.add(message.id));
    }
    _transcriptRevision = vm.transcriptRevision;
    _fullViewRevision = vm.fullViewRevision;
  }

  final ChatViewModel vm;
  final Set<int> bumped = {};
  int notifications = 0;
  late final int _transcriptRevision;
  late final int _fullViewRevision;

  int get transcriptSteps => vm.transcriptRevision - _transcriptRevision;
  int get fullViewSteps => vm.fullViewRevision - _fullViewRevision;

  void _count() => notifications++;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    KeywordBlocker.shared.initialize(await SharedPreferences.getInstance());
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async => switch (request['@type']) {
          'getUser' => _user(
            request['user_id'] as int,
            request['user_id'] == _alice ? 'Alice' : 'Bob',
          ),
          _ => {'@type': 'ok'},
        },
        send: (_) async {},
        updates: const Stream<Map<String, dynamic>>.empty(),
      ),
    );
  });

  tearDownAll(TdClient.shared.closeProxy);

  ChatViewModel open({bool group = true}) {
    final vm = ChatViewModel(
      chatId: _chatId,
      title: 'Test',
      markReadOnOpen: false,
      sessionMessages: [
        _message(1, _alice),
        _message(2, _bob),
        _message(3, _alice),
        _message(4, 1, isOutgoing: true),
      ],
    )..isGroup = group;
    addTearDown(vm.dispose);
    if (group) {
      vm
        ..applySenderUserUpdateForTesting(_user(_alice, 'Alice'))
        ..applySenderUserUpdateForTesting(_user(_bob, 'Bob'));
    }
    return vm;
  }

  /// Lets the once-per-frame notify the setup owes go out first.
  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 60));

  test('reading the chat syncs the page and leaves the rows alone', () async {
    final vm = open();
    await settle();
    final watch = _Watch(vm);

    vm.applyLiveUpdateForTesting({
      '@type': 'updateChatReadInbox',
      'chat_id': _chatId,
      'last_read_inbox_message_id': 3,
      'unread_count': 0,
    });

    expect(watch.notifications, 1);
    expect(watch.fullViewSteps, 1);
    expect(watch.transcriptSteps, 0);
  });

  test('a live message is one append, sender included', () async {
    final vm = open();
    vm.historyReachesLatestForTesting();
    await settle();
    final watch = _Watch(vm);
    String? nameWhenShown;
    vm.addListener(() => nameWhenShown ??= vm.messages.last.senderName);

    vm.applyLiveUpdateForTesting(_newMessage(5, _bob));

    expect(vm.messages.last.id, 5);
    expect(nameWhenShown, 'Bob');
    expect(watch.transcriptSteps, 1);
    expect(vm.transcriptChangeWasAppend, isTrue);

    // The name used to be patched in one frame later, with a second full pass.
    await settle();
    expect(watch.transcriptSteps, 1);
  });

  test('a message that toggles protection renews every row', () async {
    final vm = open();
    vm.historyReachesLatestForTesting();
    await settle();
    final watch = _Watch(vm);

    vm.applyLiveUpdateForTesting(
      _newMessage(
        5,
        _bob,
        content: {
          '@type': 'messageChatHasProtectedContentToggled',
          'new_has_protected_content': true,
        },
      ),
    );

    expect(vm.hasProtectedContent, isTrue);
    expect(watch.transcriptSteps, greaterThan(0));
    expect(vm.transcriptChangeWasAppend, isFalse);
  });

  test('any later change withdraws the append', () async {
    final vm = open();
    vm.historyReachesLatestForTesting();
    await settle();
    vm.applyLiveUpdateForTesting(_newMessage(5, _bob));
    expect(vm.transcriptChangeWasAppend, isTrue);

    vm.applyLiveUpdateForTesting({
      '@type': 'updateDeleteMessages',
      'chat_id': _chatId,
      'message_ids': [2],
      'is_permanent': true,
      'from_cache': false,
    });
    await settle();

    expect(vm.messages.map((m) => m.id), isNot(contains(2)));
    expect(vm.transcriptChangeWasAppend, isFalse);
  });

  test("a member's presence redraws that member's bubbles only", () async {
    final vm = open();
    await settle();
    final watch = _Watch(vm);

    vm.applyLiveUpdateForTesting(_online(_alice));
    await settle();

    expect(vm.messages.first.senderPresence, AvatarPresence.online);
    expect(watch.bumped, {1, 3});
    expect(watch.notifications, 0);
    expect(watch.transcriptSteps, 0);
  });

  test('a renamed member renews the rows, which head runs by name', () async {
    final vm = open();
    await settle();
    final watch = _Watch(vm);

    vm.applySenderUserUpdateForTesting(_user(_alice, 'Alicia'));
    await settle();

    expect(vm.messages.first.senderName, 'Alicia');
    expect(watch.transcriptSteps, 1);
    expect(vm.transcriptChangeWasAppend, isFalse);
  });

  test("a private peer's presence reaches their bubbles once", () async {
    final vm = open(group: false)..peerUserId = _alice;
    await settle();
    final watch = _Watch(vm);

    vm.applyLiveUpdateForTesting(_online(_alice));
    expect(watch.bumped, {1, 2, 3});
    expect(watch.notifications, 1);
    expect(watch.transcriptSteps, 0);

    // A renewed expiry leaves the dot as it is.
    watch.bumped.clear();
    vm.applyLiveUpdateForTesting(_online(_alice));
    expect(watch.bumped, isEmpty);
  });

  test('gaining a discussion group renews the rows that offer it', () async {
    final vm = open()
      ..isChannel = true
      ..peerSupergroupId = 420;
    await settle();
    final watch = _Watch(vm);
    Map<String, dynamic> info(int linked) => {
      '@type': 'updateSupergroupFullInfo',
      'supergroup_id': 420,
      'supergroup_full_info': {
        '@type': 'supergroupFullInfo',
        'linked_chat_id': linked,
      },
    };

    vm.applyLiveUpdateForTesting(info(-100421));
    await settle();
    expect(vm.hasLinkedDiscussion, isTrue);
    expect(watch.transcriptSteps, greaterThan(0));

    final steps = watch.transcriptSteps;
    vm.applyLiveUpdateForTesting(info(-100421));
    await settle();
    expect(watch.transcriptSteps, steps);
  });
}
