// Confirming a chat invite link must land in the joined chat. TDLib 1.8.71
// returns a ChatJoinResult from joinChatByInviteLink (chatJoinResultSuccess
// carries chat_id), not the chat object older builds returned; reading `id`
// off that result left the confirm dialog's Join button doing nothing.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/app/chat_deep_link_controller.dart';
import 'package:mithka/chat/links_search/link_handler.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<Map<String, dynamic>> requests;
  var joinResult = 'success';

  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 3,
        accountUserId: 33,
        query: (request) async {
          requests.add(Map<String, dynamic>.from(request));
          switch (request['@type']) {
            case 'getInternalLinkType':
              return {
                '@type': 'internalLinkTypeChatInvite',
                'invite_link': 'https://t.me/+hash',
              };
            case 'checkChatInviteLink':
              return {
                '@type': 'chatInviteLinkInfo',
                'chat_id': 0,
                'title': 'Private group',
                'type': {'@type': 'inviteLinkChatTypeSupergroup'},
                'member_count': 3,
              };
            case 'joinChatByInviteLink':
              switch (joinResult) {
                case 'request':
                  return {'@type': 'chatJoinResultRequestSent'};
                case 'plainChat':
                  return {'@type': 'chat', 'id': -100777};
                case 'guardBot':
                  return {
                    '@type': 'chatJoinResultGuardBotApprovalRequired',
                    'bot_user_id': 4242,
                    'query_id': 99,
                  };
                case 'declined':
                  return {'@type': 'chatJoinResultDeclined'};
                default:
                  return {'@type': 'chatJoinResultSuccess', 'chat_id': -100777};
              }
            case 'getChat':
              return {
                '@type': 'chat',
                'id': request['chat_id'],
                'title': 'Private group',
              };
            case 'getMe':
              return {'@type': 'user', 'id': 33};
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
    requests = [];
    joinResult = 'success';
    ChatDeepLinkController.shared.consumePending();
    SharedPreferences.setMockInitialValues(const {});
  });
  tearDown(ChatDeepLinkController.shared.consumePending);

  Future<void> pumpLinkButton(WidgetTester tester) async {
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    addTearDown(theme.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
        child: MaterialApp(
          theme: ThemeData(platform: TargetPlatform.iOS),
          home: Scaffold(
            body: Builder(
              builder: (context) => GestureDetector(
                onTap: () => openLink(context, 'https://t.me/+hash'),
                child: const Text('open invite'),
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('confirming an invite link opens the joined chat', (
    tester,
  ) async {
    await pumpLinkButton(tester);
    await tester.tap(find.text('open invite'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const ValueKey('app-confirm-accept')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('app-confirm-accept')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      requests.where((r) => r['@type'] == 'joinChatByInviteLink'),
      isNotEmpty,
    );
    final opened = ChatDeepLinkController.shared.consumePending();
    expect(opened?.chatId, -100777);
  });

  testWidgets('a plain chat result still opens the chat via its id', (
    tester,
  ) async {
    joinResult = 'plainChat';
    await pumpLinkButton(tester);
    await tester.tap(find.text('open invite'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const ValueKey('app-confirm-accept')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('app-confirm-accept')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      requests.where((r) => r['@type'] == 'joinChatByInviteLink'),
      isNotEmpty,
    );
    final opened = ChatDeepLinkController.shared.consumePending();
    expect(opened?.chatId, -100777);
  });

  testWidgets('a join request sent by invite link reports it instead of '
      'opening a chat', (tester) async {
    joinResult = 'request';
    await pumpLinkButton(tester);
    await tester.tap(find.text('open invite'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.byKey(const ValueKey('app-confirm-accept')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Join request sent'), findsOneWidget);
    expect(ChatDeepLinkController.shared.consumePending(), isNull);
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pump(const Duration(milliseconds: 300));
  });

  testWidgets('a guard-bot approval result reports it instead of opening '
      'a chat', (tester) async {
    joinResult = 'guardBot';
    await pumpLinkButton(tester);
    await tester.tap(find.text('open invite'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.byKey(const ValueKey('app-confirm-accept')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      find.text('This chat requires approval from its guard bot'),
      findsOneWidget,
    );
    expect(ChatDeepLinkController.shared.consumePending(), isNull);
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pump(const Duration(milliseconds: 300));
  });

  testWidgets('a declined join result reports it instead of opening a chat', (
    tester,
  ) async {
    joinResult = 'declined';
    await pumpLinkButton(tester);
    await tester.tap(find.text('open invite'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.byKey(const ValueKey('app-confirm-accept')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Join request declined'), findsOneWidget);
    expect(ChatDeepLinkController.shared.consumePending(), isNull);
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pump(const Duration(milliseconds: 300));
  });
}
