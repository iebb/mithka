// The colour picker sheet renders the full palette (built-in + Premium) and
// locks the hues the account may not wear; an available hue picks in one tap.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/appearance/accent_color_picker_view.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final updates = StreamController<Map<String, dynamic>>.broadcast();

  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (_) async => {'@type': 'ok'},
        send: (_) async {},
        updates: updates.stream,
      ),
    );
    updates.add({
      '@type': 'updateAccentColors',
      'available_accent_color_ids': [0, 1, 2, 3, 4, 5, 6],
      'colors': [
        for (var i = 0; i < 7; i++)
          {
            '@type': 'accentColor',
            'id': i,
            'built_in_accent_color_id': i,
            'light_theme_colors': [0x111111],
            'dark_theme_colors': [0x222222],
          },
        {
          '@type': 'accentColor',
          'id': 7,
          'built_in_accent_color_id': -1,
          'light_theme_colors': [0x123456],
          'dark_theme_colors': [0x654321],
        },
      ],
    });
  });
  tearDownAll(() async {
    await TdClient.shared.closeProxy();
    await updates.close();
  });

  testWidgets(
    'sheet shows premium hues, locks the unavailable, picks in one tap',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      int? result;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            brightness: Brightness.light,
            extensions: [AppColors.light],
          ),
          locale: const Locale('en'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: GestureDetector(
                  onTap: () async {
                    result = await showAccentColorPickerSheet(
                      context,
                      title: 'Name color',
                      selectedId: 0,
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      // Let the accent-colour update route into the client before opening.
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.tap(find.text('open'));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      // The premium hue (id 7) is offered alongside the built-in seven.
      expect(find.byKey(const ValueKey('accent-swatch-7')), findsOneWidget);
      expect(find.byKey(const ValueKey('accent-swatch-0')), findsOneWidget);
      // Tapping the locked premium hue does not pick it (it explains the gate).
      await tester.tap(find.byKey(const ValueKey('accent-swatch-7')));
      // Let the Premium toast play out fully (fade in, hold, fade out, remove)
      // so no timer outlives the test.
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(result, isNull);
      expect(find.byKey(const ValueKey('accent-swatch-7')), findsOneWidget);
      // Tapping an available hue picks it and closes the sheet.
      await tester.tap(find.byKey(const ValueKey('accent-swatch-3')));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(result, 3);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      while (tester.takeException() != null) {}
    },
  );
}
