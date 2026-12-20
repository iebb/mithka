//
//  appearance_launch_toggles_test.dart
//
//  The two switches are live: the chat-list page's launch restore and its
//  unread badge number rounding answer their own taps.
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
    final theme = await _pump(tester, const ChatListAppearanceSettingsView());
    final row = find.text('Open Last Folder on Launch');
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    expect(theme.restoreLastFolderOnLaunch, isFalse);

    await tester.tap(row);
    await tester.pumpAndSettle();

    expect(theme.restoreLastFolderOnLaunch, isTrue);
  });

  testWidgets('unread rounding is on until the reader turns it off', (
    tester,
  ) async {
    final theme = await _pump(tester, const ChatListAppearanceSettingsView());
    final row = find.text('Round Unread Numbers');
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    expect(theme.roundUnreadCounts, isTrue);

    await tester.tap(row);
    await tester.pumpAndSettle();

    expect(theme.roundUnreadCounts, isFalse);
  });
}
