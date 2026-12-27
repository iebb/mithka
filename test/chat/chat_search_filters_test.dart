//
//  chat_search_filters_test.dart
//
//  In-chat search filters: the From chip opens a searchable sender picker, the
//  message-kind chips stay independent, and every combination maps onto the
//  TDLib parameters searchChatMessages actually takes. The server rejects a
//  sender combined with a kind filter (INPUT_FILTER_INVALID), so that pairing
//  is narrowed on the client from the sender's unfiltered messages. The typed
//  syntax (`from:` / `has:`) no longer replaces the results with suggestions.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/links_search/chat_message_search_bar.dart';
import 'package:mithka/chat/links_search/chat_message_search_controller.dart';
import 'package:mithka/components/app_icons.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';

const _chatId = 700;
const _aliceId = 501;
const _bobId = 502;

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

Map<String, dynamic> _link(int id, int sender, String text) =>
    _base(id, sender, {
      '@type': 'messageText',
      'text': {
        '@type': 'formattedText',
        'text': text,
        'entities': [
          {
            '@type': 'textEntity',
            'offset': 6,
            'length': text.length - 6,
            'type': {'@type': 'textEntityTypeUrl'},
          },
        ],
      },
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

Map<String, dynamic> _video(int id, int sender) => _base(id, sender, {
  '@type': 'messageVideo',
  'video': {
    '@type': 'video',
    'duration': 1,
    'width': 640,
    'height': 360,
    'file_name': 'clip.mp4',
    'mime_type': 'video/mp4',
    'video': {'@type': 'file', 'id': 1900 + id, 'size': 0},
  },
  'caption': {
    '@type': 'formattedText',
    'text': '',
    'entities': <Map<String, dynamic>>[],
  },
});

Map<String, dynamic> _document(int id, int sender) => _base(id, sender, {
  '@type': 'messageDocument',
  'document': {
    '@type': 'document',
    'file_name': 'doc.pdf',
    'mime_type': 'application/pdf',
    'document': {'@type': 'file', 'id': 2900 + id, 'size': 0},
  },
  'caption': {
    '@type': 'formattedText',
    'text': '',
    'entities': <Map<String, dynamic>>[],
  },
});

Map<String, dynamic> _audio(int id, int sender) => _base(id, sender, {
  '@type': 'messageAudio',
  'audio': {
    '@type': 'audio',
    'duration': 30,
    'title': 'Song',
    'performer': 'Artist',
    'audio': {'@type': 'file', 'id': 3900 + id, 'size': 0},
  },
  'caption': {'@type': 'formattedText', 'text': ''},
});

Map<String, dynamic> _voice(int id, int sender) => _base(id, sender, {
  '@type': 'messageVoiceNote',
  'voice_note': {
    '@type': 'voiceNote',
    'duration': 5,
    'mime_type': 'audio/ogg',
    'voice': {'@type': 'file', 'id': 4900 + id, 'size': 0},
  },
  'caption': {'@type': 'formattedText', 'text': ''},
});

Map<String, dynamic> _user(int id, String name, String username) => {
  '@type': 'user',
  'id': id,
  'first_name': name,
  'usernames': {
    '@type': 'usernames',
    'active_usernames': [username],
    'editable_username': username,
  },
  'type': {'@type': 'userTypeRegular'},
};

/// The chat's history, newest id first. Alice's newest 100 messages are plain
/// text so a photo search has to walk past the first server page; her older
/// messages hold three photos, one video, a document, an audio and a voice
/// note. Bob's handful of newer messages cover server-side filtering.
List<Map<String, dynamic>> _history() {
  final out = <Map<String, dynamic>>[];

  for (var id = 21; id <= 120; id++) {
    out.add(_text(id, _aliceId, 'hello text $id'));
  }
  out.add(_photo(18, _aliceId, 'hello photo 18'));
  out.add(_photo(12, _aliceId, 'hello photo 12'));
  out.add(_photo(10, _aliceId, 'hello photo 10'));
  out.add(_video(5, _aliceId));
  out.add(_document(6, _aliceId));
  out.add(_audio(7, _aliceId));
  out.add(_voice(8, _aliceId));
  out.add(_link(9, _aliceId, 'hello https://example.com'));
  for (final id in [1, 2, 3, 4, 11, 13, 14, 15, 16, 17, 19, 20]) {
    out.add(_text(id, _aliceId, 'hello text $id'));
  }

  out.add(_photo(201, _bobId, ''));
  out.add(_text(202, _bobId, 'hello bob'));
  out.add(_photo(203, _bobId, ''));
  out.add(_link(204, _bobId, 'hello https://bob.example'));
  out.add(_video(205, _bobId));

  out.sort((a, b) => (b['id'] as int).compareTo(a['id'] as int));
  return out;
}

String _messageText(Map<String, dynamic> message) {
  final content = message['content'] as Map<String, dynamic>;
  final formatted =
      (content['text'] ?? content['caption']) as Map<String, dynamic>?;
  return (formatted?['text'] ?? '').toString().toLowerCase();
}

bool _matchesKind(Map<String, dynamic> message, String filter) {
  final content = message['content'] as Map<String, dynamic>;
  final type = content['@type'];
  switch (filter) {
    case 'searchMessagesFilterPhoto':
      return type == 'messagePhoto';
    case 'searchMessagesFilterVideo':
      return type == 'messageVideo';
    case 'searchMessagesFilterPhotoAndVideo':
      return type == 'messagePhoto' || type == 'messageVideo';
    case 'searchMessagesFilterDocument':
      return type == 'messageDocument';
    case 'searchMessagesFilterAudio':
      return type == 'messageAudio';
    case 'searchMessagesFilterVoiceNote':
      return type == 'messageVoiceNote';
    case 'searchMessagesFilterUrl':
      final formatted =
          (content['text'] ?? content['caption']) as Map<String, dynamic>?;
      final entities =
          formatted?['entities'] as List<dynamic>? ?? const <dynamic>[];
      return entities.any((raw) {
        final entity = raw as Map<String, dynamic>;
        final entityType = (entity['type'] as Map<String, dynamic>)['@type'];
        return entityType == 'textEntityTypeUrl' ||
            entityType == 'textEntityTypeEmailAddress' ||
            entityType == 'textEntityTypeTextUrl';
      });
    default:
      return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late StreamController<Map<String, dynamic>> updates;
  late List<Map<String, dynamic>> requests;
  late Future<Map<String, dynamic>> Function(Map<String, dynamic>) handler;

  setUpAll(() {
    updates = StreamController<Map<String, dynamic>>.broadcast();
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async {
          requests.add(Map<String, dynamic>.from(request));
          return handler(request);
        },
        send: (_) async {},
        updates: updates.stream,
      ),
    );
  });

  setUp(() {
    requests = [];
    handler = (request) async => switch (request['@type']) {
      'searchChatMembers' => () {
        final query = (request['query'] ?? '').toString().toLowerCase();
        final members = <Map<String, dynamic>>[];
        if (query.isEmpty || 'alice'.contains(query) || query == '@alice') {
          members.add({
            '@type': 'chatMember',
            'member_id': {'@type': 'messageSenderUser', 'user_id': _aliceId},
          });
        }
        if (query.isEmpty || 'bob'.contains(query) || query == '@bob') {
          members.add({
            '@type': 'chatMember',
            'member_id': {'@type': 'messageSenderUser', 'user_id': _bobId},
          });
        }
        return {
          '@type': 'chatMembers',
          'total_count': members.length,
          'members': members,
        };
      }(),
      'getUser' =>
        request['user_id'] == _bobId
            ? _user(_bobId, 'Bob', 'bob')
            : _user(_aliceId, 'Alice', 'alice'),
      'searchChatMessages' => () {
        final sender = request['sender_id'] as Map<String, dynamic>?;
        final senderId = sender?['@type'] == 'messageSenderUser'
            ? (sender?['user_id'] as int?)
            : (sender?['chat_id'] as int?);
        final filter =
            ((request['filter'] as Map<String, dynamic>?)?['@type'] ??
                    'searchMessagesFilterEmpty')
                as String;
        // The real server refuses a sender combined with a kind filter.
        if (sender != null && filter != 'searchMessagesFilterEmpty') {
          return <String, dynamic>{
            '@type': 'error',
            'code': 400,
            'message': 'INPUT_FILTER_INVALID',
          };
        }
        final query = (request['query'] ?? '').toString().toLowerCase();
        final fromMessageId = request['from_message_id'] as int? ?? 0;
        final limit = request['limit'] as int? ?? 40;
        final matching = _history()
            .where((message) {
              final id = message['id'] as int;
              if (fromMessageId != 0 && id >= fromMessageId) return false;
              if (senderId != null) {
                final messageSender =
                    message['sender_id'] as Map<String, dynamic>;
                if (messageSender['user_id'] != senderId) return false;
              }
              if (query.isNotEmpty && !_messageText(message).contains(query)) {
                return false;
              }
              if (!_matchesKind(message, filter)) return false;
              return true;
            })
            .toList(growable: false);
        final page = matching.take(limit).toList(growable: false);
        return <String, dynamic>{
          '@type': 'messages',
          'total_count': matching.length,
          'messages': page,
          'next_from_message_id': page.length == limit
              ? page.last['id'] as int
              : 0,
        };
      }(),
      _ => {'@type': 'ok'},
    };
  });

  tearDownAll(() async {
    await TdClient.shared.closeProxy();
    await updates.close();
  });

  Widget harness(ChatMessageSearchController controller) {
    controller.open();
    return MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      theme: ThemeData(extensions: [AppColors.light]),
      home: Scaffold(
        body: Column(
          children: [
            ChatSearchHeaderBar(
              controller: controller,
              height: 48,
              onClose: () {},
              onJumpToMessage: (_) {},
            ),
            Expanded(
              child: ChatSearchResultsPane(
                controller: controller,
                peerTitle: 'Group',
                onSelect: (_) {},
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Map<String, dynamic>> searches() => [
    for (final request in requests)
      if (request['@type'] == 'searchChatMessages') request,
  ];

  Future<void> settleSearch(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 320));
    await tester.pump();
  }

  Future<void> pickSender(WidgetTester tester, int userId) async {
    await tester.tap(find.byKey(const ValueKey('chatSearchFromFilter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('searchTokenSuggestion-$userId')));
    await tester.pumpAndSettle();
    await settleSearch(tester);
  }

  testWidgets('the calendar jump matches the header controls', (tester) async {
    final controller = ChatMessageSearchController(chatId: _chatId);
    addTearDown(controller.dispose);
    await tester.pumpWidget(harness(controller));
    await tester.pump();

    final target = find.byKey(const ValueKey('chatSearchDateJump'));
    expect(target, findsOneWidget);
    expect(
      tester.getSize(target),
      const Size(AppMetric.hitTarget, AppMetric.hitTarget),
    );
    final icon = tester.widget<AppIcon>(
      find.descendant(of: target, matching: find.byType(AppIcon)),
    );
    expect(icon.size, AppIconSize.nav);
    expect(icon.icon, HeroAppIcons.calendarDays);
  });

  testWidgets('From + photos finds the sender photos past the server refusal', (
    tester,
  ) async {
    final controller = ChatMessageSearchController(chatId: _chatId);
    addTearDown(controller.dispose);
    await tester.pumpWidget(harness(controller));
    await tester.pump();

    await pickSender(tester, _aliceId);
    await tester.tap(find.byKey(const ValueKey('chatSearchFilter-photos')));
    await settleSearch(tester);

    // The server was never asked for the unsupported pairing; the sender's
    // unfiltered messages were walked past the first all-text page instead.
    final requestsAfterKind = searches();
    expect(requestsAfterKind, isNotEmpty);
    for (final request in requestsAfterKind) {
      expect((request['filter'] as Map)['@type'], 'searchMessagesFilterEmpty');
    }
    expect(
      requestsAfterKind.where(
        (r) => r['sender_id'] != null && r['from_message_id'] != 0,
      ),
      isNotEmpty,
      reason: 'the scan should walk to an older page for the photos',
    );
    expect(find.byKey(const ValueKey('chatSearchResult-18')), findsOneWidget);
    expect(find.byKey(const ValueKey('chatSearchResult-12')), findsOneWidget);
    expect(find.byKey(const ValueKey('chatSearchResult-10')), findsOneWidget);
    expect(find.byKey(const ValueKey('chatSearchResult-120')), findsNothing);
    expect(controller.matchCount, 3);

    // Clearing the sender hands the photo filter back to the server.
    requests.clear();
    await tester.tap(find.byKey(const ValueKey('chatSearchFromFilterRemove')));
    await settleSearch(tester);
    expect(searches().last['filter'], {'@type': 'searchMessagesFilterPhoto'});
    expect(searches().last['sender_id'], isNull);
    expect(find.byKey(const ValueKey('chatSearchResult-201')), findsOneWidget);
  });

  testWidgets('From and the kind chips combine with the typed text', (
    tester,
  ) async {
    final controller = ChatMessageSearchController(chatId: _chatId);
    addTearDown(controller.dispose);
    await tester.pumpWidget(harness(controller));
    await tester.pump();

    await tester.enterText(
      find.byKey(const ValueKey('chatSearchField')),
      'hello',
    );
    await settleSearch(tester);
    expect(searches(), isNotEmpty);
    var request = searches().last;
    expect(request['query'], 'hello');
    expect(request['sender_id'], isNull);
    expect((request['filter'] as Map)['@type'], 'searchMessagesFilterEmpty');

    // Open the From picker and pick Alice.
    await tester.tap(find.byKey(const ValueKey('chatSearchFromFilter')));
    await tester.pumpAndSettle();
    expect(
      find.text(AppStrings.t(AppStringKeys.searchTokenFromTitle)),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('searchTokenSuggestion-$_aliceId')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('searchTokenSuggestion-$_bobId')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('searchTokenSuggestion-$_aliceId')),
    );
    await tester.pumpAndSettle();
    await settleSearch(tester);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('chatSearchFromFilter')),
        matching: find.text('Alice'),
      ),
      findsOneWidget,
    );
    request = searches().last;
    expect(request['query'], 'hello');
    expect(request['sender_id'], {
      '@type': 'messageSenderUser',
      'user_id': _aliceId,
    });
    expect((request['filter'] as Map)['@type'], 'searchMessagesFilterEmpty');

    // Add the links kind: the sender stays, the text stays, and only Alice's
    // link message remains (narrowed on the client).
    await tester.tap(find.byKey(const ValueKey('chatSearchFilter-links')));
    await settleSearch(tester);
    request = searches().last;
    expect(request['query'], 'hello');
    expect(request['sender_id'], {
      '@type': 'messageSenderUser',
      'user_id': _aliceId,
    });
    expect((request['filter'] as Map)['@type'], 'searchMessagesFilterEmpty');
    expect(find.byKey(const ValueKey('chatSearchResult-9')), findsOneWidget);
    expect(find.byKey(const ValueKey('chatSearchResult-18')), findsNothing);
    expect(find.byKey(const ValueKey('chatSearchResult-204')), findsNothing);

    // Changing the sender while a kind is active keeps that kind and the text.
    await pickSender(tester, _bobId);
    request = searches().last;
    expect(request['query'], 'hello');
    expect(request['sender_id'], {
      '@type': 'messageSenderUser',
      'user_id': _bobId,
    });
    expect((request['filter'] as Map)['@type'], 'searchMessagesFilterEmpty');
    expect(find.byKey(const ValueKey('chatSearchResult-204')), findsOneWidget);
    expect(find.byKey(const ValueKey('chatSearchResult-9')), findsNothing);

    // Clear only the sender; the links kind and text go back to the server.
    requests.clear();
    await tester.tap(find.byKey(const ValueKey('chatSearchFromFilterRemove')));
    await settleSearch(tester);
    request = searches().last;
    expect(request['query'], 'hello');
    expect(request['sender_id'], isNull);
    expect((request['filter'] as Map)['@type'], 'searchMessagesFilterUrl');
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('chatSearchFromFilter')),
        matching: find.text('Alice'),
      ),
      findsNothing,
    );
  });

  testWidgets('the sender picker filters members as you type', (tester) async {
    final controller = ChatMessageSearchController(chatId: _chatId);
    addTearDown(controller.dispose);
    await tester.pumpWidget(harness(controller));
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('chatSearchFromFilter')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('chatSearchFromSearchField')),
      'bob',
    );
    await tester.pump(const Duration(milliseconds: 260));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('searchTokenSuggestion-$_aliceId')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('searchTokenSuggestion-$_bobId')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('searchTokenSuggestion-$_bobId')),
    );
    await tester.pumpAndSettle();
    await settleSearch(tester);
    expect(controller.senderUserId, _bobId);
    expect(controller.senderName, 'Bob');
  });

  testWidgets('typing from: or has: no longer replaces results with hints', (
    tester,
  ) async {
    final controller = ChatMessageSearchController(chatId: _chatId);
    addTearDown(controller.dispose);
    await tester.pumpWidget(harness(controller));
    await tester.pump();

    expect(find.byKey(const ValueKey('searchTokenHints')), findsNothing);
    await tester.enterText(
      find.byKey(const ValueKey('chatSearchField')),
      'from:',
    );
    await settleSearch(tester);
    expect(find.byKey(const ValueKey('searchTokenSuggestions')), findsNothing);
    expect(find.byKey(const ValueKey('chatSearchResultsPane')), findsOneWidget);
    expect(searches().last['query'], 'from:');
  });
}
