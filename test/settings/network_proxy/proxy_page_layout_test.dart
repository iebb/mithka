//
//  proxy_proxy_page_r36_test.dart
//
//  Round 36 proxy page contract: human connection status mapping, fixed-height
//  hero card, combined enable/mode + IPv6 card directly below it, capsule
//  controls and narrow-width layout safety.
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

import '../../support/l10n_fixtures.dart';

Map<String, dynamic> _proxyRow({required int id, bool enabled = false}) => {
  '@type': 'addedProxy',
  'id': id,
  'last_used_date': 0,
  'is_enabled': enabled,
  'comment': '',
  'proxy': {
    '@type': 'proxy',
    'server': 'proxy.example',
    'port': 1080,
    'type': {'@type': 'proxyTypeSocks5'},
  },
};

class _FakeBindings implements TdBindings {
  _FakeBindings(this._client);

  final TdClient _client;

  @override
  int createClientId() => 7;

  @override
  void send(int clientId, String request) {
    final decoded = jsonDecode(request) as Map<String, dynamic>;
    if (decoded['@type'] == 'close') {
      _client.debugCompleteClientClosed(clientId);
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAutoTransport implements ProxyNetworkTransport {
  static const _offline = ProxyNetworkSnapshot(
    vpn: false,
    cellular: false,
    wifi: false,
    hasNetwork: false,
  );

  @override
  Future<ProxyNetworkSnapshot> current({bool force = false}) async => _offline;

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> handleNativeCall(MethodCall call) async {}

  @override
  Stream<ProxyNetworkSnapshot> get snapshots =>
      const Stream<ProxyNetworkSnapshot>.empty();
}

class _NoopAutoActions implements ProxyAutoActions {
  @override
  Future<List<int>> activeClientIds() async => const [];

  @override
  Future<void> applyConfig(ProxyConfig config, int clientId) async {}

  @override
  Future<void> notifyProxiesChanged() async {}
}

class _FakeProxyAuto extends ProxyAutoController {
  _FakeProxyAuto({required SharedPreferences prefs})
    : super.forTesting(
        network: _FakeAutoTransport(),
        actions: _NoopAutoActions(),
        prefs: prefs,
      );

  @override
  bool get supportsAutoProxyByNetwork => true;

  @override
  Future<void> onManualProxyChange() async {}
}

class _FakeMonitor extends NetworkChangeMonitor {
  _FakeMonitor(this.state)
    : super(
        readInterfaces: () async => 'eth0|10.0.0.2',
        refreshNetwork: () {},
        refreshSystemProxy: () {},
        connectionState: () => null,
        clock: DateTime.now,
      );

  String? state;
  int? countdown;

  @override
  String? get connectionState => state;

  @override
  int? get reconnectCountdownSeconds => countdown;

  @override
  int get reconnectIntervalSeconds => 20;

  @override
  bool get hasNetworkAddress => true;

  @override
  bool get networkKnown => true;

  void update(String? next, {int? nextCountdown}) {
    state = next;
    countdown = nextCountdown;
    notifyListeners();
  }
}

Future<TdClient> _prepareClient(List<Map<String, dynamic>> rows) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final dir = Directory.systemTemp.createTempSync('mithka_proxy_r36');
  addTearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  final client = TdClient.forTesting();
  client.prepareForTesting(
    prefs: prefs,
    supportDir: dir.path,
    bindings: _FakeBindings(client),
    queryOverride: (request, clientId) async {
      switch (request['@type']) {
        case 'getProxies':
          return {
            '@type': 'proxies',
            'total_count': rows.length,
            'proxies': rows,
          };
        case 'disableProxy':
          for (final row in rows) {
            row['is_enabled'] = false;
          }
          return {'@type': 'ok'};
        case 'enableProxy':
          final id = request['proxy_id'];
          for (final row in rows) {
            row['is_enabled'] = row['id'] == id;
          }
          return {'@type': 'ok'};
      }
      return {'@type': 'ok'};
    },
  );
  final slot = client.addSlot();
  client.setActive(slot);
  return client;
}

void main() {
  L10nFixtures.load().install();

  final secureValues = <String, String>{};

  setUp(() {
    ProxyStatusController.shared.debugReset();
    secureValues.clear();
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

  test('proxyConnectionStatusFor covers proxy, direct and idle states', () {
    expect(
      proxyConnectionStatusFor(
        state: 'connectionStateReady',
        deviceOffline: false,
        proxyActive: true,
      ),
      ProxyConnectionStatus.viaProxy,
    );
    expect(
      proxyConnectionStatusFor(
        state: 'connectionStateUpdating',
        deviceOffline: false,
        proxyActive: true,
      ),
      ProxyConnectionStatus.viaProxy,
    );
    expect(
      proxyConnectionStatusFor(
        state: 'connectionStateConnecting',
        deviceOffline: false,
        proxyActive: true,
      ),
      ProxyConnectionStatus.viaProxy,
    );
    expect(
      proxyConnectionStatusFor(
        state: 'connectionStateReady',
        deviceOffline: false,
        proxyActive: false,
      ),
      ProxyConnectionStatus.direct,
    );
    expect(
      proxyConnectionStatusFor(
        state: 'connectionStateUpdating',
        deviceOffline: false,
        proxyActive: false,
      ),
      ProxyConnectionStatus.direct,
    );
    expect(
      proxyConnectionStatusFor(
        state: 'connectionStateConnectingToProxy',
        deviceOffline: false,
        proxyActive: true,
      ),
      ProxyConnectionStatus.connecting,
    );
    expect(
      proxyConnectionStatusFor(
        state: 'connectionStateConnecting',
        deviceOffline: false,
        proxyActive: false,
      ),
      ProxyConnectionStatus.connecting,
    );
    expect(
      proxyConnectionStatusFor(
        state: 'connectionStateWaitingForNetwork',
        deviceOffline: false,
        proxyActive: true,
      ),
      ProxyConnectionStatus.offline,
    );
    expect(
      proxyConnectionStatusFor(
        state: 'connectionStateReady',
        deviceOffline: true,
        proxyActive: true,
      ),
      ProxyConnectionStatus.offline,
    );
    expect(
      proxyConnectionStatusFor(
        state: 'connectionStateClosed',
        deviceOffline: false,
        proxyActive: false,
      ),
      ProxyConnectionStatus.notConnected,
    );
    expect(
      proxyConnectionStatusFor(
        state: null,
        deviceOffline: false,
        proxyActive: false,
      ),
      ProxyConnectionStatus.notConnected,
    );
  });

  test('new status labels ship pure Chinese and English translations', () {
    Map<String, dynamic> strings(String tag) =>
        jsonDecode(File('assets/l10n/$tag.json').readAsStringSync())
            as Map<String, dynamic>;
    final zhStrings = strings('zh-Hans-CN')['strings'] as Map<String, dynamic>;
    final zhTwStrings =
        strings('zh-Hant-TW')['strings'] as Map<String, dynamic>;
    final enStrings = strings('en-US')['strings'] as Map<String, dynamic>;
    expect(zhStrings['proxyStatusViaProxy'], '通过代理连接');
    expect(zhStrings['proxyStatusNotConnected'], '未连接');
    expect(zhTwStrings['proxyStatusViaProxy'], '透過代理連線');
    expect(zhTwStrings['proxyStatusNotConnected'], '未連線');
    expect(enStrings['proxyStatusViaProxy'], 'Connected via proxy');
    expect(enStrings['proxyStatusNotConnected'], 'Not connected');
  });

  Future<void> pumpView(
    WidgetTester tester, {
    required TdClient client,
    required TargetPlatform platform,
    required _FakeMonitor monitor,
    required Size size,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    addTearDown(theme.dispose);
    final auto = _FakeProxyAuto(prefs: prefs);
    addTearDown(auto.dispose);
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
            accounts: TdProxyViewAccounts(client),
            networkMonitor: monitor,
            proxyAutoController: auto,
            targetPlatform: platform,
          ),
        ),
      ),
    );
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('status card maps labels, fits 320/360 and keeps one height', (
    tester,
  ) async {
    final row = _proxyRow(id: 42, enabled: true);
    final client = await _prepareClient([row]);
    await ProxyConfig.save(ProxyConfig.fromTdProxy(row));
    final monitor = _FakeMonitor('connectionStateReady');
    addTearDown(monitor.dispose);
    await pumpView(
      tester,
      client: client,
      platform: TargetPlatform.android,
      monitor: monitor,
      size: const Size(320, 780),
    );

    final status = find.byKey(const ValueKey('proxy-status-card'));
    final title = find.byKey(const ValueKey('proxy-status-title'));
    final button = find.byKey(const ValueKey('proxy-reconnect-now'));
    expect(status, findsOneWidget);
    expect(title, findsOneWidget);
    expect(tester.widget<Text>(title).data, 'Connected via proxy');
    expect(find.text('proxy.example:1080 · SOCKS5'), findsOneWidget);
    expect(
      find.descendant(of: status, matching: find.text('proxy.example:1080')),
      findsNothing,
    );
    final viaProxyHeight = tester.getRect(status).height;
    expect(tester.getRect(title).right <= tester.getRect(button).left, isTrue);

    monitor.update('connectionStateConnecting', nextCountdown: 17);
    await tester.pump();
    expect(
      find.byKey(const ValueKey('proxy-reconnect-countdown')),
      findsOneWidget,
    );
    expect(tester.widget<Text>(title).data, 'Connected via proxy');
    expect(
      (tester.getRect(status).height - viaProxyHeight).abs(),
      lessThan(0.5),
    );

    monitor.update('connectionStateClosed');
    await tester.pump();
    expect(tester.widget<Text>(title).data, 'Not connected');
    expect(
      (tester.getRect(status).height - viaProxyHeight).abs(),
      lessThan(0.5),
    );

    monitor.update('connectionStateConnectingToProxy');
    await tester.pump();
    expect(tester.widget<Text>(title).data, 'Connecting');
    expect(
      (tester.getRect(status).height - viaProxyHeight).abs(),
      lessThan(0.5),
    );

    monitor.update('connectionStateWaitingForNetwork');
    await tester.pump();
    expect(tester.widget<Text>(title).data, 'No network');
    expect(
      (tester.getRect(status).height - viaProxyHeight).abs(),
      lessThan(0.5),
    );
    expect(tester.takeException(), isNull);

    // Turning the proxy off while Telegram is direct-connected says 已连接.
    monitor.update('connectionStateReady');
    await tester.pump();
    final enableSwitch = find.byKey(const ValueKey('proxy-enable-switch'));
    await tester.ensureVisible(enableSwitch);
    await tester.pump();
    await tester.tap(enableSwitch);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position
        .jumpTo(0);
    await tester.pump();
    expect(status, findsOneWidget);
    expect(tester.widget<Text>(title).data, 'Connected');
    expect(tester.widget<Text>(title).data, isNot('Not enabled'));
    expect(
      find.descendant(
        of: status,
        matching: find.text('proxy.example:1080 · SOCKS5'),
      ),
      findsNothing,
    );
    expect(
      (tester.getRect(status).height - viaProxyHeight).abs(),
      lessThan(0.5),
    );
    expect(tester.getRect(title).right <= tester.getRect(button).left, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mobile enable switch and IPv6 share one card below status', (
    tester,
  ) async {
    final client = await _prepareClient(const []);
    final monitor = _FakeMonitor('connectionStateReady');
    addTearDown(monitor.dispose);
    await pumpView(
      tester,
      client: client,
      platform: TargetPlatform.android,
      monitor: monitor,
      size: const Size(360, 1400),
    );

    final status = find.byKey(const ValueKey('proxy-status-card'));
    final combined = find.byKey(const ValueKey('proxy-disabled-card'));
    final saved = find.byKey(const ValueKey('proxy-saved-section'));
    final enable = find.byKey(const ValueKey('proxy-enable-switch'));
    final ipv6 = find.byKey(const ValueKey('proxy-ipv6'));
    expect(combined, findsOneWidget);
    expect(tester.widget(combined), isA<SettingsCard>());
    expect(find.descendant(of: combined, matching: enable), findsOneWidget);
    expect(find.descendant(of: combined, matching: ipv6), findsOneWidget);
    expect(
      find.ancestor(of: enable, matching: find.byType(SettingsCard)),
      findsOneWidget,
    );
    expect(
      find.ancestor(of: ipv6, matching: find.byType(SettingsCard)),
      findsOneWidget,
    );
    expect(tester.widget<SettingsSwitchRow>(enable).enabled, isTrue);
    expect(tester.widget<SettingsSwitchRow>(ipv6).enabled, isTrue);
    expect(
      tester.getTopLeft(status).dy < tester.getTopLeft(combined).dy,
      isTrue,
    );
    expect(
      tester.getBottomLeft(combined).dy < tester.getTopLeft(saved).dy,
      isTrue,
    );
    expect(find.byType(SettingsSwitchRow), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop mode choices and IPv6 share one card below status', (
    tester,
  ) async {
    final client = await _prepareClient(const []);
    final monitor = _FakeMonitor('connectionStateReady');
    addTearDown(monitor.dispose);
    await pumpView(
      tester,
      client: client,
      platform: TargetPlatform.linux,
      monitor: monitor,
      size: const Size(720, 1200),
    );

    final status = find.byKey(const ValueKey('proxy-status-card'));
    final combined = find.byKey(const ValueKey('proxy-disabled-card'));
    final saved = find.byKey(const ValueKey('proxy-saved-section'));
    final system = find.byKey(const ValueKey('proxy-mode-system'));
    final ipv6 = find.byKey(const ValueKey('proxy-ipv6'));
    expect(combined, findsOneWidget);
    expect(find.descendant(of: combined, matching: system), findsOneWidget);
    expect(
      find.descendant(
        of: combined,
        matching: find.byKey(const ValueKey('proxy-mode-custom')),
      ),
      findsOneWidget,
    );
    expect(find.descendant(of: combined, matching: ipv6), findsOneWidget);
    final systemCard = find
        .ancestor(of: system, matching: find.byType(SettingsCard))
        .first;
    final ipv6Card = find
        .ancestor(of: ipv6, matching: find.byType(SettingsCard))
        .first;
    expect(tester.widget(systemCard), same(tester.widget(ipv6Card)));
    expect(tester.widget<SettingsChoiceRow>(system).selected, isTrue);
    expect(tester.widget<SettingsChoiceRow>(system).enabled, isTrue);
    expect(tester.widget<SettingsSwitchRow>(ipv6).enabled, isTrue);
    expect(
      tester.getTopLeft(status).dy < tester.getTopLeft(combined).dy,
      isTrue,
    );
    expect(
      tester.getBottomLeft(combined).dy < tester.getTopLeft(saved).dy,
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });
}
