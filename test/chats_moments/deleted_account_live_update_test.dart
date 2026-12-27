//
//  deleted_account_live_update_test.dart
//
//  A private peer that becomes a deleted account while its chat is open must
//  lose the composer and call affordances immediately, without reopening.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/chat/chat_view.dart';
import 'package:mithka/chat/composer/chat_input_bar.dart';
import 'package:mithka/l10n/app_locale_controller.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/platform/ohos_support.dart';
import 'package:mithka/settings/ai_translation/translation_controller.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _chatId = 904;
const _userId = 904;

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

Map<String, dynamic> _regularUser() => {
  '@type': 'user',
  'id': _userId,
  'first_name': 'Alice',
  'type': {'@type': 'userTypeRegular'},
};

Map<String, dynamic> _deletedUser() => {
  '@type': 'user',
  'id': _userId,
  'type': {'@type': 'userTypeDeleted'},
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final updates = StreamController<Map<String, dynamic>>.broadcast();
  var peerDeleted = false;

  setUp(() {
    peerDeleted = false;
    clearChatMemoryCaches();
  });

  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async => switch (request['@type']) {
          'getMe' => {'@type': 'user', 'id': 1, 'first_name': 'Me'},
          'getChat' => {
            '@type': 'chat',
            'id': _chatId,
            'title': peerDeleted ? '' : 'Alice',
            'type': {'@type': 'chatTypePrivate', 'user_id': _userId},
            'permissions': {'can_send_basic_messages': true},
            'last_message': _message(3),
          },
          'getUser' => peerDeleted ? _deletedUser() : _regularUser(),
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

  Future<void> openCallablePeer(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'communitiesEnabled': false});
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    final accounts = AccountStore(prefs);
    final auth = AuthManager();
    final translation = TranslationController(prefs);
    addTearDown(theme.dispose);
    addTearDown(accounts.dispose);
    addTearDown(auth.dispose);
    addTearDown(translation.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ThemeController>.value(value: theme),
          ChangeNotifierProvider<AppLocaleController>.value(
            value: AppLocaleController(prefs),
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
          home: const ChatView(chatId: _chatId, title: 'Alice'),
        ),
      ),
    );
    await tester.pump();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
    expect(find.byType(ChatInputBar), findsOneWidget);
  }

  testWidgets('HarmonyOS hides voice and video calls for a callable peer', (
    tester,
  ) async {
    await openCallablePeer(tester);
    expect(
      tester.widget<ChatInputBar>(find.byType(ChatInputBar)).showCallAction,
      !isOhosTarget,
    );
    await tester.tap(find.byKey(const ValueKey('chatHeaderMenu')));
    await tester.pumpAndSettle();
    for (final action in ['call', 'video-call']) {
      expect(
        find.byKey(ValueKey('app-anchored-menu-$action')),
        isOhosTarget ? findsNothing : findsOneWidget,
      );
    }
  });

  testWidgets(
    'a live updateUser that deletes the peer hides chat affordances',
    (tester) async {
      await openCallablePeer(tester);
      peerDeleted = true;
      updates.add({'@type': 'updateUser', 'user': _deletedUser()});
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();

      expect(find.byType(ChatInputBar), findsNothing);
      expect(find.text('Deleted account'), findsWidgets);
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
    },
  );
}
