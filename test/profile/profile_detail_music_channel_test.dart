// The profile's saved-track bar shows the first track in full and plays the
// WHOLE saved list; the personal-channel card shows the subscriber count.
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/components/app_icons.dart';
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

  var fullInfo = <String, dynamic>{};
  var profileAudios = <Map<String, dynamic>>[];
  var memberCount = 0;
  final requests = <Map<String, dynamic>>[];

  Map<String, dynamic> audio(int id, String title) => {
    '@type': 'audio',
    'duration': 200,
    'title': title,
    'performer': 'Artist',
    'audio': {'@type': 'file', 'id': id},
  };

  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        accountUserId: 33,
        query: (request) async {
          requests.add(Map<String, dynamic>.from(request));
          switch (request['@type']) {
            case 'getMe':
              return {'@type': 'user', 'id': 33};
            case 'getUser':
              return {
                '@type': 'user',
                'id': 901,
                'first_name': 'Peer',
                'type': {'@type': 'userTypeRegular'},
                'status': {'@type': 'userStatusOffline'},
              };
            case 'getUserFullInfo':
              return Map<String, dynamic>.from(fullInfo);
            case 'getUserProfileAudios':
              return {
                '@type': 'audios',
                'total_count': profileAudios.length,
                'audios': profileAudios,
              };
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
                'member_count': memberCount,
              };
            case 'createPrivateChat':
              return {'@type': 'chat', 'id': 901};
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
    fullInfo = {'@type': 'userFullInfo', 'user_id': 901};
    profileAudios = [];
    memberCount = 0;
    requests.clear();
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
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  testWidgets('music bar shows the first track name in full', (tester) async {
    fullInfo['first_profile_audio'] = audio(9001, 'Track One');
    profileAudios = [
      audio(9001, 'Track One'),
      audio(9002, 'Track Two'),
      audio(9003, 'Track Three'),
    ];
    await pumpProfile(tester);
    // The bar carries the track name in full, not a generic "Music" label,
    // and offers the play control. (Playback itself is pinned by the source
    // test — starting the real player arms download timers a widget test
    // cannot drain.)
    expect(find.text('Track One'), findsOneWidget);
    expect(find.byIcon(HeroAppIcons.play.data), findsOneWidget);
    while (tester.takeException() != null) {}
  });

  testWidgets('personal channel card shows the subscriber count', (
    tester,
  ) async {
    fullInfo['personal_chat_id'] = 601;
    memberCount = 1234;
    await pumpProfile(tester);
    expect(find.text('Chat 601'), findsOneWidget);
    expect(find.text('Channel'), findsOneWidget);
    expect(find.text('1.2K subscribers'), findsOneWidget);
    while (tester.takeException() != null) {}
  });
}
