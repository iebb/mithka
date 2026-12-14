import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/settings/appearance/app_icon_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('post-switch behaviour on Android', () {
    test('a successful Android switch no longer steps aside', () async {
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('mithka/app_icon'), (
            call,
          ) async {
            calls.add(call.method);
            return switch (call.method) {
              'isSupported' => true,
              'currentIcon' => 'mithka_default',
              'setIcon' => null,
              _ => throw MissingPluginException(),
            };
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('mithka/app_icon'),
              null,
            );
      });
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final controller = AppIconController(
        prefs,
        platform: TargetPlatform.android,
      );
      addTearDown(controller.dispose);
      await controller.initialize();

      expect(await controller.setVariant(AppIconVariant.blue), isTrue);
      expect(calls, contains('setIcon'));
      expect(calls, isNot(contains('moveToBack')));
      expect(
        calls,
        isNot(contains('quitApp')),
        reason:
            'the switch replaces the launcher entry in place; asking the '
            'host to quit removed the task and made launchers re-add the '
            'entry as a fresh install',
      );
    });

    test('a failed switch never exits', () async {
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('mithka/app_icon'), (
            call,
          ) async {
            calls.add(call.method);
            return switch (call.method) {
              'isSupported' => true,
              'currentIcon' => 'mithka_default',
              'setIcon' => throw PlatformException(code: 'app_icon_failed'),
              _ => throw MissingPluginException(),
            };
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('mithka/app_icon'),
              null,
            );
      });
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final controller = AppIconController(
        prefs,
        platform: TargetPlatform.android,
      );
      addTearDown(controller.dispose);
      await controller.initialize();

      expect(await controller.setVariant(AppIconVariant.blue), isFalse);
      expect(calls, contains('setIcon'));
    });

    test('non-Android platforms stay put', () async {
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('mithka/app_icon'), (
            call,
          ) async {
            calls.add(call.method);
            return switch (call.method) {
              'isSupported' => true,
              'currentIcon' => 'mithka_default',
              'setIcon' => null,
              _ => throw MissingPluginException(),
            };
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('mithka/app_icon'),
              null,
            );
      });
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final controller = AppIconController(prefs, platform: TargetPlatform.iOS);
      addTearDown(controller.dispose);
      await controller.initialize();

      expect(await controller.setVariant(AppIconVariant.blue), isTrue);
      expect(calls, contains('setIcon'));
    });
  });

  group('native icon bridge (source scan)', () {
    final kt = File(
      'android/app/src/main/kotlin/ad/neko/mithka/MainActivity.kt',
    ).readAsStringSync();
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();

    test('currentIcon and setIcon never run on the platform main thread', () {
      expect(kt, contains('"currentIcon" -> Thread {'));
      final branch = kt.substring(kt.indexOf('"setIcon" -> {'));
      final worker = branch.indexOf('Thread {');
      final write = branch.indexOf('setLauncherIcon(name)');
      expect(worker, isNonNegative);
      expect(
        write,
        greaterThan(worker),
        reason: 'run the switch on the worker thread',
      );
    });

    test('an icon switch is deferred while its task uses another alias', () {
      // Android finishes every task based on an alias that gets disabled, so
      // the switch waits until the user leaves the app instead of closing it
      // in their face. The shipped default is part of the same alias map.
      expect(
        kt.contains('private const val PENDING_LAUNCHER_ICON = "pending"'),
        isTrue,
      );
      expect(kt.contains('private fun applyPendingLauncherIcon('), isTrue);
      expect(kt, contains('base.className in aliases.values'));
      expect(kt, contains('base.className != target'));
      expect(
        kt.contains(
          'if (leftByUser && !isInPictureInPictureMode && '
          '!isChangingConfigurations)',
        ),
        isTrue,
        reason:
            'the deferred switch lands when the user leaves, but never '
            'during PiP or a configuration change',
      );
      expect(kt.contains('finishAndRemoveTask()'), isTrue);
      expect(
        kt.contains(
          'if (isFinishing) applyPendingLauncherIcon(closeTask = false)',
        ),
        isTrue,
        reason: 'Back must still apply the choice without double-finishing',
      );
      final dart = File(
        'lib/settings/appearance/app_icon_controller.dart',
      ).readAsStringSync();
      expect(
        dart.contains('SystemNavigator.pop'),
        isFalse,
        reason:
            'Dart must not close the app after a switch any more: the '
            'native deferral is what keeps it alive',
      );
    });

    test('a landed switch replaces the entry in place and never exits', () {
      // Android replaces the launcher entry from the component-state change
      // itself while the app lives. Exiting the process and removing the task
      // only taught launchers to treat the switch as remove-then-add, which
      // re-added the entry out of place. The switch must not ask the host to
      // quit, and the one remaining process exit belongs to the database
      // reset.
      final dart = File(
        'lib/settings/appearance/app_icon_controller.dart',
      ).readAsStringSync();
      expect(kt.contains('"quitApp" -> {'), isFalse);
      expect(kt.contains('private fun quitAfterIconChange()'), isFalse);
      expect(
        dart.contains("invokeMethod<void>('quitApp')"),
        isFalse,
        reason: 'Dart must not ask the app to die after a switch',
      );
      expect(
        RegExp('killProcess').allMatches(kt).length,
        1,
        reason: 'the database reset is the only remaining process exit',
      );
      final endProcess = kt.substring(kt.indexOf('private fun endProcess()'));
      expect(
        endProcess.indexOf('Process.killProcess(Process.myPid())'),
        isNonNegative,
      );
      // The deferred switch still lands without the exit: onStop applies it
      // once the user leaves, and a finishing activity applies it on destroy.
      expect(
        kt.contains(
          'if (leftByUser && !isInPictureInPictureMode && '
          '!isChangingConfigurations)',
        ),
        isTrue,
      );
      expect(
        kt.contains(
          'if (isFinishing) applyPendingLauncherIcon(closeTask = false)',
        ),
        isTrue,
      );
    });

    test(
      'the alias map covers every launcher and only default ships enabled',
      () {
        final aliases = {
          for (final entry in RegExp(
            r'"([^"]+)" to "\$packageName\.(MainActivity\w+)"',
          ).allMatches(kt))
            entry[1]!: entry[2]!,
        };
        final launchers = {
          for (final tag in RegExp(
            r'<activity-alias\b[^>]*>.*?</activity-alias>',
            dotAll: true,
          ).allMatches(manifest))
            if (tag[0]!.contains('android.intent.category.LAUNCHER'))
              RegExp(r'android:name="\.(\w+)"').firstMatch(tag[0]!)![1]!:
                  tag[0]!.contains('android:enabled="true"'),
        };
        expect(aliases['default'], 'MainActivityDefault');
        expect(aliases['white'], 'MainActivityWhite');
        expect(aliases.values, unorderedEquals(launchers.keys));
        expect(launchers.keys.where((name) => launchers[name]!), [
          aliases['default'],
        ]);
      },
    );

    test(
      'switching writes each live alias once with its manifest polarity',
      () {
        final apply = kt.substring(
          kt.indexOf('private fun applyLauncherIcon('),
          kt.indexOf('private fun listSystemFonts()'),
        );
        expect(apply, contains('changes[selected] = if (target == "default")'));
        expect(apply, contains('for (key in activeLauncherIcons())'));
        expect(apply, contains('if (key == target) continue'));
        expect(
          apply,
          matches(
            RegExp(
              r'changes\[component\] = if \(key == "default"\) \{\s*'
              r'PackageManager.COMPONENT_ENABLED_STATE_DISABLED\s*'
              r'\} else \{\s*PackageManager.COMPONENT_ENABLED_STATE_DEFAULT',
            ),
          ),
        );
        expect(apply, contains('packageManager.setComponentEnabledSettings('));
        expect(apply, contains('for ((component, state) in changes)'));
      },
    );

    test('startup repairs missing and duplicate entries off the UI thread', () {
      final repair = kt.substring(
        kt.indexOf('private fun ensureLauncherAliasEnabled()'),
        kt.indexOf('/// Refreshes the recents/switcher entry'),
      );
      expect(kt, contains('Thread { ensureLauncherAliasEnabled() }.start()'));
      expect(repair, contains('active.isEmpty() -> applyLauncherIcon('));
      expect(repair, contains('active.size > 1'));
      expect(repair, contains('preferredLauncherIcon(active)'));
      expect(kt, contains('active.firstOrNull { it != "default" }'));
    });

    test('the native side no longer exposes moveToBack', () {
      expect(
        kt.contains('"moveToBack" -> {'),
        isFalse,
        reason: 'moveToBack was removed from the app_icon channel handler',
      );
      expect(
        kt.contains('runOnUiThread { moveTaskToBack(false) }'),
        isFalse,
        reason: 'the moveTaskToBack call was removed with it',
      );
    });

    test('no launch worker thread can kill the process', () {
      // Android's default uncaught-exception handler kills the app on ANY
      // thread. These two run plain `Thread`s out of onCreate/onResume, on the
      // loading page: one RuntimeException out of PackageManager used to take
      // the whole launch down.
      String body(String signature, String next) {
        final from = kt.indexOf(signature);
        expect(from, isNonNegative, reason: 'missing $signature');
        final to = kt.indexOf(next, from);
        expect(to, greaterThan(from), reason: 'missing $next after $signature');
        return kt.substring(from, to);
      }

      final repair = body(
        'private fun ensureLauncherAliasEnabled()',
        '/// Refreshes the recents/switcher entry',
      );
      expect(repair, contains('try {'));
      expect(repair, contains('} catch (error: Exception) {'));

      final taskDescription = body(
        'private fun updateTaskDescription()',
        'private fun requestHighestRefreshRate()',
      );
      expect(taskDescription, contains('try {'));
      expect(taskDescription, contains('} catch (error: Exception) {'));
    });

    test('the recents icon resolves hyphenated catalogue keys', () {
      // `ice-cream`, `high-five`, ... ship as ic_launcher_ice_cream: resource
      // names cannot carry '-'. A raw interpolation answers 0 and hands
      // TaskDescription an icon resource id of 0.
      final taskDescription = kt.substring(
        kt.indexOf('private fun updateTaskDescription()'),
      );
      expect(taskDescription, contains("current.replace('-', '_')"));
      expect(
        taskDescription.contains('ic_launcher_\$current'),
        isFalse,
        reason: 'the key is not the resource name',
      );
    });

    test('the host reports which engine of this process it is', () {
      // Finishing the last activity leaves the process cached, so a re-entry
      // attaches a SECOND engine while the first engine's native TDLib
      // clients still hold every account's binlog lock.
      expect(kt.contains('flutterEngineOrdinal += 1'), isTrue);
      expect(
        kt.contains('"engineState" -> result.success('),
        isTrue,
        reason: 'Dart needs the ordinal AND the destroyed marker',
      );
      expect(
        kt.contains('flutterEngineDestroyedOrdinal = flutterEngineOrdinal'),
        isFalse,
        reason:
            'the engine belongs to the process now: a finished Activity must '
            'not claim that engine died, or the next attach would treat the '
            'still-live session as reclaimable',
      );
      expect(
        kt.contains(
          'override fun shouldDestroyEngineWithHost(): Boolean = false',
        ),
        isTrue,
      );
      expect(kt.contains('private var flutterEngineOrdinal = 0'), isTrue);
      expect(
        kt.contains('private var flutterEngineDestroyedOrdinal = 0'),
        isTrue,
      );
    });
  });
}
