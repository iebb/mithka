import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/components/app_interactive_surface.dart';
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
    'server': 'proxy$id.example',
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
  @override
  Future<ProxyNetworkSnapshot> current({bool force = false}) async =>
      const ProxyNetworkSnapshot(
        vpn: false,
        cellular: false,
        wifi: false,
        hasNetwork: true,
      );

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

  final Map<int, bool> calls = {};

  @override
  bool get supportsAutoProxyByNetwork => true;

  @override
  Future<void> setCondition(int flag, bool enabled) async {
    calls[flag] = enabled;
  }

  @override
  Future<void> onManualProxyChange() async {}
}

class _FakeMonitor extends NetworkChangeMonitor {
  _FakeMonitor()
    : super(
        readInterfaces: () async => 'eth0|10.0.0.2',
        refreshNetwork: () {},
        refreshSystemProxy: () {},
        connectionState: () => null,
        clock: DateTime.now,
      );

  int reconnectNowCalls = 0;
  final List<int> intervals = [];

  @override
  String? get connectionState => 'connectionStateConnecting';

  @override
  int? get reconnectCountdownSeconds => 12;

  @override
  int get reconnectIntervalSeconds => 20;

  @override
  bool get hasNetworkAddress => true;

  @override
  bool get networkKnown => true;

  @override
  void reconnectNow() => reconnectNowCalls++;

  @override
  Future<void> setReconnectIntervalSeconds(int seconds) async {
    intervals.add(seconds);
  }
}

Future<TdClient> _prepareClient(List<Map<String, dynamic>> rows) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final dir = Directory.systemTemp.createTempSync('mithka_proxy_controls');
  addTearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  final client = TdClient.forTesting();
  client.prepareForTesting(
    prefs: prefs,
    supportDir: dir.path,
    bindings: _FakeBindings(client),
    queryOverride: (request, clientId) async {
      if (request['@type'] == 'getProxies') {
        return {
          '@type': 'proxies',
          'total_count': rows.length,
          'proxies': rows,
        };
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

  Future<(_FakeMonitor, _FakeProxyAuto)> pumpView(
    WidgetTester tester, {
    required List<Map<String, dynamic>> rows,
  }) async {
    tester.view.physicalSize = const Size(420, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final client = await _prepareClient(rows);
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    addTearDown(theme.dispose);
    final monitor = _FakeMonitor();
    addTearDown(monitor.dispose);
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
            targetPlatform: TargetPlatform.android,
          ),
        ),
      ),
    );
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    return (monitor, auto);
  }

  testWidgets('slider uses contrasting brand thumb and 5-120s range', (
    tester,
  ) async {
    final (monitor, _) = await pumpView(tester, rows: const []);
    final card = find.byKey(const ValueKey('proxy-reconnect-card'));
    expect(card, findsOneWidget);
    expect(
      find.byKey(const ValueKey('proxy-reconnect-interval-value')),
      findsOneWidget,
    );
    final themeFinder = find.descendant(
      of: card,
      matching: find.byType(SliderTheme),
    );
    final theme = tester.widget<SliderTheme>(themeFinder).data;
    expect(theme.thumbColor, AppTheme.brand);
    expect(theme.activeTrackColor, AppTheme.brand);
    expect(theme.inactiveTrackColor, isNot(AppTheme.brand));
    expect(theme.inactiveTrackColor, contextOf(tester, card).colors.insetFill);
    expect(theme.tickMarkShape, SliderTickMarkShape.noTickMark);

    final slider = tester.widget<Slider>(
      find.byKey(const ValueKey('proxy-reconnect-slider')),
    );
    expect(slider.min, 5);
    expect(slider.max, 120);
    expect(slider.divisions, 23);
    expect(slider.value, 20);

    slider.onChanged!(35);
    await tester.pump();
    expect(monitor.intervals, [35]);

    tester
        .widget<AppInteractiveSurface>(
          find.byKey(const ValueKey('proxy-reconnect-now')),
        )
        .onTap!();
    await tester.pump();
    expect(monitor.reconnectNowCalls, 1);
  });

  testWidgets('test-all is hidden when saved list is empty', (tester) async {
    await pumpView(tester, rows: const []);
    expect(find.byKey(const ValueKey('proxy-test-all')), findsNothing);
    expect(
      find.text(AppStrings.t(AppStringKeys.proxyAddProxy)),
      findsOneWidget,
    );
    expect(
      find.text(AppStrings.t(AppStringKeys.proxyAddFromLink)),
      findsOneWidget,
    );
  });

  testWidgets('test-all sits at top-left of the non-empty saved list', (
    tester,
  ) async {
    await pumpView(tester, rows: [_proxyRow(id: 11), _proxyRow(id: 12)]);
    final section = find.byKey(const ValueKey('proxy-saved-section'));
    final testAll = find.byKey(const ValueKey('proxy-test-all'));
    expect(testAll, findsOneWidget);
    expect(find.descendant(of: section, matching: testAll), findsOneWidget);
    final proxyRow = find.text('proxy11.example:1080');
    expect(proxyRow, findsOneWidget);
    expect(
      tester.getRect(testAll).bottom <= tester.getRect(proxyRow).top,
      isTrue,
    );
    final testAllTitle = find.descendant(
      of: testAll,
      matching: find.text(AppStrings.t(AppStringKeys.proxyTestAll)),
    );
    expect(
      (tester.getTopLeft(testAllTitle).dx - tester.getTopLeft(proxyRow).dx)
              .abs() <
          1,
      isTrue,
    );
  });

  testWidgets('auto chips mean auto-disable and tap disableMask condition', (
    tester,
  ) async {
    final (_, auto) = await pumpView(tester, rows: const []);
    final wifi = find.byKey(const ValueKey('proxy-auto-wifi'));
    expect(wifi, findsOneWidget);
    final surface = tester.widget<AppInteractiveSurface>(wifi);
    expect(surface.toggled, isFalse);

    await tester.ensureVisible(wifi);
    await tester.pump();
    await tester.tap(wifi);
    await tester.pump();
    expect(auto.calls, {kProxyAutoWifi: true});
  });
}

BuildContext contextOf(WidgetTester tester, Finder finder) =>
    tester.element(finder);
