import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/platform/windows_appearance.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'Windows updates a mounted system theme and preserves manual mode',
    (tester) async {
      const channel = MethodChannel('mithka/windows_appearance');
      final messenger = tester.binding.defaultBinaryMessenger;
      final appearance = WindowsAppearance.shared;
      addTearDown(() {
        channel.setMethodCallHandler(null);
        messenger.setMockMethodCallHandler(channel, null);
        appearance.value = null;
      });
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'isDark');
        return true;
      });
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      addTearDown(theme.dispose);
      await appearance.initialize();
      const key = ValueKey('chat');
      await tester.pumpWidget(
        appearance.wrap(
          ListenableBuilder(
            listenable: theme,
            builder: (_, _) => MaterialApp(
              theme: ThemeData.light(),
              darkTheme: ThemeData.dark(),
              themeMode: theme.themeMode,
              home: const SizedBox(key: key),
            ),
          ),
        ),
      );
      Future<void> change(bool dark) async {
        await messenger.handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('changed', dark),
          ),
          (_) {},
        );
        await tester.pumpAndSettle();
      }

      void check(Brightness expected) {
        expect(theme.effectiveBrightness, expected);
        expect(Theme.of(tester.element(find.byKey(key))).brightness, expected);
      }

      check(Brightness.dark);
      await change(false);
      check(Brightness.light);
      await change(true);
      check(Brightness.dark);
      theme.mode = AppearanceMode.light;
      await tester.pumpAndSettle();
      await change(false);
      await change(true);
      check(Brightness.light);
      theme.mode = AppearanceMode.system;
      await tester.pumpAndSettle();
      check(Brightness.dark);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
