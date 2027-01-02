import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/config/build_flags.dart';
import 'package:mithka/settings/privacy_security/filter_rule_channel_source.dart';
import 'package:mithka/settings/privacy_security/filter_rule_pack_store.dart';
import 'package:mithka/settings/privacy_security/keyword_blocker.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  if (!allowTelegramTosViolations) {
    test('message-filter feature requires the compile-time opt-in', () {
      expect(allowTelegramTosViolations, isFalse);
    });
    return;
  }

  const paths = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Directory temporary;
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    KeywordBlocker.shared.initialize(prefs);
    KeywordBlocker.shared.setPackRules(const []);
    temporary = await Directory.systemTemp.createTemp('filter_rule_dispose');
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(paths, null);
    try {
      await temporary.delete(recursive: true);
    } catch (_) {}
  });

  /// Drives one real scheduler frame (schedule/begin/draw) so the frame gate
  /// in `initialize` opens the way it does on a device.
  Future<void> pumpOneFrame() async {
    final binding = SchedulerBinding.instance;
    binding.scheduleFrame();
    binding.handleBeginFrame(const Duration(milliseconds: 16));
    binding.handleDrawFrame();
  }

  test('a deferred startup load still in flight when dispose runs does not '
      'notify after dispose', () async {
    const vpnBody = '# targeted-vpn\nre:vpn\nre:airport\n';
    const pack = FilterRulePack(
      id: 'targeted-vpn',
      name: '机场类',
      edition: 'targeted',
      risk: '低',
      riskCode: 'low',
      count: 2,
      recommended: true,
      channelMessageId: 64,
      sizeBytes: vpnBody.length,
      chatId: -100,
    );
    await prefs.setStringList('filterRulePacks.enabled', ['targeted-vpn']);
    final cacheDir = Directory(
      '${temporary.path}/${FilterRulePackStore.cacheDirectoryName}',
    );
    await cacheDir.create(recursive: true);
    await File('${cacheDir.path}/catalog.json').writeAsString(
      jsonEncode({
        'chat_id': -100,
        'packs': [pack.toCatalogJson()],
      }),
      flush: true,
    );
    await File(
      '${cacheDir.path}/targeted-vpn.txt',
    ).writeAsString(vpnBody, flush: true);

    // Hold the first path_provider lookup so the deferred startup load is
    // deterministically paused mid-I/O. Disposing while that await is in
    // flight is the exact race a slow CI runner hits when the 200 ms startup
    // timer fires during a widget test and teardown disposes the store.
    var gated = false;
    final release = Completer<void>();
    messenger.setMockMethodCallHandler(paths, (call) async {
      if (!gated) {
        gated = true;
        await release.future;
      }
      return temporary.path;
    });

    final errors = <Object>[];
    await runZonedGuarded(
      () async {
        final store = FilterRulePackStore();
        store.initialize(prefs);
        await pumpOneFrame();

        // Wait for the 200 ms startup timer to fire and the load to reach the
        // gated path_provider await.
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while (!gated && DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(gated, isTrue, reason: 'the startup load must start');

        store.dispose();
        release.complete();
        // Let the in-flight load's continuations drain after dispose.
        await Future<void>.delayed(const Duration(milliseconds: 150));
      },
      (error, stack) {
        errors.add(error);
      },
    );

    expect(
      errors,
      isEmpty,
      reason:
          'an in-flight deferred load must not notify after the store is '
          'disposed',
    );
  });
}
