//
//  proxy_auto_controller_test.dart
//
//  Pure unit tests for ProxyAutoController: no widget binding, no timers.
//  The transport and actions are faked; SharedPreferences is mocked.
//

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/settings/network_proxy/proxy_auto_controller.dart';
import 'package:mithka/settings/network_proxy/proxy_config.dart';
import 'package:mithka/settings/network_proxy/proxy_network_bridge.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeTransport implements ProxyNetworkTransport {
  final _controller = StreamController<ProxyNetworkSnapshot>.broadcast();
  ProxyNetworkSnapshot _snapshot = const ProxyNetworkSnapshot(
    vpn: false,
    cellular: false,
    wifi: false,
    hasNetwork: false,
  );
  int startCalls = 0;
  int stopCalls = 0;
  final List<MethodCall> handled = [];

  void emit(ProxyNetworkSnapshot snap) {
    _snapshot = snap;
    _controller.add(snap);
  }

  @override
  Future<ProxyNetworkSnapshot> current({bool force = false}) async => _snapshot;

  @override
  Future<void> start() async => startCalls++;

  @override
  Future<void> stop() async => stopCalls++;

  @override
  Future<void> handleNativeCall(MethodCall call) async {
    handled.add(call);
  }

  @override
  Stream<ProxyNetworkSnapshot> get snapshots => _controller.stream;
}

class _FakeActions implements ProxyAutoActions {
  final List<(ProxyConfig config, int clientId)> applies = [];
  int notifyCalls = 0;
  final List<int> clientIds;

  _FakeActions(this.clientIds);

  @override
  Future<List<int>> activeClientIds() async => List.from(clientIds);

  @override
  Future<void> applyConfig(ProxyConfig config, int clientId) async {
    applies.add((config, clientId));
  }

  @override
  Future<void> notifyProxiesChanged() async => notifyCalls++;
}

