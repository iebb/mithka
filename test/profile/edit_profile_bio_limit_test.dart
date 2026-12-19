// The bio editor must honour Telegram's Premium cap: 70 characters for a
// regular account, 140 for Premium. It used to hard-code 70 for everyone.
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/l10n/app_locale_controller.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/profile_account/edit_field_view.dart';
import 'package:mithka/settings/profile_account/edit_profile_view.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  var premium = false;

  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async {
          switch (request['@type']) {
            case 'getMe':
              return {
                '@type': 'user',
                'id': 4242,
                'first_name': 'Empty',
                'is_premium': premium,
                'usernames': {
                  '@type': 'usernames',
                  'active_usernames': ['empty'],
                },
              };
            case 'getUserFullInfo':
              return {
                '@type': 'userFullInfo',
                'user_id': 4242,
                'bio': {'@type': 'formattedText', 'text': ''},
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

  Future<void> pumpProfile(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 2200);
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
          home: const EditProfileView(showBackButton: false),
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  Future<void> openBioEditor(WidgetTester tester) async {
    final bio = find.text(AppStrings.t(AppStringKeys.editProfileBio));
    await tester.ensureVisible(bio);
    await tester.pumpAndSettle();
    await tester.tap(bio);
    await tester.pumpAndSettle();
  }

  testWidgets('the bio cap is 70 without Premium', (tester) async {
    premium = false;
    await pumpProfile(tester);
    await openBioEditor(tester);
    expect(
      tester.widget<EditFieldView>(find.byType(EditFieldView)).maxLength,
      70,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('the bio cap is 140 with Premium', (tester) async {
    premium = true;
    await pumpProfile(tester);
    await openBioEditor(tester);
    expect(
      tester.widget<EditFieldView>(find.byType(EditFieldView)).maxLength,
      140,
    );
    expect(tester.takeException(), isNull);
  });
}
