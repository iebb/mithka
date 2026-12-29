//
//  filter_preview_fallback_test.dart
//
//  Chat previews when the latest message is text-filtered: the row falls
//  back to the latest UNFILTERED message (resolved through getChatHistory on
//  the model's own query path), keeps the placeholder when the window holds
//  none, and shows the last message directly for an exempt chat. A new last
//  message re-resolves; a managed group becomes exempt once its status is
//  known.
//

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chats/chat_list_view_model.dart';
import 'package:mithka/chats/filter_preview_resolver.dart';
import 'package:mithka/config/build_flags.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/privacy_security/hidden_sender_store.dart';
import 'package:mithka/settings/privacy_security/keyword_blocker.dart';
import 'package:mithka/settings/privacy_security/message_filter_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _textMessage(
  int id,
  int chatId,
  String text, {
  int senderId = 55,
  bool isOutgoing = false,
}) => {
  '@type': 'message',
  'id': id,
  'chat_id': chatId,
  'date': 1700000000 + id,
  'is_outgoing': isOutgoing,
  'sender_id': {'@type': 'messageSenderUser', 'user_id': senderId},
  'content': {
    '@type': 'messageText',
    'text': {'@type': 'formattedText', 'text': text, 'entities': []},
  },
};

Map<String, dynamic> _serviceMessage(int id, int chatId) => {
  '@type': 'message',
  'id': id,
  'chat_id': chatId,
  'date': 1700000000 + id,
  'is_outgoing': false,
  'content': {
    '@type': 'messageChatAddMembers',
    'member_user_ids': [55],
  },
};

Map<String, dynamic> _rawChat(
  int id,
  int lastMessageId,
  String lastText, {
  Map<String, dynamic>? type,
}) => {
  '@type': 'chat',
  'id': id,
  'title': 'Chat $id',
  'type': type ?? {'@type': 'chatTypePrivate', 'user_id': 55},
  'last_message': _textMessage(lastMessageId, id, lastText),
  'positions': [
    {
      '@type': 'chatPosition',
      'list': {'@type': 'chatListMain'},
      'order': 100,
      'is_pinned': false,
    },
  ],
};

Map<String, dynamic> _lastMessageUpdate(
  int chatId,
  int messageId,
  String text,
) => {
  '@type': 'updateChatLastMessage',
  'chat_id': chatId,
  'last_message': _textMessage(messageId, chatId, text),
  'positions': [
    {
      '@type': 'chatPosition',
      'list': {'@type': 'chatListMain'},
      'order': 100,
      'is_pinned': false,
    },
  ],
};