void main() {
  group('proxyAutoMatchesConditions', () {
    test('mask 0 never matches', () {
      expect(
        proxyAutoMatchesConditions(
          const ProxyNetworkSnapshot(
            vpn: true,
            cellular: true,
            wifi: true,
            hasNetwork: true,
          ),
          0,
        ),
        isFalse,
      );
    });

    test('no network never matches', () {
      expect(
        proxyAutoMatchesConditions(
          const ProxyNetworkSnapshot(
            vpn: true,
            cellular: true,
            wifi: true,
            hasNetwork: false,
          ),
          kProxyAutoVpn | kProxyAutoMobileData | kProxyAutoWifi,
        ),
        isFalse,
      );
    });

    test('each condition matches its bearer', () {
      expect(
        proxyAutoMatchesConditions(
          const ProxyNetworkSnapshot(
            vpn: true,
            cellular: false,
            wifi: false,
            hasNetwork: true,
          ),
          kProxyAutoVpn,
        ),
        isTrue,
      );
      expect(
        proxyAutoMatchesConditions(
          const ProxyNetworkSnapshot(
            vpn: false,
            cellular: true,
            wifi: false,
            hasNetwork: true,
          ),
          kProxyAutoMobileData,
        ),
        isTrue,
      );
      expect(
        proxyAutoMatchesConditions(
          const ProxyNetworkSnapshot(
            vpn: false,
            cellular: false,
            wifi: true,
            hasNetwork: true,
          ),
          kProxyAutoWifi,
        ),
        isTrue,
      );
    });

    test('combined mask matches any enabled bearer', () {
      expect(
        proxyAutoMatchesConditions(
          const ProxyNetworkSnapshot(
            vpn: false,
            cellular: true,
            wifi: true,
            hasNetwork: true,
          ),
          kProxyAutoVpn | kProxyAutoMobileData,
        ),
        isTrue,
      );
    });
  });

  group('controller flow', () {
    Future<
      (_FakeTransport, _FakeActions, ProxyAutoController, SharedPreferences)
    >
    setup() async {
      SharedPreferences.setMockInitialValues(const {});
      final secureValues = <String, String>{};
      ProxyConfig.debugSecureRead = (key) async => secureValues[key];
      ProxyConfig.debugSecureWrite = (key, value) async {
        if (value == null) {
          secureValues.remove(key);
        } else {
          secureValues[key] = value;
        }
      };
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
      final transport = _FakeTransport();
      final actions = _FakeActions([1, 2]);
      final prefs = await SharedPreferences.getInstance();
      final controller = ProxyAutoController.forTesting(
        network: transport,
        actions: actions,
        prefs: prefs,
      );
      await controller.initialize(
        network: transport,
        actions: actions,
        prefs: prefs,
      );
      return (transport, actions, controller, prefs);
    }

    test(
      'auto-disables enabled proxy on matching network, per client',
      () async {
        final (transport, actions, controller, prefs) = await setup();
        await controller.setCondition(kProxyAutoWifi, true);
        expect(controller.disableMask, kProxyAutoWifi);

        const wifi = ProxyNetworkSnapshot(
          vpn: false,
          cellular: false,
          wifi: true,
          hasNetwork: true,
        );
        await controller.evaluate(wifi);

        expect(controller.autoDisabled, isTrue);
        expect((await ProxyConfig.load(preferences: prefs)).enabled, isFalse);
        expect(ProxyConfig.mode(prefs), ProxyMode.disabled);
        expect(actions.applies.length, 2);
        expect(actions.applies.every((e) => e.$1.enabled == false), isTrue);
        expect(actions.applies.map((e) => e.$2).toSet(), equals({1, 2}));
        expect(prefs.getBool('mithka.proxy.autoDisabledByNetwork.v1'), isTrue);
      },
    );

    test('restores proxy when leaving matching network', () async {
      final (transport, actions, controller, prefs) = await setup();
      await controller.setCondition(kProxyAutoWifi, true);

      const wifi = ProxyNetworkSnapshot(
        vpn: false,
        cellular: false,
        wifi: true,
        hasNetwork: true,
      );
      const cellular = ProxyNetworkSnapshot(
        vpn: false,
        cellular: true,
        wifi: false,
        hasNetwork: true,
      );
      await controller.evaluate(wifi);
      expect(controller.autoDisabled, isTrue);
      expect((await ProxyConfig.load(preferences: prefs)).enabled, isFalse);

      await controller.evaluate(cellular);

      expect(controller.autoDisabled, isFalse);
      expect((await ProxyConfig.load(preferences: prefs)).enabled, isTrue);
      expect(actions.applies.last.$1.enabled, isTrue);
      expect(actions.applies.last.$2, 2);
      expect(
        prefsGetBool(
          await SharedPreferences.getInstance(),
          'mithka.proxy.autoDisabledByNetwork.v1',
        ),
        isFalse,
      );
    });

    test('manual change clears auto-disable and blocks re-disable', () async {
      final (transport, actions, controller, _) = await setup();
      await controller.setCondition(kProxyAutoWifi, true);

      const wifi = ProxyNetworkSnapshot(
        vpn: false,
        cellular: false,
        wifi: true,
        hasNetwork: true,
      );
      await controller.evaluate(wifi);
      expect(controller.autoDisabled, isTrue);

      await controller.onManualProxyChange();
      expect(controller.autoDisabled, isFalse);

      // Same matching network must not re-disable after a manual choice.
      await controller.evaluate(wifi);
      expect(controller.autoDisabled, isFalse);
      expect(actions.applies.length, 2); // only the initial disable per client
    });

    test(
      'persisted auto-disable survives init without an apply storm',
      () async {
        SharedPreferences.setMockInitialValues(const {
          'mithka.proxy.autoDisableConditions.v1': kProxyAutoWifi,
          'mithka.proxy.autoDisabledByNetwork.v1': true,
        });
        ProxyConfig.debugSecureRead = (key) async => null;
        ProxyConfig.debugSecureWrite = (key, value) async {};
        await ProxyConfig.save(
          const ProxyConfig(
            configured: true,
            enabled: false,
            type: 'socks5',
            server: 'proxy.example',
            port: 1080,
          ),
        );
        addTearDown(() {
          ProxyConfig.debugSecureRead = null;
          ProxyConfig.debugSecureWrite = null;
        });
        final transport = _FakeTransport();
        final actions = _FakeActions([1]);
        final prefs = await SharedPreferences.getInstance();
        final controller = ProxyAutoController.forTesting(
          network: transport,
          actions: actions,
          prefs: prefs,
        );
        await controller.initialize(
          network: transport,
          actions: actions,
          prefs: prefs,
        );

        expect(controller.autoDisabled, isTrue);
        expect(actions.applies, isEmpty);

        const wifi = ProxyNetworkSnapshot(
          vpn: false,
          cellular: false,
          wifi: true,
          hasNetwork: true,
        );
        const cellular = ProxyNetworkSnapshot(
          vpn: false,
          cellular: true,
          wifi: false,
          hasNetwork: true,
        );
        await controller.evaluate(wifi);
        expect(actions.applies, isEmpty);

        await controller.evaluate(cellular);
        expect(controller.autoDisabled, isFalse);
        expect((await ProxyConfig.load(preferences: prefs)).enabled, isTrue);
        expect(actions.applies.length, 1);
        expect(actions.applies.last.$1.enabled, isTrue);
      },
    );
  });
}

bool prefsGetBool(SharedPreferences prefs, String key) =>
    prefs.getBool(key) ?? false;
