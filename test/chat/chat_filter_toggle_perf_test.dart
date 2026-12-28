//
//  chat_filter_toggle_perf_test.dart
//
//  A pack toggle on a large transcript must not run a synchronous
//  O(messages x packs) matcher pass on the UI isolate: the bulk matching is
//  precomputed in a background isolate and the rebuild only consumes the
//  seeded memo. Small transcripts and rule-less toggles keep the synchronous
//  rebuild, and the filtered result is identical either way.
//

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/chat_view.dart';
import 'package:mithka/chat/chat_view_model.dart';
import 'package:mithka/config/build_flags.dart';
import 'package:mithka/settings/privacy_security/hidden_sender_store.dart';
import 'package:mithka/settings/privacy_security/keyword_blocker.dart';
import 'package:mithka/settings/privacy_security/message_filter_settings.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _chatId = -10020260411;
const _supergroupId = 20260411;
const _largeTranscript = 600;

ChatMessage _post(int id, String text) => ChatMessage(
  id: id,
  chatId: _chatId,
  isOutgoing: false,
  senderId: 42,
  text: text,
  date: 1700000000 + id,
);

/// Every tenth post carries a trigger the enabled pack union hides.
List<ChatMessage> _transcript(int count) => [
  for (var id = 1; id <= count; id++)
    _post(id, id % 10 == 0 ? 'post $id packtoken7offer' : 'clean post $id'),
];

