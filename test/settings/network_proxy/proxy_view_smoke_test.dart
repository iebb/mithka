//
//  proxy_view_smoke_test.dart
//
//  Smoke test: the proxy page renders its loading scaffold cleanly.
//
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/network_proxy/proxy_view.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/l10n_fixtures.dart';

void main() {
  L10nFixtures.load().install();
  testWidgets('proxy view renders without crashing', (tester) async {
    SharedPreferences.setMockInitialValues(const {});
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: theme,
        child: const MaterialApp(
          locale: Locale('en'),
          localizationsDelegates: [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: ProxyView(),
        ),
      ),
    );

    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(ProxyView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
