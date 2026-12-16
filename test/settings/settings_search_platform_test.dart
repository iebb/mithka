//
//  settings_search_platform_test.dart
//
//  Settings search only offers hits whose row the host page actually renders
//  on this platform. A result that opens a page without the matching row
//  cannot be revealed and silently fails.
//

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/pro/mithka_pro_service.dart';
import 'package:mithka/settings/appearance/app_icon_controller.dart';
import 'package:mithka/settings/developer_mode_controller.dart';
import 'package:mithka/settings/settings_view.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pump(WidgetTester tester, TargetPlatform platform) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final theme = ThemeController(prefs);
  final accounts = AccountStore(prefs);
  final auth = AuthManager();
  final developer = DeveloperModeController(prefs);
  final pro = MithkaProService();
  final icons = AppIconController(prefs);
  addTearDown(theme.dispose);
  addTearDown(accounts.dispose);
  addTearDown(auth.dispose);
  addTearDown(developer.dispose);
  addTearDown(pro.dispose);
  addTearDown(icons.dispose);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<ThemeController>.value(value: theme),
        ChangeNotifierProvider<AccountStore>.value(value: accounts),
        ChangeNotifierProvider<AuthManager>.value(value: auth),
        ChangeNotifierProvider<DeveloperModeController>.value(value: developer),
        ChangeNotifierProvider<MithkaProService>.value(value: pro),
        ChangeNotifierProvider<AppIconController>.value(value: icons),
      ],
      child: MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData(platform: platform, extensions: [AppColors.light]),
        home: const SettingsView(),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

Future<void> _search(WidgetTester tester, String query) async {
  await tester.enterText(
    find.byKey(const ValueKey('settings-search-field')),
    query,
  );
  await tester.pumpAndSettle();
}

Finder _hit(String destination, String key) => find.byWidgetPredicate(
  (widget) =>
      widget.key == ValueKey('settings-search-entry-$destination-$key') ||
      widget.key == ValueKey('settings-match-entry-$destination-$key'),
);

void main() {
  testWidgets('android-only and mobile-only hits stay off desktop', (
    tester,
  ) async {
    await _pump(tester, TargetPlatform.linux);
    await _search(tester, 'compatibility');
    expect(
      _hit('mithka-chat-behavior', 'videoPlaybackAndroidCompatibility'),
      findsNothing,
    );
    await _search(tester, 'swipe');
    expect(
      _hit('mithka-chat-behavior', 'videoPlaybackHorizontalSwipe'),
      findsNothing,
    );
    expect(_hit('mithka-appearance', 'gesturesChatListSwipe'), findsNothing);
    await _search(tester, 'simple mode');
    expect(_hit('mithka-appearance', 'appearanceSimpleMode'), findsNothing);
    await _search(tester, 'app icon');
    expect(_hit('mithka-appearance', 'appIconTitle'), findsNothing);
    await _search(tester, 'in-app vibrate');
    expect(_hit('notifications', 'notificationInAppVibrate'), findsNothing);
  });

  testWidgets('the same hits show on Android where the rows exist', (
    tester,
  ) async {
    await _pump(tester, TargetPlatform.android);
    await _search(tester, 'compatibility');
    expect(
      _hit('mithka-chat-behavior', 'videoPlaybackAndroidCompatibility'),
      findsOneWidget,
    );
    await _search(tester, 'swipe');
    expect(
      _hit('mithka-chat-behavior', 'videoPlaybackHorizontalSwipe'),
      findsOneWidget,
    );
    expect(_hit('mithka-appearance', 'gesturesChatListSwipe'), findsOneWidget);
    await _search(tester, 'simple mode');
    expect(_hit('mithka-appearance', 'appearanceSimpleMode'), findsOneWidget);
    await _search(tester, 'in-app vibrate');
    expect(_hit('notifications', 'notificationInAppVibrate'), findsOneWidget);
  });

  testWidgets('guarded settings stay out of search in the default build', (
    tester,
  ) async {
    await _pump(tester, TargetPlatform.android);
    await _search(tester, 'kept messages');
    expect(_hit('mithka-advanced', 'keptSettingsTitle'), findsNothing);
  });
}
