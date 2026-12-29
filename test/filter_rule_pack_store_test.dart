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
  late _FakeSource source;
  late FilterRulePackStore store;
  late Map<int, String> rules;
  late List<FilterRulePack> packs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    // Reset the global sink so each test starts with no manual or pack rules.
    KeywordBlocker.shared.initialize(prefs);
    KeywordBlocker.shared.setPackRules(const []);

    temporary = await Directory.systemTemp.createTemp('filter_rule_store');
    messenger.setMockMethodCallHandler(paths, (call) async => temporary.path);

    const vpnBody = '# targeted-vpn\nre:vpn\nre:airport\n';
    const gamblingBody = '# targeted-gambling\nre:casino\nre:vpn\n';
    rules = {64: vpnBody, 68: gamblingBody};
    packs = [
      const FilterRulePack(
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
      ),
      const FilterRulePack(
        id: 'targeted-gambling',
        name: '黑产赌博类',
        edition: 'targeted',
        risk: '低',
        riskCode: 'low',
        count: 2,
        recommended: true,
        channelMessageId: 68,
        sizeBytes: gamblingBody.length,
        chatId: -100,
      ),
    ];
    source = _FakeSource(packs, rules);
    store = FilterRulePackStore()..debugChannelSource = source;
    store.initialize(prefs);
  });

  tearDown(() async {
    // Dispose cancels the deferred startup sync so it cannot leak into the
    // next test; then let any in-flight real I/O drain.
    store.dispose();
    messenger.setMockMethodCallHandler(paths, null);
    try {
      await temporary.delete(recursive: true);
    } catch (_) {}
  });

  /// The startup sync is deferred past the first frame (a short timer plus
  /// a frame gate). Plain tests never pump a frame, so the gate stays closed
  /// forever and the timer alone decides — exactly the old shape. Tests that
  /// want the device shape drive one frame with [pumpOneFrame].
  Future<void> settleStartup() =>
      Future<void>.delayed(const Duration(milliseconds: 300));

  /// Drives one real scheduler frame (schedule/begin/draw) so the frame gate
  /// in `initialize` opens the way it does on a device.
  Future<void> pumpOneFrame() async {
    final binding = SchedulerBinding.instance;
    binding.scheduleFrame();
    binding.handleBeginFrame(const Duration(milliseconds: 16));
    binding.handleDrawFrame();
    // endOfFrame hangs in a plain test after the first manual frame was
    // consumed (it re-arms scheduleFrame); waiting it out is not needed —
    // the postFrameCallbacks have already run synchronously in
    // handleDrawFrame.
  }

  test('defaults to no enabled packs and no pack rules', () async {
    await settleStartup();
    expect(store.enabledCount, 0);
    expect(store.isEnabled('targeted-vpn'), isFalse);
    expect(KeywordBlocker.shared.packRules, isEmpty);
    expect(KeywordBlocker.shared.hasTextRules, isFalse);
  });

  test('enabling before download is fail-closed and never downloads', () async {
    await store.loadCatalog();
    expect(store.isDownloaded('targeted-vpn'), isFalse);
    expect(await store.setPackEnabled('targeted-vpn', true), isFalse);
    expect(store.isEnabled('targeted-vpn'), isFalse);
    expect(source.downloads, isEmpty);
    expect(KeywordBlocker.shared.packRules, isEmpty);
  });

  test('download-all caches every pack; toggles then hit no network', () async {
    await store.loadCatalog();
    expect(await store.downloadAllPacks(), isTrue);
    expect(source.downloads, containsAll([64, 68]));
    expect(store.isDownloaded('targeted-vpn'), isTrue);
    expect(store.isDownloaded('targeted-gambling'), isTrue);
    expect(store.allPacksDownloaded, isTrue);
    final downloadsAfterDownloadAll = source.downloads.length;

    expect(await store.setPackEnabled('targeted-vpn', true), isTrue);
    expect(store.isEnabled('targeted-vpn'), isTrue);
    expect(
      source.downloads.length,
      downloadsAfterDownloadAll,
      reason: 'a toggle after download must not hit the channel source',
    );
    expect(
      KeywordBlocker.shared.packRules,
      containsAll(['re:vpn', 're:airport']),
    );

    expect(await store.setPackEnabled('targeted-gambling', true), isTrue);
    expect(source.downloads.length, downloadsAfterDownloadAll);
    final union = KeywordBlocker.shared.packRules;
    expect(union, containsAll(['re:vpn', 're:airport', 're:casino']));
    expect(
      union.where((r) => r == 're:vpn').length,
      1,
      reason: 'the shared rule must be deduped across packs',
    );

    expect(await store.setPackEnabled('targeted-vpn', false), isTrue);
    expect(store.isEnabled('targeted-vpn'), isFalse);
    expect(source.downloads.length, downloadsAfterDownloadAll);
    final remaining = KeywordBlocker.shared.packRules;
    expect(remaining, contains('re:casino'));
    expect(remaining, isNot(contains('re:airport')));
  });

  test('the enabled choice persists as the per-category ids', () async {
    await store.loadCatalog();
    await store.downloadAllPacks();
    await store.setPackEnabled('targeted-vpn', true);
    await store.setPackEnabled('targeted-gambling', true);
    expect(prefs.getStringList('filterRulePacks.enabled'), [
      'targeted-gambling',
      'targeted-vpn',
    ], reason: 'the exact per-category ids are persisted, sorted');

    await store.setPackEnabled('targeted-vpn', false);
    expect(prefs.getStringList('filterRulePacks.enabled'), [
      'targeted-gambling',
    ]);
  });

  test('initialize reads stored ids as-is, without any migration', () async {
    await prefs.setStringList('filterRulePacks.enabled', [
      'targeted-vpn',
      'broad-ads',
    ]);
    final restarted = FilterRulePackStore()..debugChannelSource = source;
    restarted.initialize(prefs);
    await settleStartup();

    expect(restarted.enabledPackIds, {'targeted-vpn', 'broad-ads'});
    expect(prefs.getStringList('filterRulePacks.enabled'), [
      'targeted-vpn',
      'broad-ads',
    ], reason: 'initialize must not rewrite the stored choice');
    restarted.dispose();
  });

  test('manual keywords stay separate from pack rules', () async {
    KeywordBlocker.shared.add('manualword');
    await store.loadCatalog();
    await store.downloadAllPacks();
    await store.setPackEnabled('targeted-vpn', true);

    expect(KeywordBlocker.shared.keywords, ['manualword']);
    expect(prefs.getStringList('spamBlockKeywords'), [
      'manualword',
    ], reason: 'pack rules must never be written into the manual keyword pref');
    expect(KeywordBlocker.shared.packRules, contains('re:vpn'));
    expect(KeywordBlocker.shared.packRules, isNot(contains('manualword')));
    expect(KeywordBlocker.shared.matches('a manualword here'), isTrue);
    expect(KeywordBlocker.shared.matches('cheap VPN offer'), isTrue);
    expect(KeywordBlocker.shared.matches('nothing relevant'), isFalse);
  });

  test('initialize defers the cached-file sync past startup', () async {
    await store.loadCatalog();
    await store.downloadAllPacks();
    await store.setPackEnabled('targeted-vpn', true);

    // A fresh process: clear the sink, then initialize from prefs + cache.
    KeywordBlocker.shared.setPackRules(const []);
    final restarted = FilterRulePackStore()..debugChannelSource = source;
    restarted.initialize(prefs);
    expect(
      KeywordBlocker.shared.packRules,
      isEmpty,
      reason: 'initialize must not read/compile on the startup path',
    );
    await pumpOneFrame();
    await settleStartup();
    expect(restarted.isEnabled('targeted-vpn'), isTrue);
    expect(KeywordBlocker.shared.packRules, contains('re:vpn'));
    restarted.dispose();
  });

  test(
    'the startup union does not notify before the first frame has passed',
    () async {
      await store.loadCatalog();
      await store.downloadAllPacks();
      await store.setPackEnabled('targeted-vpn', true);

      // A fresh process: the union's notify fans out to every preview
      // listener at once. It must not land while the first chat-list frame
      // is still pending — only after the frame has completed.
      KeywordBlocker.shared.setPackRules(const []);
      var notified = false;
      void onNotify() => notified = true;
      KeywordBlocker.shared.addListener(onNotify);
      addTearDown(() => KeywordBlocker.shared.removeListener(onNotify));

      final restarted = FilterRulePackStore()..debugChannelSource = source;
      restarted.initialize(prefs);

      // The deferred timer fires (the 200 ms startup delay elapses) while
      // the FIRST FRAME is still pending — the exact overlap a cold start
      // has when the chat list is still painting its first rows. The union
      // must hold until the frame has completed.
      final binding = SchedulerBinding.instance;
      var frameDone = false;
      binding.addPostFrameCallback((_) => frameDone = true);
      binding.scheduleFrame();
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(
        KeywordBlocker.shared.packRules,
        isEmpty,
        reason:
            'the startup timer elapsed but the first frame is still '
            'pending; the union must hold until the frame completes',
      );
      expect(frameDone, isFalse);

      // Completing the frame opens the gate; the owed sync then lands.
      binding.handleBeginFrame(const Duration(milliseconds: 16));
      binding.handleDrawFrame();
      expect(frameDone, isTrue);
      await settleStartup();
      expect(KeywordBlocker.shared.packRules, contains('re:vpn'));
      expect(notified, isTrue);
      restarted.dispose();
    },
  );

  test('initialize re-derives pack rules from cached files', () async {
    await store.loadCatalog();
    await store.downloadAllPacks();
    await store.setPackEnabled('targeted-vpn', true);
    final downloadsBefore = source.downloads.length;

    // A fresh process: clear the sink, then initialize from prefs + cache.
    KeywordBlocker.shared.setPackRules(const []);
    final restarted = FilterRulePackStore()..debugChannelSource = source;
    restarted.initialize(prefs);
    await pumpOneFrame();
    await settleStartup();

    expect(restarted.isEnabled('targeted-vpn'), isTrue);
    expect(restarted.isDownloaded('targeted-vpn'), isTrue);
    expect(KeywordBlocker.shared.packRules, contains('re:vpn'));
    expect(
      source.downloads.length,
      downloadsBefore,
      reason: 'initialize reads the cached file, it does not re-download',
    );
    restarted.dispose();
  });

  test('a truncated pack is never published to the cache', () async {
    source.rules[64] = 're:vpn';
    expect(await store.downloadAllPacks(forceRefresh: true), isFalse);
    expect(store.isDownloaded('targeted-vpn'), isFalse);
    expect(await store.setPackEnabled('targeted-vpn', true), isFalse);
    expect(store.isDownloaded('targeted-gambling'), isTrue);
    expect(KeywordBlocker.shared.packRules, isEmpty);
  });

  test(
    'update re-downloads only size-mismatched packs, enabled set intact',
    () async {
      await store.loadCatalog();
      await store.downloadAllPacks();
      await store.setPackEnabled('targeted-vpn', true);
      await store.setPackEnabled('targeted-gambling', true);
      final downloadsBefore = source.downloads.length;

      // The channel republishes the gambling pack with a new body/size.
      const newGamblingBody =
          '# targeted-gambling\nre:casino\nre:vpn\nre:bet\n';
      source.rules[68] = newGamblingBody;
      source.packs[1] = const FilterRulePack(
        id: 'targeted-gambling',
        name: '黑产赌博类',
        edition: 'targeted',
        risk: '低',
        riskCode: 'low',
        count: 3,
        recommended: true,
        channelMessageId: 68,
        sizeBytes: newGamblingBody.length,
        chatId: -100,
      );

      expect(await store.downloadAllPacks(forceRefresh: true), isTrue);
      expect(source.downloads.sublist(downloadsBefore), [
        68,
      ], reason: 'a pack already current is not re-downloaded');
      expect(store.enabledPackIds, {'targeted-vpn', 'targeted-gambling'});
      expect(store.allPacksDownloaded, isTrue);
      expect(KeywordBlocker.shared.packRules, contains('re:bet'));
    },
  );

  test(
    'a downloaded pack toggles while another pack is still downloading',
    () async {
      await store.loadCatalog();
      final gate = Completer<void>();
      source.gates[68] = gate;
      final downloadAll = store.downloadAllPacks();

      // Wait for the vpn pack (first in the catalog) to land while the
      // gambling pack is held in flight. Poll the STORE, not the fake's
      // request log: the log records the request before the copy/parse
      // completes, and on a slow shared runner that gap is real (this test
      // flaked there exactly that way while passing dozens of local runs).
      var waited = 0;
      while (!store.isDownloaded('targeted-vpn') && waited < 300) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        waited++;
      }
      expect(source.downloads, contains(64));
      expect(store.isDownloaded('targeted-vpn'), isTrue);
      expect(await store.setPackEnabled('targeted-vpn', true), isTrue);
      expect(KeywordBlocker.shared.packRules, contains('re:vpn'));

      gate.complete();
      expect(await downloadAll, isTrue);
      expect(store.allPacksDownloaded, isTrue);
    },
  );

  test('offline falls back to the cached catalog', () async {
    await store.loadCatalog();
    expect(store.packs.length, 2);
    source.online = false;
    final offline = FilterRulePackStore()..debugChannelSource = source;
    await offline.loadCatalog(forceRefresh: true);
    expect(offline.packs.length, 2);
    expect(offline.hasCatalogError, isFalse);
    expect(
      offline.packs.first.riskCode,
      'low',
      reason: 'the cached catalog round-trip must keep the risk code',
    );
    expect(offline.packs.first.risk, '低');
    offline.dispose();
  });

  test('parseRules skips comments and blank lines', () {
    expect(FilterRulePackStore.parseRules('# c\n\nre:a\n// x\nre:b\n'), [
      're:a',
      're:b',
    ]);
  });

  test('the catalog parses risk codes alongside the verbatim risk label', () {
    const body =
        '#filtersv1\n{"packs":['
        '{"id":"targeted-vpn","name":"机场类","edition":"targeted",'
        '"risk":"低","riskCode":"low","count":228,"recommended":true,'
        '"file":70,"size":4096},'
        '{"id":"broad-ads","name":"广告推广类","edition":"broad",'
        '"risk":"中","riskCode":"medium","count":813,"recommended":false,'
        '"file":71,"size":16384}'
        ']}';
    final parsed = FilterRuleChannelSource.parseCatalogBody(body);
    expect(parsed, isNotNull);
    expect(parsed!.packs.length, 2);
    expect(parsed.packs[0].id, 'targeted-vpn');
    expect(parsed.packs[0].riskCode, 'low');
    expect(parsed.packs[0].risk, '低');
    expect(parsed.packs[0].edition, 'targeted');
    expect(parsed.packs[0].isTargeted, isTrue);
    expect(parsed.packs[0].recommended, isTrue);
    expect(parsed.packs[0].count, 228);
    expect(parsed.packs[0].channelMessageId, 70);
    expect(parsed.packs[0].sizeBytes, 4096);
    expect(parsed.packs[1].id, 'broad-ads');
    expect(parsed.packs[1].riskCode, 'medium');
    expect(parsed.packs[1].risk, '中');
    expect(parsed.packs[1].edition, 'broad');
    expect(parsed.packs[1].isTargeted, isFalse);
    expect(parsed.packs[1].recommended, isFalse);
    expect(parsed.packs[1].count, 813);

    // An older catalog without riskCode still parses; risk stays verbatim.
    const legacy =
        '#filtersv1\n{"packs":[{"id":"targeted-vpn","name":"机场类",'
        '"edition":"targeted","risk":"低","count":228,"recommended":true,'
        '"file":70,"size":4096}]}';
    final old = FilterRuleChannelSource.parseCatalogBody(legacy);
    expect(old, isNotNull);
    expect(old!.packs.single.riskCode, isNull);
    expect(old.packs.single.risk, '低');
  });

  test(
    'a transient per-pack failure is retried and the batch still completes',
    () async {
      await store.loadCatalog();
      // The gambling pack fails the first pass (a transient network blip),
      // then lands on the retry round: the batch must report success.
      source.failFirstAttempts.add(68);
      final progressed = <double>[];
      expect(await store.downloadAllPacks(onProgress: progressed.add), isTrue);
      expect(source.downloads, [
        64,
        68,
        68,
      ], reason: 'the failing pack is re-requested once, not just dropped');
      expect(store.allPacksDownloaded, isTrue);
      expect(store.isDownloaded('targeted-gambling'), isTrue);
      expect(progressed, isNotEmpty);
    },
  );

  test('a permanently failing pack is bounded, other packs still succeed, '
      'and the result distinguishes partial from total failure', () async {
    await store.loadCatalog();
    // The gambling pack fails every attempt; vpn downloads fine.
    source.rules.remove(68);
    final result = await store.downloadAllPacks();
    expect(result, isFalse);
    // The surviving pack stays cached and toggleable — no blanket failure
    // that strands the packs that did land.
    expect(store.isDownloaded('targeted-vpn'), isTrue);
    expect(store.isDownloaded('targeted-gambling'), isFalse);
    expect(await store.setPackEnabled('targeted-vpn', true), isTrue);
    expect(KeywordBlocker.shared.packRules, contains('re:vpn'));
    expect(KeywordBlocker.shared.packRules, isNot(contains('re:casino')));
    // Bounded: the failing pack is attempted once in the sweep plus once
    // in the batch retry round — never an unbounded loop.
    expect(source.downloads, [64, 68, 68]);
  });

  test('a pack frozen at full byte progress never fills the ring and the '
      'batch moves on', () async {
    // Regression (report C): a pack whose byte progress hits 1.0 while
    // its copy never lands must not paint a full ring, and must not hold
    // the batch hostage — the next pack still downloads, the batch ends
    // with a partial-failure report, and only a fully cached batch ever
    // reaches overall 1.0.
    await store.loadCatalog();
    source.stuckFullPrefix.add(68);
    final progressed = <double>[];
    final result = await store.downloadAllPacks(onProgress: progressed.add);
    expect(result, isFalse, reason: 'the frozen pack never lands');
    // The batch moved on: the pack after the stuck one still downloaded
    // (and the stuck one was re-requested in the batch retry round).
    expect(source.downloads, [64, 68, 68]);
    expect(store.isDownloaded('targeted-vpn'), isTrue);
    expect(store.isDownloaded('targeted-gambling'), isFalse);
    // The ring never reaches a full circle: the stuck pack's byte
    // progress is capped below a full slice, its pack step reports the
    // (done/total) fraction — never 1.0 — and the final retry-round step
    // reports the cached fraction 1/2.
    expect(
      progressed.where((p) => p >= 1.0),
      isEmpty,
      reason:
          'overall progress must stay below 1.0 while a pack is '
          'frozen and unfetched',
    );
    expect(progressed, isNotEmpty);
    expect(progressed.last, 0.5, reason: 'the final cached fraction');
    expect(store.downloadProgress, isNull, reason: 'cleared after batch');
  });

  test('a recovered retry round fills the ring to exactly 1.0', () async {
    // The complement of the frozen-pack case: when the retry round DOES
    // recover every pack, the ring closes to 1.0 — via the final cached
    // step, never via byte progress alone.
    await store.loadCatalog();
    source.failFirstAttempts.add(64);
    source.failFirstAttempts.add(68);
    final progressed = <double>[];
    expect(await store.downloadAllPacks(onProgress: progressed.add), isTrue);
    expect(store.allPacksDownloaded, isTrue);
    expect(
      progressed.where((p) => p >= 1.0),
      hasLength(1),
      reason: 'exactly one full-circle report — the batch-complete step',
    );
    expect(progressed.last, 1.0);
  });

  group('combined single-file download (#filtersv1 with `combined`)', () {
    Future<SharedPreferences> freshPrefs() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      KeywordBlocker.shared.initialize(prefs);
      KeywordBlocker.shared.setPackRules(const []);
      return prefs;
    }

    Future<({_FakeSource source, FilterRulePackStore store})> combinedStore(
      SharedPreferences prefs, {
      required List<FilterRulePack> packs,
      required Map<int, String> rules,
      required FilterRuleCombined combined,
    }) async {
      final source = _FakeSource(packs, rules, combined: combined);
      final store = FilterRulePackStore()..debugChannelSource = source;
      store.initialize(prefs);
      await store.loadCatalog();
      addTearDown(store.dispose);
      return (source: source, store: store);
    }

    test(
      'combined catalog: ONE download parses all sections, toggles build the union, '
      'restart re-derives from the cached combined file',
      () async {
        const vpnBody = '# 机场类\nre:vpn|airport\n';
        const gamblingBody = '# 黑产赌博类\nre:casino\n';
        const adsBody = '# 广告推广类\nre:shop|deal\n';
        const combinedBody = '$vpnBody$gamblingBody$adsBody';
        final packs = [
          const FilterRulePack(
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
          ),
          const FilterRulePack(
            id: 'targeted-gambling',
            name: '黑产赌博类',
            edition: 'targeted',
            risk: '低',
            riskCode: 'low',
            count: 1,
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
            count: 2,
            recommended: false,
            channelMessageId: 72,
            sizeBytes: adsBody.length,
            chatId: -100,
          ),
        ];
        final prefs = await freshPrefs();
        final (:store, :source) = await combinedStore(
          prefs,
          packs: packs,
          rules: {100: combinedBody},
          combined: FilterRuleCombined(
            file: 100,
            size: utf8.encode(combinedBody).length,
            count: 5,
          ),
        );

        expect(store.combined, isNotNull);
        expect(store.combined!.file, 100);
        expect(store.combinedReady, isFalse);
        for (final id in ['targeted-vpn', 'targeted-gambling', 'broad-ads']) {
          expect(store.isDownloaded(id), isFalse, reason: id);
        }
        expect(source.downloads, isEmpty);

        // ONE download fetches everything (size is verified against the body).
        expect(await store.downloadAllPacks(), isTrue);
        expect(source.downloads, [
          100,
        ], reason: 'one combined document, not 15 separate downloads');
        for (final id in ['targeted-vpn', 'targeted-gambling', 'broad-ads']) {
          expect(store.isDownloaded(id), isTrue, reason: id);
        }
        expect(store.allPacksDownloaded, isTrue);

        // Per-category toggles build the deduped union, no more downloads.
        final downloadsBefore = source.downloads.length;
        expect(await store.setPackEnabled('targeted-vpn', true), isTrue);
        expect(KeywordBlocker.shared.packRules, contains('re:vpn|airport'));
        expect(source.downloads.length, downloadsBefore);

        expect(await store.setPackEnabled('targeted-gambling', true), isTrue);
        expect(await store.setPackEnabled('broad-ads', true), isTrue);
        final union = KeywordBlocker.shared.packRules;
        expect(
          union,
          containsAll(['re:vpn|airport', 're:casino', 're:shop|deal']),
        );

        expect(await store.setPackEnabled('targeted-vpn', false), isTrue);
        expect(
          KeywordBlocker.shared.packRules,
          isNot(contains('re:vpn|airport')),
        );
        expect(
          KeywordBlocker.shared.packRules,
          containsAll(['re:casino', 're:shop|deal']),
        );

        // Persist a choice, restart, rules re-derive from the cached combined file.
        await store.setPackEnabled('targeted-gambling', true);
        await store.setPackEnabled('broad-ads', true);
        expect(prefs.getStringList('filterRulePacks.enabled'), [
          'broad-ads',
          'targeted-gambling',
        ]);

        KeywordBlocker.shared.setPackRules(const []);
        final restarted = FilterRulePackStore()..debugChannelSource = source;
        restarted.initialize(prefs);
        await pumpOneFrame();
        await settleStartup();
        expect(restarted.isEnabled('targeted-gambling'), isTrue);
        expect(restarted.isEnabled('broad-ads'), isTrue);
        expect(restarted.isDownloaded('broad-ads'), isTrue);
        expect(
          KeywordBlocker.shared.packRules,
          containsAll(['re:casino', 're:shop|deal']),
        );
        expect(
          KeywordBlocker.shared.packRules,
          isNot(contains('re:vpn|airport')),
        );
        expect(
          source.downloads.length,
          downloadsBefore,
          reason: 'restart reads the cache, it does not re-download',
        );
        restarted.dispose();
      },
    );

    test(
      'combined catalog: only explicit download fetches rules and toggles stay offline',
      () async {
        const vpnBody = '# 机场类\nre:vpn|airport\n';
        const gamblingBody = '# 黑产赌博类\nre:casino\n';
        const combinedBody = '$vpnBody$gamblingBody';
        final packs = [
          const FilterRulePack(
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
          ),
          const FilterRulePack(
            id: 'targeted-gambling',
            name: '黑产赌博类',
            edition: 'targeted',
            risk: '低',
            riskCode: 'low',
            count: 1,
            recommended: true,
            channelMessageId: 68,
            sizeBytes: gamblingBody.length,
            chatId: -100,
          ),
        ];
        final prefs = await freshPrefs();
        final (:store, :source) = await combinedStore(
          prefs,
          packs: packs,
          rules: {100: combinedBody},
          combined: FilterRuleCombined(
            file: 100,
            size: utf8.encode(combinedBody).length,
            count: 3,
          ),
        );

        expect(source.downloads, isEmpty);
        expect(store.isSwitchEnabled('targeted-vpn'), isFalse);
        expect(await store.setPackEnabled('targeted-vpn', true), isFalse);
        expect(source.downloads, isEmpty);
        expect(store.enabledPackIds, isEmpty);

        expect(await store.downloadAllPacks(), isTrue);
        expect(source.downloads, [100]);
        expect(store.isSwitchEnabled('targeted-vpn'), isTrue);
        expect(store.enabledPackIds, isEmpty);
        expect(KeywordBlocker.shared.packRules, isEmpty);
        expect(await store.setPackEnabled('targeted-vpn', true), isTrue);
        expect(source.downloads, [100]);
        expect(store.isEnabled('targeted-vpn'), isTrue);
        expect(KeywordBlocker.shared.packRules, contains('re:vpn|airport'));

        // Already cached: toggling another category is instant, no new download.
        final before = source.downloads.length;
        expect(await store.setPackEnabled('targeted-gambling', true), isTrue);
        expect(source.downloads.length, before);
        expect(
          KeywordBlocker.shared.packRules,
          containsAll(['re:vpn|airport', 're:casino']),
        );

        // Disabling is always instant.
        expect(await store.setPackEnabled('targeted-vpn', false), isTrue);
        expect(source.downloads.length, before);
        expect(
          KeywordBlocker.shared.packRules,
          isNot(contains('re:vpn|airport')),
        );
      },
    );

    test(
      'combined catalog: a failed combined download is bounded and fails closed',
      () async {
        const vpnBody = '# 机场类\nre:vpn|airport\n';
        final packs = [
          const FilterRulePack(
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
          ),
        ];
        // No rule body for the combined document id: every attempt fails.
        final prefs = await freshPrefs();
        final (:store, :source) = await combinedStore(
          prefs,
          packs: packs,
          rules: {},
          combined: const FilterRuleCombined(file: 100, size: 999, count: 2),
        );

        expect(await store.downloadAllPacks(), isFalse);
        expect(await store.setPackEnabled('targeted-vpn', true), isFalse);
        expect(store.isEnabled('targeted-vpn'), isFalse);
        expect(source.downloads, [
          100,
        ], reason: 'the fake attempts once per call');
        expect(KeywordBlocker.shared.packRules, isEmpty);
      },
    );

    test(
      'combined catalog: parseCombinedBody splits sections by exact pack name',
      () {
        const body = '# 机场类\nre:vpn|airport\n\n# 黑产赌博类\nre:casino\n';
        final sections = FilterRulePackStore.parseCombinedBody(body);
        expect(sections.length, 2);
        expect(sections.keys, containsAll(['机场类', '黑产赌博类']));
        expect(sections['机场类'], ['re:vpn|airport']);
        expect(sections['黑产赌博类'], ['re:casino']);
      },
    );

    test(
      'combined catalog: a size-changed combined file re-downloads on update',
      () async {
        const vpnBody = '# 机场类\nre:vpn|airport\n';
        const combinedV1 = '$vpnBody# 黑产赌博类\nre:casino\n';
        const combinedV2 = '$vpnBody# 黑产赌博类\nre:bet\n';
        final packs = [
          const FilterRulePack(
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
          ),
          const FilterRulePack(
            id: 'targeted-gambling',
            name: '黑产赌博类',
            edition: 'targeted',
            risk: '低',
            riskCode: 'low',
            count: 1,
            recommended: true,
            channelMessageId: 68,
            sizeBytes: vpnBody.length,
            chatId: -100,
          ),
        ];
        final prefs = await freshPrefs();
        final (:store, :source) = await combinedStore(
          prefs,
          packs: packs,
          rules: {100: combinedV1},
          combined: FilterRuleCombined(
            file: 100,
            size: utf8.encode(combinedV1).length,
            count: 3,
          ),
        );
        expect(await store.downloadAllPacks(), isTrue);
        expect(source.downloads, [100]);
        expect(store.allPacksDownloaded, isTrue);

        // The channel republishes the combined document with a new size.
        source.combined = FilterRuleCombined(
          file: 100,
          size: utf8.encode(combinedV2).length,
          count: 2,
        );
        source.rules[100] = combinedV2;
        expect(await store.downloadAllPacks(forceRefresh: true), isTrue);
        expect(source.downloads, [
          100,
          100,
        ], reason: 'the combined file is re-downloaded once its size changed');
        expect(store.allPacksDownloaded, isTrue);

        await store.setPackEnabled('targeted-gambling', true);
        expect(KeywordBlocker.shared.packRules, contains('re:bet'));
        expect(KeywordBlocker.shared.packRules, isNot(contains('re:casino')));
      },
    );
  });

  group('legacy state and the combined catalog (upgrade path)', () {
    Future<SharedPreferences> freshStorePrefs() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      KeywordBlocker.shared.initialize(prefs);
      KeywordBlocker.shared.setPackRules(const []);
      return prefs;
    }

    Future<Directory> legacyCacheDir() async {
      final dir = Directory(
        '${temporary.path}/${FilterRulePackStore.cacheDirectoryName}',
      );
      await dir.create(recursive: true);
      return dir;
    }

    test(
      'a stale per-pack file for a legacy enabled id is not activated without '
      'the combined file',
      () async {
        const vpnBody = '# 机场类\nre:vpn|airport\n';
        final packs = [
          const FilterRulePack(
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
          ),
        ];
        final prefs = await freshStorePrefs();
        // A stale per-pack rule file left over from a previous version sits on
        // disk next to where combined.txt will live. The id is NOT in the v4
        // combined catalog and NOT in the user's saved enabled set.
        final dir = await legacyCacheDir();
        await File(
          '${dir.path}/legacy-pack.txt',
        ).writeAsString('re:legacy-stale\n', flush: true);

        final source = _FakeSource(packs, {
          100: '$vpnBody# 黑产赌博类\nre:casino\n',
        }, combined: const FilterRuleCombined(file: 100, size: 0, count: 2));
        final store = FilterRulePackStore()..debugChannelSource = source;
        store.initialize(prefs);
        await store.loadCatalog();
        await pumpOneFrame();
        await settleStartup();

        // The stale per-pack file must not make the legacy id "downloaded" nor
        // inject its stale rules into KeywordBlocker.
        expect(store.isDownloaded('legacy-pack'), isFalse);
        expect(
          KeywordBlocker.shared.packRules,
          isNot(contains('re:legacy-stale')),
          reason:
              'a stale per-pack file must not inject rules into the blocker',
        );
        // Toggling it on must fail closed: it is not a combined-catalog pack,
        // so no combined download is triggered for it.
        expect(await store.setPackEnabled('legacy-pack', true), isFalse);
        expect(store.isEnabled('legacy-pack'), isFalse);
        expect(
          source.downloads,
          isEmpty,
          reason: 'no combined download for a pack not in the catalog',
        );
        store.dispose();
      },
    );

    test(
      'a legacy enabled id matching a current pack is applied from the combined '
      'cache on restart, without re-downloading',
      () async {
        const vpnBody = '# 机场类\nre:vpn|airport\n';
        const gamblingBody = '# 黑产赌博类\nre:casino\n';
        const combinedBody = '$vpnBody$gamblingBody';
        final packs = [
          const FilterRulePack(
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
          ),
          const FilterRulePack(
            id: 'targeted-gambling',
            name: '黑产赌博类',
            edition: 'targeted',
            risk: '低',
            riskCode: 'low',
            count: 1,
            recommended: true,
            channelMessageId: 68,
            sizeBytes: gamblingBody.length,
            chatId: -100,
          ),
        ];
        final prefs = await freshStorePrefs();
        // The user had this pack enabled in a previous version.
        await prefs.setStringList('filterRulePacks.enabled', ['targeted-vpn']);

        final source = _FakeSource(
          packs,
          {100: combinedBody},
          combined: FilterRuleCombined(
            file: 100,
            size: utf8.encode(combinedBody).length,
            count: 2,
          ),
        );
        final store = FilterRulePackStore()..debugChannelSource = source;
        store.initialize(prefs);
        await store.loadCatalog();
        expect(await store.downloadAllPacks(), isTrue);
        expect(store.isDownloaded('targeted-vpn'), isTrue);
        expect(source.downloads, [100]);

        // Simulate a restart: the persisted enabled id is restored and its
        // rules are re-derived from the cached combined file, no re-download.
        KeywordBlocker.shared.setPackRules(const []);
        final restarted = FilterRulePackStore()..debugChannelSource = source;
        restarted.initialize(prefs);
        await restarted.loadCatalog();
        await settleStartup();
        expect(restarted.isEnabled('targeted-vpn'), isTrue);
        expect(restarted.isDownloaded('targeted-vpn'), isTrue);
        expect(KeywordBlocker.shared.packRules, contains('re:vpn|airport'));
        expect(source.downloads, [
          100,
        ], reason: 'restart re-derives from cache, no re-download');
        restarted.dispose();
        store.dispose();
      },
    );

    test('combined catalog restores combinedReady from on-disk cache when the '
        'channel is unreachable', () async {
      const vpnBody = '# 机场类\nre:vpn|airport\n';
      const gamblingBody = '# 黑产赌博类\nre:casino\n';
      const combinedBody = '$vpnBody$gamblingBody';
      final packs = [
        const FilterRulePack(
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
        ),
        const FilterRulePack(
          id: 'targeted-gambling',
          name: '黑产赌博类',
          edition: 'targeted',
          risk: '低',
          riskCode: 'low',
          count: 1,
          recommended: true,
          channelMessageId: 68,
          sizeBytes: gamblingBody.length,
          chatId: -100,
        ),
      ];
      final prefs = await freshStorePrefs();
      // The user had both packs enabled in a previous version.
      await prefs.setStringList('filterRulePacks.enabled', [
        'targeted-vpn',
        'targeted-gambling',
      ]);
      final source = _FakeSource(
        packs,
        {100: combinedBody},
        combined: FilterRuleCombined(
          file: 100,
          size: utf8.encode(combinedBody).length,
          count: 2,
        ),
      );
      final store = FilterRulePackStore()..debugChannelSource = source;
      store.initialize(prefs);
      await store.loadCatalog();
      expect(await store.downloadAllPacks(), isTrue);
      expect(store.combinedReady, isTrue);
      expect(
        KeywordBlocker.shared.packRules,
        containsAll(['re:vpn|airport', 're:casino']),
      );

      // Channel goes offline; a restart must restore combined state from the
      // on-disk cache (including the persisted enabled union) without
      // reaching the network.
      source.online = false;
      final restarted = FilterRulePackStore()..debugChannelSource = source;
      restarted.initialize(prefs);
      await restarted.loadCatalog(forceRefresh: true);
      await settleStartup();
      expect(restarted.combinedReady, isTrue);
      expect(restarted.isDownloaded('targeted-vpn'), isTrue);
      expect(restarted.isDownloaded('targeted-gambling'), isTrue);
      expect(source.downloads, [100], reason: 'no re-download from cache');
      expect(
        KeywordBlocker.shared.packRules,
        containsAll(['re:vpn|airport', 're:casino']),
      );
      restarted.dispose();
      store.dispose();
    });

    test('combined byte-size mismatch fails closed and does not cache a partial '
        'combined file', () async {
      const vpnBody = '# 机场类\nre:vpn|airport\n';
      final packs = [
        const FilterRulePack(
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
        ),
      ];
      final prefs = await freshStorePrefs();
      // combined.size (9999) does not match the actual body length.
      final source = _FakeSource(packs, {
        100: vpnBody,
      }, combined: const FilterRuleCombined(file: 100, size: 9999, count: 2));
      final store = FilterRulePackStore()..debugChannelSource = source;
      store.initialize(prefs);
      await store.loadCatalog();

      expect(await store.downloadAllPacks(), isFalse);
      expect(await store.setPackEnabled('targeted-vpn', true), isFalse);
      expect(store.isEnabled('targeted-vpn'), isFalse);
      expect(store.combinedReady, isFalse);

      final combinedFile = File(
        '${temporary.path}/${FilterRulePackStore.cacheDirectoryName}/combined.txt',
      );
      expect(await combinedFile.exists(), isFalse);
      store.dispose();
    });

    test(
      'parseCombinedBody tolerates CRLF line endings and trailing whitespace',
      () {
        const body =
            '# 机场类\r\nre:vpn|airport  \r\n\r\n# 黑产赌博类 \r\nre:casino\r\n';
        final sections = FilterRulePackStore.parseCombinedBody(body);
        expect(sections.length, 2);
        expect(sections['机场类'], ['re:vpn|airport']);
        expect(sections['黑产赌博类'], ['re:casino']);
      },
    );
  });
  group('master download: live catalog first (forceRefresh)', () {
    Future<SharedPreferences> freshStorePrefs() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      KeywordBlocker.shared.initialize(prefs);
      KeywordBlocker.shared.setPackRules(const []);
      return prefs;
    }

    Future<void> writeStaleCache(
      Directory cacheDir,
      List<FilterRulePack> packs, {
      FilterRuleCombined? combined,
    }) async {
      await cacheDir.create(recursive: true);
      await File('${cacheDir.path}/catalog.json').writeAsString(
        jsonEncode({
          'chat_id': packs.first.chatId,
          'packs': [for (final p in packs) p.toCatalogJson()],
          if (combined != null) 'combined': combined.toJson(),
        }),
        flush: true,
      );
    }

    test('downloadAllPacks forceRefresh fetches the live combined catalog over a '
        'stale cached catalog, breaking the stale-cache circle', () async {
      // ASCII bodies so String.length == byte length (sizeBytes is a byte count).
      const vpnBody = '# vpn\nre:vpn|airport\n';
      const gamblingBody = '# gambling\nre:casino\n';
      // Combined document: section headers must match the catalog pack names.
      const combinedBody = '# 机场类\nre:vpn|airport\n\n# 黑产赌博类\nre:casino\n';
      final packs = [
        const FilterRulePack(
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
        ),
        const FilterRulePack(
          id: 'targeted-gambling',
          name: '黑产赌博类',
          edition: 'targeted',
          risk: '低',
          riskCode: 'low',
          count: 1,
          recommended: true,
          channelMessageId: 68,
          sizeBytes: gamblingBody.length,
          chatId: -100,
        ),
      ];
      final prefs = await freshStorePrefs();
      final source = _FakeSource(packs, {});
      final store = FilterRulePackStore()..debugChannelSource = source;
      store.initialize(prefs);

      // Stale pre-v4 cache on disk: packs only, no combined.
      final cacheDir = Directory(
        '${temporary.path}/${FilterRulePackStore.cacheDirectoryName}',
      );
      await writeStaleCache(cacheDir, packs);

      // Page-load is cache-first: stale catalog adopted, no combined.
      await store.loadCatalog();
      expect(store.combined, isNull);
      expect(store.packs.length, 2);

      // Live v4 catalog with combined.
      source.combined = const FilterRuleCombined(file: 100, size: 0, count: 2);
      source.rules[100] = combinedBody;

      // forceRefresh must reach the live catalog even though _catalogLoaded
      // is already true from the stale cache, then download combined.
      expect(await store.downloadAllPacks(forceRefresh: true), isTrue);
      expect(
        source.downloads,
        contains(100),
        reason: 'live catalog fetched and combined document downloaded',
      );
      expect(store.combined, isNotNull);
      expect(store.combinedReady, isTrue);
      for (final id in ['targeted-vpn', 'targeted-gambling']) {
        expect(store.isDownloaded(id), isTrue, reason: id);
      }
      expect(store.allPacksDownloaded, isTrue);
      store.dispose();
    });

    test(
      'loadCatalog forceRefresh falls back to the cached catalog when the '
      'channel is unreachable, and the legacy per-pack path still works',
      () async {
        // ASCII body so String.length == byte length (sizeBytes is a byte count).
        const vpnBody = '# vpn\nre:vpn\n';
        final packs = [
          const FilterRulePack(
            id: 'targeted-vpn',
            name: '机场类',
            edition: 'targeted',
            risk: '低',
            riskCode: 'low',
            count: 1,
            recommended: true,
            channelMessageId: 64,
            sizeBytes: vpnBody.length,
            chatId: -100,
          ),
        ];
        final prefs = await freshStorePrefs();
        final source = _FakeSource(packs, {64: vpnBody})..online = false;
        final store = FilterRulePackStore()..debugChannelSource = source;
        store.initialize(prefs);

        // Stale legacy per-pack cache: catalog + rule file already on disk.
        final cacheDir = Directory(
          '${temporary.path}/${FilterRulePackStore.cacheDirectoryName}',
        );
        await writeStaleCache(cacheDir, packs);
        await File(
          '${cacheDir.path}/targeted-vpn.txt',
        ).writeAsString(vpnBody, flush: true);

        // Unreachable channel + forceRefresh -> falls back to cache, no error.
        await store.loadCatalog(forceRefresh: true);
        expect(store.hasCatalogError, isFalse);
        expect(store.combined, isNull);
        expect(store.packs.single.id, 'targeted-vpn');
        expect(store.isDownloaded('targeted-vpn'), isTrue);

        // Legacy per-pack path works offline: file already cached, no channel hit.
        expect(await store.downloadAllPacks(), isTrue);
        expect(
          source.downloads,
          isEmpty,
          reason: 'no channel download; rule file already cached',
        );
        expect(store.allPacksDownloaded, isTrue);
        store.dispose();
      },
    );
  });
}

