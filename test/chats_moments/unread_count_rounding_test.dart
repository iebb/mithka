//
//  unread_count_rounding_test.dart
//
//  Unread counters shorten four-digit values (4777 → 4K) by default; the
//  switch turns the shortening off, and the cap/exact choice still governs
//  counts below a thousand.
//

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/components/ui_components.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('short counts truncate to whole units', () {
    expect(formatShortCount(999), '999');
    expect(formatShortCount(1000), '1K');
    expect(formatShortCount(1499), '1K');
    expect(formatShortCount(4777), '4K');
    expect(formatShortCount(9999), '9K');
    expect(formatShortCount(10000), '10K');
    expect(formatShortCount(999999), '999K');
    expect(formatShortCount(1000000), '1M');
    expect(formatShortCount(1234567), '1M');
    expect(formatShortCount(1234567890), '1B');
    expect(formatShortCount(1999999999999), '1T');
  });

  test('rounding only takes over from the cap at four digits', () {
    expect(
      UnreadBadgeOverflowMode.capped.format(150, round: true),
      '99+',
      reason: 'a three-digit counter still follows the cap setting',
    );
    expect(UnreadBadgeOverflowMode.exact.format(150, round: true), '150');
    expect(UnreadBadgeOverflowMode.capped.format(4777, round: true), '4K');
    expect(
      UnreadBadgeOverflowMode.capped.format(4777),
      '99+',
      reason: 'without rounding the cap still hides the exact number',
    );
  });

  test(
    'the rounding switch is on by default and persists when turned off',
    () async {
      SharedPreferences.setMockInitialValues(const {});
      final prefs = await SharedPreferences.getInstance();
      final theme = ThemeController(prefs);
      addTearDown(theme.dispose);

      expect(theme.roundUnreadCounts, isTrue);
      expect(theme.formatUnreadCount(4777), '4K');
      expect(theme.formatUnreadCount(150), '99+');

      theme.roundUnreadCounts = false;
      expect(theme.roundUnreadCounts, isFalse);
      expect(theme.formatUnreadCount(4777), '99+');
      expect(prefs.getBool('roundUnreadCounts'), isFalse);

      final reloaded = ThemeController(await SharedPreferences.getInstance());
      addTearDown(reloaded.dispose);
      expect(reloaded.roundUnreadCounts, isFalse);
    },
  );

  testWidgets('a chat badge paints the rounded count and follows the switch', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(const {});
    final theme = ThemeController(await SharedPreferences.getInstance());
    addTearDown(theme.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: const [AppLocalizations.delegate],
          supportedLocales: AppLocalizations.supportedLocales,
          theme: ThemeData(extensions: [AppColors.light]),
          home: const Scaffold(body: UnreadBadge(count: 4777)),
        ),
      ),
    );

    expect(find.text('4K'), findsOneWidget);
    expect(find.text('99+'), findsNothing);

    theme.roundUnreadCounts = false;
    await tester.pump();
    expect(find.text('99+'), findsOneWidget);
    expect(find.text('4K'), findsNothing);
  });
}
