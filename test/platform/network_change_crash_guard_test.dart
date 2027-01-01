//
//  proxy_network_change_crash_guard_test.dart
//
//  Regression tests for the Android Wi-Fi toggle crash / reconnect storm:
//  overlapping NetworkChangeMonitor polls, offline-drop redials, the fake
//  networkTypeNone -> networkTypeOther burst, malformed native bearer maps,
//  and unserialized ProxyAutoController condition transitions.
//

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/platform/network_change_monitor.dart';
import 'package:mithka/settings/network_proxy/proxy_auto_controller.dart';
import 'package:mithka/settings/network_proxy/proxy_config.dart';
import 'package:mithka/settings/network_proxy/proxy_network_bridge.dart';
import 'package:mithka/tdlib/td_bindings.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingBindings implements TdBindings {
  final List<Map<String, dynamic>> sent = [];
  int _nextClientId = 100;

  @override
  int createClientId() => _nextClientId++;

  @override
  void send(int clientId, String request) {
    final decoded = jsonDecode(request) as Map<String, dynamic>;
    decoded['_client_id'] = clientId;
    sent.add(decoded);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StreamTransport implements ProxyNetworkTransport {
  final controller = StreamController<ProxyNetworkSnapshot>.broadcast(
    sync: true,
  );

  Future<void> close() => controller.close();

  @override
  Future<ProxyNetworkSnapshot> current({bool force = false}) async =>
      const ProxyNetworkSnapshot(
        vpn: false,
        cellular: false,
        wifi: false,
        hasNetwork: false,
      );

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> handleNativeCall(MethodCall call) async {}

  @override
  Stream<ProxyNetworkSnapshot> get snapshots => controller.stream;
}

class _SlowActions implements ProxyAutoActions {
  _SlowActions(this.clientIds);

  final List<int> clientIds;
  final List<bool> appliedEnabled = [];
  int inFlight = 0;
  int maxConcurrentApply = 0;

  @override
  Future<List<int>> activeClientIds() async {
    await Future<void>.delayed(const Duration(milliseconds: 15));
    return List<int>.from(clientIds);
  }

  @override
  Future<void> applyConfig(ProxyConfig config, int clientId) async {
    inFlight++;
    if (inFlight > maxConcurrentApply) maxConcurrentApply = inFlight;
    try {
      await Future<void>.delayed(const Duration(milliseconds: 25));
      appliedEnabled.add(config.enabled);
    } finally {
      inFlight--;
    }
  }

  @override
  Future<void> notifyProxiesChanged() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('NetworkChangeMonitor Wi-Fi toggle guards', () {
    test(
      'overlapping poll calls never run concurrent reads or double-redial',
      () async {
        SharedPreferences.setMockInitialValues(const {});
        var useCompleters = false;
        var activeReads = 0;
        var maxActiveReads = 0;
        final completers = <Completer<String?>>[];
        var refreshes = 0;

        Future<String?> readInterfaces() async {
          if (!useCompleters) return 'wlan0|192.168.1.5';
          activeReads++;
          if (activeReads > maxActiveReads) maxActiveReads = activeReads;
          final c = Completer<String?>();
          completers.add(c);
          try {
            return await c.future;
          } finally {
            activeReads--;
          }
        }

        final monitor = NetworkChangeMonitor(
          readInterfaces: readInterfaces,
          refreshNetwork: () => refreshes++,
          refreshSystemProxy: () {},
          connectionState: () => 'connectionStateReady',
        );
        addTearDown(monitor.dispose);

        await monitor.poll();
        expect(refreshes, 0);

        useCompleters = true;
        final f1 = monitor.poll();
        final f2 = monitor.poll();
        final f3 = monitor.poll();

        for (var round = 0; round < 6; round++) {
          await Future<void>.delayed(Duration.zero);
          for (final c in completers) {
            if (!c.isCompleted) c.complete('rmnet0|10.0.0.2');
          }
        }
        await Future.wait([f1, f2, f3]).timeout(const Duration(seconds: 2));

        expect(maxActiveReads, 1);
        expect(refreshes, 1);
        expect(monitor.hasNetworkAddress, isTrue);
      },
    );

    test(
      'Wi-Fi drop to no address stays offline without redialing; restore redials once',
      () async {
        SharedPreferences.setMockInitialValues(const {});
        var signature = 'wlan0|192.168.1.5';
        var refreshes = 0;
        var proxyRefreshes = 0;
        final monitor = NetworkChangeMonitor(
          readInterfaces: () async => signature,
          refreshNetwork: () => refreshes++,
          refreshSystemProxy: () => proxyRefreshes++,
          connectionState: () => 'connectionStateConnecting',
        );
        addTearDown(monitor.dispose);

        await monitor.poll();
        expect(refreshes, 0);

        signature = '';
        await monitor.poll();
        expect(monitor.networkKnown, isTrue);
        expect(monitor.hasNetworkAddress, isFalse);
        expect(refreshes, 0);
        expect(proxyRefreshes, 0);

        // Repeated offline polls stay quiet.
        await monitor.poll();
        expect(refreshes, 0);

        signature = 'rmnet_data0|10.0.0.2';
        await monitor.poll();
        expect(refreshes, 1);
        expect(proxyRefreshes, 1);
        await monitor.poll();
        expect(refreshes, 1);
      },
    );
  });

  group('TdClient.refreshNetwork', () {
    test(
      'sends one real setNetworkType and never a networkTypeNone pulse',
      () async {
        SharedPreferences.setMockInitialValues(const {});
        final prefs = await SharedPreferences.getInstance();
        final dir = Directory.systemTemp.createTempSync(
          'mithka_refresh_network_test',
        );
        final client = TdClient.forTesting();
        final bindings = _RecordingBindings();
        client.prepareForTesting(
          prefs: prefs,
          supportDir: dir.path,
          bindings: bindings,
          queryOverride: (request, clientId) async => {'@type': 'ok'},
        );
        addTearDown(() {
          client.prepareForTesting(
            prefs: prefs,
            supportDir: dir.path,
            bindings: bindings,
            isShuttingDown: true,
          );
          if (dir.existsSync()) dir.deleteSync(recursive: true);
        });

        client.addSlot();
        bindings.sent.clear();

        client.refreshNetwork();

        final types = [
          for (final req in bindings.sent)
            if (req['@type'] == 'setNetworkType')
              (req['type'] as Map<String, dynamic>)['@type'] as String,
        ];
        expect(types, isNotEmpty);
        expect(types.contains('networkTypeNone'), isFalse);
        for (var i = 1; i < types.length; i++) {
          expect(
            types[i - 1] == 'networkTypeNone' && types[i] == 'networkTypeOther',
            isFalse,
          );
        }
      },
    );
  });

  group('ProxyNetworkSnapshot / bridge robustness', () {
    test('fromMap tolerates non-bool and null values without throwing', () {
      final snap = ProxyNetworkSnapshot.fromMap({
        'vpn': 1,
        'cellular': 'yes',
        'wifi': null,
        'hasNetwork': true,
      });
      expect(snap.vpn, isFalse);
      expect(snap.cellular, isFalse);
      expect(snap.wifi, isFalse);
      expect(snap.hasNetwork, isTrue);

      final nulls = ProxyNetworkSnapshot.fromMap({});
      expect(nulls.hasNetwork, isFalse);
    });

    test(
      'handleNativeCall ignores malformed payloads and still delivers valid ones',
      () async {
        final transport = ChannelProxyNetworkTransport(
          channel: const MethodChannel(
            'mithka/proxy_network_malformed_guard_test',
          ),
        );
        final received = <ProxyNetworkSnapshot>[];
        final sub = transport.snapshots.listen(received.add);
        addTearDown(() async {
          await sub.cancel();
          await transport.stop();
        });

        await transport.handleNativeCall(
          const MethodCall('onNetworkChanged', 'not-a-map'),
        );
        await transport.handleNativeCall(
          const MethodCall('onNetworkChanged', 42),
        );
        await transport.handleNativeCall(const MethodCall('onNetworkChanged'));
        await transport.handleNativeCall(
          const MethodCall('onNetworkChanged', {
            'vpn': 'yes',
            'wifi': false,
            'hasNetwork': true,
          }),
        );
        expect(received, isEmpty);

        await transport.handleNativeCall(
          const MethodCall('onNetworkChanged', {
            'vpn': false,
            'cellular': true,
            'wifi': false,
            'hasNetwork': true,
          }),
        );
        expect(received, hasLength(1));
        expect(received.single.cellular, isTrue);
      },
    );
  });

  group('ProxyAutoController condition serialization', () {
    test(
      'overlapping setCondition and snapshot evaluation never overlap applyConfig',
      () async {
        SharedPreferences.setMockInitialValues(const {});
        ProxyConfig.debugSecureRead = (key) async => null;
        ProxyConfig.debugSecureWrite = (key, value) async {};
        await ProxyConfig.save(
          const ProxyConfig(
            configured: true,
            enabled: true,
            type: 'socks5',
            server: 'proxy.example',
            port: 1080,
          ),
        );
        addTearDown(() {
          ProxyConfig.debugSecureRead = null;
          ProxyConfig.debugSecureWrite = null;
        });

        final transport = _StreamTransport();
        final actions = _SlowActions([1, 2]);
        final prefs = await SharedPreferences.getInstance();
        final controller = ProxyAutoController.forTesting(
          network: transport,
          actions: actions,
          prefs: prefs,
        );
        addTearDown(controller.dispose);
        addTearDown(transport.close);
        await controller.initialize(
          network: transport,
          actions: actions,
          prefs: prefs,
        );

        await controller.setCondition(kProxyAutoWifi, true);

        const wifi = ProxyNetworkSnapshot(
          vpn: false,
          cellular: false,
          wifi: true,
          hasNetwork: true,
        );
        // Start an auto-disable evaluation, then immediately clear the
        // condition while activeClientIds/applyConfig are still awaiting.
        final firstEval = controller.evaluate(wifi);
        await Future<void>.delayed(const Duration(milliseconds: 5));
        final disableCondition = controller.setCondition(kProxyAutoWifi, false);
        // Concurrent snapshot pushes during the condition transition.
        transport.controller.add(wifi);

        await Future.wait([firstEval, disableCondition]);
        await controller.debugIdle;
        await Future<void>.delayed(const Duration(milliseconds: 80));

        expect(actions.maxConcurrentApply, 1);
        expect(controller.disableMask, 0);
        expect(controller.autoDisabled, isFalse);
        expect(actions.appliedEnabled.last, isTrue);
      },
    );
  });
}