List<String> _packUnion(int count) => [
  for (var i = 0; i < count; i++) 're:packtoken$i(?:offer|deal)',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  if (!allowTelegramTosViolations) {
    test('message-filter feature requires the compile-time opt-in', () {
      expect(allowTelegramTosViolations, isFalse);
    });
    return;
  }

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    KeywordBlocker.shared.initialize(prefs);
    MessageFilterSettings.shared.initialize(prefs);
    HiddenSenderStore.shared.initialize(prefs);
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async {
          switch (request['@type']) {
            case 'getChat':
              return {
                '@type': 'chat',
                'id': _chatId,
                'title': 'Group',
                'type': {
                  '@type': 'chatTypeSupergroup',
                  'supergroup_id': _supergroupId,
                  'is_channel': false,
                },
                'unread_count': 0,
              };
            case 'getSupergroup':
              return {
                '@type': 'supergroup',
                'id': _supergroupId,
                'is_channel': false,
                'member_count': 12,
                'status': {'@type': 'chatMemberStatusMember'},
              };
            case 'getChatHistory':
              return {
                '@type': 'messages',
                'total_count': 0,
                'messages': const <Map<String, dynamic>>[],
              };
            default:
              return {'@type': 'ok'};
          }
        },
        send: (_) async {},
        updates: const Stream<Map<String, dynamic>>.empty(),
      ),
    );
  });

  tearDownAll(() async {
    KeywordBlocker.shared.replaceAll(const []);
    KeywordBlocker.shared.setPackRules(const []);
    await TdClient.shared.closeProxy();
  });

  setUp(() {
    clearChatMemoryCaches();
    KeywordBlocker.shared.replaceAll(const []);
    KeywordBlocker.shared.setPackRules(const []);
    MessageFilterSettings.shared.setShowFilteredMessages(false);
    MessageFilterSettings.shared.setExemptPrivateChats(true);
    MessageFilterSettings.shared.setExemptManagedChats(true);
  });

  Future<ChatViewModel> openVm(List<ChatMessage> posts) async {
    final vm = ChatViewModel(
      chatId: _chatId,
      title: 'Group',
      markReadOnOpen: false,
      sessionMessages: posts,
    );
    addTearDown(vm.dispose);
    vm.onAppear();
    for (var i = 0; i < 40; i++) {
      await pumpEventQueue();
    }
    return vm;
  }

  Future<void> waitForVisibleCount(ChatViewModel vm, int count) async {
    for (var i = 0; i < 400 && vm.messages.length != count; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  test(
    'a pack toggle on a large transcript filters off the UI isolate',
    () async {
      final blocker = KeywordBlocker.shared;
      final vm = await openVm(_transcript(_largeTranscript));
      expect(vm.messages.length, _largeTranscript);

      final evaluationsBefore = blocker.debugMatchEvaluations;
      final hitsBefore = blocker.debugMatchCacheHits;
      blocker.setPackRules(_packUnion(300));

      // The toggle itself must not scan the transcript synchronously: the
      // bulk matching runs in a background isolate, the rebuild waits for it.
      expect(
        blocker.debugMatchEvaluations - evaluationsBefore,
        lessThanOrEqualTo(8),
        reason:
            'the toggle ran a synchronous matcher pass over the transcript '
            'on the UI isolate',
      );
      expect(
        vm.messages.length,
        _largeTranscript,
        reason: 'the rebuild is deferred until the precomputed results land',
      );

      await waitForVisibleCount(vm, _largeTranscript - _largeTranscript ~/ 10);
      expect(
        vm.messages.length,
        _largeTranscript - _largeTranscript ~/ 10,
        reason: 'the off-isolate results must land and filter the transcript',
      );
      expect(vm.messages.any((m) => m.id % 10 == 0), isFalse);
      expect(vm.messages.every((m) => !m.isTextFiltered), isTrue);
      // The rebuild consumed the seeded memo instead of re-matching every text.
      expect(
        blocker.debugMatchEvaluations - evaluationsBefore,
        lessThanOrEqualTo(8),
        reason: 'the landing rebuild must hit the memo, not re-scan texts',
      );
      expect(
        blocker.debugMatchCacheHits - hitsBefore,
        greaterThanOrEqualTo(_largeTranscript - _largeTranscript ~/ 10),
      );
    },
  );

  test(
    'toggling the rules off rebuilds synchronously even when large',
    () async {
      final blocker = KeywordBlocker.shared;
      final vm = await openVm(_transcript(_largeTranscript));
      blocker.setPackRules(_packUnion(300));
      await waitForVisibleCount(vm, _largeTranscript - _largeTranscript ~/ 10);
      expect(vm.messages.length, _largeTranscript - _largeTranscript ~/ 10);

      // No text rules left: nothing to match, the restore is immediate.
      blocker.setPackRules(const []);
      expect(vm.messages.length, _largeTranscript);

      // And toggling back on takes the off-isolate path again (a new revision
      // supersedes the previous computation).
      final evaluationsBefore = blocker.debugMatchEvaluations;
      blocker.setPackRules(_packUnion(300));
      expect(
        blocker.debugMatchEvaluations - evaluationsBefore,
        lessThanOrEqualTo(8),
      );
      await waitForVisibleCount(vm, _largeTranscript - _largeTranscript ~/ 10);
      expect(vm.messages.length, _largeTranscript - _largeTranscript ~/ 10);
    },
  );

  test('a superseded snapshot cannot evict a 4097-message rebuild', () async {
    const count = 4097;
    final blocker = KeywordBlocker.shared;
    final vm = await openVm(_transcript(count));
    expect(vm.messages, hasLength(count));
    final scans = blocker.debugPackRegexScans;
    final hits = blocker.debugMatchCacheHits;
    blocker.setPackRules(['re:clean']);
    blocker.setPackRules(['re:(packtoken7)', r're:(b)\1']);
    await waitForVisibleCount(vm, count - count ~/ 10);
    expect(vm.messages, hasLength(count - count ~/ 10));
    expect(vm.messages.every((m) => m.id % 10 != 0), isTrue);
    expect(blocker.debugPackRegexScans - scans, 0);
    expect(blocker.debugMatchCacheHits - hits, greaterThanOrEqualTo(count));
    expect(blocker.debugMatchCacheLength, lessThanOrEqualTo(4096));
  });

  test('a small transcript keeps the synchronous toggle rebuild', () async {
    final blocker = KeywordBlocker.shared;
    final vm = await openVm(_transcript(10));
    expect(vm.messages.length, 10);

    final evaluationsBefore = blocker.debugMatchEvaluations;
    blocker.setPackRules(_packUnion(300));
    // Small transcripts rebuild inline, exactly as before.
    expect(vm.messages.length, 9);
    expect(vm.messages.any((m) => m.id == 10), isFalse);
    expect(
      blocker.debugMatchEvaluations - evaluationsBefore,
      10,
      reason: 'the synchronous path evaluates each small-transcript text',
    );
  });
}
