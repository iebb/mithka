// In-chat search hits attribute a message to the user who sent it (name +
// avatar), not to the custom title (author_signature / sender_tag) they carry.
// The title rides as a small badge beside the name. Channel posts keep the
// chat title + photo.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/links_search/chat_message_search_bar.dart';
import 'package:mithka/chat/links_search/chat_message_search_controller.dart';
import 'package:mithka/components/photo_avatar.dart';
import 'package:mithka/components/ui_components.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';

const _chatId = 700;
const _aliceId = 501;
const _meId = 33;
const _channelId = -100900;

Map<String, dynamic> _message({
  required int id,
  required String text,
  required Map<String, dynamic> sender,
  bool isOutgoing = false,
  String? signature,
}) => {
  '@type': 'message',
  'id': id,
  'chat_id': _chatId,
  'date': 1700000000 + id * 60,
  'is_outgoing': isOutgoing,
  'sender_id': sender,
  'author_signature': ?signature,
  'content': {
    '@type': 'messageText',
    'text': {'@type': 'formattedText', 'text': text},
  },
};

Map<String, dynamic> _userSender(int id) => {
  '@type': 'messageSenderUser',
  'user_id': id,
};

Map<String, dynamic> _photo(int id, String path) => {
  '@type': 'chatPhoto',
  'id': 9000 + id,
  'small': {
    '@type': 'file',
    'id': 9000 + id,
    'size': 1600,
    'expected_size': 1600,
    'local': {'path': path, 'is_downloading_completed': true},
  },
  'big': {
    '@type': 'file',
    'id': 9100 + id,
    'size': 6400,
    'expected_size': 6400,
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late StreamController<Map<String, dynamic>> updates;
  late List<Map<String, dynamic>> messages;
  late Directory scratch;
  late String photoPath;

  setUpAll(() {
    scratch = Directory.systemTemp.createTempSync('chat_search_sender');
    photoPath = '${scratch.path}/avatar.png';
    File(photoPath).writeAsBytesSync(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk'
        'YAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
      ),
    );
    updates = StreamController<Map<String, dynamic>>.broadcast();
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async {
          switch (request['@type']) {
            case 'searchChatMessages':
              return {
                '@type': 'messages',
                'total_count': messages.length,
                'messages': messages,
                'next_from_message_id': 0,
              };
            case 'getUser':
              final id = request['user_id'] as int;
              return {
                '@type': 'user',
                'id': id,
                'first_name': id == _meId ? 'My' : 'Alice',
                'last_name': id == _meId ? 'Name' : 'Smith',
                'type': {'@type': 'userTypeRegular'},
                'profile_photo': _photo(1, photoPath),
              };
            case 'getChat':
              return {
                '@type': 'chat',
                'id': request['chat_id'],
                'title': 'The Channel',
                'photo': _photo(2, photoPath),
                'type': {
                  '@type': 'chatTypeSupergroup',
                  'supergroup_id': 900,
                  'is_channel': true,
                },
              };
            default:
              return {'@type': 'ok'};
          }
        },
        send: (_) async {},
        updates: updates.stream,
      ),
    );
  });

  tearDownAll(() async {
    await TdClient.shared.closeProxy();
    await updates.close();
    scratch.deleteSync(recursive: true);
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
        body: ChatSearchResultsPane(
          controller: controller,
          peerTitle: 'Group',
          onSelect: (_) {},
        ),
      ),
    );
  }

  Future<void> settle(
    WidgetTester tester,
    ChatMessageSearchController controller,
  ) async {
    controller.updateQuery('hello');
    await tester.pump(const Duration(milliseconds: 320));
    await tester.pump();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('a user hit with a custom title shows the user name + avatar', (
    tester,
  ) async {
    messages = [
      _message(
        id: 1,
        text: 'hello world',
        sender: _userSender(_aliceId),
        signature: 'Boss',
      ),
    ];
    final controller = ChatMessageSearchController(chatId: _chatId);
    addTearDown(controller.dispose);
    await tester.pumpWidget(harness(controller));
    await tester.pump();
    await settle(tester, controller);

    expect(find.byKey(const ValueKey('chatSearchResult-1')), findsOneWidget);
    // The primary sender label is the resolved user name, not the title.
    expect(find.text('Alice Smith'), findsOneWidget);
    expect(controller.results.single.senderName, 'Alice Smith');
    // The custom title rides as a badge, not as the sender label.
    final badge = tester.widget<RoleTag>(
      find.descendant(
        of: find.byKey(const ValueKey('chatSearchResult-1')),
        matching: find.byType(RoleTag),
      ),
    );
    expect(badge.title, 'Boss');
    // The sender avatar renders with the user's photo.
    final avatar = tester.widget<PhotoAvatar>(
      find.descendant(
        of: find.byKey(const ValueKey('chatSearchResult-1')),
        matching: find.byType(PhotoAvatar),
      ),
    );
    expect(avatar.photo, isNotNull);
    expect(controller.results.single.senderPhoto, isNotNull);
  });

  testWidgets(
    'our own outgoing hit with a title shows our name, not the title',
    (tester) async {
      messages = [
        _message(
          id: 3,
          text: 'hello from me',
          sender: _userSender(_meId),
          isOutgoing: true,
          signature: 'My Title',
        ),
      ];
      final controller = ChatMessageSearchController(chatId: _chatId);
      addTearDown(controller.dispose);
      await tester.pumpWidget(harness(controller));
      await tester.pump();
      await settle(tester, controller);

      expect(find.byKey(const ValueKey('chatSearchResult-3')), findsOneWidget);
      // The outgoing hit is attributed to us by name, not by our custom title.
      expect(controller.results.single.senderName, 'My Name');
      expect(find.text('My Name'), findsOneWidget);
      final avatar = tester.widget<PhotoAvatar>(
        find.descendant(
          of: find.byKey(const ValueKey('chatSearchResult-3')),
          matching: find.byType(PhotoAvatar),
        ),
      );
      expect(avatar.photo, isNotNull);
    },
  );

  testWidgets('a channel post keeps the chat title + photo', (tester) async {
    messages = [
      _message(
        id: 2,
        text: 'hello channel',
        sender: {'@type': 'messageSenderChat', 'chat_id': _channelId},
        signature: 'Channel Sig',
      ),
    ];
    final controller = ChatMessageSearchController(chatId: _chatId);
    addTearDown(controller.dispose);
    await tester.pumpWidget(harness(controller));
    await tester.pump();
    await settle(tester, controller);

    expect(find.byKey(const ValueKey('chatSearchResult-2')), findsOneWidget);
    expect(find.text('The Channel'), findsOneWidget);
    expect(controller.results.single.senderName, 'The Channel');
    final avatar = tester.widget<PhotoAvatar>(
      find.descendant(
        of: find.byKey(const ValueKey('chatSearchResult-2')),
        matching: find.byType(PhotoAvatar),
      ),
    );
    expect(avatar.photo, isNotNull);
  });
}