/// Scripted channel source: serves a fixed catalog and rule documents from an
/// in-memory map, recording every download by message id. The catalog and
/// rule bodies are mutable so a test can republish a pack with a new size.
class _FakeSource implements FilterRuleChannelSource {
  _FakeSource(this.packs, this.rules, {this.combined});

  List<FilterRulePack> packs;
  final Map<int, String> rules;
  final List<int> downloads = [];
  final Map<int, Completer<void>> gates = {};

  /// Message ids that fail exactly the first download attempt (transient
  /// network blip): the retry round must recover them.
  final Set<int> failFirstAttempts = {};
  final Map<int, int> attempts = {};

  /// Message ids that freeze at full byte progress without ever landing a
  /// file (the stuck shape from report C): every poll reports prefix ==
  /// total, the pack never completes.
  final Set<int> stuckFullPrefix = {};

  /// The optional combined-file descriptor the fake catalog publishes.
  FilterRuleCombined? combined;
  bool online = true;

  @override
  Future<FilterRuleCatalog?> fetchCatalog() async =>
      online ? FilterRuleCatalog(packs: packs, combined: combined) : null;

  @override
  Future<int?> downloadPack({
    required int chatId,
    required int messageId,
    required String destPath,
    void Function(double progress)? onProgress,
  }) async {
    final body = rules[messageId];
    // A missing body is a permanent failure (the fake answers null for
    // every attempt), but the ATTEMPT is still recorded below — real TDLib
    // sees the request even when it answers an error.
    final attempt = (attempts[messageId] ?? 0) + 1;
    attempts[messageId] = attempt;
    // Record EVERY attempt — even the failing one — the way real TDLib sees
    // the requests, so a bounded-retry assertion counts real round trips.
    downloads.add(messageId);
    if (body == null) return null;
    if (failFirstAttempts.contains(messageId) && attempt == 1) return null;
    if (stuckFullPrefix.contains(messageId)) {
      // The stuck shape: byte progress reports full forever, but the copy
      // never lands and the attempt (correctly) fails.
      onProgress?.call(0.98);
      return null;
    }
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
