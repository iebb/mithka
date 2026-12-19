// A message link into a chat the user cannot access must not paint a blank
// transcript. Two layers: the link handler refuses to open a chat TDLib cannot
// resolve (chat_id 0), and the ChatView shows an error card when history load
// fails with an inaccessible-chat error (cached dialog the user was removed
// from).
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/app/chat_deep_link_controller.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/chat/chat_view.dart';
import 'package:mithka/chat/links_search/internal_chat_link_router.dart';
import 'package:mithka/chat/messages/message_bubble.dart';
import 'package:mithka/l10n/app_locale_controller.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/ai_translation/translation_controller.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<Map<String, dynamic>> requests;
  // 'link' resolves a message link to an unresolvable chat (chat_id 0);
  // 'chat' opens a cached chat whose history TDLib refuses.
  var mode = 'link';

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
                '@type': 'internalLinkTypeMessage',
                'url': 'https://t.me/c/1234/700',
              };
            case 'getMessageLinkInfo':
              return {
                '@type': 'messageLinkInfo',
                'is_public': false,
                'chat_id': 0,
                'message': null,
              };
            case 'getChat':
              if (mode == 'chat') {
                return {
                  '@type': 'chat',
                  'id': request['chat_id'],
                  'title': 'Gone group',
                  'type': {
                    '@type': 'chatTypeSupergroup',
                    'supergroup_id': 1234,
                    'is_channel': false,
                  },
                };
              }
              throw StateError('Wrong chat identifier specified');
            case 'getChatHistory':
              throw StateError("Can't access the chat");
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
    mode = 'link';
    ChatDeepLinkController.shared.consumePending();
    SharedPreferences.setMockInitialValues(const {});
  });
  tearDown(ChatDeepLinkController.shared.consumePending);

  testWidgets('a message link TDLib cannot resolve does not open a dead chat', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    addTearDown(theme.dispose);
    const label = 'gone message';
    final message = ChatMessage(
      id: 1,
      isOutgoing: false,
      text: label,
      date: 1,
      contentType: 'messageText',
      textEntities: const [
        MessageTextEntity(
          offset: 0,
          length: label.length,
          type: 'textEntityTypeTextUrl',
          url: 'https://t.me/c/1234/700',
        ),
      ],
    );
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
        child: MaterialApp(
          theme: ThemeData(platform: TargetPlatform.iOS),
          home: Scaffold(
            body: InternalChatLinkScope(
              target: InternalChatLinkTarget(
                chatId: 42,
                accountSlot: 3,
                openMessage: (_) async {},
              ),
              child: MessageBubble(
                message: message,
                peerTitle: 'Source chat',
                isGroup: true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text(label, findRichText: true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    // The browser fallback may hit a missing plugin in the test harness; the
    // contract under test is that no dead chat navigation was requested.
    while (tester.takeException() != null) {}
    expect(ChatDeepLinkController.shared.consumePending(), isNull);
    expect(
      requests.where((r) => r['@type'] == 'getChat' && r['chat_id'] == 0),
      isEmpty,
    );
  });

  testWidgets('an inaccessible chat shows an error card, not a blank page', (
    tester,
  ) async {
    mode = 'chat';
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    clearChatMemoryCaches();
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
          home: const ChatView(chatId: -1001234, title: 'Gone group'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 1400));
    expect(find.textContaining('This chat is unavailable'), findsOneWidget);
    while (tester.takeException() != null) {}
  });
}
