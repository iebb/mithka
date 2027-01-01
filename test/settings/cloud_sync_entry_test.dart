//
//  cloud_sync_entry_test.dart
//
//  The cloud-sync entry moved from a settings hub row to a cloud icon in
//  every settings page's header: the shared scaffold draws the icon in the
//  NavHeader's trailing corner (unless the page supplies its own trailing
//  control or opts out), tapping it pushes the cloud-sync page, the
//  cloud-sync page itself carries no icon, and the hub row is gone while
//  settings search still finds and opens the page.
//

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/components/app_icons.dart';
import 'package:mithka/components/ui_components.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/pro/mithka_pro_service.dart';
import 'package:mithka/settings/appearance/app_icon_controller.dart';
import 'package:mithka/settings/cloud_sync/cloud_sync_settings_view.dart';
import 'package:mithka/settings/cloud_sync/settings_cloud_sync.dart';
import 'package:mithka/settings/developer_mode_controller.dart';
import 'package:mithka/settings/network_proxy/proxy_status.dart';
import 'package:mithka/settings/network_proxy/proxy_view.dart';
import 'package:mithka/settings/settings_view.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The cloud icon in a header's trailing corner, scoped so body icons (the
/// cloud-sync page's own leading glyphs) never match.
final Finder _headerCloudIcon = find.descendant(
  of: find.byType(NavHeader),
  matching: find.byWidgetPredicate(
    (widget) => widget is AppIcon && widget.icon == HeroAppIcons.cloud,
  ),
);

Future<void> _pump(WidgetTester tester, Widget home) async {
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
    _testApp(
      theme: theme,
      accounts: accounts,
      auth: auth,
      developer: developer,
      pro: pro,
      icons: icons,
      home: home,
    ),
  );
  await tester.pumpAndSettle();
}

Widget _testApp({
  required ThemeController theme,
  required AccountStore accounts,
  required AuthManager auth,
  required DeveloperModeController developer,
  required MithkaProService pro,
  required AppIconController icons,
  required Widget home,
}) => MultiProvider(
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
    theme: ThemeData(extensions: [AppColors.light]),
    home: home,
  ),
);

