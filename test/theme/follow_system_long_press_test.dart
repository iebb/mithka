//
//  follow_system_long_press_test.dart
//
//  A long press on the sidebar day/night switch returns to 跟随系统. It is a
//  stored mode change, not a session-only flip, so the next launch keeps
//  following the system; a short press keeps toggling light/dark.
//

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/platform/app_haptics.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<ThemeController> _controller(Map<String, Object> values) async {
  SharedPreferences.setMockInitialValues(values);
  final prefs = await SharedPreferences.getInstance();
  final theme = ThemeController(prefs);
  addTearDown(theme.dispose);
  return theme;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a long press stores 跟随系统', () async {
    final theme = await _controller({'appearanceMode': 'dark'});

    theme.followSystem();

    expect(theme.mode, AppearanceMode.system);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('appearanceMode'), 'system');
  });

  test('a long press while already following the system keeps it', () async {
    final theme = await _controller({'appearanceMode': 'system'});

    theme.followSystem();

    expect(theme.mode, AppearanceMode.system);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('appearanceMode'), 'system');
  });

  test('the next launch follows the system after a long press', () async {
    SharedPreferences.setMockInitialValues({'appearanceMode': 'dark'});
    final prefs = await SharedPreferences.getInstance();
    final first = ThemeController(prefs);
    first.followSystem();
    first.dispose();

    final second = ThemeController(prefs);
    addTearDown(second.dispose);
    expect(second.mode, AppearanceMode.system);
  });

  test('a long press answers with the archive tick', () async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AppHaptics.channel, (call) async {
          calls.add(call);
          return true;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(AppHaptics.channel, null),
    );
    final theme = await _controller({'appearanceMode': 'dark'});

    theme.followSystem();
    await Future<void>.delayed(Duration.zero);

    expect(
      calls.any((call) => call.method == 'vibrate' && call.arguments == 'tap'),
      isTrue,
    );
  });

  test('a short press still toggles light and dark', () async {
    final theme = await _controller({'appearanceMode': 'system'});

    theme.toggleDayNight(Brightness.dark);
    expect(theme.mode, AppearanceMode.light);

    theme.toggleDayNight(Brightness.light);
    expect(theme.mode, AppearanceMode.dark);
  });
}
