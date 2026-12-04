import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/messages/sender_name_run.dart';
import 'package:mithka/tdlib/td_models.dart';

ChatMessage _message({
  required int id,
  required int sender,
  required String name,
  int date = 0,
  bool outgoing = false,
  bool service = false,
}) => ChatMessage(
  id: id,
  isOutgoing: outgoing,
  isService: service,
  text: service ? 'joined' : 'm$id',
  date: date,
  senderId: sender,
  senderName: name,
);

void main() {
  test(
    'one run from one sender carries the name only on its first message',
    () {
      final messages = [
        _message(id: 1, sender: 7, name: 'Ada'),
        _message(id: 2, sender: 7, name: 'Ada', date: 1),
        _message(id: 3, sender: 7, name: 'Ada', date: 2),
      ];
      bool shown(int index) => showsSenderNameForMessage(
        messages: messages,
        index: index,
        isGroup: true,
        separatorGap: 300,
      );
      expect(shown(0), isTrue);
      expect(shown(1), isFalse);
      expect(shown(2), isFalse);
    },
  );

  test('a different sender, a date gap or a service message starts a run', () {
    final messages = [
      _message(id: 1, sender: 7, name: 'Ada'),
      _message(id: 2, sender: 8, name: 'Bob', date: 1),
      _message(id: 3, sender: 8, name: 'Bob', date: 400),
      _message(id: 4, sender: 8, name: 'Bob', date: 401),
      _message(id: 5, sender: 8, name: 'Bob', date: 402, service: true),
      _message(id: 6, sender: 8, name: 'Bob', date: 403),
    ];
    bool shown(int index) => showsSenderNameForMessage(
      messages: messages,
      index: index,
      isGroup: true,
      separatorGap: 300,
    );
    expect(shown(1), isTrue, reason: 'sender changed');
    expect(shown(2), isTrue, reason: 'date separator');
    expect(shown(3), isFalse, reason: 'same run');
    expect(shown(4), isFalse, reason: 'service messages have no sender header');
    expect(shown(5), isTrue, reason: 'after the service message');
  });

  test('a topic boundary starts a run even for the same sender', () {
    final messages = [
      ChatMessage(
        id: 1,
        isOutgoing: false,
        text: 'first topic',
        date: 10,
        senderId: 7,
        senderName: 'Ada',
        forumTopicId: 1,
      ),
      ChatMessage(
        id: 2,
        isOutgoing: false,
        text: 'second topic',
        date: 11,
        senderId: 7,
        senderName: 'Ada',
        forumTopicId: 2,
      ),
    ];
    expect(
      showsSenderNameForMessage(
        messages: messages,
        index: 1,
        isGroup: true,
        separatorGap: 300,
      ),
      isTrue,
    );
  });

  test('private chats and our own messages never paint a sender header', () {
    final messages = [
      _message(id: 1, sender: 7, name: 'Ada'),
      _message(id: 2, sender: 7, name: 'Ada', outgoing: true),
    ];
    expect(
      showsSenderNameForMessage(
        messages: messages,
        index: 0,
        isGroup: false,
        separatorGap: 300,
      ),
      isFalse,
    );
    expect(
      showsSenderNameForMessage(
        messages: messages,
        index: 1,
        isGroup: true,
        separatorGap: 300,
      ),
      isFalse,
    );
  });

  test('every message of a sender run keeps the avatar', () {
    final messages = [
      ChatMessage(
        id: 1,
        isOutgoing: false,
        text: 'one',
        date: 10,
        senderId: 7,
        senderName: 'Ada',
      ),
      ChatMessage(
        id: 2,
        isOutgoing: false,
        text: 'two',
        date: 11,
        senderId: 7,
        senderName: 'Ada',
      ),
      ChatMessage(
        id: 3,
        isOutgoing: false,
        text: 'three',
        date: 12,
        senderId: 7,
        senderName: 'Ada',
      ),
    ];
    // The reference client repeats the portrait on every message: a long run
    // from one member keeps the avatar column filled instead of leaving a
    // blank lane until the next sender.
    for (var i = 0; i < messages.length; i++) {
      expect(
        showsAvatarForMessage(messages: messages, index: i, separatorGap: 300),
        isTrue,
        reason: 'message $i belongs to the run but still carries the face',
      );
    }
  });

  test('an avatar gap needs no sender change any more', () {
    final messages = [
      ChatMessage(
        id: 1,
        isOutgoing: false,
        text: 'one',
        date: 10,
        senderId: 7,
        senderName: 'Ada',
      ),
      ChatMessage(
        id: 2,
        isOutgoing: false,
        text: 'later',
        date: 400,
        senderId: 7,
        senderName: 'Ada',
      ),
      ChatMessage(
        id: 3,
        isOutgoing: false,
        text: 'service',
        date: 401,
        isService: true,
      ),
      ChatMessage(
        id: 4,
        isOutgoing: false,
        text: 'other',
        date: 402,
        senderId: 8,
        senderName: 'Bob',
      ),
    ];
    expect(
      showsAvatarForMessage(messages: messages, index: 1, separatorGap: 300),
      isTrue,
    );
    expect(
      showsAvatarForMessage(messages: messages, index: 2, separatorGap: 300),
      isFalse,
      reason: 'service rows paint no avatar',
    );
    expect(
      showsAvatarForMessage(messages: messages, index: 3, separatorGap: 300),
      isTrue,
    );
  });

  test('private chats repeat the peer avatar too', () {
    final messages = [
      ChatMessage(
        id: 1,
        isOutgoing: false,
        text: 'one',
        date: 10,
        senderId: 7,
        senderName: 'Ada',
      ),
      ChatMessage(
        id: 2,
        isOutgoing: false,
        text: 'two',
        date: 11,
        senderId: 7,
        senderName: 'Ada',
      ),
    ];
    expect(
      showsAvatarForMessage(messages: messages, index: 1, separatorGap: 300),
      isTrue,
    );
  });

  test('channel posts paint the channel name on every post', () {
    final messages = [
      ChatMessage(
        id: 1,
        isOutgoing: false,
        text: 'one',
        date: 10,
        senderId: -100,
        senderIsChat: true,
        senderName: 'News',
      ),
      ChatMessage(
        id: 2,
        isOutgoing: false,
        text: 'two',
        date: 11,
        senderId: -100,
        senderIsChat: true,
        senderName: 'News',
      ),
    ];
    for (var i = 0; i < messages.length; i++) {
      expect(
        showsSenderNameForMessage(
          messages: messages,
          index: i,
          isGroup: true,
          isChannel: true,
          separatorGap: 300,
        ),
        isTrue,
      );
    }
  });
}
