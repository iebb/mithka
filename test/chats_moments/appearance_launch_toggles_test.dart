//
//  appearance_launch_toggles_test.dart
//
//  The two new switches are live: the folder page's launch restore and the
//  unread badge page's number rounding answer their own taps.
//

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/appearance/appearance_view.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<ThemeController> _pump(WidgetTester tester, Widget page) async {
  tester.view.physicalSize = const Size(900, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final prefs = await SharedPreferences.getInstance();
  final theme = ThemeController(prefs);
  addTearDown(theme.dispose);
  await tester.pumpWidget(
    ChangeNotifierProvider<ThemeController>.value(
      value: theme,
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
        home: page,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return theme;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(const {});
  });

  testWidgets('open-last-folder is off until the reader turns it on', (
    tester,
  ) async {
    final theme = await _pump(tester, const ChatFolderSettingsView());
    final row = find.text('Open last folder on launch');
    await tester.scrollUntilVisible(row, 200);
    expect(theme.restoreLastFolderOnLaunch, isFalse);

    await tester.tap(row);
    await tester.pumpAndSettle();

    expect(theme.restoreLastFolderOnLaunch, isTrue);
  });

  testWidgets('large unread counts are short until the reader picks another', (
    tester,
  ) async {
    final theme = await _pump(tester, const ChatListAppearanceSettingsView());
    final row = find.text('Large unread counts');
    await tester.scrollUntilVisible(row, 200);
    expect(theme.formatUnreadCount(4777), '4K');

    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.text('99+').last);
    await tester.pumpAndSettle();

    expect(theme.formatUnreadCount(4777), '99+');
  });
}
