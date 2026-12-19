//
//  avatar_preview_menu_test.dart
//
//  A group member's avatar long-press: off by default it keeps inserting a
//  mention; with the setting on it opens the preview overlay with the member's
//  photo and the action panel.
//

import 'dart:async';

import 'package:flutter/gestures.dart';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/chat/chat_view.dart';
import 'package:mithka/chat/messages/message_bubble.dart';
import 'package:mithka/components/photo_avatar.dart';
import 'package:mithka/l10n/app_locale_controller.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/ai_translation/translation_controller.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _chatId = -1009101;
const _supergroupId = 9101;
const _senderId = 7001;
var _userHasPhoto = true;

Map<String, dynamic> _message(int id) => {
  '@type': 'message',
  'id': id,
  'chat_id': _chatId,
  'date': 1700000000 + id * 60,
  'is_outgoing': false,
  'sender_id': {'@type': 'messageSenderUser', 'user_id': _senderId},
  'content': {
    '@type': 'messageText',
    'text': {'@type': 'formattedText', 'text': 'message $id'},
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => _userHasPhoto = true);
  final updates = StreamController<Map<String, dynamic>>.broadcast();
  final queries = <Map<String, dynamic>>[];

  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async {
          queries.add(request);
          return switch (request['@type']) {
            'getMe' => {'@type': 'user', 'id': 1, 'first_name': 'Me'},
            'getChat' => {
              '@type': 'chat',
              'id': _chatId,
              'title': 'Team',
              'type': {
                '@type': 'chatTypeSupergroup',
                'supergroup_id': _supergroupId,
                'is_channel': false,
              },
              'last_message': _message(3),
            },
            'getSupergroup' => {
              '@type': 'supergroup',
              'id': _supergroupId,
              'title': 'Team',
              'is_channel': false,
              'member_count': 5,
              'status': {'@type': 'chatMemberStatusMember'},
              'permissions': {'can_send_basic_messages': true},
            },
            'getSupergroupFullInfo' => {
              '@type': 'supergroupFullInfo',
              'member_count': 5,
            },
            'getUser' => {
              '@type': 'user',
              'id': _senderId,
              'first_name': 'Ann',
              'type': {'@type': 'userTypeRegular'},
              if (_userHasPhoto)
                'profile_photo': {
                  '@type': 'chatPhoto',
                  'small': {
                    '@type': 'file',
                    'id': 70011,
                    'size': 1600,
                    'expected_size': 1600,
                    'local': {
                      'path': 'assets/app_icon.png',
                      'is_downloading_completed': true,
                    },
                  },
                  'big': {
                    '@type': 'file',
                    'id': 70012,
                    'size': 1600,
                    'expected_size': 1600,
                    'local': {
                      'path': 'assets/app_icon.png',
                      'is_downloading_completed': true,
                    },
                  },
                },
            },
            'getChatHistory' => {
              '@type': 'messages',
              'messages': [for (var id = 3; id >= 1; id--) _message(id)],
            },
            'getConnectionState' => {'@type': 'connectionStateReady'},
            'searchChatMessages' => {
              '@type': 'foundChatMessages',
              'total_count': 1,
              'messages': [_message(3)],
              'next_from_message_id': 0,
            },
            _ => {'@type': 'ok'},
          };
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

  Future<void> pumpChat(
    WidgetTester tester, {
    Map<String, Object> prefs = const {},
    TargetPlatform platform = TargetPlatform.iOS,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(prefs);
    final shared = await SharedPreferences.getInstance();
    final theme = ThemeController(shared);
    final accounts = AccountStore(shared);
    final auth = AuthManager();
    final translation = TranslationController(shared);
    addTearDown(theme.dispose);
    addTearDown(accounts.dispose);
    addTearDown(auth.dispose);
    addTearDown(translation.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ThemeController>.value(value: theme),
          ChangeNotifierProvider<AppLocaleController>.value(
            value: AppLocaleController(shared),
          ),
          ChangeNotifierProvider<AccountStore>.value(value: accounts),
          ChangeNotifierProvider<AuthManager>.value(value: auth),
          ChangeNotifierProvider<TranslationController>.value(
            value: translation,
          ),
        ],
        child: MaterialApp(
          theme: ThemeData(
            brightness: Brightness.light,
            extensions: [AppColors.light],
            platform: platform,
          ),
          locale: const Locale('en'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: const ChatView(chatId: _chatId, title: 'Team'),
        ),
      ),
    );
    await tester.pump();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
  }

  Finder messageAvatar() => find
      .descendant(
        of: find.byType(MessageBubble),
        matching: find.byType(PhotoAvatar),
      )
      .first;

  Future<void> teardown(WidgetTester tester) async {
    while (tester.takeException() != null) {}
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
  }

  testWidgets(
    'long-pressing an avatar is mention-only while the setting is off',
    (tester) async {
      await pumpChat(tester);
      await tester.longPress(messageAvatar());
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('avatarPreviewOverlay')), findsNothing);
      final field = tester.widget<TextField>(find.byType(TextField).first);
      expect(field.controller?.text, contains('@Ann'));
      await teardown(tester);
    },
  );

  testWidgets(
    'the enabled preview matches the layout and its Mention action fills the draft',
    (tester) async {
      await pumpChat(tester, prefs: const {'avatarPreviewMenu.v1': true});
      await tester.longPress(messageAvatar());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(
        find.byKey(const ValueKey('avatarPreviewOverlay')),
        findsOneWidget,
      );
      final previewAvatar = tester.widget<PhotoAvatar>(
        find.descendant(
          of: find.byKey(const ValueKey('avatarPreviewAvatar')),
          matching: find.byType(PhotoAvatar),
        ),
      );
      expect(
        previewAvatar.photo?.id,
        70012,
        reason:
            'the preview must download the big profile photo, not the small thumbnail',
      );
      final avatar = tester.getRect(
        find.byKey(const ValueKey('avatarPreviewAvatar')),
      );
      final menu = tester.getRect(
        find.byKey(const ValueKey('avatarPreviewMenu')),
      );
      // 4 actions => menu 208 tall; avatar takes the clamped maximum (screen
      // min side - 24) because there is enough height.
      const avatarSize = 390.0 - 24;
      const menuHeight = 4 * 48.0 + 16;
      const verticalOffset = (844 - avatarSize - menuHeight - 48) / 2;
      expect(avatar.width, moreOrLessEquals(avatarSize, epsilon: 0.5));
      expect(avatar.top, moreOrLessEquals(verticalOffset + 8, epsilon: 0.5));
      expect(menu.width, moreOrLessEquals(212, epsilon: 0.5));
      expect(menu.height, moreOrLessEquals(menuHeight, epsilon: 0.5));
      expect(
        menu.top,
        moreOrLessEquals(verticalOffset + 8 + avatarSize + 4, epsilon: 0.5),
      );
      expect(menu.left, moreOrLessEquals(4, epsilon: 0.5));
      for (final id in ['profile', 'message', 'mention', 'search']) {
        expect(find.byKey(ValueKey('avatar-preview-menu-$id')), findsOneWidget);
      }

      await tester.tap(
        find.byKey(const ValueKey('avatar-preview-menu-mention')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('avatarPreviewOverlay')), findsNothing);
      final field = tester.widget<TextField>(find.byType(TextField).first);
      expect(field.controller?.text, contains('@Ann'));
      await teardown(tester);
    },
  );

  testWidgets('the search action opens a sender-filtered search', (
    tester,
  ) async {
    await pumpChat(tester, prefs: const {'avatarPreviewMenu.v1': true});
    await tester.longPress(messageAvatar());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.byKey(const ValueKey('avatar-preview-menu-search')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chatSearchHeader')), findsOneWidget);
    final search = queries.lastWhere((q) => q['@type'] == 'searchChatMessages');
    expect(search['sender_id'], {
      '@type': 'messageSenderUser',
      'user_id': _senderId,
    });
    expect(search['query'], '');
    await teardown(tester);
  });

  testWidgets('a member without a photo gets the action menu and no preview', (
    tester,
  ) async {
    _userHasPhoto = false;
    await pumpChat(tester, prefs: const {'avatarPreviewMenu.v1': true});
    final avatarRect = tester.getRect(messageAvatar());
    await tester.longPress(messageAvatar());
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('avatarPreviewOverlay')), findsNothing);
    expect(find.byKey(const ValueKey('avatarPreviewAvatar')), findsNothing);
    final menu = find.byKey(const ValueKey('app-anchored-menu'));
    expect(menu, findsOneWidget);
    final menuRect = tester.getRect(menu);
    expect(
      menuRect.left,
      lessThan(avatarRect.left + 80),
      reason:
          'the action menu hangs off the pressed avatar instead of centering',
    );
    expect(
      menuRect.top >= avatarRect.bottom - 0.5 ||
          menuRect.bottom <= avatarRect.top + 0.5,
      isTrue,
      reason: 'the action menu opens below or above the avatar, not over it',
    );
    expect(find.text('Open profile'), findsOneWidget);
    expect(find.text('Mention'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('app-anchored-menu-mention')));
    await tester.pumpAndSettle();
    expect(menu, findsNothing);
    final field = tester.widget<TextField>(find.byType(TextField).first);
    expect(field.controller?.text, contains('@Ann'));
    await teardown(tester);
  });

  testWidgets(
    'on desktop, right-clicking an avatar opens the menu without a preview',
    (tester) async {
      await pumpChat(
        tester,
        prefs: const {'avatarPreviewMenu.v1': true},
        platform: TargetPlatform.linux,
      );
      final avatarRect = tester.getRect(messageAvatar());
      await tester.tap(
        messageAvatar(),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('avatarPreviewOverlay')), findsNothing);
      expect(find.byKey(const ValueKey('avatarPreviewAvatar')), findsNothing);
      final menu = find.byKey(const ValueKey('app-anchored-menu'));
      expect(menu, findsOneWidget);
      final menuRect = tester.getRect(menu);
      expect(menuRect.left, lessThan(avatarRect.left + 80));
      expect(
        find.byKey(const ValueKey('app-anchored-menu-profile')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('app-anchored-menu-mention')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('app-anchored-menu-mention')));
      await tester.pumpAndSettle();
      final field = tester.widget<TextField>(find.byType(TextField).first);
      expect(field.controller?.text, contains('@Ann'));
      await teardown(tester);
    },
  );

  testWidgets(
    'an anchored-menu Search action is a no-op after the active account leaves the owner slot',
    (tester) async {
      // A previous test may have left another slot active; the menu only
      // opens while the active account is the chat's owner.
      TdClient.shared.debugSetActiveAccountForTesting(0, 0);
      await tester.pump();
      await pumpChat(
        tester,
        prefs: const {'avatarPreviewMenu.v1': true},
        platform: TargetPlatform.linux,
      );
      await tester.tap(
        messageAvatar(),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('app-anchored-menu')), findsOneWidget);
      final searchRow = find.byKey(const ValueKey('app-anchored-menu-search'));
      expect(searchRow, findsOneWidget);

      // The anchored menu is not dismissed on an account switch. Move the
      // active account away from the slot that owns this chat, then tap.
      final searchesBefore = queries
          .where((q) => q['@type'] == 'searchChatMessages')
          .length;
      TdClient.shared.debugSetActiveAccountForTesting(1, 0);
      addTearDown(() => TdClient.shared.debugSetActiveAccountForTesting(0, 0));
      await tester.pumpAndSettle();
      expect(searchRow, findsOneWidget);

      await tester.tap(searchRow);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('chatSearchHeader')),
        findsNothing,
        reason: 'search must not open against the now-active account',
      );
      expect(
        queries.where((q) => q['@type'] == 'searchChatMessages').length,
        searchesBefore,
        reason: 'no search query may run for the wrong account',
      );
      await teardown(tester);
    },
  );

  testWidgets(
    'an anchored-menu Send message action is a no-op after the active account leaves the owner slot',
    (tester) async {
      // A previous test may have left another slot active; the menu only
      // opens while the active account is the chat's owner.
      TdClient.shared.debugSetActiveAccountForTesting(0, 0);
      await tester.pump();
      await pumpChat(
        tester,
        prefs: const {'avatarPreviewMenu.v1': true},
        platform: TargetPlatform.linux,
      );
      await tester.tap(
        messageAvatar(),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('app-anchored-menu')), findsOneWidget);
      final messageRow = find.byKey(
        const ValueKey('app-anchored-menu-message'),
      );
      expect(messageRow, findsOneWidget);

      final senderHistoryBefore = queries
          .where(
            (q) => q['@type'] == 'getChatHistory' && q['chat_id'] == _senderId,
          )
          .length;
      TdClient.shared.debugSetActiveAccountForTesting(1, 0);
      addTearDown(() => TdClient.shared.debugSetActiveAccountForTesting(0, 0));
      await tester.pumpAndSettle();
      expect(messageRow, findsOneWidget);

      await tester.tap(messageRow);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(
        find.byType(ChatView),
        findsOneWidget,
        reason:
            'Send message must not open the sender chat on the wrong account',
      );
      expect(
        queries
            .where(
              (q) =>
                  q['@type'] == 'getChatHistory' && q['chat_id'] == _senderId,
            )
            .length,
        senderHistoryBefore,
        reason: 'no history query may run for the sender on the wrong account',
      );
      await teardown(tester);
    },
  );
}
