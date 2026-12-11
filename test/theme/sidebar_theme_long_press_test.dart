//
//  sidebar_theme_long_press_test.dart
//
//  The sidebar's day/night switch: a tap toggles light/dark, a long press goes
//  back to 跟随系统. The long press must not be swallowed by a tooltip — the
//  icon is the only feedback, and the phone answers with the same short tick
//  as opening the archive.
//

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/components/drawer_controller.dart' as dc;
import 'package:mithka/l10n/app_locale_controller.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/platform/app_haptics.dart';
import 'package:mithka/profile/profile_view.dart';
import 'package:mithka/settings/ai_translation/translation_controller.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a long press returns to following the system', (tester) async {
    final hapticCalls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      AppHaptics.channel,
      (call) async {
        hapticCalls.add(call);
        return true;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        AppHaptics.channel,
        null,
      ),
    );

    SharedPreferences.setMockInitialValues({'appearanceMode': 'dark'});
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    final accounts = AccountStore(prefs);
    final auth = AuthManager();
    final drawer = dc.DrawerController();
    addTearDown(theme.dispose);
    addTearDown(accounts.dispose);
    addTearDown(auth.dispose);
    addTearDown(drawer.dispose);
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
            value: TranslationController(prefs),
          ),
          ChangeNotifierProvider<dc.DrawerController>.value(value: drawer),
        ],
        child: const MaterialApp(
          locale: Locale('en'),
          localizationsDelegates: [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: ProfileView(),
        ),
      ),
    );
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpAndSettle();

    final button = find.byKey(const ValueKey('sidebar-theme-toggle-button'));
    expect(button, findsOneWidget);

    await tester.longPress(button);
    await tester.pump();

    // Stored like any other mode change: the app follows the system again.
    expect(theme.mode, AppearanceMode.system);
    expect(theme.themeMode, ThemeMode.system);
    expect(prefs.getString('appearanceMode'), 'system');
    // The gesture reached the switch instead of a tooltip.
    expect(
      hapticCalls.any(
        (call) => call.method == 'vibrate' && call.arguments == 'tap',
      ),
      isTrue,
      reason: 'the long press answers with the same tick as the archive',
    );
  });
}
