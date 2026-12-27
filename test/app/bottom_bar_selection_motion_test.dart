//
//  bottom_bar_selection_motion_test.dart
//
//  Both bottom bars drive their whole cell from one tween, keep the label
//  weight on the target state (no mid-flight TextStyle.lerp snap), and the
//  glass host keeps its blurred backdrop in its own cached layer so the
//  moving selection capsule never re-blurs the glass on every frame.
//

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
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

  for (final glass in [false, true]) {
    testWidgets(
      '${glass ? 'glass' : 'classic'} bar tweens the cell and swaps weight at once',
      (tester) async {
        var selection = 0;
        late StateSetter update;
        await _pumpBar(
          tester,
          glass: glass,
          builder: (setState) {
            update = setState;
            return mainBottomBarForTesting(
              selection: selection,
              onSelect: (index) => setState(() => selection = index),
              onClearUnread: () {},
            );
          },
        );
        // One animation per tab drives glyph lift/scale/colour and label
        // colour; the label itself never animates through TextStyle.lerp.
        for (var tab = 0; tab < 4; tab++) {
          final slot = find.byKey(ValueKey('bottom-tab-$tab'));
          expect(
            find.descendant(
              of: slot,
              matching: find.byType(AnimatedDefaultTextStyle),
            ),
            findsNothing,
          );
          expect(
            find.descendant(
              of: slot,
              matching: find.byType(TweenAnimationBuilder<double>),
            ),
            findsOneWidget,
          );
        }

        Color iconColor(int tab, {bool incoming = true}) {
          final icons = tester
              .widgetList<AppIcon>(
                find.descendant(
                  of: find.byKey(ValueKey('bottom-tab-$tab')),
                  matching: find.byType(AppIcon),
                ),
              )
              .toList();
          final AppIcon icon;
          if (icons.length == 1) {
            icon = icons.single;
          } else {
            icon = icons.firstWhere((w) => w.key == ValueKey(incoming));
          }
          return icon.color!;
        }

        TextStyle labelStyle(int tab) {
          final slot = find.byKey(ValueKey('bottom-tab-$tab'));
          final shell = tester.widget<DefaultTextStyle>(
            find.descendant(of: slot, matching: find.byType(DefaultTextStyle)),
          );
          final text = tester.widget<Text>(
            find.descendant(of: slot, matching: find.byType(Text)),
          );
          return shell.style.merge(text.style);
        }

        expect(iconColor(2), isNot(AppTheme.brand));

        update(() => selection = 2);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        // Weight follows the new selection from the first frame, so the label
        // never reflows halfway through the colour fade.
        expect(labelStyle(2).fontWeight, FontWeight.w500);
        expect(labelStyle(0).fontWeight, FontWeight.w400);
        final midColor = iconColor(2);
        expect(midColor, isNot(AppTheme.brand));
        expect(
          midColor,
          isNot(
            tester
                .element(find.byKey(const ValueKey('bottom-tab-1')))
                .colors
                .textTertiary,
          ),
        );
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
        expect(iconColor(2), AppTheme.brand);
        expect(labelStyle(2).color, AppTheme.brand);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: android,
    );
  }

  testWidgets(
    'glass backdrop stays a cached layer under the moving selection',
    (tester) async {
      await _pumpBar(
        tester,
        glass: true,
        builder: (setState) => mainBottomBarForTesting(
          selection: 0,
          onSelect: (_) {},
          onClearUnread: () {},
        ),
      );
      final backdrop = find.byKey(const ValueKey('liquid-glass-backdrop'));
      expect(backdrop, findsOneWidget);
      expect(tester.widget(backdrop), isA<RepaintBoundary>());
      expect(
        find.descendant(of: backdrop, matching: find.byType(BackdropFilter)),
        findsOneWidget,
      );
      final indicator = find.byKey(const ValueKey('liquid-glass-selection'));
      expect(indicator, findsOneWidget);
      // The capsule (and the tab controls) sit above the cached backdrop,
      // not inside its BackdropFilter subtree.
      expect(
        find.ancestor(of: indicator, matching: find.byType(BackdropFilter)),
        findsNothing,
      );
      expect(
        find.ancestor(
          of: find.byKey(const ValueKey('bottom-tab-0')),
          matching: find.byType(BackdropFilter),
        ),
        findsNothing,
      );
      expect(
        find.ancestor(of: indicator, matching: find.byType(RepaintBoundary)),
        findsWidgets,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: android,
  );
}

Future<void> _pumpBar(
  WidgetTester tester, {
  required bool glass,
  required Widget Function(StateSetter setState) builder,
}) async {
  SharedPreferences.setMockInitialValues({'liquidGlassBottomBar': glass});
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
              width: 390,
              child: StatefulBuilder(
                builder: (context, setState) => builder(setState),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}
