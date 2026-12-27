// A tapped USER link (tg://user?id=, a username that resolves to a person,
// a user token) opens that person's profile, not a conversation. A username
// that resolves to a channel/group keeps opening the chat.
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/app/chat_deep_link_controller.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/chat/links_search/link_handler.dart';
import 'package:mithka/l10n/app_locale_controller.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/profile/profile_detail_view.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final requests = <Map<String, dynamic>>[];

  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        accountUserId: 33,
        query: (request) async {
          requests.add(Map<String, dynamic>.from(request));
          switch (request['@type']) {
            case 'getInternalLinkType':
              final link = request['link'] as String? ?? '';
              // The bare tg://user?id= form is not classified by TDLib here;
              // the handler must fall back to parsing it itself.
              if (link == 'tg://user?id=901') {
                throw StateError('unclassified');
              }
              if (link == 'https://t.me/personhandle') {
                return {
                  '@type': 'internalLinkTypePublicChat',
                  'chat_username': 'personhandle',
                };
              }
              if (link == 'https://t.me/channelhandle') {
                return {
                  '@type': 'internalLinkTypePublicChat',
                  'chat_username': 'channelhandle',
                };
              }
              return {'@type': 'internalLinkTypeUnknownDeepLink'};
            case 'searchPublicChat':
              if (request['username'] == 'personhandle') {
                return {
                  '@type': 'chat',
                  'id': 901,
                  'title': 'Peer Person',
                  'type': {'@type': 'chatTypePrivate', 'user_id': 901},
                };
              }
              return {
                '@type': 'chat',
                'id': -1005678,
                'title': 'Peer Channel',
                'type': {
                  '@type': 'chatTypeSupergroup',
                  'supergroup_id': 77,
                  'is_channel': true,
                },
              };
            case 'getMe':
              return {'@type': 'user', 'id': 33};
            case 'getUser':
              return {
                '@type': 'user',
                'id': request['user_id'],
                'first_name': 'Peer',
                'last_name': 'Person',
                'type': {'@type': 'userTypeRegular'},
                'status': {'@type': 'userStatusOffline'},
              };
            case 'getUserFullInfo':
              return {'@type': 'userFullInfo', 'user_id': request['user_id']};
            case 'getChat':
              return {
                '@type': 'chat',
                'id': request['chat_id'],
                'title': 'Peer Channel',
              };
            default:
              return {'@type': 'ok'};
          }
        },
        send: (_) async {},
        updates: const Stream.empty(),
      ),
    );
  });

  tearDownAll(() async {
    await TdClient.shared.closeProxy();
  });

  setUp(() {
    requests.clear();
    ChatDeepLinkController.shared.consumePending();
  });

  tearDown(ChatDeepLinkController.shared.consumePending);

  Future<void> pumpOpener(WidgetTester tester, String link) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 2600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    final accounts = AccountStore(prefs);
    final auth = AuthManager();
    addTearDown(theme.dispose);
    addTearDown(accounts.dispose);
    addTearDown(auth.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ThemeController>.value(value: theme),
          ChangeNotifierProvider<AppLocaleController>.value(
            value: AppLocaleController(prefs),
          ),
          ChangeNotifierProvider<AccountStore>.value(value: accounts),
          ChangeNotifierProvider<AuthManager>.value(value: auth),
        ],
        child: MaterialApp(
          theme: ThemeData(
            brightness: Brightness.light,
            extensions: [AppColors.light],
            platform: TargetPlatform.android,
          ),
          locale: const Locale('en'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => openLink(context, link),
              child: const SizedBox(
                width: 200,
                height: 40,
                child: Center(child: Text('open link')),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.tap(find.text('open link'));
    await tester.pump();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  testWidgets('a tg://user?id= link opens the user profile, not a chat', (
    tester,
  ) async {
    await pumpOpener(tester, 'tg://user?id=901');
    await settle(tester);
    expect(find.byType(ProfileDetailView), findsOneWidget);
    // No conversation was opened for the user link.
    expect(ChatDeepLinkController.shared.consumePending(), isNull);
    while (tester.takeException() != null) {}
  });

  testWidgets('a username resolving to a person opens the profile', (
    tester,
  ) async {
    await pumpOpener(tester, 'https://t.me/personhandle');
    await settle(tester);
    expect(find.byType(ProfileDetailView), findsOneWidget);
    expect(ChatDeepLinkController.shared.consumePending(), isNull);
    while (tester.takeException() != null) {}
  });

  testWidgets('a channel username still opens the chat, not a profile', (
    tester,
  ) async {
    await pumpOpener(tester, 'https://t.me/channelhandle');
    await settle(tester);
    expect(find.byType(ProfileDetailView), findsNothing);
    final opened = ChatDeepLinkController.shared.consumePending();
    expect(opened?.chatId, -1005678);
    while (tester.takeException() != null) {}
  });
}