Future<void> _pumpBounded(WidgetTester tester, Widget home) async {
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
    _testApp(
      theme: theme,
      accounts: accounts,
      auth: auth,
      developer: developer,
      pro: pro,
      icons: icons,
      home: home,
    ),
  );
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(const {});
  });

  group('the shared settings scaffold', () {
    testWidgets('a settings page shows the cloud icon and opens the page', (
      tester,
    ) async {
      await _pump(
        tester,
        const SettingsPageScaffold(
          title: AppStringKeys.appearanceTitle,
          child: SizedBox.shrink(),
        ),
      );

      expect(_headerCloudIcon, findsOneWidget);
      // The button names itself, not the page it sits on.
      expect(
        find.bySemanticsLabel(AppStrings.t(AppStringKeys.cloudSyncTitle)),
        findsOneWidget,
      );

      await tester.tap(_headerCloudIcon);
      await tester.pumpAndSettle();

      expect(find.byType(CloudSyncSettingsView), findsOneWidget);
      expect(
        find.text(AppStrings.t(AppStringKeys.cloudSyncTitle)),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      // The initial cloud-date fetch fails without a transport and toasts;
      // let that toast's close timer expire before teardown.
      await tester.pump(const Duration(milliseconds: 1500));
    });

    testWidgets('a page with its own trailing control keeps it', (
      tester,
    ) async {
      await _pump(
        tester,
        SettingsPageScaffold(
          title: AppStringKeys.appearanceTitle,
          trailingIcon: HeroAppIcons.plus,
          onTrailing: () {},
          child: const SizedBox.shrink(),
        ),
      );

      expect(
        find.descendant(
          of: find.byType(NavHeader),
          matching: find.byWidgetPredicate(
            (widget) => widget is AppIcon && widget.icon == HeroAppIcons.plus,
          ),
        ),
        findsOneWidget,
      );
      expect(_headerCloudIcon, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an opted-out page shows no cloud icon', (tester) async {
      await _pump(
        tester,
        const SettingsPageScaffold(
          title: AppStringKeys.appearanceTitle,
          showCloudSyncEntry: false,
          child: SizedBox.shrink(),
        ),
      );

      expect(_headerCloudIcon, findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('the cloud-sync page itself', () {
    testWidgets('renders no cloud icon in its own header', (tester) async {
      // A TDLib proxy that answers nothing useful: the page's initial fetch
      // fails, which only toasts, and the rows still paint (the same harness
      // the cloud-sync page tests use).
      final updates = StreamController<Map<String, dynamic>>.broadcast();
      addTearDown(updates.close);
      TdClient.shared.configureProxy(
        TdClientProxyTransport(
          accountSlot: 0,
          accountUserId: 1,
          query: (_) async => const {'@type': 'ok'},
          send: (_) async {},
          updates: updates.stream,
        ),
      );
      addTearDown(TdClient.shared.closeProxy);

      final prefs = await SharedPreferences.getInstance();
      final theme = ThemeController(prefs);
      addTearDown(theme.dispose);
      SettingsCloudSync.shared.initialize(prefs);
      SettingsCloudSync.shared.ensureThemeAttached(theme);
      addTearDown(SettingsCloudSync.shared.detachTheme);

      await _pump(tester, const CloudSyncSettingsView(showBackButton: false));
      await tester.pump(const Duration(milliseconds: 1500));

      expect(find.byType(CloudSyncSettingsView), findsOneWidget);
      // The header has no icon; the body keeps its own cloud glyphs.
      expect(_headerCloudIcon, findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('the settings hub', () {
    testWidgets('has no cloud-sync row; search still opens the page', (
      tester,
    ) async {
      // Tall phone surface: compact layout, every index row mounted.
      tester.view.physicalSize = const Size(420, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await _pump(tester, const SettingsView());

      // The hub row is gone...
      expect(
        find.byKey(const ValueKey('settings-destination-mithka-cloud-sync')),
        findsNothing,
      );
      // ...and the hub itself now carries the header icon.
      expect(_headerCloudIcon, findsOneWidget);

      // Search still finds the setting and opens the page directly.
      await tester.enterText(
        find.byKey(const ValueKey('settings-search-field')),
        'cloud sync',
      );
      await tester.pumpAndSettle();
      final hit = find.byKey(
        const ValueKey(
          'settings-search-entry-mithka-data-storage-cloudSyncAuto',
        ),
      );
      expect(hit, findsOneWidget);
      await tester.tap(hit);
      await tester.pumpAndSettle();

      expect(find.byType(CloudSyncSettingsView), findsOneWidget);
      expect(tester.takeException(), isNull);
      // Let the failed initial fetch's toast close before teardown.
      await tester.pump(const Duration(milliseconds: 1500));
    });
  });

  group('cloud-sync scope outside the settings menu', () {
    testWidgets('outsideMenu scope hides the scaffold cloud icon', (
      tester,
    ) async {
      await _pump(
        tester,
        const SettingsCloudSyncScope.outsideMenu(
          child: SettingsPageScaffold(
            title: AppStringKeys.appearanceTitle,
            child: SizedBox.shrink(),
          ),
        ),
      );

      expect(_headerCloudIcon, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('explicit showCloudSyncEntry overrides the scope', (
      tester,
    ) async {
      await _pump(
        tester,
        const SettingsCloudSyncScope.outsideMenu(
          child: SettingsPageScaffold(
            title: AppStringKeys.appearanceTitle,
            showCloudSyncEntry: true,
            child: SizedBox.shrink(),
          ),
        ),
      );

      expect(_headerCloudIcon, findsOneWidget);

      await _pump(
        tester,
        const SettingsCloudSyncScope(
          allow: false,
          child: SettingsPageScaffold(
            title: AppStringKeys.appearanceTitle,
            child: SizedBox.shrink(),
          ),
        ),
      );

      expect(_headerCloudIcon, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'inheritSettingsCloudSync carries non-menu rule to pushed routes',
      (tester) async {
        await _pump(
          tester,
          SettingsCloudSyncScope.outsideMenu(
            child: Builder(
              builder: (hostContext) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => Navigator.of(hostContext).push(
                      MaterialPageRoute<void>(
                        builder: (_) => inheritSettingsCloudSync(
                          hostContext,
                          const SettingsPageScaffold(
                            title: AppStringKeys.appearanceTitle,
                            child: SizedBox.shrink(),
                          ),
                        ),
                      ),
                    ),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('open'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byType(SettingsPageScaffold), findsOneWidget);
        expect(_headerCloudIcon, findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('bare ProxyView keeps cloud icon by default', (tester) async {
      ProxyStatusController.shared.debugReset();
      addTearDown(ProxyStatusController.shared.debugReset);

      await _pumpBounded(tester, const ProxyView());

      expect(find.byType(ProxyView), findsOneWidget);
      expect(_headerCloudIcon, findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 100));
    });

    testWidgets('ProxyView inside outsideMenu hides cloud icon', (
      tester,
    ) async {
      ProxyStatusController.shared.debugReset();
      addTearDown(ProxyStatusController.shared.debugReset);

      await _pumpBounded(tester, const SizedBox.shrink());
      await _pumpBounded(
        tester,
        const SettingsCloudSyncScope.outsideMenu(child: ProxyView()),
      );

      expect(find.byType(ProxyView), findsOneWidget);
      expect(_headerCloudIcon, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 100));
    });

    testWidgets('SettingsView hub push still shows ProxyView cloud icon', (
      tester,
    ) async {
      ProxyStatusController.shared.debugReset();
      addTearDown(ProxyStatusController.shared.debugReset);
      tester.view.physicalSize = const Size(420, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await _pump(tester, const SizedBox.shrink());
      await _pump(tester, const SettingsView());

      final proxyRow = find.byKey(
        const ValueKey('settings-destination-mithka-proxy'),
      );
      await tester.ensureVisible(proxyRow);
      await tester.pump();
      await tester.tap(proxyRow);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.byType(ProxyView), findsOneWidget);
      expect(_headerCloudIcon, findsOneWidget);
    });

    test('non-menu entry call sites wrap pages in outsideMenu scope', () {
      String read(String path) => File(path).readAsStringSync();
      int countOutside(String source) =>
          'SettingsCloudSyncScope.outsideMenu'.allMatches(source).length;

      expect(countOutside(read('lib/profile/profile_view.dart')) >= 3, isTrue);
      expect(countOutside(read('lib/app/main_tab_view.dart')) >= 2, isTrue);
      expect(countOutside(read('lib/auth/login_view.dart')) >= 4, isTrue);
      expect(
        countOutside(read('lib/chat/links_search/link_handler.dart')) >= 1,
        isTrue,
      );
      expect(
        countOutside(
              read('lib/chat/ai_translation/unread_chat_summary_view.dart'),
            ) >=
            1,
        isTrue,
      );
      expect(countOutside(read('lib/chat/chat_view.dart')) >= 1, isTrue);
      expect(
        countOutside(
              read('lib/chat/composer/chat_input_bar_attachments_pickers.dart'),
            ) >=
            1,
        isTrue,
      );
      expect(
        countOutside(read('lib/chat/admin/chat_info_view.dart')) >= 1,
        isTrue,
      );
      expect(
        countOutside(read('lib/app/desktop/desktop_utility_window.dart')) >= 3,
        isTrue,
      );
      expect(
        countOutside(read('lib/profile/profile_detail_view.dart')) >= 2,
        isTrue,
      );
    });
  });
}