/// The VM stores the placeholder KEY; the row view localizes it at render.
String get _placeholder => AppStringKeys.chatListBlockedPlaceholder;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  if (!allowTelegramTosViolations) {
    test('message-filter feature requires the compile-time opt-in', () {
      expect(allowTelegramTosViolations, isFalse);
    });
    return;
  }

  late SharedPreferences prefs;
  late List<Map<String, dynamic>> requests;
  late Map<int, List<Map<String, dynamic>>> history;
  late Map<String, dynamic> supergroupStatus;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    KeywordBlocker.shared.initialize(prefs);
    KeywordBlocker.shared.setPackRules(const []);
    MessageFilterSettings.shared.initialize(prefs);
    HiddenSenderStore.shared.initialize(prefs);
    FilterPreviewResolver.shared.resetForTesting();
    requests = [];
    history = {};
    supergroupStatus = {'@type': 'chatMemberStatusMember'};
  });

  ChatListViewModel newModel() {
    final model = ChatListViewModel(
      queryForTesting: (request) async {
        requests.add(Map<String, dynamic>.from(request));
        switch (request['@type']) {
          case 'getChatHistory':
            final chatId = (request['chat_id'] as num).toInt();
            return {
              '@type': 'messages',
              'messages': history[chatId] ?? const <Map<String, dynamic>>[],
            };
          case 'getSupergroup':
            return {
              '@type': 'supergroup',
              'id': request['supergroup_id'],
              'is_channel': false,
              'status': supergroupStatus,
            };
        }
        return {'@type': 'ok'};
      },
    );
    // Registers the resolver/policy listeners the live preview path needs.
    model.onAppear();
    return model;
  }

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 120));

  test(
    'preview results stay with their client and ignore stale policy',
    () async {
      final resolver = FilterPreviewResolver.shared;
      final pending = Completer<Map<String, dynamic>>();
      void resolve(int clientId, Future<Map<String, dynamic>> response) {
        resolver.resolve(
          chatId: 900,
          lastMessageId: 300,
          clientId: clientId,
          isChannel: false,
          query: (_) => response,
        );
      }

      resolve(1, pending.future);
      resolve(
        2,
        Future.value({
          'messages': [_textMessage(295, 900, 'second')],
        }),
      );
      await pumpEventQueue();
      expect(resolver.fallbackFor(900, 300, clientId: 1), isNull);
      expect(resolver.fallbackFor(900, 300, clientId: 2)?.text, 'second');
      KeywordBlocker.shared.add('changed');
      pending.complete({
        'messages': [_textMessage(290, 900, 'late')],
      });
      await pumpEventQueue();
      expect(resolver.isResolved(900, 300, clientId: 1), isFalse);
      expect(resolver.isResolved(900, 300, clientId: 2), isFalse);
    },
  );

  test('filtered last message falls back to the latest unfiltered', () async {
    MessageFilterSettings.shared.setExemptPrivateChats(false);
    KeywordBlocker.shared.add('spam');
    history[900] = [
      _textMessage(290, 900, 'more spam here'),
      _textMessage(280, 900, 'hello there'),
      _serviceMessage(270, 900),
    ];
    final model = newModel();
    await model.ingestRawChatForTesting(_rawChat(900, 300, 'buy spam now'));
    await settle();

    expect(
      model.chats.single.lastMessage,
      'hello there',
      reason: 'the newest unfiltered, non-service message is the preview',
    );
    final historyQueries = requests
        .where((r) => r['@type'] == 'getChatHistory')
        .toList();
    expect(historyQueries, hasLength(1));
    expect(historyQueries.single['chat_id'], 900);
    expect(historyQueries.single['from_message_id'], 300);
    expect(historyQueries.single['offset'], 0);
    expect(historyQueries.single['only_local'], false);
    expect(
      FilterPreviewResolver.shared.fallbackFor(900, 300)?.text,
      'hello there',
    );
    model.dispose();
  });

  test('no unfiltered message in the window keeps the placeholder', () async {
    MessageFilterSettings.shared.setExemptPrivateChats(false);
    KeywordBlocker.shared.add('spam');
    history[901] = [
      _textMessage(290, 901, 'spam a'),
      _serviceMessage(280, 901),
      _textMessage(270, 901, 'spam b'),
    ];
    final model = newModel();
    await model.ingestRawChatForTesting(_rawChat(901, 300, 'spam c'));
    await settle();

    expect(model.chats.single.lastMessage, _placeholder);
    expect(FilterPreviewResolver.shared.isResolved(901, 300), isTrue);
    expect(FilterPreviewResolver.shared.fallbackFor(901, 300), isNull);
    model.dispose();
  });

  test('exempt private chat shows its last message directly', () async {
    // Default: exemptPrivateChats ON.
    KeywordBlocker.shared.add('spam');
    history[902] = [_textMessage(280, 902, 'hello there')];
    final model = newModel();
    await model.ingestRawChatForTesting(_rawChat(902, 300, 'buy spam now'));
    await settle();

    expect(model.chats.single.lastMessage, 'buy spam now');
    expect(
      requests.where((r) => r['@type'] == 'getChatHistory'),
      isEmpty,
      reason: 'an exempt chat never consults the resolver',
    );
    model.dispose();
  });

  test('a new last message re-resolves the fallback', () async {
    MessageFilterSettings.shared.setExemptPrivateChats(false);
    KeywordBlocker.shared.add('spam');
    history[903] = [_textMessage(295, 903, 'older hello')];
    final model = newModel();
    await model.ingestRawChatForTesting(_rawChat(903, 300, 'spam now'));
    await settle();
    expect(model.chats.single.lastMessage, 'older hello');

    // A newer filtered last message: placeholder until the new window lands.
    history[903] = [_textMessage(305, 903, 'newer hello')];
    model.applyUpdateForTesting(_lastMessageUpdate(903, 310, 'spam again'));
    expect(model.chats.single.lastMessage, _placeholder);
    await settle();
    expect(model.chats.single.lastMessage, 'newer hello');
    expect(
      requests
          .where((r) => r['@type'] == 'getChatHistory')
          .map((r) => r['from_message_id']),
      [300, 310],
    );

    // An unfiltered new last message is shown directly, no resolver needed.
    model.applyUpdateForTesting(_lastMessageUpdate(903, 320, 'clean text'));
    await settle();
    expect(model.chats.single.lastMessage, 'clean text');
    model.dispose();
  });

  test('managed group becomes exempt once its status is known', () async {
    KeywordBlocker.shared.add('spam');
    supergroupStatus = {'@type': 'chatMemberStatusCreator'};
    final model = newModel();
    await model.ingestRawChatForTesting(
      _rawChat(
        904,
        300,
        'spam offer',
        type: {'@type': 'chatTypeSupergroup', 'supergroup_id': 504},
      ),
    );
    await settle();
    expect(
      model.chats.single.lastMessage,
      'spam offer',
      reason: 'creator status exempts the chat from text filtering',
    );

    // A live demotion re-applies the filter to the preview.
    model.applyUpdateForTesting({
      '@type': 'updateSupergroup',
      'supergroup': {
        '@type': 'supergroup',
        'id': 504,
        'status': {'@type': 'chatMemberStatusMember'},
      },
    });
    await settle();
    expect(model.chats.single.lastMessage, _placeholder);
    model.dispose();
  });

  test('keyword change invalidates the cached fallback', () async {
    MessageFilterSettings.shared.setExemptPrivateChats(false);
    KeywordBlocker.shared.add('spam');
    history[905] = [_textMessage(280, 905, 'hello there')];
    final model = newModel();
    await model.ingestRawChatForTesting(_rawChat(905, 300, 'spam now'));
    await settle();
    expect(model.chats.single.lastMessage, 'hello there');

    // The fallback itself becomes filtered: the resolver's cache must drop
    // and the live preview pass re-resolves; the window now holds nothing
    // unfiltered, so the placeholder returns.
    KeywordBlocker.shared.add('hello');
    expect(FilterPreviewResolver.shared.isResolved(905, 300), isFalse);
    await settle();
    expect(model.chats.single.lastMessage, _placeholder);
    model.dispose();
  });
}
