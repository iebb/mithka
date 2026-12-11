//
//  tab_bar_label_rule_test.dart
//
//  The bottom bar's label rule, exercised on the production bar without the
//  shell around it. The rule follows the width the host actually gives the bar,
//  not which shell it is: a cell that can hold a label line inside a
//  square-or-wider box names its tab, so the split shell's sidebar column names
//  its tabs too. Only a column too narrow for that drops the line and centres
//  the glyph, keeping the accessible name on the press surface.
//
//  Android takes the Flutter glass host, which is the path this rule governs.
//

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/app/liquid_glass_bottom_bar.dart';
import 'package:mithka/app/main_tab_view.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/components/app_icons.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final android = TargetPlatformVariant.only(TargetPlatform.android);

  testWidgets(
    'full-width host names each tab and grows with the label line',
    (tester) async {
      await _pump(tester, reserveBottomInset: true);
      final bar = find.byType(LiquidGlassBottomBar);
      expect(bar, findsOneWidget);
      for (final tab in _tabs) {
        final slot = find.byKey(ValueKey('bottom-tab-${tab.index}'));
        expect(
          find.descendant(of: slot, matching: find.text(tab.label)),
          findsOneWidget,
        );
        // The name sits under the icon inside the slot's own capsule.
        final label = tester.getRect(
          find.descendant(of: slot, matching: find.text(tab.label)),
        );
        final icon = tester.getRect(
          find.descendant(of: slot, matching: find.byType(AppIcon)),
        );
        expect(label.top, greaterThanOrEqualTo(icon.bottom));
        expect(label.bottom, lessThanOrEqualTo(tester.getRect(slot).bottom));
      }
      final unscaled = tester.getRect(bar).height;
      await _pump(tester, reserveBottomInset: true, textScale: 2);
      expect(
        tester.getRect(bar).height,
        greaterThan(unscaled),
        reason: 'the label line the host reserved grows with the text scale',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: android,
  );

  testWidgets('a docked column with room names its tabs too', (tester) async {
    // The split shell's sidebar column is a docked host, but at a tablet's
    // width each of its cells is wider than it is tall and fits the name.
    await _pump(tester, reserveBottomInset: false, hostWidth: 340);
    for (final tab in _tabs) {
      final slot = find.byKey(ValueKey('bottom-tab-${tab.index}'));
      expect(
        find.descendant(of: slot, matching: find.text(tab.label)),
        findsOneWidget,
      );
      final rect = tester.getRect(slot);
      expect(rect.width, greaterThanOrEqualTo(rect.height));
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: android);

  testWidgets(
    'a column too narrow for a square labelled cell goes icon-only',
    (tester) async {
      // 180px across four tabs leaves 35px each: below the 44pt tap target, and
      // far below what a label line needs inside a square cell. The bar centres
      // the glyph rather than stacking a tall thin sliver.
      await _pump(tester, reserveBottomInset: false, hostWidth: 180);
      final bar = find.byType(LiquidGlassBottomBar);
      expect(bar, findsOneWidget);
      for (final tab in _tabs) {
        final slot = find.byKey(ValueKey('bottom-tab-${tab.index}'));
        expect(
          find.descendant(of: slot, matching: find.text(tab.label)),
          findsNothing,
        );
        expect(
          find.descendant(of: slot, matching: find.byType(AppIcon)),
          findsOneWidget,
        );
        final rect = tester.getRect(slot);
        expect(rect.width, greaterThanOrEqualTo(rect.height));
      }
      final unscaled = tester.getRect(bar).height;
      await _pump(
        tester,
        reserveBottomInset: false,
        hostWidth: 180,
        textScale: 2,
      );
      expect(
        tester.getRect(bar).height,
        unscaled,
        reason: 'the icon-only row never reserves label height',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: android,
  );

  testWidgets('every cell stays square-or-wider as the host narrows', (
    tester,
  ) async {
    for (final width in [800.0, 390.0, 340.0, 260.0, 200.0, 180.0]) {
      await _pump(tester, reserveBottomInset: false, hostWidth: width);
      for (final tab in _tabs) {
        final rect = tester.getRect(
          find.byKey(ValueKey('bottom-tab-${tab.index}')),
        );
        expect(
          rect.width,
          greaterThanOrEqualTo(rect.height - 0.01),
          reason: 'cell ${tab.index} at host width $width',
        );
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  }, variant: android);
}

/// The four tabs the bar renders, in shell order.
const _tabs = [
  (index: 0, label: 'Messages'),
  (index: 1, label: 'Channels'),
  (index: 2, label: 'Contacts'),
  (index: 3, label: 'Moments'),
];

/// Pumps the real production bar with the glass setting on.
Future<void> _pump(
  WidgetTester tester, {
  required bool reserveBottomInset,
  double textScale = 1,
  double? hostWidth,
}) async {
  tester.binding.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.binding.platformDispatcher.clearTextScaleFactorTestValue);
  SharedPreferences.setMockInitialValues({'liquidGlassBottomBar': true});
  final prefs = await SharedPreferences.getInstance();
  final theme = ThemeController(prefs);
  final accounts = AccountStore(prefs);
  addTearDown(theme.dispose);
  addTearDown(accounts.dispose);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<ThemeController>.value(value: theme),
        ChangeNotifierProvider<AccountStore>.value(value: accounts),
      ],
      child: MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData(extensions: [AppColors.light]),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              width: hostWidth,
              child: Builder(
                builder: (context) => mainBottomBarForTesting(
                  selection: 0,
                  onSelect: (_) {},
                  onClearUnread: () {},
                  reserveBottomInset: reserveBottomInset,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}
