import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/admin/chat_members_view.dart';
import 'package:mithka/chat/admin/group_administration_service.dart';
import 'package:mithka/chat/admin/group_administration_view.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async {
          switch (request['@type']) {
            case 'getChat':
              return {
                '@type': 'chat',
                'id': 10,
                'title': 'Test Group',
                'type': {
                  '@type': 'chatTypeSupergroup',
                  'supergroup_id': 20,
                  'is_channel': false,
                },
              };
            case 'getMe':
              return {'@type': 'user', 'id': 1, 'first_name': 'Me'};
            case 'getChatMember':
              return {
                '@type': 'chatMember',
                'status': {'@type': 'chatMemberStatusCreator'},
              };
            case 'getSupergroup':
              return {'@type': 'supergroup', 'id': 20, 'is_channel': false};
            case 'getSupergroupFullInfo':
              return {'@type': 'supergroupFullInfo', 'member_count': 1};
            case 'getSupergroupMembers':
              return {
                '@type': 'chatMembers',
                'member_count': 1,
                'members': [
                  {
                    '@type': 'chatMember',
                    'member_id': {'@type': 'messageSenderUser', 'user_id': 42},
                    'status': {'@type': 'chatMemberStatusMember'},
                  },
                ],
              };
            case 'getUser':
              return {
                '@type': 'user',
                'id': request['user_id'],
                'first_name': 'Bob',
                'last_name': '',
              };
            case 'getChatBoostStatus':
              return {
                '@type': 'chatBoostStatus',
                'level': 1,
                'boost_count': 2,
                'next_level_boost_count': 5,
                'prepaid_giveaways': [
                  {'@type': 'prepaidGiveaway'},
                  {'@type': 'prepaidGiveaway'},
                ],
              };
            case 'getChatBoostLink':
              return {
                '@type': 'chatBoostLink',
                'link': 'https://t.me/boost/test',
              };
            case 'getChatBoosts':
              return {
                '@type': 'foundChatBoosts',
                'total_count': 0,
                'boosts': const <Object>[],
                'next_offset': '',
              };
            case 'getPremiumGiveawayPaymentOptions':
              return {
                '@type': 'premiumGiveawayPaymentOptions',
                'options': const <Object>[],
              };
            case 'getStarGiveawayPaymentOptions':
              return {
                '@type': 'starGiveawayPaymentOptions',
                'options': const <Object>[],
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

  tearDownAll(TdClient.shared.closeProxy);

  Future<void> pumpPage(WidgetTester tester, Widget page) async {
    SharedPreferences.setMockInitialValues({});
    final theme = ThemeController(await SharedPreferences.getInstance());
    addTearDown(theme.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
        child: MaterialApp(
          theme: ThemeData(extensions: [AppColors.light]),
          locale: const Locale('zh'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: page,
        ),
      ),
    );
  }

  testWidgets('invite link expiration options are localized', (tester) async {
    await pumpPage(
      tester,
      ChatInviteLinkEditorView(
        chatId: 10,
        service: GroupAdministrationService(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('到期日'));
    await tester.pumpAndSettle();

    expect(find.text('1 天'), findsOneWidget);
    expect(find.text('1 周'), findsOneWidget);
    expect(find.text('1 个月'), findsOneWidget);
    expect(find.text('1 day'), findsNothing);
  });

  testWidgets('prepaid giveaway count is localized', (tester) async {
    await pumpPage(tester, const ChatBoostsAdministrationView(chatId: 10));
    await tester.pumpAndSettle();

    expect(find.text('2 个可启动'), findsOneWidget);
    expect(find.text('2 ready to launch'), findsNothing);
  });

  testWidgets('restriction durations read as days and weeks, not minutes', (
    tester,
  ) async {
    await pumpPage(tester, const ChatMembersView(chatId: 10, title: 'Group'));
    await tester.pumpAndSettle();

    await tester.drag(find.text('Bob'), const Offset(-120, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('限制'));
    await tester.pumpAndSettle();

    expect(find.text('1 天'), findsOneWidget);
    expect(find.text('1 周'), findsOneWidget);
    expect(find.text('1 个月'), findsOneWidget);
    expect(find.text('1440 分钟'), findsNothing);
  });
}
