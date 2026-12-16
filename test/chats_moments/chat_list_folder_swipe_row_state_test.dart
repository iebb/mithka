//
//  chat_list_folder_swipe_row_state_test.dart
//
//  A horizontal folder swipe re-renders the chat list rows (selection mode,
//  an armed folder drag and an open swipe row all toggle the trailing edit
//  target). The row's subtree must keep its shape across those flips: a row
//  that swaps its root widget type is unmounted and rebuilt, which re-created
//  the status emoji beside the name and restarted its animation - most
//  visible when a swipe is interrupted and the list snaps back.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/stickers/custom_emoji.dart';
import 'package:mithka/chats/chat_list_view.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_image_loader.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _chat(
  int id, {
  String list = 'chatListMain',
  int order = 100,
}) => {
  '@type': 'chat',
  'id': id,
  'title': 'Chat $id',
  'type': {'@type': 'chatTypePrivate', 'user_id': 1000 + id},
  'last_message': {
    '@type': 'message',
    'id': id * 10,
    'chat_id': id,
    'date': order,
    'is_outgoing': false,
    'content': {
      '@type': 'messageText',
      'text': {'@type': 'formattedText', 'text': 'hi', 'entities': <Object>[]},
    },
  },
  'positions': [
    {
      '@type': 'chatPosition',
      'list': {'@type': list},
      'order': order,
      'is_pinned': false,
    },
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final updates = StreamController<Map<String, dynamic>>.broadcast();

  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async => switch (request['@type']) {
          'getMe' => {'@type': 'user', 'id': 1, 'first_name': 'Test'},
          'getUser' => {
            '@type': 'user',
            'id': request['user_id'],
            'first_name': 'Chat',
            'emoji_status': {'@type': 'emojiStatus', 'custom_emoji_id': 7001},
          },
          'getCustomEmojiStickers' => {
            '@type': 'stickers',
            'stickers': [
              {
                'full_type': {'custom_emoji_id': '7001'},
                'format': {'@type': 'stickerFormatWebp'},
                'sticker': {
                  'id': 7001,
                  'local': {
                    'path': 'assets/app_icon.png',
                    'is_downloading_completed': true,
                  },
                },
              },
            ],
          },
          'getConnectionState' => {'@type': 'connectionStateReady'},
          _ => {'@type': 'ok'},
        },
        send: (_) async {},
        updates: updates.stream,
      ),
    );
  });

  tearDownAll(() async {
    await TdClient.shared.closeProxy();
    await updates.close();
  });

  testWidgets(
    'an interrupted folder swipe keeps every row and its status emoji',
    (tester) async {
      tester.view.physicalSize = const Size(1170, 2532);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({
        'communitiesEnabled': false,
        'showChatListSearch': false,
        'chatListSwipeMode.v1': 'switchFolders',
      });
      final theme = ThemeController(await SharedPreferences.getInstance());
      addTearDown(theme.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider<ThemeController>.value(
          value: theme,
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: const [AppLocalizations.delegate],
            supportedLocales: AppLocalizations.supportedLocales,
            theme: ThemeData(extensions: [AppColors.light]),
            home: const Scaffold(body: ChatListView()),
          ),
        ),
      );
      updates.add({
        '@type': 'updateConnectionState',
        'state': {'@type': 'connectionStateReady'},
      });
      updates.add({
        '@type': 'updateChatFolders',
        'chat_folders': [
          {
            'id': 1,
            'title': 'Work',
            'pinned_chat_ids': [201],
            'included_chat_ids': [201],
          },
        ],
      });
      for (var i = 1; i <= 12; i++) {
        updates.add({
          '@type': 'updateNewChat',
          'chat': _chat(1000 - i, order: 1000 - i),
        });
      }
      updates.add({
        '@type': 'updateNewChat',
        'chat': {..._chat(201), 'title': 'Work chat'},
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      await tester.pumpAndSettle();

      TdFileCenter.shared.rememberForTest(0, 7001, 'assets/app_icon.png');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      List<Element> emojiElements() =>
          find.byType(CustomEmojiView).evaluate().toList();
      expect(emojiElements(), isNotEmpty);
      final before = emojiElements();
      final beforeStates = [
        for (final element in before) (element as StatefulElement).state,
      ];

      // Arm the folder swipe (leftward), then interrupt it mid-way: the list
      // snaps back and the peek pane is dropped.
      final gesture = await tester.startGesture(const Offset(300, 400));
      for (var i = 0; i < 6; i++) {
        await gesture.moveBy(const Offset(-30, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(
        find.byKey(ChatListFolderPanes.peekKey),
        findsOneWidget,
        reason: 'the folder drag must arm for this case to mean anything',
      );
      await gesture.cancel();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(find.byKey(ChatListFolderPanes.peekKey), findsNothing);

      final after = emojiElements();
      expect(after.length, before.length);
      final afterStates = [
        for (final element in after) (element as StatefulElement).state,
      ];
      for (var i = 0; i < before.length; i++) {
        expect(
          identical(before[i], after[i]),
          isTrue,
          reason: 'row $i was rebuilt by the interrupted swipe',
        );
        expect(
          identical(beforeStates[i], afterStates[i]),
          isTrue,
          reason: 'row $i lost its status emoji state and restarted it',
        );
      }

      while (tester.takeException() != null) {}
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 6));
    },
  );
}
