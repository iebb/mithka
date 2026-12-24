//
//  deleted_account_chat_test.dart
//
//  A chat with an account that no longer exists — e.g. a bot removed through
//  BotFather, whose user record is now userTypeDeleted and whose chat title
//  comes back empty — is shown the way the reference client shows a deleted
//  user: the chat list row keeps the deleted-account name and the silhouette
//  avatar, the chat header names it, the status line stays empty, message
//  avatars use the silhouette, and the composer is gone.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/chat/chat_view.dart';
import 'package:mithka/chat/composer/chat_input_bar.dart';
import 'package:mithka/chats/chat_list_view.dart';
import 'package:mithka/components/photo_avatar.dart';
import 'package:mithka/l10n/app_locale_controller.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/ai_translation/translation_controller.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _chatId = 901;
const _userId = 901;
const _deletedName = 'Deleted account';

Map<String, dynamic> _message(int id) => {
  '@type': 'message',
  'id': id,
  'chat_id': _chatId,
  'date': 1700000000 + id * 60,
  'is_outgoing': false,
  'sender_id': {'@type': 'messageSenderUser', 'user_id': _userId},
  'content': {
    '@type': 'messageText',
    'text': {'@type': 'formattedText', 'text': 'message $id'},
  },
};

/// A private chat whose user record is gone: TDLib reports an empty title.
Map<String, dynamic> _deletedChat() => {
  '@type': 'chat',
  'id': _chatId,
  'title': '',
  'type': {'@type': 'chatTypePrivate', 'user_id': _userId},
  'permissions': {'can_send_basic_messages': true},
  'last_message': _message(3),
  'positions': [
    {
      '@type': 'chatPosition',
      'list': {'@type': 'chatListMain'},
      'order': 100,
      'is_pinned': false,
    },
  ],
};

Map<String, dynamic> _deletedUser() => {
  '@type': 'user',
  'id': _userId,
  'type': {'@type': 'userTypeDeleted'},
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final updates = StreamController<Map<String, dynamic>>.broadcast();

  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async => switch (request['@type']) {
          'getMe' => {'@type': 'user', 'id': 1, 'first_name': 'Me'},
          'getChat' => _deletedChat(),
          'getUser' => _deletedUser(),
          'getUserFullInfo' => {
            '@type': 'userFullInfo',
            'user_id': _userId,
            'is_blocked': false,
            'can_be_called': true,
            'supports_video_calls': true,
          },
          'canSendMessageToUser' => {'@type': 'canSendMessageToUserResultOk'},
          'getChatHistory' => {
            '@type': 'messages',
            'messages': [for (var id = 3; id >= 1; id--) _message(id)],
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

  Future<Widget> app(Widget home) async {
    SharedPreferences.setMockInitialValues({
      'communitiesEnabled': false,
      'showChatListSearch': false,
    });
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    final accounts = AccountStore(prefs);
    final auth = AuthManager();
    final translation = TranslationController(prefs);
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<ThemeController>.value(value: theme),
        ChangeNotifierProvider<AppLocaleController>.value(
          value: AppLocaleController(prefs),
        ),
        ChangeNotifierProvider<AccountStore>.value(value: accounts),
        ChangeNotifierProvider<AuthManager>.value(value: auth),
        ChangeNotifierProvider<TranslationController>.value(value: translation),
      ],
      child: MaterialApp(
        theme: ThemeData(
          brightness: Brightness.light,
          extensions: [AppColors.light],
          platform: TargetPlatform.iOS,
        ),
        locale: const Locale('en'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: home,
      ),
    );
  }

  Future<void> teardown(WidgetTester tester) async {
    while (tester.takeException() != null) {}
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
  }

  test('a private chat with no title takes the deleted-account name', () {
    final summary = TDParse.chat(_deletedChat())!;
    expect(summary.title, _deletedName);
    expect(summary.peerIsDeleted, isTrue);
    // A named chat is left alone, and a group never borrows the label.
    expect(
      TDParse.chat({..._deletedChat(), 'title': 'Helper Bot'})!.title,
      'Helper Bot',
    );
    final group = TDParse.chat({
      '@type': 'chat',
      'id': 902,
      'title': '',
      'type': {
        '@type': 'chatTypeSupergroup',
        'supergroup_id': 5,
        'is_channel': false,
      },
    })!;
    expect(group.title, '—');
    expect(group.peerIsDeleted, isFalse);
  });

  testWidgets('the chat list row shows the deleted account and silhouette', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(await app(const Scaffold(body: ChatListView())));
    updates.add({
      '@type': 'updateConnectionState',
      'state': {'@type': 'connectionStateReady'},
    });
    updates.add({'@type': 'updateNewChat', 'chat': _deletedChat()});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();

    expect(find.text(_deletedName), findsOneWidget);
    final avatars = [
      for (final element in find.byType(PhotoAvatar).evaluate())
        element.widget as PhotoAvatar,
    ];
    final deleted = avatars.where((a) => a.title == _deletedName).toList();
    expect(deleted, isNotEmpty);
    expect(deleted.first.isDeleted, isTrue);
    expect(find.byKey(ghostAvatarKey), findsWidgets);
    await teardown(tester);
  });

  testWidgets(
    'the chat screen names the deleted account and drops the composer',
    (tester) async {
      tester.view.physicalSize = const Size(1170, 2532);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        await app(const ChatView(chatId: _chatId, title: '')),
      );
      await tester.pump();
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      expect(find.text(_deletedName), findsWidgets);
      expect(find.byType(ChatInputBar), findsNothing);
      expect(find.byKey(const ValueKey('chatInputBarSend')), findsNothing);
      // Not even the read-only composer bar: the reference client hides the
      // whole input for a deleted account.
      expect(find.textContaining('send messages'), findsNothing);
      // No status line under the title: the deleted account has no presence.
      expect(find.text('Online'), findsNothing);
      expect(find.textContaining('last seen'), findsNothing);
      // A stale getUserFullInfo/canSendMessageToUser may still claim calls
      // are possible; a deleted peer never offers them.
      await tester.tap(find.byKey(const ValueKey('chatHeaderMenu')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('app-anchored-menu-call')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('app-anchored-menu-video-call')),
        findsNothing,
      );
      final avatars = [
        for (final element in find.byType(PhotoAvatar).evaluate())
          element.widget as PhotoAvatar,
      ];
      expect(avatars, isNotEmpty);
      for (final avatar in avatars) {
        expect(
          avatar.isDeleted,
          isTrue,
          reason: 'a deleted account never draws a monogram',
        );
      }
      await teardown(tester);
    },
  );
}
