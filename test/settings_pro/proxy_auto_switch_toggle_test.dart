//
//  proxy_auto_switch_toggle_test.dart
//
//  Auto-by-network flips the real proxy enabled switch (not a separate pause
//  state) and ProxyView follows the persisted switch without a paused row.
//

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/components/ui_components.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/platform/network_change_monitor.dart';
import 'package:mithka/settings/network_proxy/proxy_auto_controller.dart';
import 'package:mithka/settings/network_proxy/proxy_config.dart';
import 'package:mithka/settings/network_proxy/proxy_network_bridge.dart';
import 'package:mithka/settings/network_proxy/proxy_status.dart';
import 'package:mithka/settings/network_proxy/proxy_view.dart';
import 'package:mithka/tdlib/td_bindings.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/l10n_fixtures.dart';

const _wifi = ProxyNetworkSnapshot(
  vpn: false,
  cellular: false,
  wifi: true,
  hasNetwork: true,
);

const _cellular = ProxyNetworkSnapshot(
  vpn: false,
  cellular: true,
  wifi: false,
  hasNetwork: true,
);

class _FakeTransport implements ProxyNetworkTransport {
  final controller = StreamController<ProxyNetworkSnapshot>.broadcast();

  @override
  Future<ProxyNetworkSnapshot> current({bool force = false}) async => _wifi;

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> handleNativeCall(MethodCall call) async {}

  @override
  Stream<ProxyNetworkSnapshot> get snapshots => controller.stream;

  Future<void> close() => controller.close();
}

class _FakeActions implements ProxyAutoActions {
  _FakeActions(this.clientIds);

  final List<int> clientIds;
  final List<(ProxyConfig, int)> applies = [];
  int notifyCalls = 0;

  @override
  Future<List<int>> activeClientIds() async => List.of(clientIds);

  @override
  Future<void> applyConfig(ProxyConfig config, int clientId) async {
    applies.add((config, clientId));
  }

  @override
  Future<void> notifyProxiesChanged() async => notifyCalls++;
}

Map<String, dynamic> _proxyRow({bool enabled = true}) => {
  '@type': 'addedProxy',
  'id': 42,
  'last_used_date': 0,
  'is_enabled': enabled,
  'comment': '',
  'proxy': {
    '@type': 'proxy',
    'server': 'proxy.example',
    'port': 1080,
    'type': {'@type': 'proxyTypeSocks5', 'username': '', 'password': ''},
  },
};

class _FakeBindings implements TdBindings {
  _FakeBindings(this.client, this.ids);

  final TdClient client;
  final List<int> ids;

  @override
  int createClientId() => ids.removeAt(0);

