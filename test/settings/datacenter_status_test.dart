//
//  datacenter_status_test.dart
//
//  数据中心状态: the latency probe reports the median connect sample, falls
//  back to IPv6 only when every IPv4 sample fails, and the controller keeps a
//  two-minute cache that a row tap (or the header refresh) forces past. The
//  page draws one coloured status line per datacenter and re-checks on tap.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/components/app_icons.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/platform/datacenter_latency.dart';
import 'package:mithka/settings/datacenter_status_view.dart';
import 'package:mithka/settings/network_proxy/proxy_status.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/l10n_fixtures.dart';

/// A probe that records every dial and answers from a per-address script.
/// A null answer is an unreachable address; [gate] holds every call open so
/// a test can observe the checking state mid-flight.
class RecordingProbe {
  final List<String> calls = [];
  final Map<String, int?> latency = {};
  Completer<void>? gate;

  Future<int?> call(String address, int port) async {
    calls.add(address);
    final pending = gate;
    if (pending != null) await pending.future;
    return latency.containsKey(address) ? latency[address] : 40;
  }

  int callsTo(String address) => calls.where((a) => a == address).length;
}

class FakeClock {
  DateTime now = DateTime(2026, 12, 9, 12);
  DateTime call() => now;
  void advance(Duration by) => now = now.add(by);
}

