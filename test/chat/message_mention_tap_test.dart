//
//  message_mention_tap_test.dart
//
//  A tapped @mention resolves in-app through its tg:// target. A mention
//  that resolves to a person opens their profile; when TDLib cannot classify
//  the link, the local tg:// fallback still resolves it in-app; when even
//  that fails, the tap is offered to other Telegram apps — never to the web
//  browser (the reported "tap @name, land in the browser").
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/app/chat_deep_link_controller.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/chat/messages/message_bubble.dart';
import 'package:mithka/l10n/app_locale_controller.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/profile/profile_detail_view.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/l10n_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const username = 'duck_user';
  const label = '@$username';
  const mentionLink = 'tg://resolve?domain=$username';

  late StreamController<Map<String, dynamic>> updates;
  late List<Map<String, dynamic>> requests;
  late List<String> externalLaunches;
  late bool resolveFails;
  late bool searchFails;

  setUpAll(() {
    L10nFixtures.load().install();
    updates = StreamController<Map<String, dynamic>>.broadcast();
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 3,
        accountUserId: 33,
        query: (request) async {
          requests.add(Map<String, dynamic>.from(request));
          return switch (request['@type']) {
            'getInternalLinkType' when resolveFails => throw StateError(
              'Simulated TDLib classification failure',
            ),
            'getInternalLinkType' when request['link'] == mentionLink =>
              <String, dynamic>{
                '@type': 'internalLinkTypePublicChat',
                'chat_username': username,
              },
            'searchPublicChat' when searchFails => throw StateError(
              'Simulated network failure',
            ),
            'searchPublicChat' when request['username'] == username =>
              <String, dynamic>{
                '@type': 'chat',
                'id': 555,
                'title': 'Duck',
                'type': <String, dynamic>{
                  '@type': 'chatTypePrivate',
                  'user_id': 911,
                },
              },
            'getChat' => <String, dynamic>{
              '@type': 'chat',
              'id': request['chat_id'],
              'title': 'Duck',
            },
            'getUser' => <String, dynamic>{
              '@type': 'user',
              'id': 911,
              'first_name': 'Duck',
              'type': <String, dynamic>{'@type': 'userTypeRegular'},
            },
            'getMe' => <String, dynamic>{'@type': 'user', 'id': 33},
            _ => throw StateError('Unexpected TDLib request: $request'),
          };
        },
        send: (_) async {},
        updates: updates.stream,
      ),
    );
  });

  setUp(() {
    requests = [];
    externalLaunches = [];
    resolveFails = false;
    searchFails = false;
    ChatDeepLinkController.shared.consumePending();
    SharedPreferences.setMockInitialValues(const {});
    TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('mithka/external_links'),
          (call) async {
            if (call.method == 'openExternally') {
              externalLaunches.add((call.arguments as Map)['url'] as String);
              return true;
            }
            return null;
          },
        );
  });

  tearDown(ChatDeepLinkController.shared.consumePending);

  tearDownAll(() async {
    await TdClient.shared.closeProxy();
    await updates.close();
  });

  Future<void> pumpMention(WidgetTester tester) async {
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
    final message = ChatMessage(
      id: 1,
      isOutgoing: false,
      text: label,
      date: 1,
      contentType: 'messageText',
      textEntities: const [
        MessageTextEntity(offset: 0, length: 10, type: 'textEntityTypeMention'),
      ],
    );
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
          home: Scaffold(
            body: MessageBubble(
              message: message,
              peerTitle: 'Duck',
              isGroup: false,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.tap(find.text(label, findRichText: true));
    await tester.pump();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  testWidgets('a mention resolves in-app through its tg:// target', (
    tester,
  ) async {
    await pumpMention(tester);
    await settle(tester);

    expect(
      requests
          .where((r) => r['@type'] == 'getInternalLinkType')
          .map((r) => r['link']),
      [mentionLink],
      reason: 'the mention travels as tg://resolve, not an https web link',
    );
    expect(
      requests
          .where((r) => r['@type'] == 'searchPublicChat')
          .map((r) => r['username']),
      [username],
    );
    // The username resolves to a person, so the tap opens their profile —
    // no conversation is placed on the deep-link controller.
    expect(find.byType(ProfileDetailView), findsOneWidget);
    expect(ChatDeepLinkController.shared.consumePending(), isNull);
    expect(externalLaunches, isEmpty);
  });

  testWidgets(
    'a failed classification still opens the profile via tg:// fallback',
    (tester) async {
      resolveFails = true;
      await pumpMention(tester);
      await settle(tester);

      expect(find.byType(ProfileDetailView), findsOneWidget);
      expect(ChatDeepLinkController.shared.consumePending(), isNull);
      expect(externalLaunches, isEmpty);
    },
  );

  testWidgets('a fully failed mention never opens the web browser', (
    tester,
  ) async {
    resolveFails = true;
    searchFails = true;
    await pumpMention(tester);
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));

    expect(
      externalLaunches.where((url) => url.startsWith('https://')),
      isEmpty,
      reason: 'a mention must not leak to the browser when resolution fails',
    );
    for (final url in externalLaunches) {
      expect(
        url.startsWith('tg://'),
        isTrue,
        reason: 'only other Telegram apps may be offered the link',
      );
    }
  });
}
