//
//  proxy_proxy_status_center_test.dart
//
//  The proxy status hero card keeps its title vertically centered when there
//  is no subtitle line, and keeps the exact same card height when the
//  reconnect countdown subtitle appears.
//

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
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

class _CenterFakeBindings implements TdBindings {
  _CenterFakeBindings(this._client);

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

class _CenterFakeTransport implements ProxyNetworkTransport {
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

class _CenterNoopActions implements ProxyAutoActions {
  @override
  Future<List<int>> activeClientIds() async => const [];

  @override
  Future<void> applyConfig(ProxyConfig config, int clientId) async {}

  @override
  Future<void> notifyProxiesChanged() async {}
}

class _CenterFakeAuto extends ProxyAutoController {
  _CenterFakeAuto({required SharedPreferences prefs})
    : super.forTesting(
        network: _CenterFakeTransport(),
        actions: _CenterNoopActions(),
        prefs: prefs,
      );

  @override
  bool get supportsAutoProxyByNetwork => true;

  @override
  Future<void> onManualProxyChange() async {}
}

class _CenterFakeMonitor extends NetworkChangeMonitor {
  _CenterFakeMonitor(this.state)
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

Future<TdClient> _centerPrepareClient() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final dir = Directory.systemTemp.createTempSync('mithka_proxy_center');
  addTearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  final client = TdClient.forTesting();
  client.prepareForTesting(
    prefs: prefs,
    supportDir: dir.path,
    bindings: _CenterFakeBindings(client),
    queryOverride: (request, clientId) async {
      if (request['@type'] == 'getProxies') {
        return {'@type': 'proxies', 'total_count': 0, 'proxies': <dynamic>[]};
      }
      return {'@type': 'ok'};
    },
  );
  final slot = client.addSlot();
  client.setActive(slot);
  return client;
}

Future<void> _pumpCenterView(
  WidgetTester tester, {
  required TdClient client,
  required _CenterFakeMonitor monitor,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final prefs = await SharedPreferences.getInstance();
  final theme = ThemeController(prefs);
  addTearDown(theme.dispose);
  final auto = _CenterFakeAuto(prefs: prefs);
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
          targetPlatform: TargetPlatform.android,
        ),
      ),
    ),
  );
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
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

  testWidgets(
    'status title centers on the icon without subtitle and card height is fixed',
    (tester) async {
      final client = await _centerPrepareClient();
      final monitor = _CenterFakeMonitor('connectionStateReady');
      addTearDown(monitor.dispose);
      await _pumpCenterView(tester, client: client, monitor: monitor);

      final status = find.byKey(const ValueKey('proxy-status-card'));
      final title = find.byKey(const ValueKey('proxy-status-title'));
      final iconBox = find.byKey(const ValueKey('proxy-status-icon-box'));
      expect(status, findsOneWidget);
      expect(title, findsOneWidget);
      expect(iconBox, findsOneWidget);
      expect(tester.widget<Text>(title).data, 'Connected');
      expect(
        find.byKey(const ValueKey('proxy-reconnect-countdown')),
        findsNothing,
      );

      final titleCenter = tester.getCenter(title).dy;
      final iconCenter = tester.getCenter(iconBox).dy;
      expect((titleCenter - iconCenter).abs(), lessThan(1));
      expect((titleCenter - tester.getCenter(status).dy).abs(), lessThan(1));
      final directHeight = tester.getRect(status).height;

      monitor.update('connectionStateConnecting', nextCountdown: 15);
      await tester.pump();
      expect(
        find.byKey(const ValueKey('proxy-reconnect-countdown')),
        findsOneWidget,
      );
      final countdownTitleCenter = tester.getCenter(title).dy;
      expect(countdownTitleCenter, lessThan(iconCenter));
      expect(
        (tester.getRect(status).height - directHeight).abs(),
        lessThan(0.5),
      );
      expect(tester.takeException(), isNull);
    },
  );
}
