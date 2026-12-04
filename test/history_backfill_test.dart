//
//  history_backfill_test.dart
//
//  Opening a chat mirrors the page it loads. TDLib does not deliver
//  updateNewMessage for every chat (private groups that never entered the
//  loaded chat list, protected chats), so a mirror fed only by updates stayed
//  empty for exactly those conversations. The history fetch is the moment the
//  app has the raw messages: record them there, without starting media
//  downloads that the user never asked for.
//

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/chat/chat_view_model.dart';
import 'package:mithka/config/build_flags.dart';
import 'package:mithka/history/message_history_settings.dart';
import 'package:mithka/history/message_history_store.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _enabled = allowTelegramTosViolations;

const _accountUserId = 9201;
const _chatId = -1001754997512; // protected group from the bug report

class _StubResolver implements TosAccountUserIdResolver {
  @override
  Future<int?> resolve(int clientId) async => _accountUserId;
}

Map<String, dynamic> _message(int id, String text) => {
  '@type': 'message',
  'id': id,
  'chat_id': '$_chatId',
  'date': 1700000000 + id,
  'is_outgoing': false,
  'sender_id': {'@type': 'messageSenderUser', 'user_id': 42},
  'content': {
    '@type': 'messageText',
    'text': {'@type': 'formattedText', 'text': text},
  },
};

void main() {
  if (!_enabled) return;
  TestWidgetsFlutterBinding.ensureInitialized();

  late MessageHistoryStore store;
  late StreamController<Map<String, dynamic>> updates;
  Map<String, dynamic> Function(Map<String, dynamic> request)? proxyQuery;

  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async =>
            proxyQuery?.call(request) ?? <String, dynamic>{'@type': 'ok'},
        send: (_) async {},
        updates: const Stream<Map<String, dynamic>>.empty(),
      ),
    );
  });

  tearDownAll(TdClient.shared.closeProxy);

  setUp(() async {
    SharedPreferences.setMockInitialValues(const {});
    store = MessageHistoryStore.forTesting();
    updates = StreamController<Map<String, dynamic>>.broadcast();
    store.updateSource = (_) => updates.stream;
    store.activeSlotChangeSource = () => const Stream<int>.empty();
    store.activeClientIdProvider = () => 1;
    store.accountUserIdResolver = _StubResolver();
    store.startObserving();
    store.debugSetActiveAccount(_accountUserId);
    store.initialize(await SharedPreferences.getInstance());
    final settings = MessageHistorySettings.shared;
    settings.setEnableAll(true);
    settings.setRecordDeleted(true);
    ChatViewModel.accountSummaryProvider = (_) => AccountSummary(
      slot: 0,
      userId: _accountUserId,
      name: 'me',
      phone: '+1',
    );
    proxyQuery = (request) {
      switch (request['@type']) {
        case 'getChatHistory':
          // A local miss forces the remote page, which is the one recorded.
          if (request['only_local'] == true) {
            return const {
              '@type': 'messages',
              'total_count': 0,
              'messages': <Map<String, dynamic>>[],
            };
          }
          return {
            '@type': 'messages',
            'total_count': 2,
            'messages': [
              _message(50, 'kept fifty'),
              _message(51, 'kept fifty-one'),
            ],
          };
      }
      return <String, dynamic>{'@type': 'ok'};
    };
  });

  tearDown(() {
    ChatViewModel.accountSummaryProvider = null;
    final settings = MessageHistorySettings.shared;
    settings.setEnableAll(false);
    settings.setRecordDeleted(false);
    store.dispose();
    return updates.close();
  });

  test('opening a chat records the history page it loads', () async {
    final vm = ChatViewModel(
      chatId: _chatId,
      title: 'protected',
      markReadOnOpen: false,
      historyStoreOverride: store,
    );
    addTearDown(vm.dispose);
    vm.onAppear();

    for (var i = 0; i < 100; i++) {
      if (store.entryFor(_accountUserId, _chatId, 51) != null) break;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }

    final fifty = store.entryFor(_accountUserId, _chatId, 50);
    final fiftyOne = store.entryFor(_accountUserId, _chatId, 51);
    expect(fifty, isNotNull);
    expect(fiftyOne, isNotNull);
    expect(fifty!.text, 'kept fifty');
    expect(fiftyOne!.text, 'kept fifty-one');
    expect(fifty.state, MessageHistoryState.active);
    // Active copies are the base a later event needs, not history rows.
    expect(store.historyEntries, isEmpty);
    expect(store.historyEntriesFor(_chatId), isEmpty);
    final exportedBefore = await store.exportAccount();
    expect(exportedBefore['entries'], isEmpty);

    updates.add({
      '@type': 'updateDeleteMessages',
      '@client_id': 1,
      'chat_id': _chatId,
      'message_ids': [fifty.messageId],
      'is_permanent': true,
      'from_cache': false,
    });
    for (var i = 0; i < 100; i++) {
      if (store.historyEntries.isNotEmpty) break;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(store.historyEntries, hasLength(1));
    expect(store.historyEntries.single.messageId, fifty.messageId);
    expect(store.historyEntries.single.state, MessageHistoryState.deleted);
    expect(store.historyEntries.single.text, 'kept fifty');
    final exportedAfter = await store.exportAccount();
    expect(exportedAfter['entries'], hasLength(1));
  });
}
