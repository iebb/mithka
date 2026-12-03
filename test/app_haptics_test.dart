//
//  app_haptics_test.dart
//
//  The app-wide vibration switch and the Android delivery path: every tick is
//  gated by the switch, Android turns the reference client's three ticks into
//  the native `vibrate` call (which fires `performHapticFeedback` with the
//  "ignore the system setting" flags), and any other platform — or an engine
//  without the native bridge — falls back to Flutter's own haptics channel.
//

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/platform/app_haptics.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final nativeCalls = <MethodCall>[];
  final frameworkCalls = <MethodCall>[];

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    nativeCalls.clear();
    frameworkCalls.clear();
    messenger.setMockMethodCallHandler(AppHaptics.channel, (call) async {
      nativeCalls.add(call);
      return true;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      frameworkCalls.add(call);
      return null;
    });
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(AppHaptics.channel, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    AppHaptics.shared.setEnabled(true);
  });

  test(
    'ticks by default and routes them to the native bridge on Android',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      SharedPreferences.setMockInitialValues({});
      AppHaptics.shared.initialize(await SharedPreferences.getInstance());

      expect(AppHaptics.shared.enabled, isTrue);
      await AppHaptics.longPress();

      expect(nativeCalls, hasLength(1));
      expect(nativeCalls.single.method, 'vibrate');
      expect(nativeCalls.single.arguments, 'longPress');
      expect(frameworkCalls, isEmpty);
      debugDefaultTargetPlatformOverride = null;
    },
  );

  test('the three ticks keep the reference names', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AppHaptics.shared.initialize(await SharedPreferences.getInstance());

    await AppHaptics.tap();
    await AppHaptics.longPress();
    await AppHaptics.error();

    expect(nativeCalls.map((call) => call.arguments).toList(), [
      'tap',
      'longPress',
      'error',
    ]);
    debugDefaultTargetPlatformOverride = null;
  });

  test('the switch stops both delivery paths', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AppHaptics.shared.initialize(await SharedPreferences.getInstance());
    AppHaptics.shared.setEnabled(false);
    await AppHaptics.error();
    expect(nativeCalls, isEmpty);
    expect(frameworkCalls, isEmpty);

    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await AppHaptics.tap();
    expect(nativeCalls, isEmpty);
    expect(frameworkCalls, isEmpty);
    debugDefaultTargetPlatformOverride = null;
  });

  test('the switch persists', () async {
    SharedPreferences.setMockInitialValues({
      'mithka.haptics.enabled.v1': false,
    });
    AppHaptics.shared.initialize(await SharedPreferences.getInstance());
    expect(AppHaptics.shared.enabled, isFalse);

    var notified = 0;
    void listener() => notified += 1;
    AppHaptics.shared.addListener(listener);
    addTearDown(() => AppHaptics.shared.removeListener(listener));
    AppHaptics.shared.setEnabled(true);
    expect(AppHaptics.shared.enabled, isTrue);
    expect(notified, 1);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('mithka.haptics.enabled.v1'), isTrue);
  });

  test('other platforms keep the framework haptics channel', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    AppHaptics.shared.initialize(await SharedPreferences.getInstance());

    await AppHaptics.tap();
    expect(nativeCalls, isEmpty);
    expect(frameworkCalls, hasLength(1));
    expect(frameworkCalls.single.method, 'HapticFeedback.vibrate');
    expect(frameworkCalls.single.arguments, 'HapticFeedbackType.lightImpact');
    debugDefaultTargetPlatformOverride = null;
  });

  test('a shell without the bridge still ticks', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    messenger.setMockMethodCallHandler(AppHaptics.channel, null);
    AppHaptics.shared.initialize(await SharedPreferences.getInstance());

    await AppHaptics.longPress();
    expect(nativeCalls, isEmpty);
    expect(frameworkCalls, hasLength(1));
    expect(frameworkCalls.single.arguments, 'HapticFeedbackType.heavyImpact');
    debugDefaultTargetPlatformOverride = null;
  });

  test('a refused native tick falls back to the framework channel', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    messenger.setMockMethodCallHandler(
      AppHaptics.channel,
      (call) async => false,
    );
    AppHaptics.shared.initialize(await SharedPreferences.getInstance());

    await AppHaptics.error();
    expect(frameworkCalls, hasLength(1));
    // Flutter's vibrate() sends the method with no argument at all.
    expect(frameworkCalls.single.arguments, isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  test('no surface bypasses the wrapper', () {
    final offenders = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      if (entity.path.endsWith('lib/platform/app_haptics.dart')) continue;
      // Comments may name the framework API; only real calls count.
      final code = entity
          .readAsLinesSync()
          .where((line) => !line.trimLeft().startsWith('//'))
          .join('\n');
      // A WebApp bridge may expose the JS name `HapticFeedback` as a map
      // key; only a real framework CALL bypasses the wrapper.
      if (RegExp(r'\bHapticFeedback\.').hasMatch(code)) {
        offenders.add(entity.path);
      }
    }
    expect(
      offenders,
      isEmpty,
      reason: 'every vibration must go through AppHaptics',
    );
  });

  test('the Android shell fires the reference constants, not a waveform', () {
    final source = File(
      'android/app/src/main/kotlin/ad/neko/mithka/HapticsPlugin.kt',
    ).readAsStringSync();
    // The reference client fires exactly two constants for its interface, and
    // its intensity is whatever the platform assigns those constants. A raw
    // waveform at DEFAULT_AMPLITUDE is louder than any platform tick, so it is
    // a FALLBACK only, used when the window refuses the platform haptic.
    expect(source, contains('performHapticFeedback(constant, FLAGS)'));
    expect(
      source,
      contains('HapticFeedbackConstants.FLAG_IGNORE_VIEW_SETTING'),
    );
    // exteraless passes BOTH ignore flags for its interface ticks
    // (MediaController / AndroidUtil.performHapticFeedback). Dropping the
    // global one silenced the app whenever the system touch-vibration switch
    // was off; the in-app Vibration switch is the only gate here.
    expect(
      source,
      contains('HapticFeedbackConstants.FLAG_IGNORE_GLOBAL_SETTING'),
    );
    expect(
      source,
      contains('"longPress", "error" -> HapticFeedbackConstants.LONG_PRESS'),
    );
    expect(source, contains('else -> HapticFeedbackConstants.KEYBOARD_TAP'));
    expect(source, isNot(contains('HapticFeedbackConstants.CONFIRM')));
    expect(source, isNot(contains('HapticFeedbackConstants.REJECT')));
    expect(source, contains('if (!tick(constant)) return oneShot(kind)'));
    expect(source, contains('VibrationEffect.createOneShot'));
    expect(source, contains('const val CHANNEL = "mithka/haptics"'));
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    expect(manifest, contains('android.permission.VIBRATE'));
    final activity = File(
      'android/app/src/main/kotlin/ad/neko/mithka/MainActivity.kt',
    ).readAsStringSync();
    expect(activity, contains('haptics = HapticsPlugin(this'));
  });

  test('list and menu long-press ticks stay on the archive tap', () {
    // The pull-down archive reveal fires KEYBOARD_TAP. Everything a row's
    // long press or a menu does must feel the same, not the platform's heavy
    // LONG_PRESS; hold-to-record and alerts keep [longPress].
    const files = [
      'lib/chats/chat_list_view.dart',
      'lib/chats/chat_list_preview.dart',
      'lib/chats/archived_chats_view.dart',
      'lib/chat/chat_view.dart',
      'lib/chat/pinned_messages_view.dart',
      'lib/chat/composer/voice_draft_card.dart',
    ];
    for (final path in files) {
      final source = File(path).readAsStringSync();
      expect(
        source,
        isNot(contains('AppHaptics.longPress()')),
        reason: '$path must use the archive tap for list/menu ticks',
      );
      expect(source, contains('AppHaptics.tap()'), reason: path);
    }
  });

  test('the appearance settings row drives the same switch', () {
    final source = File(
      'lib/settings/appearance/appearance_view.dart',
    ).readAsStringSync();
    expect(source, contains("ValueKey('settings-haptics')"));
    expect(source, contains('AppHaptics.shared.setEnabled'));
    expect(source, contains('AppStringKeys.hapticsTitle'));
  });
}
