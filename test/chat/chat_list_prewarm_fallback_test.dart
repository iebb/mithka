//
//  chat_list_prewarm_fallback_test.dart
//
//  Chat-list preview prewarm computes both raw previews and fallback texts off
//  the UI isolate after a rule change cleared the match memo. Fallback texts
//  are read later by FilterPreviewResolver outside the rebuild, so they must
//  already be seeded into the memo when the snapshot rebuild finishes.
//

import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chats/chat_list_view_model.dart';
import 'package:mithka/chats/filter_preview_resolver.dart';
import 'package:mithka/settings/privacy_security/hidden_sender_store.dart';
import 'package:mithka/settings/privacy_security/keyword_blocker.dart';
import 'package:mithka/settings/privacy_security/message_filter_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

// CI sets EXPECT_TOS_VIOLATIONS together with the compile-time flag for the
// explicitly opted-in leg; ordinary builds omit both and run the off-leg.
const expectedEnabled = bool.fromEnvironment('EXPECT_TOS_VIOLATIONS');

const _chatCount = 60;

Map<String, dynamic> _textMessage(int id, int chatId, String text) => {
  '@type': 'message',
  'id': id,
  'chat_id': chatId,
  'date': 1700000000 + id,
  'is_outgoing': false,
  'sender_id': {'@type': 'messageSenderUser', 'user_id': 55},
  'content': {
    '@type': 'messageText',
    'text': {'@type': 'formattedText', 'text': text, 'entities': []},
  },
};

Map<String, dynamic> _rawChat(int id, int lastMessageId, String lastText) => {
  '@type': 'chat',
  'id': id,
  'title': 'Chat $id',
  'type': {'@type': 'chatTypePrivate', 'user_id': 55},
  'last_message': _textMessage(lastMessageId, id, lastText),
  'positions': [
    {
      '@type': 'chatPosition',
      'list': {'@type': 'chatListMain'},
      'order': 9000000000000000000 - id,
      'is_pinned': false,
    },
  ],
};

Future<void> _waitUntil(bool Function() condition) async {
  for (var i = 0; i < 600; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await pumpEventQueue();
    if (condition()) return;
  }
  fail('timed out waiting for preview condition');
}

String _fallbackForId(int id) => 'older clean fallback for chat $id';

