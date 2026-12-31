import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/links_search/chat_message_search_bar.dart';
import 'package:mithka/chat/links_search/chat_message_search_controller.dart';
import 'package:mithka/chat/links_search/chat_search_query.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/tdlib/td_client.dart';

const _chatId = 700;
const _aliceId = 501;

Map<String, dynamic> _base(int id, int sender, Map<String, dynamic> content) =>
    {
      '@type': 'message',
      'id': id,
      'chat_id': _chatId,
      'date': 1700000000 + id * 60,
      'is_outgoing': false,
      'sender_id': {'@type': 'messageSenderUser', 'user_id': sender},
      'content': content,
    };

Map<String, dynamic> _text(int id, int sender, String text) =>
    _base(id, sender, {
      '@type': 'messageText',
      'text': {'@type': 'formattedText', 'text': text},
    });

Map<String, dynamic> _photo(int id, int sender, String caption) =>
    _base(id, sender, {
      '@type': 'messagePhoto',
      'photo': {
        '@type': 'photo',
        'sizes': [
          {
            '@type': 'photoSize',
            'type': 'x',
            'width': 800,
            'height': 600,
            'photo': {'@type': 'file', 'id': 900 + id, 'size': 0},
          },
        ],
      },
      'caption': {
        '@type': 'formattedText',
        'text': caption,
        'entities': <Map<String, dynamic>>[],
      },
    });
void main() {
  var pages = 0;
  var stop = false;
  var repeated = false;
  Completer<Map<String, dynamic>>? pending;
  final requests = <Map<String, dynamic>>[];
  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        accountUserId: 42,
        send: (_) async {},
        updates: const Stream.empty(),
        query: (q) async {
          if (q['@type'] == 'getChatMessageByDate') return pending!.future;
          if (q['@type'] != 'searchChatMessages') return {'@type': 'ok'};
          requests.add(q);
          pages++;
          final id = 5000 - (pages - 1) * 100;
          return {
            '@type': 'foundChatMessages',
            'total_count': 9999,
            'next_from_message_id': stop
                ? 0
                : repeated
                ? 4900
                : id - 100,
            'messages': pages <= 20
                ? [
                    for (int i = 0; i < 100; i++)
                      _text(id - i, _aliceId, 'item'),
                  ]
                : [_photo(id, _aliceId, 'item')],
          };
        },
      ),
    );
  });
  tearDownAll(TdClient.shared.closeProxy);
  setUp(() {
    pages = 0;
    stop = false;
    repeated = false;
    requests.clear();
  });
  Future<ChatMessageSearchController> search(WidgetTester tester) async {
    final c = ChatMessageSearchController(chatId: _chatId);
    addTearDown(c.dispose);
    c.openFromSender(senderId: _aliceId, name: 'Alice');
    c.setFilter(ChatSearchFilter.photos);
    await tester.pump(const Duration(milliseconds: 350));
    return c;
  }

  testWidgets('a sender photo beyond 2000 nonmatches remains reachable', (
    tester,
  ) async {
    final c = await search(tester);
    expect(pages, 20);
    expect(c.hasResults, isFalse);
    expect(c.canStepOlder, isTrue);
    await c.stepOlder();
    expect(c.activeMessageId, 3000);
    expect(c.hasMore, isTrue);
    expect(c.hasPartialCount, isTrue);
    stop = true;
    await c.stepOlder();
    expect(c.activeMessageId, 2900);
    expect(c.matchCount, 2);
    expect(c.hasPartialCount, isFalse);
    expect(c.hasMore, isFalse);
    for (final q in requests) {
      expect(q['sender_id']['user_id'], _aliceId);
      expect(q['filter']['@type'], 'searchMessagesFilterEmpty');
    }
  });
  testWidgets('an unchanged server cursor stops the scan', (tester) async {
    repeated = true;
    final c = await search(tester);
    expect(pages, 2);
    expect(c.hasMore, isFalse);
  });

  testWidgets('selecting a result supersedes a pending day lookup', (
    tester,
  ) async {
    pages = 20;
    final c = await search(tester);
    pending = Completer<Map<String, dynamic>>();
    final result = c.messageAtDate(DateTime(2026, 3, 8));
    c.selectIndex(0);
    pending!.complete({'@type': 'message', 'id': 0});
    await tester.pump();
    expect((await result).current, isFalse);
  });

  testWidgets(
    'the wide pane can continue an empty scan without an existing row',
    (tester) async {
      final c = await search(tester);
      await tester.pumpWidget(
        WidgetsApp(
          color: const Color(0xff000000),
          localizationsDelegates: const [AppLocalizations.delegate],
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (_, _) => ChatSearchResultsPane(
            controller: c,
            peerTitle: 'Chat',
            onSelect: c.selectResult,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('chatSearchContinue')), findsOneWidget);
      stop = true;
      await tester.tap(find.byKey(const ValueKey('chatSearchContinue')));
      await tester.pumpAndSettle();
      expect(c.results.single.id, 3000);
      expect(find.byKey(const ValueKey('chatSearchContinue')), findsNothing);
    },
  );

  testWidgets(
    'an account switch cannot carry a sender cursor to another client',
    (tester) async {
      final c = await search(tester);
      final client = TdClient.shared;
      final old = client.activeClientId;
      final slot = client.activeSlot;
      addTearDown(() => client.debugSetActiveAccountForTesting(slot, old));
      client.debugSetActiveAccountForTesting(slot + 1, old + 1);
      await c.stepOlder();
      expect(pages, 20);
      expect(c.results, isEmpty);
    },
  );

  testWidgets('typed sender, kind and words survive the same search', (
    tester,
  ) async {
    pages = 20;
    stop = true;
    final c = ChatMessageSearchController(chatId: _chatId);
    addTearDown(c.dispose);
    c.open(initialQuery: 'from:501 has:photo item');
    await tester.pump(const Duration(milliseconds: 350));
    expect(c.results.single.id, 3000);
    expect(requests.single['query'], 'item');
    expect(requests.single['sender_id']['user_id'], 501);
    expect(requests.single['filter']['@type'], 'searchMessagesFilterEmpty');
  });

  test('taking a typed filter back leaves the other words', () {
    String without(String raw, ChatSearchTokenKind kind) =>
        withoutTypedFilter(raw, kind);
    const raw = 'from:"Alice Lee" hello has:photo in:Work has:nothing';
    expect(
      without(raw, ChatSearchTokenKind.from),
      'hello has:photo in:Work has:nothing',
    );
    expect(
      without(raw, ChatSearchTokenKind.has),
      'from:"Alice Lee" hello in:Work has:nothing',
    );
    expect(
      without(raw, ChatSearchTokenKind.chat),
      'from:"Alice Lee" hello has:photo has:nothing',
    );
  });

  testWidgets('a kind button replaces a typed kind', (tester) async {
    final c = ChatMessageSearchController(chatId: _chatId);
    addTearDown(c.dispose);
    c.open(initialQuery: 'hello has:voice');
    expect(c.filter, ChatSearchFilter.voice);
    c.setFilter(ChatSearchFilter.all);
    expect(c.filter, ChatSearchFilter.all);
    expect(c.textController.text, 'hello ');
    await tester.pump(const Duration(milliseconds: 350));
  });
}