  @override
  void send(int clientId, String request) {
    final decoded = jsonDecode(request) as Map<String, dynamic>;
    if (decoded['@type'] == 'close') {
      client.debugCompleteClientClosed(clientId);
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PageHarness {
  _PageHarness(this.client, this.prefs, this.proxies);

  final TdClient client;
  final SharedPreferences prefs;
  final List<Map<String, dynamic>> proxies;

  Future<Map<String, dynamic>> respond(
    Map<String, dynamic> request,
    int clientId,
  ) async {
    switch (request['@type']) {
      case 'getProxies':
        return {
          '@type': 'proxies',
          'total_count': proxies.length,
          'proxies': proxies,
        };
      case 'disableProxy':
        for (final row in proxies) {
          row['is_enabled'] = false;
        }
        return {'@type': 'ok'};
      case 'enableProxy':
        final id = request['proxy_id'];
        for (final row in proxies) {
          row['is_enabled'] = row['id'] == id;
        }
        return {'@type': 'ok'};
      default:
        return {'@type': 'ok'};
    }
  }
}

class _FakeMonitor extends NetworkChangeMonitor {
  _FakeMonitor()
    : super(
        readInterfaces: () async => 'eth0|10.0.0.2',
        refreshNetwork: () {},
        refreshSystemProxy: () {},
        connectionState: () => 'connectionStateReady',
        clock: DateTime.now,
      );

  @override
  String? get connectionState => 'connectionStateReady';

  @override
  bool get hasNetworkAddress => true;

  @override
  bool get networkKnown => true;
}

Future<_PageHarness> _preparePage() async {
  SharedPreferences.setMockInitialValues(const {});
  final prefs = await SharedPreferences.getInstance();
  final dir = Directory.systemTemp.createTempSync('mithka_proxy_auto_switch');
  addTearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  final client = TdClient.forTesting();
  final harness = _PageHarness(client, prefs, [_proxyRow()]);
  client.prepareForTesting(
    prefs: prefs,
    supportDir: dir.path,
    bindings: _FakeBindings(client, [7, 8, 9]),
    queryOverride: harness.respond,
  );
  final slot = client.addSlot();
  client.setActive(slot);
  await ProxyConfig.save(
    const ProxyConfig(
      configured: true,
      enabled: true,
      type: 'socks5',
      server: 'proxy.example',
      port: 1080,
    ),
    preferences: prefs,
  );
  return harness;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  L10nFixtures.load().install();

  final secureValues = <String, String>{};

  setUp(() {
    secureValues.clear();
    ProxyStatusController.shared.debugReset();
    ProxyConfig.debugSecureRead = (key) async => secureValues[key];
    ProxyConfig.debugSecureWrite = (key, value) async {
      if (value == null) {
        secureValues.remove(key);
      } else {
        secureValues[key] = value;
      }
    };
  });

  tearDown(() {
    ProxyStatusController.shared.debugReset();
    ProxyConfig.debugSecureRead = null;
    ProxyConfig.debugSecureWrite = null;
    secureValues.clear();
  });

  Future<
    ({_FakeTransport transport, _FakeActions actions, SharedPreferences prefs})
  >
  initPrefs() async {
    SharedPreferences.setMockInitialValues(const {});
    final prefs = await SharedPreferences.getInstance();
    await ProxyConfig.save(
      const ProxyConfig(
        configured: true,
        enabled: true,
        type: 'socks5',
        server: 'proxy.example',
        port: 1080,
      ),
      preferences: prefs,
    );
    return (
      transport: _FakeTransport(),
      actions: _FakeActions([1, 2]),
      prefs: prefs,
    );
  }

  Future<ProxyAutoController> makeAuto(
    _FakeTransport transport,
    _FakeActions actions,
    SharedPreferences prefs,
  ) async {
    final controller = ProxyAutoController.forTesting(
      network: transport,
      actions: actions,
      prefs: prefs,
    );
    addTearDown(controller.dispose);
    await controller.initialize(
      network: transport,
      actions: actions,
      prefs: prefs,
    );
    return controller;
  }

  group('ProxyAutoController flips the persisted enabled switch', () {
    test('Wi-Fi match turns off and leaving Wi-Fi turns back on', () async {
      final h = await initPrefs();
      addTearDown(h.transport.close);
      final auto = await makeAuto(h.transport, h.actions, h.prefs);
      await auto.setCondition(kProxyAutoWifi, true);

      await auto.evaluate(_wifi);

      final offConfig = await ProxyConfig.load(preferences: h.prefs);
      expect(offConfig.enabled, isFalse);
      expect(offConfig.server, 'proxy.example');
      expect(offConfig.port, 1080);
      expect(ProxyConfig.mode(h.prefs), ProxyMode.disabled);
      expect(auto.autoDisabled, isTrue);
      expect(h.actions.applies, hasLength(2));
      expect(h.actions.applies.every((entry) => !entry.$1.enabled), isTrue);

      await auto.evaluate(_cellular);

      final onConfig = await ProxyConfig.load(preferences: h.prefs);
      expect(onConfig.enabled, isTrue);
      expect(ProxyConfig.mode(h.prefs), ProxyMode.custom);
      expect(auto.autoDisabled, isFalse);
      expect(h.actions.applies, hasLength(4));
      expect(h.actions.applies.last.$1.enabled, isTrue);
    });

    test(
      'manual turn-off while auto-off stays off after leaving Wi-Fi',
      () async {
        final h = await initPrefs();
        addTearDown(h.transport.close);
        final auto = await makeAuto(h.transport, h.actions, h.prefs);
        await auto.setCondition(kProxyAutoWifi, true);
        await auto.evaluate(_wifi);
        expect((await ProxyConfig.load(preferences: h.prefs)).enabled, isFalse);

        await auto.onManualProxyChange();
        await ProxyConfig.setEnabledFlag(false, preferences: h.prefs);
        await auto.evaluate(_cellular);

        expect(auto.autoDisabled, isFalse);
        expect((await ProxyConfig.load(preferences: h.prefs)).enabled, isFalse);
        expect(h.actions.applies, hasLength(2));
      },
    );

    test(
      'manual turn-on on matching Wi-Fi is kept until next switch',
      () async {
        final h = await initPrefs();
        addTearDown(h.transport.close);
        final auto = await makeAuto(h.transport, h.actions, h.prefs);
        await auto.setCondition(kProxyAutoWifi, true);
        await auto.evaluate(_wifi);
        expect((await ProxyConfig.load(preferences: h.prefs)).enabled, isFalse);

        await auto.onManualProxyChange();
        await ProxyConfig.setEnabledFlag(true, preferences: h.prefs);
        await auto.evaluate(_wifi);

        expect(auto.autoDisabled, isFalse);
        expect((await ProxyConfig.load(preferences: h.prefs)).enabled, isTrue);
        expect(h.actions.applies, hasLength(2));

        await auto.evaluate(_cellular);
        expect((await ProxyConfig.load(preferences: h.prefs)).enabled, isTrue);
        await auto.evaluate(_wifi);
        expect((await ProxyConfig.load(preferences: h.prefs)).enabled, isFalse);
      },
    );

    test(
      'restart on non-matching network restores from persisted bookmark',
      () async {
        final h = await initPrefs();
        addTearDown(h.transport.close);
        final first = await makeAuto(h.transport, h.actions, h.prefs);
        await first.setCondition(kProxyAutoWifi, true);
        await first.evaluate(_wifi);
        expect((await ProxyConfig.load(preferences: h.prefs)).enabled, isFalse);

        final secondTransport = _FakeTransport();
        addTearDown(secondTransport.close);
        final secondActions = _FakeActions([1]);
        final second = ProxyAutoController.forTesting(
          network: secondTransport,
          actions: secondActions,
          prefs: h.prefs,
        );
        addTearDown(second.dispose);
        await second.initialize(
          network: secondTransport,
          actions: secondActions,
          prefs: h.prefs,
        );
        expect(second.autoDisabled, isTrue);

        await second.evaluate(_cellular);

        expect(second.autoDisabled, isFalse);
        expect((await ProxyConfig.load(preferences: h.prefs)).enabled, isTrue);
        expect(secondActions.applies, hasLength(1));
        expect(secondActions.applies.single.$1.enabled, isTrue);
        expect(secondActions.applies.single.$2, 1);
      },
    );

    test('restart on matching Wi-Fi keeps off without re-applying', () async {
      final h = await initPrefs();
      addTearDown(h.transport.close);
      final first = await makeAuto(h.transport, h.actions, h.prefs);
      await first.setCondition(kProxyAutoWifi, true);
      await first.evaluate(_wifi);

      final secondTransport = _FakeTransport();
      addTearDown(secondTransport.close);
      final secondActions = _FakeActions([1]);
      final second = ProxyAutoController.forTesting(
        network: secondTransport,
        actions: secondActions,
        prefs: h.prefs,
      );
      addTearDown(second.dispose);
      await second.initialize(
        network: secondTransport,
        actions: secondActions,
        prefs: h.prefs,
      );

      await second.evaluate(_wifi);

      expect(second.autoDisabled, isTrue);
      expect((await ProxyConfig.load(preferences: h.prefs)).enabled, isFalse);
      expect(secondActions.applies, isEmpty);
    });

    test(
      'incomplete saved endpoint clears bookmark without turning on',
      () async {
        final h = await initPrefs();
        addTearDown(h.transport.close);
        final auto = await makeAuto(h.transport, h.actions, h.prefs);
        await auto.setCondition(kProxyAutoWifi, true);
        await auto.evaluate(_wifi);

        final broken = (await ProxyConfig.load(
          preferences: h.prefs,
        )).copyWith(server: '');
        await ProxyConfig.save(broken, preferences: h.prefs);
        await auto.evaluate(_cellular);

        expect(auto.autoDisabled, isFalse);
        expect(h.prefs.getBool(ProxyAutoController.autoDisabledKey), isFalse);
        expect((await ProxyConfig.load(preferences: h.prefs)).enabled, isFalse);
        expect(h.actions.applies, hasLength(2));
      },
    );
  });

  testWidgets('Android enable switch follows auto off/on without paused row', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final harness = await _preparePage();
    final transport = _FakeTransport();
    addTearDown(transport.close);
    final actions = _FakeActions([7]);
    final auto = await makeAuto(transport, actions, harness.prefs);
    await auto.setCondition(kProxyAutoWifi, true);
    final monitor = _FakeMonitor();
    addTearDown(monitor.dispose);
    final theme = ThemeController(harness.prefs);
    addTearDown(theme.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: theme,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          theme: ThemeData(extensions: [AppColors.light]),
          home: ProxyView(
            accounts: TdProxyViewAccounts(harness.client),
            networkMonitor: monitor,
            proxyAutoController: auto,
            targetPlatform: TargetPlatform.android,
          ),
        ),
      ),
    );
    await _settle(tester);

    final switchFinder = find.byKey(const ValueKey('proxy-enable-switch'));
    final pausedFinder = find.byKey(const ValueKey('proxy-auto-paused-row'));
    expect(switchFinder, findsOneWidget);
    expect(tester.widget<SettingsSwitchRow>(switchFinder).value, isTrue);
    expect(pausedFinder, findsNothing);

    await auto.evaluate(_wifi);
    await _settle(tester);

    expect(tester.widget<SettingsSwitchRow>(switchFinder).value, isFalse);
    expect(pausedFinder, findsNothing);
    expect(ProxyConfig.mode(harness.prefs), ProxyMode.disabled);

    await auto.evaluate(_cellular);
    await _settle(tester);

    expect(tester.widget<SettingsSwitchRow>(switchFinder).value, isTrue);
    expect(pausedFinder, findsNothing);
    expect(ProxyConfig.mode(harness.prefs), ProxyMode.custom);
    expect(tester.takeException(), isNull);
  });
}