bool _previewsShowFallbacks(ChatListViewModel model) =>
    model.chats.length == _chatCount &&
    model.chats.every((chat) => chat.lastMessage == _fallbackForId(chat.id));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  if (!expectedEnabled) {
    test('message-filter prewarm tests run only in expected opt-in build', () {
      expect(expectedEnabled, isFalse);
    });
    return;
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    KeywordBlocker.shared.initialize(prefs);
    KeywordBlocker.shared.replaceAll(const []);
    KeywordBlocker.shared.setPackRules(const []);
    MessageFilterSettings.shared.initialize(prefs);
    HiddenSenderStore.shared.initialize(prefs);
    FilterPreviewResolver.shared.resetForTesting();
  });

  test(
    'preview prewarm seeds fallback texts later read by the resolver',
    () async {
      MessageFilterSettings.shared.setExemptPrivateChats(false);
      final blocker = KeywordBlocker.shared;
      blocker.add('spam');

      final history = <int, List<Map<String, dynamic>>>{};
      for (var i = 0; i < _chatCount; i++) {
        final chatId = 1000 + i;
        history[chatId] = [
          _textMessage(4000 + i, chatId, _fallbackForId(chatId)),
        ];
      }

      final model = ChatListViewModel(
        queryForTesting: (request) async {
          if (request['@type'] == 'getChatHistory') {
            final chatId = (request['chat_id'] as num).toInt();
            await Future<void>.delayed(const Duration(milliseconds: 2));
            return {
              '@type': 'messages',
              'messages': history[chatId] ?? const <Map<String, dynamic>>[],
            };
          }
          return {'@type': 'ok'};
        },
      );
      model.onAppear();

      for (var i = 0; i < _chatCount; i++) {
        final chatId = 1000 + i;
        await model.ingestRawChatForTesting(
          _rawChat(chatId, 5000 + i, 'chat $chatId spam offer'),
        );
      }
      await _waitUntil(() => _previewsShowFallbacks(model));
      await Future<void>.delayed(const Duration(milliseconds: 150));
      await pumpEventQueue();

      final evaluationsBefore = blocker.debugMatchEvaluations;
      final passesBefore = model.debugPreviewRefreshPasses;
      // A rule change clears the match memo and resolver cache, forcing a
      // large all-chat preview refresh through the off-isolate prewarm.
      blocker.add('another-trigger');

      await _waitUntil(() {
        if (!_previewsShowFallbacks(model)) return false;
        for (var i = 0; i < _chatCount; i++) {
          if (!FilterPreviewResolver.shared.isResolved(1000 + i, 5000 + i)) {
            return false;
          }
        }
        return true;
      });
      await Future<void>.delayed(const Duration(milliseconds: 150));
      await pumpEventQueue();

      expect(_previewsShowFallbacks(model), isTrue);
      expect(
        model.debugPreviewRefreshPasses,
        greaterThan(passesBefore),
        reason: 'the rule change ran a preview refresh pass',
      );
      expect(
        blocker.debugMatchEvaluations - evaluationsBefore,
        0,
        reason:
            'fallback texts included in the prewarm snapshot must be served '
            'from the seeded memo when the resolver re-reads them after rebuild',
      );
      model.dispose();
    },
  );

  test(
    'seedAll seeds fallback snapshot entries read after rebuild into the memo',
    () {
      final blocker = KeywordBlocker.shared;
      blocker.replaceAll(['triggerword']);
      const rawPreview = 'preview with triggerword';
      const cleanFallback = 'clean older fallback message';
      const triggerFallback = 'older message with triggerword';
      final texts = [rawPreview, cleanFallback, triggerFallback];
      final results = KeywordBlocker.computeMatchesSnapshot((
        blocker.keywords,
        blocker.packRules,
        texts,
      ));
      expect(results[rawPreview], isTrue);
      expect(results[cleanFallback], isFalse);
      expect(results[triggerFallback], isTrue);

      final evaluationsBefore = blocker.debugMatchEvaluations;
      final hitsBefore = blocker.debugMatchCacheHits;
      blocker.withMatchSnapshot(
        results,
        revision: blocker.rulesRevision,
        seedAll: true,
        rebuild: () {
          expect(blocker.matches(rawPreview), isTrue);
        },
      );

      expect(blocker.matches(cleanFallback), isFalse);
      expect(blocker.matches(triggerFallback), isTrue);
      expect(
        blocker.debugMatchEvaluations - evaluationsBefore,
        0,
        reason: 'every later lookup hits the memo seeded by the snapshot',
      );
      expect(blocker.debugMatchCacheHits - hitsBefore, 3);
      expect(blocker.debugMatchCacheLength, 3);
    },
  );

  test('default seedAll false only keeps entries read during rebuild', () {
    final blocker = KeywordBlocker.shared;
    blocker.replaceAll(['triggerword']);
    const transcriptText = 'transcript text with triggerword';
    const laterText = 'fallback read outside transcript rebuild';
    final results = <String, bool>{transcriptText: true, laterText: false};

    blocker.withMatchSnapshot(
      results,
      revision: blocker.rulesRevision,
      rebuild: () {
        expect(blocker.matches(transcriptText), isTrue);
      },
    );

    expect(blocker.debugMatchCacheLength, 1);
    final evaluationsBefore = blocker.debugMatchEvaluations;
    expect(blocker.matches(transcriptText), isTrue);
    expect(blocker.debugMatchEvaluations, evaluationsBefore);

    expect(blocker.matches(laterText), isFalse);
    expect(
      blocker.debugMatchEvaluations,
      evaluationsBefore + 1,
      reason: 'unaccessed entries are not seeded by transcript prewarm',
    );
  });

  test(
    'seedAll never writes stale results when rules change inside rebuild',
    () {
      final blocker = KeywordBlocker.shared;
      blocker.replaceAll(['old-trigger']);
      const text = 'old-trigger fallback text';
      final revision = blocker.rulesRevision;

      blocker.withMatchSnapshot(
        const {text: true},
        revision: revision,
        seedAll: true,
        rebuild: () {
          blocker.replaceAll(['new-trigger']);
        },
      );

      expect(blocker.rulesRevision, isNot(revision));
      final evaluationsBefore = blocker.debugMatchEvaluations;
      expect(blocker.matches(text), isFalse);
      expect(
        blocker.debugMatchEvaluations - evaluationsBefore,
        1,
        reason:
            'stale results from before the rule change must not seed the memo',
      );
    },
  );
}