void main() {
  setUpAll(() => L10nFixtures.load().install());

  group('latency tester', () {
    test('reports the median of the connect samples', () async {
      final probe = RecordingProbe();
      final dc = kTelegramDatacenters.first;
      var i = 0;
      final samples = [120, 40, 80];
      final tester = DatacenterLatencyTester(
        probe: (address, port) async {
          probe.calls.add(address);
          return samples[i++];
        },
      );
      final result = await tester.ping(dc);
      expect(result.available, isTrue);
      expect(result.latencyMs, 80);
      expect(probe.calls, [dc.ipv4, dc.ipv4, dc.ipv4]);
    });

    test('falls back to IPv6 only when every IPv4 sample fails', () async {
      final probe = RecordingProbe();
      final dc = kTelegramDatacenters[1];
      probe.latency[dc.ipv4] = null;
      probe.latency[dc.ipv6] = 30;
      final tester = DatacenterLatencyTester(probe: probe.call);
      final result = await tester.ping(dc);
      expect(result.latencyMs, 30);
      expect(probe.callsTo(dc.ipv4), DatacenterLatencyTester.sampleCount);
      expect(probe.callsTo(dc.ipv6), DatacenterLatencyTester.sampleCount);
    });

    test('a partial sample set still reports a reading', () async {
      final dc = kTelegramDatacenters[2];
      var i = 0;
      final samples = <int?>[null, 55, null];
      final tester = DatacenterLatencyTester(
        probe: (address, port) async => samples[i++],
      );
      final result = await tester.ping(dc);
      expect(result.latencyMs, 55);
    });

    test('unreachable on both families reads unavailable', () async {
      final probe = RecordingProbe();
      final dc = kTelegramDatacenters[3];
      probe.latency[dc.ipv4] = null;
      probe.latency[dc.ipv6] = null;
      final tester = DatacenterLatencyTester(probe: probe.call);
      final result = await tester.ping(dc);
      expect(result.available, isFalse);
      expect(result.latencyMs, isNull);
    });

    test('a second or more of connect time reads slow', () async {
      final probe = RecordingProbe();
      final dc = kTelegramDatacenters[4];
      probe.latency[dc.ipv4] = 1500;
      final tester = DatacenterLatencyTester(probe: probe.call);
      final result = await tester.ping(dc);
      expect(result.available, isTrue);
      expect(result.slow, isTrue);
      expect(
        DatacenterLatencyTester(
          probe: (a, p) async => 999,
        ).ping(dc).then((r) => r.slow),
        completion(isFalse),
      );
    });
  });

  group('status controller', () {
    test('checks every datacenter once and caches the reading', () async {
      final probe = RecordingProbe();
      final clock = FakeClock();
      final controller = DatacenterStatusController(
        tester: DatacenterLatencyTester(probe: probe.call),
        clock: clock.call,
      );
      addTearDown(controller.dispose);
      var notifications = 0;
      controller.addListener(() => notifications++);

      await controller.checkAll();
      expect(probe.calls.length, 5 * DatacenterLatencyTester.sampleCount);
      for (final dc in kTelegramDatacenters) {
        final status = controller.statusOf(dc.id);
        expect(status.checking, isFalse);
        expect(status.result!.latencyMs, 40);
        expect(status.checkedAt, clock.now);
      }
      expect(notifications, greaterThanOrEqualTo(10));

      // Within the cache window nothing is re-dialed.
      await controller.checkAll();
      expect(probe.calls.length, 5 * DatacenterLatencyTester.sampleCount);

      // Force bypasses the cache for every row.
      await controller.checkAll(force: true);
      expect(probe.calls.length, 10 * DatacenterLatencyTester.sampleCount);

      // A single row can be forced on its own.
      await controller.check(2, force: true);
      expect(probe.calls.length, 11 * DatacenterLatencyTester.sampleCount);

      // Past the window the automatic check runs again.
      clock.advance(
        DatacenterStatusController.cacheWindow + const Duration(seconds: 1),
      );
      await controller.checkAll();
      expect(probe.calls.length, 16 * DatacenterLatencyTester.sampleCount);
    });

    test('a check in flight is visible and not duplicated', () async {
      final probe = RecordingProbe();
      final gate = Completer<void>();
      probe.gate = gate;
      final controller = DatacenterStatusController(
        tester: DatacenterLatencyTester(probe: probe.call),
      );
      addTearDown(controller.dispose);

      final running = controller.checkAll();
      await Future<void>.delayed(Duration.zero);
      for (final dc in kTelegramDatacenters) {
        expect(controller.statusOf(dc.id).checking, isTrue);
      }
      // A second tap while the first check is open adds no dial. Samples run
      // sequentially, so exactly one dial per datacenter is open right now.
      await controller.check(1, force: true);
      expect(probe.callsTo(kTelegramDatacenters.first.ipv4), 1);

      gate.complete();
      await running;
      expect(probe.calls.length, 5 * DatacenterLatencyTester.sampleCount);
      for (final dc in kTelegramDatacenters) {
        expect(controller.statusOf(dc.id).checking, isFalse);
        expect(controller.statusOf(dc.id).result!.available, isTrue);
      }
    });
  });

  group('status page', () {
    /// A proxy status the test drives itself, so the page never reads the
    /// process-wide singleton (which would query a client that is not there).
    ProxyStatusController proxyController({required bool enabled}) {
      final controller = ProxyStatusController.forTesting(
        queryForSlot: (request, slot) async {
          if (request['@type'] == 'getProxies') {
            return {
              '@type': 'proxies',
              'proxies': [
                if (enabled)
                  {
                    '@type': 'addedProxy',
                    'is_enabled': true,
                    'proxy': {
                      '@type': 'proxy',
                      'server': '127.0.0.1',
                      'port': 1080,
                    },
                  },
              ],
            };
          }
          return {
            '@type': 'connectionState',
            'state': {'@type': 'connectionStateReady'},
          };
        },
        activeSlot: () => 0,
      );
      addTearDown(controller.dispose);
      return controller;
    }

    Future<void> pumpView(
      WidgetTester tester,
      DatacenterStatusController controller, {
      ProxyStatusController? proxyStatus,
    }) async {
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      addTearDown(theme.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider<ThemeController>.value(
          value: theme,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            theme: ThemeData(extensions: [AppColors.light]),
            home: DatacenterStatusView(
              controller: controller,
              proxyStatus: proxyStatus ?? proxyController(enabled: false),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
    }

    testWidgets('names every datacenter and reports the reading', (
      tester,
    ) async {
      final probe = RecordingProbe();
      final gate = Completer<void>();
      probe.gate = gate;
      final controller = DatacenterStatusController(
        tester: DatacenterLatencyTester(probe: probe.call),
      );
      addTearDown(controller.dispose);
      await pumpView(tester, controller);

      // While the probes are open every row reads checking.
      expect(find.text('检测中'), findsNWidgets(5));
      gate.complete();
      await tester.pumpAndSettle();

      expect(find.text('DC1 · Pluto · 迈阿密'), findsOneWidget);
      expect(find.text('DC2 · Venus · 阿姆斯特丹'), findsOneWidget);
      expect(find.text('DC3 · Aurora · 迈阿密'), findsOneWidget);
      expect(find.text('DC4 · Vesta · 阿姆斯特丹'), findsOneWidget);
      expect(find.text('DC5 · Flora · 新加坡'), findsOneWidget);
      expect(find.text('可用 · 40 ms'), findsNWidgets(5));
      final reading = tester.widget<Text>(find.text('可用 · 40 ms').first);
      expect(reading.style!.color, AppTheme.cloverGreen);
      expect(find.text('数据中心说明'), findsOneWidget);
    });

    testWidgets('tapping a row forces a fresh check of that datacenter', (
      tester,
    ) async {
      final probe = RecordingProbe();
      final controller = DatacenterStatusController(
        tester: DatacenterLatencyTester(probe: probe.call),
      );
      addTearDown(controller.dispose);
      await pumpView(tester, controller);
      await tester.pump();
      final dc = kTelegramDatacenters[1];
      expect(probe.callsTo(dc.ipv4), DatacenterLatencyTester.sampleCount);

      await tester.tap(find.byKey(const ValueKey('datacenter-status-2')));
      await tester.pump();
      expect(probe.callsTo(dc.ipv4), 2 * DatacenterLatencyTester.sampleCount);
      // The other rows keep their cached readings.
      expect(
        probe.callsTo(kTelegramDatacenters.first.ipv4),
        DatacenterLatencyTester.sampleCount,
      );
    });

    testWidgets(
      'unreachable and slow rows read red, the header refreshes all',
      (tester) async {
        final probe = RecordingProbe();
        final dead = kTelegramDatacenters.first;
        final slow = kTelegramDatacenters[2];
        probe.latency[dead.ipv4] = null;
        probe.latency[dead.ipv6] = null;
        probe.latency[slow.ipv4] = 1500;
        final controller = DatacenterStatusController(
          tester: DatacenterLatencyTester(probe: probe.call),
        );
        addTearDown(controller.dispose);
        await pumpView(tester, controller);
        await tester.pump();

        expect(find.text('不可用'), findsOneWidget);
        expect(find.text('延迟较高 · 1500 ms'), findsOneWidget);
        final deadLabel = tester.widget<Text>(find.text('不可用'));
        expect(deadLabel.style!.color, AppTheme.tagRed);
        final slowLabel = tester.widget<Text>(find.text('延迟较高 · 1500 ms'));
        expect(slowLabel.style!.color, AppTheme.tagRed);

        // The header action forces every row past the cache.
        final refresh = find.byWidgetPredicate(
          (w) => w is AppIcon && w.icon == HeroAppIcons.arrowsRotate,
        );
        expect(refresh, findsOneWidget);
        await tester.tap(refresh);
        await tester.pump();
        // Two rounds: the dead datacenter dials both families (6 samples), the
        // other four answer on IPv4 alone (3 each).
        expect(
          probe.calls.length,
          2 *
              (4 * DatacenterLatencyTester.sampleCount +
                  2 * DatacenterLatencyTester.sampleCount),
        );
      },
    );

    testWidgets('an enabled proxy pauses the direct probe', (tester) async {
      // The probe dials the production DC addresses directly, around the
      // proxy a reader may depend on. While one is enabled the page must not
      // send those handshakes, and it says so.
      final probe = RecordingProbe();
      final controller = DatacenterStatusController(
        tester: DatacenterLatencyTester(probe: probe.call),
      );
      addTearDown(controller.dispose);
      await pumpView(
        tester,
        controller,
        proxyStatus: proxyController(enabled: true),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        probe.calls,
        isEmpty,
        reason: 'no direct handshake around an enabled proxy',
      );
      expect(find.text('探针直接连接数据中心，不经过代理。'), findsOneWidget);
      expect(find.text('代理已开启，直连探针已暂停。关闭代理后即可测量延迟。'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) => w is AppIcon && w.icon == HeroAppIcons.arrowsRotate,
        ),
        findsNothing,
        reason: 'the header refresh is paused with the probe',
      );
      await tester.tap(find.byKey(const ValueKey('datacenter-status-2')));
      await tester.pump();
      expect(probe.calls, isEmpty, reason: 'a row tap does not dial either');
    });

    testWidgets('turning the proxy off resumes the probe', (tester) async {
      final probe = RecordingProbe();
      final controller = DatacenterStatusController(
        tester: DatacenterLatencyTester(probe: probe.call),
      );
      addTearDown(controller.dispose);
      var enabled = true;
      final proxy = ProxyStatusController.forTesting(
        queryForSlot: (request, slot) async {
          if (request['@type'] == 'getProxies') {
            return {
              '@type': 'proxies',
              'proxies': [
                if (enabled)
                  {
                    '@type': 'addedProxy',
                    'is_enabled': true,
                    'proxy': {
                      '@type': 'proxy',
                      'server': '127.0.0.1',
                      'port': 1080,
                    },
                  },
              ],
            };
          }
          return {
            '@type': 'connectionState',
            'state': {'@type': 'connectionStateReady'},
          };
        },
        activeSlot: () => 0,
      );
      addTearDown(proxy.dispose);
      await pumpView(tester, controller, proxyStatus: proxy);
      await tester.pump(const Duration(milliseconds: 100));
      expect(probe.calls, isEmpty);

      enabled = false;
      await proxy.refresh();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        probe.calls.length,
        5 * DatacenterLatencyTester.sampleCount,
        reason: 'with the proxy off the direct probe measures again',
      );
      expect(find.text('代理已开启，直连探针已暂停。关闭代理后即可测量延迟。'), findsNothing);
    });

    testWidgets('a failed first proxy reading keeps the probe closed', (
      tester,
    ) async {
      // An unknown proxy state is not "off": a TDLib error on the first
      // getProxies must not start 15 direct handshakes, and the refresh/row
      // controls stay disabled until a successful reading lands.
      final probe = RecordingProbe();
      final controller = DatacenterStatusController(
        tester: DatacenterLatencyTester(probe: probe.call),
      );
      addTearDown(controller.dispose);
      var readable = false;
      final proxy = ProxyStatusController.forTesting(
        queryForSlot: (request, slot) async {
          if (!readable) throw StateError('TDLib is not ready');
          if (request['@type'] == 'getProxies') {
            return {'@type': 'proxies', 'proxies': []};
          }
          return {
            '@type': 'connectionState',
            'state': {'@type': 'connectionStateReady'},
          };
        },
        activeSlot: () => 0,
      );
      addTearDown(proxy.dispose);
      await pumpView(tester, controller, proxyStatus: proxy);
      await tester.pump(const Duration(milliseconds: 100));

      expect(probe.calls, isEmpty, reason: 'unknown is not disabled');
      expect(
        find.byWidgetPredicate(
          (w) => w is AppIcon && w.icon == HeroAppIcons.arrowsRotate,
        ),
        findsNothing,
        reason: 'the header refresh waits for a reading too',
      );
      await tester.tap(find.byKey(const ValueKey('datacenter-status-2')));
      await tester.pump();
      expect(probe.calls, isEmpty, reason: 'a row tap cannot dial either');

      // Once the reading succeeds with no proxy, the probe measures.
      readable = true;
      await proxy.refresh();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(probe.calls.length, 5 * DatacenterLatencyTester.sampleCount);
    });

    testWidgets(
      'a cached off reading then a failed refresh keeps the probe closed',
      (tester) async {
        // A successful "no proxy" reading opens the gate, but a later FAILED
        // refresh must close it again: the cached "off" is a display value,
        // not permission to keep dialing direct handshakes around a proxy
        // whose current state is unknown.
        final probe = RecordingProbe();
        final controller = DatacenterStatusController(
          tester: DatacenterLatencyTester(probe: probe.call),
        );
        addTearDown(controller.dispose);
        var readable = true;
        final proxy = ProxyStatusController.forTesting(
          queryForSlot: (request, slot) async {
            if (!readable) throw StateError('TDLib is not ready');
            if (request['@type'] == 'getProxies') {
              return {'@type': 'proxies', 'proxies': []};
            }
            return {
              '@type': 'connectionState',
              'state': {'@type': 'connectionStateReady'},
            };
          },
          activeSlot: () => 0,
        );
        addTearDown(proxy.dispose);
        await pumpView(tester, controller, proxyStatus: proxy);
        await tester.pump(const Duration(milliseconds: 100));
        expect(probe.calls.length, 5 * DatacenterLatencyTester.sampleCount);

        // The next read fails: the stale "off" must not keep the gate open.
        readable = false;
        await proxy.refresh();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          probe.calls.length,
          5 * DatacenterLatencyTester.sampleCount,
          reason: 'a failed refresh adds no direct handshake',
        );
        expect(
          find.byWidgetPredicate(
            (w) => w is AppIcon && w.icon == HeroAppIcons.arrowsRotate,
          ),
          findsNothing,
          reason: 'the header refresh closes with the probe permission',
        );
        await tester.tap(find.byKey(const ValueKey('datacenter-status-2')));
        await tester.pump();
        expect(
          probe.calls.length,
          5 * DatacenterLatencyTester.sampleCount,
          reason: 'a row tap cannot dial on the stale cached reading',
        );

        // A successful read reopens the gate and the probe measures again.
        readable = true;
        await proxy.refresh();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        final refresh = find.byWidgetPredicate(
          (w) => w is AppIcon && w.icon == HeroAppIcons.arrowsRotate,
        );
        expect(refresh, findsOneWidget);
        await tester.tap(refresh);
        await tester.pump();
        expect(
          probe.calls.length,
          10 * DatacenterLatencyTester.sampleCount,
          reason: 'recovery reopens the gate and a forced check measures',
        );
      },
    );

    testWidgets(
      'a superseded page read does not open the probe on the cached off',
      (tester) async {
        // Two refreshes overlap on one controller: the page's initState read
        // is held, a newer refresh starts, then the page's read FAILS while
        // the newer one is still pending. The superseded failure must not
        // resume the page onto the cached known-"off" snapshot and dial 15
        // direct handshakes before the newer reading lands.
        final probe = RecordingProbe();
        final controller = DatacenterStatusController(
          tester: DatacenterLatencyTester(probe: probe.call),
        );
        addTearDown(controller.dispose);
        var phase = 0;
        final pageRead = Completer<Map<String, dynamic>>();
        final newerRead = Completer<Map<String, dynamic>>();
        addTearDown(() {
          // No held read may leak past the test.
          if (!pageRead.isCompleted) {
            pageRead.complete({'@type': 'proxies', 'proxies': []});
          }
          if (!newerRead.isCompleted) {
            newerRead.complete({'@type': 'proxies', 'proxies': []});
          }
        });
        final proxy = ProxyStatusController.forTesting(
          queryForSlot: (request, slot) {
            if (request['@type'] == 'getProxies') {
              return switch (phase) {
                1 => pageRead.future,
                2 => newerRead.future,
                _ => Future.value({'@type': 'proxies', 'proxies': []}),
              };
            }
            return Future.value({
              '@type': 'connectionState',
              'state': {'@type': 'connectionStateReady'},
            });
          },
          activeSlot: () => 0,
        );
        addTearDown(proxy.dispose);

        // Seed a successful empty reading: the display cache knows "off".
        await proxy.refresh();

        phase = 1;
        await pumpView(tester, controller, proxyStatus: proxy);
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          probe.calls,
          isEmpty,
          reason: 'the pending page read has not landed yet',
        );

        phase = 2;
        final newer = proxy.refresh();
        await tester.pump();

        // The leak window: the page's held read fails while the newer
        // response is still open. The cached "off" is not a fresh reading.
        pageRead.completeError(StateError('TDLib read failed'));
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          probe.calls,
          isEmpty,
          reason: 'a superseded failed read must not open the gate',
        );

        // The newer reading lands with an enabled proxy: the gate stays
        // closed and the page shows the pause banner.
        newerRead.complete({
          '@type': 'proxies',
          'proxies': [
            {
              '@type': 'addedProxy',
              'is_enabled': true,
              'proxy': {'@type': 'proxy', 'server': '127.0.0.1', 'port': 1080},
            },
          ],
        });
        await newer;
        await tester.pump(const Duration(milliseconds: 100));
        expect(probe.calls, isEmpty);
        expect(find.text('代理已开启，直连探针已暂停。关闭代理后即可测量延迟。'), findsOneWidget);
      },
    );

    testWidgets(
      'a superseded page read resumes when the newer read lands a successful empty list',
      (tester) async {
        // The page's initState read is superseded by a newer refresh, so it
        // returns false and the page waits for the controller's listener.
        // The newer read lands a SUCCESSFUL EMPTY list whose snapshot equals
        // the cached "off": the controller must still notify, or the page
        // never opens its probe gate and stays stuck at zero probes.
        final probe = RecordingProbe();
        final controller = DatacenterStatusController(
          tester: DatacenterLatencyTester(probe: probe.call),
        );
        addTearDown(controller.dispose);
        var phase = 0;
        final pageRead = Completer<Map<String, dynamic>>();
        final newerRead = Completer<Map<String, dynamic>>();
        addTearDown(() {
          // No held read may leak past the test.
          if (!pageRead.isCompleted) {
            pageRead.complete({'@type': 'proxies', 'proxies': []});
          }
          if (!newerRead.isCompleted) {
            newerRead.complete({'@type': 'proxies', 'proxies': []});
          }
        });
        final proxy = ProxyStatusController.forTesting(
          queryForSlot: (request, slot) {
            if (request['@type'] == 'getProxies') {
              return switch (phase) {
                1 => pageRead.future,
                2 => newerRead.future,
                _ => Future.value({'@type': 'proxies', 'proxies': []}),
              };
            }
            return Future.value({
              '@type': 'connectionState',
              'state': {'@type': 'connectionStateReady'},
            });
          },
          activeSlot: () => 0,
        );
        addTearDown(proxy.dispose);

        // Seed a successful empty reading: the display cache knows "off".
        await proxy.refresh();

        phase = 1;
        await pumpView(tester, controller, proxyStatus: proxy);
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          probe.calls,
          isEmpty,
          reason: 'the pending page read has not landed yet',
        );

        phase = 2;
        final newer = proxy.refresh();
        await tester.pump();

        // The page's held read resolves superseded: it returns false and
        // the page waits for the controller's listener instead.
        pageRead.complete({'@type': 'proxies', 'proxies': []});
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          probe.calls,
          isEmpty,
          reason: 'the newer read is still pending, so the gate stays closed',
        );

        // The newer read lands a successful empty list — the same display
        // value as the cache. The notification must still fire.
        newerRead.complete({'@type': 'proxies', 'proxies': []});
        await newer;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          probe.calls.length,
          5 * DatacenterLatencyTester.sampleCount,
          reason:
              'a successful current read opens the gate even when unchanged',
        );
        expect(
          find.byWidgetPredicate(
            (w) => w is AppIcon && w.icon == HeroAppIcons.arrowsRotate,
          ),
          findsOneWidget,
          reason: 'the header refresh appears with the probe permission',
        );
      },
    );

    testWidgets('enabling the proxy mid-batch stops further samples', (
      tester,
    ) async {
      // Hold the first sample of every datacenter open, enable the proxy,
      // then let the held samples finish: the batch must not start its
      // remaining direct attempts after the page already shows the pause.
      final probe = RecordingProbe();
      final gate = Completer<void>();
      probe.gate = gate;
      final controller = DatacenterStatusController(
        tester: DatacenterLatencyTester(probe: probe.call),
      );
      addTearDown(controller.dispose);
      var enabled = false;
      final proxy = ProxyStatusController.forTesting(
        queryForSlot: (request, slot) async {
          if (request['@type'] == 'getProxies') {
            return {
              '@type': 'proxies',
              'proxies': [
                if (enabled)
                  {
                    '@type': 'addedProxy',
                    'is_enabled': true,
                    'proxy': {
                      '@type': 'proxy',
                      'server': '127.0.0.1',
                      'port': 1080,
                    },
                  },
              ],
            };
          }
          return {
            '@type': 'connectionState',
            'state': {'@type': 'connectionStateReady'},
          };
        },
        activeSlot: () => 0,
      );
      addTearDown(proxy.dispose);
      await pumpView(tester, controller, proxyStatus: proxy);
      await tester.pump(const Duration(milliseconds: 100));
      expect(probe.calls.length, 5, reason: 'one open dial per datacenter');

      enabled = true;
      await proxy.refresh();
      await tester.pump();
      expect(find.text('代理已开启，直连探针已暂停。关闭代理后即可测量延迟。'), findsOneWidget);

      gate.complete();
      await tester.pumpAndSettle();
      expect(
        probe.calls.length,
        5,
        reason: 'the held samples finish, but no further dial starts',
      );
    });

    testWidgets('an account switch mid-batch stops further samples', (
      tester,
    ) async {
      final probe = RecordingProbe();
      final gate = Completer<void>();
      probe.gate = gate;
      final controller = DatacenterStatusController(
        tester: DatacenterLatencyTester(probe: probe.call),
      );
      addTearDown(controller.dispose);
      var slot = 0;
      final slots = StreamController<int>.broadcast();
      addTearDown(slots.close);
      final proxy = ProxyStatusController.forTesting(
        queryForSlot: (request, s) async {
          // The new account has no client yet: its reading fails, so the
          // state stays unknown and the probe stays closed.
          if (s != 0) throw StateError('no client for the new slot');
          if (request['@type'] == 'getProxies') {
            return {'@type': 'proxies', 'proxies': []};
          }
          return {
            '@type': 'connectionState',
            'state': {'@type': 'connectionStateReady'},
          };
        },
        activeSlot: () => slot,
        activeSlotChanges: slots.stream,
      );
      addTearDown(proxy.dispose);
      await pumpView(tester, controller, proxyStatus: proxy);
      await tester.pump(const Duration(milliseconds: 100));
      expect(probe.calls.length, 5);

      slot = 1;
      slots.add(1);
      await tester.pump();
      gate.complete();
      await tester.pumpAndSettle();
      expect(
        probe.calls.length,
        5,
        reason: 'the previous account\'s batch does not keep dialing',
      );
    });
  });

  group('probe gate', () {
    test(
      'closing the gate stops an in-flight batch and caches nothing',
      () async {
        final probe = RecordingProbe();
        final gate = Completer<void>();
        probe.gate = gate;
        final controller = DatacenterStatusController(
          tester: DatacenterLatencyTester(probe: probe.call),
        );
        addTearDown(controller.dispose);

        final running = controller.checkAll();
        await Future<void>.delayed(Duration.zero);
        expect(probe.calls.length, 5);
        controller.allowProbes(false);
        gate.complete();
        await running;

        expect(probe.calls.length, 5);
        for (final dc in kTelegramDatacenters) {
          final status = controller.statusOf(dc.id);
          expect(status.checking, isFalse);
          expect(
            status.result,
            isNull,
            reason: 'a cancelled batch measured nothing, so nothing is cached',
          );
        }
      },
    );

    test(
      'a closed gate skips the remaining samples and the IPv6 fallback',
      () async {
        final dc = kTelegramDatacenters.first;
        final calls = <String>[];
        final tester = DatacenterLatencyTester(
          probe: (address, port) async {
            calls.add(address);
            return null;
          },
        );
        final result = await tester.ping(dc, shouldSample: () => false);
        expect(calls, isEmpty);
        expect(result.available, isFalse);
      },
    );
  });
}
