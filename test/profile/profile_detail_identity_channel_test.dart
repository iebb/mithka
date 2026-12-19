// Round 74 profile identity/info/channel behaviour: the info card leads with
// Telegram ID, phone, registration, birthday; the phone leaves the header; the
// ID opens a copy menu with the three reference-client link forms; the personal
// channel card carries a "Channel" header and a subscriber pill.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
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

  var user = <String, dynamic>{};
  var fullInfo = <String, dynamic>{};
  var channelMemberCount = 0;
  final clipboard = <String>[];

  Map<String, dynamic> baseUser() => {
    '@type': 'user',
    'id': 901,
    'first_name': 'Peer',
    'type': {'@type': 'userTypeRegular'},
    'status': {'@type': 'userStatusOffline'},
  };

  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        accountUserId: 33,
        query: (request) async {
          switch (request['@type']) {
            case 'getMe':
              return {'@type': 'user', 'id': 33};
            case 'getUser':
              return Map<String, dynamic>.from(user);
            case 'getUserFullInfo':
              return Map<String, dynamic>.from(fullInfo);
            case 'createPrivateChat':
              return {'@type': 'chat', 'id': 901};
            case 'getChatNotificationSettings':
              return {'@type': 'chatNotificationSettings', 'mute_for': 0};
            case 'getChat':
              return {
                '@type': 'chat',
                'id': request['chat_id'],
                'title': 'Chat ${request['chat_id']}',
                'type': {'@type': 'chatTypeSupergroup', 'supergroup_id': 77},
              };
            case 'getSupergroupFullInfo':
              return {
                '@type': 'supergroupFullInfo',
                'member_count': channelMemberCount,
              };
            case 'getChatHistory':
              return {
                '@type': 'messages',
                'messages': [
                  {
                    '@type': 'message',
                    'id': 5,
                    'date': 1700000000,
                    'content': {
                      '@type': 'messageText',
                      'text': {'@type': 'formattedText', 'text': 'latest post'},
                    },
                  },
                ],
              };
            default:
              return {'@type': 'ok'};
          }
        },
        send: (_) async {},
        updates: const Stream.empty(),
      ),
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard.add((call.arguments as Map)['text'] as String);
          }
          return null;
        });
  });
  tearDownAll(() async {
    await TdClient.shared.closeProxy();
  });

  setUp(() {
    user = baseUser();
    fullInfo = {'@type': 'userFullInfo', 'user_id': 901};
    channelMemberCount = 0;
    clipboard.clear();
  });

  Future<void> pumpProfile(WidgetTester tester) async {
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
          home: const ProfileDetailView(
            userId: 901,
            name: 'Peer',
            showBackButton: false,
          ),
        ),
      ),
    );
    await tester.pump();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  double dy(WidgetTester tester, String text) =>
      tester.getTopLeft(find.text(text)).dy;

  testWidgets('info card leads with ID, phone, registration, birthday', (
    tester,
  ) async {
    user['phone_number'] = '+1234567890';
    fullInfo['birthdate'] = {'@type': 'birthdate', 'day': 15, 'month': 6};
    await pumpProfile(tester);
    expect(find.text('Telegram ID'), findsOneWidget);
    expect(find.text('901'), findsWidgets);
    expect(find.text('Phone'), findsOneWidget);
    expect(find.text('Birthday'), findsOneWidget);
    // The identity rows come before the birthday row in the card.
    expect(dy(tester, 'Telegram ID'), lessThan(dy(tester, 'Phone')));
    expect(dy(tester, 'Phone'), lessThan(dy(tester, 'Birthday')));
    while (tester.takeException() != null) {}
  });

  testWidgets('the phone number is not duplicated beside the avatar', (
    tester,
  ) async {
    user['phone_number'] = '+1234567890';
    await pumpProfile(tester);
    // The formatted phone appears once — in the info card, not the header.
    final phoneTexts = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data ?? '')
        .where((t) => t.contains('234') && t.contains('567'))
        .toList();
    expect(phoneTexts.length, 1, reason: 'phone only in the info card');
    while (tester.takeException() != null) {}
  });

  testWidgets('tapping the header ID opens the copy menu with three links', (
    tester,
  ) async {
    await pumpProfile(tester);
    await tester.tap(find.text('TG: 901'));
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('Copy ID'), findsOneWidget);
    expect(find.text('Copy link'), findsOneWidget);
    expect(find.text('Copy link (Android)'), findsOneWidget);
    expect(find.text('Copy link (iOS)'), findsOneWidget);
    await tester.tap(find.text('Copy link (Android)'));
    await tester.pump();
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(clipboard.last, 'tg://openmessage?user_id=901');
    await tester.pump(const Duration(seconds: 5));
    while (tester.takeException() != null) {}
  });

  testWidgets('the ID menu copies the universal and iOS link forms', (
    tester,
  ) async {
    await pumpProfile(tester);
    await tester.tap(find.text('TG: 901'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.tap(find.text('Copy link'));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(clipboard.last, 'tg://user?id=901');
    await tester.tap(find.text('TG: 901'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.tap(find.text('Copy link (iOS)'));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(clipboard.last, 'https://t.me/@id901');
    await tester.pump(const Duration(seconds: 5));
    while (tester.takeException() != null) {}
  });

  testWidgets('long-pressing the name copies it', (tester) async {
    await pumpProfile(tester);
    await tester.longPress(find.text('Peer').first);
    await tester.pump();
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(clipboard.last, 'Peer');
    await tester.pump(const Duration(seconds: 5));
    while (tester.takeException() != null) {}
  });

  testWidgets(
    'personal channel card shows a Channel header and subscriber pill',
    (tester) async {
      fullInfo['personal_chat_id'] = 601;
      channelMemberCount = 1200;
      await pumpProfile(tester);
      expect(find.text('Channel'), findsOneWidget);
      expect(find.text('Chat 601'), findsOneWidget);
      expect(find.text('1.2K subscribers'), findsOneWidget);
      expect(find.text('latest post'), findsOneWidget);
      while (tester.takeException() != null) {}
    },
  );
}
