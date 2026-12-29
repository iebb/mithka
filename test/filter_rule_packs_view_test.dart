//
//  filter_rule_packs_view_test.dart
//
//  The optional rule packs page: one master button downloads every pack
//  (下载 / Download) and later updates them (更新 / Update); per-category
//  switch rows in two edition groups (规则包1 targeted first, 规则包2 broad)
//  are fail-closed until their rule file is cached, then toggle instantly
//  with no network and no spinner. No pack name carries a recommended
//  suffix, and the switch row stays mounted through every state change.
//

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/components/ui_components.dart';
import 'package:mithka/config/build_flags.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/privacy_security/filter_rule_channel_source.dart';
import 'package:mithka/settings/privacy_security/filter_rule_pack_store.dart';
import 'package:mithka/settings/privacy_security/filter_rule_packs_view.dart';
import 'package:mithka/settings/privacy_security/keyword_blocker.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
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
  late _FakeSource source;
  late FilterRulePackStore store;

  setUpAll(() {
    temporary = Directory.systemTemp.createTempSync('filter_packs_view');
    messenger.setMockMethodCallHandler(paths, (call) async => temporary.path);
  });

  tearDownAll(() {
    messenger.setMockMethodCallHandler(paths, null);
    if (temporary.existsSync()) temporary.deleteSync(recursive: true);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    KeywordBlocker.shared.initialize(prefs);
    KeywordBlocker.shared.setPackRules(const []);
    // The support dir is shared across tests; a leftover catalog/rule cache
    // would turn every download into a cache hit.
    final cacheDir = Directory(
      '${temporary.path}/${FilterRulePackStore.cacheDirectoryName}',
    );
    if (cacheDir.existsSync()) cacheDir.deleteSync(recursive: true);
    const vpnBody = '# targeted-vpn\nre:vpn\nre:airport\n';
    const gamblingBody = '# targeted-gambling\nre:casino\nre:vpn\n';
    const adsBody = '# broad-ads\nre:shop\nre:deal\n';
    source = _FakeSource(
      [
        const FilterRulePack(
          id: 'targeted-vpn',
          name: '机场类',
          edition: 'targeted',
          risk: '低',
          riskCode: 'low',
          count: 228,
          recommended: true,
          channelMessageId: 64,
          sizeBytes: vpnBody.length,
          chatId: -100,
        ),
        const FilterRulePack(
          id: 'targeted-gambling',
          name: '黑产赌博类',
          edition: 'targeted',
          risk: '低',
          riskCode: 'low',
          count: 156,
          recommended: true,
          channelMessageId: 68,
          sizeBytes: gamblingBody.length,
          chatId: -100,
        ),
        const FilterRulePack(
          id: 'broad-ads',
          name: '广告推广类',
          edition: 'broad',
          risk: '中',
          riskCode: 'medium',
          count: 813,
          recommended: false,
          channelMessageId: 72,
          sizeBytes: adsBody.length,
          chatId: -100,
        ),
      ],
      {64: vpnBody, 68: gamblingBody, 72: adsBody},
    );
    store = FilterRulePackStore()..debugChannelSource = source;
    store.initialize(prefs);
  });

  tearDown(() async {
    // The store's rule-file reads are real I/O; let them drain outside the
    // fake-async zone so no continuation lands in the next test. Disposing
    // also cancels the deferred startup sync of this test's store.
    await Future<void>.delayed(const Duration(milliseconds: 20));
    store.dispose();
  });

  Future<void> pumpView(WidgetTester tester, {bool preload = true}) async {
    if (preload) await tester.runAsync(() => store.loadCatalog());
    final theme = ThemeController(prefs);
    addTearDown(theme.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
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
          home: FilterRulePacksView(storeOverride: store),
        ),
      ),
    );
    // The localization catalogue loads from a real asset read; give it a
    // real-loop slice so the first test of a cold run never asserts on keys.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// Real file I/O (rule-file verify/read) only completes on the real event
  /// loop: alternate runAsync slices with pumps, the emoji-picker pattern.
  /// A full download pass chains three sequential file downloads, so the
  /// default budget covers every I/O hop of the whole pass.
  Future<void> settleIo(WidgetTester tester, {int rounds = 60}) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  Finder packRow(String id) => find.byKey(ValueKey('filter-pack-$id'));

  AppSwitch packSwitch(WidgetTester tester, String id) => tester.widget(
    find.descendant(of: packRow(id), matching: find.byType(AppSwitch)),
  );

  testWidgets('opening Rule Packs stays offline until Download is tapped', (
    tester,
  ) async {
    await pumpView(tester, preload: false);
    await settleIo(tester);
    expect(find.text('Rule Packs'), findsOneWidget);
    expect(source.fetchCalls, 0);
    expect(source.downloads, isEmpty);
    expect(store.packs, isEmpty);

    await tester.tap(find.text('Download'));
    await settleIo(tester);
    expect(source.fetchCalls, 1);
    expect(source.downloads, [64, 68, 72]);
    expect(store.allPacksDownloaded, isTrue);
    expect(store.enabledPackIds, isEmpty);
    expect(KeywordBlocker.shared.packRules, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('two edition groups, verbatim names, no recommended suffix', (
    tester,
  ) async {
    await pumpView(tester);
    // Group headers are localized; pack names stay the channel's verbatim —
    // and never carry a recommended marker.
    expect(find.text('Rule Pack 1'), findsOneWidget);
    expect(find.text('Rule Pack 2'), findsOneWidget);
    expect(find.text('机场类'), findsOneWidget);
    expect(find.text('黑产赌博类'), findsOneWidget);
    expect(find.text('广告推广类'), findsOneWidget);
    expect(find.textContaining('Recommended'), findsNothing);
    expect(find.textContaining('推荐'), findsNothing);
    expect(find.textContaining('risk Low'), findsNWidgets(2));
    expect(find.textContaining('risk Medium'), findsOneWidget);
    expect(find.byType(SettingsSwitchRow), findsNWidgets(3));
    expect(
      tester.getTopLeft(find.text('Rule Pack 1')).dy,
      lessThan(tester.getTopLeft(find.text('Rule Pack 2')).dy),
    );
    expect(
      tester.getTopLeft(find.text('机场类')).dy,
      lessThan(tester.getTopLeft(find.text('广告推广类')).dy),
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('switches are fail-closed before the packs are downloaded', (
    tester,
  ) async {
    await pumpView(tester);
    expect(find.text('Download'), findsOneWidget);
    expect(find.text('Update'), findsNothing);
    for (final id in ['targeted-vpn', 'targeted-gambling', 'broad-ads']) {
      expect(packSwitch(tester, id).enabled, isFalse, reason: 'pack $id');
    }

    // Tapping a disabled row must not enable the pack nor start a download.
    await tester.tap(packRow('targeted-vpn'));
    await tester.pump();
    await settleIo(tester, rounds: 4);
    expect(store.isEnabled('targeted-vpn'), isFalse);
    expect(source.downloads, isEmpty);
    expect(packSwitch(tester, 'targeted-vpn').value, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('master button downloads every pack, then toggles are instant', (
    tester,
  ) async {
    await pumpView(tester);
    expect(find.text('Download'), findsOneWidget);

    await tester.tap(find.text('Download'));
    await tester.pump();
    await settleIo(tester);
    expect(
      source.downloads,
      containsAll([64, 68, 72]),
      reason: 'one button downloads every pack',
    );
    // Poll for the batch to finish instead of a fixed settle budget: on a
    // slow shared CI runner the 60-round budget can expire mid-chain (the
    // same shape flaked twice there while passing dozens of local runs).
    for (var i = 0; i < 300 && !store.allPacksDownloaded; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(store.allPacksDownloaded, isTrue);
    expect(find.text('Update'), findsOneWidget);
    expect(find.text('Download'), findsNothing);
    for (final id in ['targeted-vpn', 'targeted-gambling', 'broad-ads']) {
      expect(packSwitch(tester, id).enabled, isTrue, reason: 'pack $id');
    }

    // Enabling a downloaded pack: no network, no spinner, row stays mounted.
    final downloadsBefore = source.downloads.length;
    final rowElement = tester.element(packRow('targeted-vpn'));
    await tester.tap(packRow('targeted-vpn'));
    for (var i = 0; i < 30; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 10));
      expect(
        find.byType(CircularProgressIndicator),
        findsNothing,
        reason: 'a cached toggle must never show a spinner (step $i)',
      );
      expect(find.byType(SettingsSwitchRow), findsNWidgets(3));
    }
    expect(store.isEnabled('targeted-vpn'), isTrue);
    expect(source.downloads.length, downloadsBefore);
    expect(
      identical(tester.element(packRow('targeted-vpn')), rowElement),
      isTrue,
      reason: 'the switch row element must stay mounted (smooth animation)',
    );
    expect(KeywordBlocker.shared.packRules, contains('re:vpn'));

    // Disabling stays instant too.
    await tester.tap(packRow('targeted-vpn'));
    await tester.pump();
    expect(store.isEnabled('targeted-vpn'), isFalse);
    expect(source.downloads.length, downloadsBefore);
    expect(KeywordBlocker.shared.packRules, isNot(contains('re:airport')));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('update re-downloads only stale packs, enabled set survives', (
    tester,
  ) async {
    await pumpView(tester);
    await tester.tap(find.text('Download'));
    await tester.pump();
    for (var i = 0; i < 300 && !store.allPacksDownloaded; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(store.allPacksDownloaded, isTrue);
    await tester.tap(packRow('targeted-vpn'));
    await tester.pump();
    await settleIo(tester, rounds: 4);
    expect(store.isEnabled('targeted-vpn'), isTrue);
    final downloadsBefore = source.downloads.length;

    // The channel republishes the gambling pack with a new body/size; the
    // other two packs stay byte-identical.
    const newGamblingBody = '# targeted-gambling\nre:casino\nre:vpn\nre:bet\n';
    source.rules[68] = newGamblingBody;
    source.packs[1] = const FilterRulePack(
      id: 'targeted-gambling',
      name: '黑产赌博类',
      edition: 'targeted',
      risk: '低',
      riskCode: 'low',
      count: 157,
      recommended: true,
      channelMessageId: 68,
      sizeBytes: newGamblingBody.length,
      chatId: -100,
    );

    await tester.tap(find.text('Update'));
    await tester.pump();
    // Poll: the update pass re-fetches the catalog and re-downloads one pack
    // through real file I/O; a fixed settle budget can expire mid-chain on a
    // slow shared runner.
    for (
      var i = 0;
      i < 300 && source.downloads.length < downloadsBefore + 1;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
    await settleIo(tester, rounds: 8);
    expect(source.downloads.sublist(downloadsBefore), [
      68,
    ], reason: 'only the size-mismatched pack is re-downloaded');
    // The re-downloaded pack's parse is real file I/O too: poll the cached
    // state before asserting the batch is whole again.
    for (var i = 0; i < 300 && !store.allPacksDownloaded; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(store.isEnabled('targeted-vpn'), isTrue);
    expect(store.enabledPackIds, {'targeted-vpn'});
    expect(store.allPacksDownloaded, isTrue);
    expect(KeywordBlocker.shared.packRules, contains('re:vpn'));

    // The refreshed pack's new rules are available once it is enabled.
    await tester.tap(packRow('targeted-gambling'));
    await tester.pump();
    await settleIo(tester, rounds: 4);
    expect(KeywordBlocker.shared.packRules, contains('re:bet'));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('master button is disabled with progress while in flight', (
    tester,
  ) async {
    final gate = Completer<void>();
    source.gates[64] = gate;
    await pumpView(tester);
    expect(source.fetchCalls, 1);

    await tester.tap(find.text('Download'));
    await tester.pump();
    // forceRefresh re-fetches the catalog first, so the first download may
    // begin after a short async gap; poll until it starts.
    for (var i = 0; i < 300 && source.downloads.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(source.downloads, [64]);
    expect(
      find.byType(CircularProgressIndicator),
      findsOneWidget,
      reason: 'the master button shows progress while downloading',
    );
    final row = tester.widget<SettingsRow>(find.byType(SettingsRow));
    expect(row.onTap, isNull, reason: 'the button is disabled in flight');

    // A second tap must not start a second download pass.
    await tester.tap(find.text('Download'), warnIfMissed: false);
    await tester.pump();
    await settleIo(tester, rounds: 4);
    expect(source.downloads, [64]);

    gate.complete();
    // A bounded wait for the batch to finish: on a slow shared CI runner the
    // fixed 60-round settle budget can expire mid-chain (the same file has
    // flaked there twice while passing dozens of local runs). Poll the store
    // until the packs land or the generous budget runs out, then assert.
    for (var i = 0; i < 300 && !store.allPacksDownloaded; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(store.allPacksDownloaded, isTrue);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Update'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a failed download keeps the not-downloaded state and toasts', (
    tester,
  ) async {
    // Every rule document fails to download.
    source.rules.clear();
    await pumpView(tester);

    await tester.tap(find.text('Download'));
    await tester.pump();
    await settleIo(tester);
    expect(store.allPacksDownloaded, isFalse);
    expect(find.text('Download'), findsOneWidget);
    expect(find.text('Update'), findsNothing);
    for (final id in ['targeted-vpn', 'targeted-gambling', 'broad-ads']) {
      expect(packSwitch(tester, id).enabled, isFalse, reason: 'pack $id');
    }
    expect(find.textContaining('download this rule pack'), findsOneWidget);
    // Drain the toast's show/hide animation and its 1.4s visibility timer so
    // no fake timer is left pending at teardown.
    await tester.pump(const Duration(milliseconds: 220));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('master Download forces a live catalog fetch even when packs are '
      'not downloaded (breaks the stale-cache circle)', (tester) async {
    await pumpView(tester);
    final fetchCallsBefore = source.fetchCalls;
    expect(find.text('Download'), findsOneWidget);

    await tester.tap(find.text('Download'));
    await tester.pump();

    // The master download now forces a live catalog fetch regardless of
    // whether packs are already downloaded. Previously forceRefresh was
    // allPacksDownloaded (false here), so a stale-cache user was stuck:
    // downloads hit the stale cache, allPacksDownloaded never turned true,
    // and forceRefresh was never reached.
    var waited = 0;
    while (source.fetchCalls <= fetchCallsBefore && waited < 300) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 10));
      waited++;
    }
    expect(
      source.fetchCalls,
      greaterThan(fetchCallsBefore),
      reason: 'master download must try the live catalog first',
    );

    await tester.pumpWidget(const SizedBox.shrink());
  });
}

/// Scripted channel source with per-message download gates so a test can
/// hold one pack in flight while exercising the button. The catalog and rule
/// bodies are mutable so a test can republish a pack with a new size.
class _FakeSource implements FilterRuleChannelSource {
  _FakeSource(this.packs, this.rules);

  List<FilterRulePack> packs;
  final Map<int, String> rules;
  final List<int> downloads = [];
  final Map<int, Completer<void>> gates = {};
  int fetchCalls = 0;

  bool online = true;

  @override
  Future<FilterRuleCatalog?> fetchCatalog() async {
    fetchCalls++;
    return online ? FilterRuleCatalog(packs: packs) : null;
  }

  @override
  Future<int?> downloadPack({
    required int chatId,
    required int messageId,
    required String destPath,
    void Function(double progress)? onProgress,
  }) async {
    final body = rules[messageId];
    if (body == null) return null;
    downloads.add(messageId);
    final gate = gates[messageId];
    if (gate != null) await gate.future;
    final file = File(destPath);
    await file.parent.create(recursive: true);
    await file.writeAsString(body, flush: true);
    onProgress?.call(1);
    return file.lengthSync();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
