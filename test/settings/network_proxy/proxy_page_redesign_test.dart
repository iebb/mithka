//
//  proxy_proxy_page_redesign_test.dart
//
//  Widget behavioral coverage for the redesigned proxy page: stable mode-row
//  interaction while a change is pending, platform-specific mode controls,
//  section order and grouping, the auto-by-network card, and the compact
//  status card with its reserved countdown slot.
//

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/components/app_interactive_surface.dart';
import 'package:mithka/components/app_press_ripple.dart';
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

Map<String, dynamic> _savedProxy({
  required int id,
  required String server,
  required int port,
  bool enabled = false,
}) => {
  '@type': 'addedProxy',
  'id': id,
  'last_used_date': 0,
  'is_enabled': enabled,
  'comment': '',
  'proxy': {
    '@type': 'proxy',
    'server': server,
    'port': port,
    'type': {
      '@type': 'proxyTypeSocks5',
      'username': 'socks-user',
      'password': 'socks-secret',
    },
  },
};

class _FakeBindings implements TdBindings {
  _FakeBindings(this._client, this._clientIds);

  final TdClient _client;
  final List<int> _clientIds;

  @override
  int createClientId() => _clientIds.removeAt(0);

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

final class _RedesignHarness {
  _RedesignHarness(this.client, this.prefs, this.proxies);

  final TdClient client;
  final SharedPreferences prefs;
  final List<Map<String, dynamic>> proxies;

  Completer<void>? heldDisable;

  int get clientId => client.activeClientId;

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
        final held = heldDisable;
        if (held != null) {
          heldDisable = null;
          await held.future;
        }
        for (final row in proxies) {
          row['is_enabled'] = false;
        }
        return {'@type': 'ok'};
      case 'enableProxy':
        final targetId = request['proxy_id'];
        for (final row in proxies) {
          row['is_enabled'] = row['id'] == targetId;
        }
        return {'@type': 'ok'};
      case 'addProxy':
        if (request['enable'] != true) return {'@type': 'ok'};
        final entry = <String, dynamic>{
          '@type': 'addedProxy',
          'id': 90 + proxies.length,
          'proxy': request['proxy'],
          'is_enabled': true,
        };
        for (final row in proxies) {
          row['is_enabled'] = false;
        }
        proxies.add(entry);
        return entry;
      case 'removeProxy':
        final id = request['proxy_id'];
        proxies.removeWhere((row) => row['id'] == id);
        return {'@type': 'ok'};
      default:
        return {'@type': 'ok'};
    }
  }
}

Future<_RedesignHarness> _prepareHarness() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final dir = Directory.systemTemp.createTempSync('mithka_proxy_redesign');
  addTearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  final client = TdClient.forTesting();
  final proxies = <Map<String, dynamic>>[];
  final harness = _RedesignHarness(client, prefs, proxies);
  client.prepareForTesting(
    prefs: prefs,
    supportDir: dir.path,
    bindings: _FakeBindings(client, [7, 8, 9, 10]),
    queryOverride: harness.respond,
  );
  final slot = client.addSlot();
  client.setActive(slot);
  return harness;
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
  _FakeProxyAuto({required SharedPreferences prefs, required this.supported})
    : super.forTesting(
        network: _FakeAutoTransport(),
        actions: _NoopAutoActions(),
        prefs: prefs,
      );

  final bool supported;
  int mask = 0;
  bool paused = false;
  final List<(int, bool)> conditionCalls = [];

  void setPaused(bool value) {
    paused = value;
    notifyListeners();
  }

  @override
  bool get supportsAutoProxyByNetwork => supported;

  @override
  int get disableMask => mask;

  @override
  bool get autoDisabled => paused;

  @override
  Future<void> setCondition(int flag, bool enabled) async {
    conditionCalls.add((flag, enabled));
    mask = enabled ? mask | flag : mask & ~flag;
    notifyListeners();
  }

  @override
  Future<void> onManualProxyChange() async {}
}

class _FakeNetworkMonitor extends NetworkChangeMonitor {
  _FakeNetworkMonitor({this.state, this.countdown})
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

  void update({String? state, int? countdown}) {
    this.state = state;
    this.countdown = countdown;
    notifyListeners();
  }
}

void main() {
  L10nFixtures.load().install();

  final secureValues = <String, String>{};

  setUp(() {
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

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  void setSurface(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<void> pumpProxyView(
    WidgetTester tester, {
    required _RedesignHarness harness,
    required TargetPlatform platform,
    required _FakeProxyAuto autoProxy,
    required _FakeNetworkMonitor monitor,
  }) async {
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
            proxyAutoController: autoProxy,
            targetPlatform: platform,
          ),
        ),
      ),
    );
    await settle(tester);
  }

  Future<_RedesignHarness> seedEnabledProxy() async {
    final harness = await _prepareHarness();
    final row = _savedProxy(
      id: 42,
      server: 'proxy.example',
      port: 1080,
      enabled: true,
    );
    harness.proxies.add(row);
    await ProxyConfig.save(
      ProxyConfig.fromTdProxy(row),
      preferences: harness.prefs,
    );
    return harness;
  }

  testWidgets(
    'mode row keeps its enabled state and interactive subtree while pending',
    (tester) async {
      final harness = await _prepareHarness();
      final auto = _FakeProxyAuto(prefs: harness.prefs, supported: false);
      addTearDown(auto.dispose);
      final monitor = _FakeNetworkMonitor(state: 'connectionStateReady');
      addTearDown(monitor.dispose);
      await pumpProxyView(
        tester,
        harness: harness,
        platform: TargetPlatform.linux,
        autoProxy: auto,
        monitor: monitor,
      );

      expect(ProxyConfig.mode(harness.prefs), ProxyMode.system);
      final modeCard = find.byKey(const ValueKey('proxy-disabled-card'));
      final target = find.byKey(const ValueKey('proxy-mode-disabled'));
      expect(target, findsOneWidget);
      await tester.ensureVisible(target);
      await tester.pump();

      final rowsBefore = tester.widgetList<SettingsRow>(
        find.descendant(of: modeCard, matching: find.byType(SettingsRow)),
      );
      expect(rowsBefore, isNotEmpty);
      expect(rowsBefore.every((row) => row.enabled), isTrue);

      final surfaceFinder = find.descendant(
        of: target,
        matching: find.byType(AppInteractiveSurface),
      );
      final rippleFinder = find.descendant(
        of: target,
        matching: find.byType(AppPressRipple),
      );
      expect(surfaceFinder, findsOneWidget);
      expect(rippleFinder, findsOneWidget);
      final surfaceBefore = tester.element(surfaceFinder);
      final rippleBefore = tester.element(rippleFinder);

      final held = Completer<void>();
      harness.heldDisable = held;
      await tester.tap(target);
      await tester.pump();

      final rowsDuring = tester.widgetList<SettingsRow>(
        find.descendant(of: modeCard, matching: find.byType(SettingsRow)),
      );
      expect(rowsDuring, isNotEmpty);
      expect(rowsDuring.every((row) => row.enabled), isTrue);
      expect(identical(tester.element(surfaceFinder), surfaceBefore), isTrue);
      expect(identical(tester.element(rippleFinder), rippleBefore), isTrue);

      held.complete();
      await settle(tester);

      expect(ProxyConfig.mode(harness.prefs), ProxyMode.disabled);
      expect(
        find.descendant(
          of: target,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Semantics && widget.properties.checked == true,
          ),
        ),
        findsOneWidget,
      );
      final rowsAfter = tester.widgetList<SettingsRow>(
        find.descendant(of: modeCard, matching: find.byType(SettingsRow)),
      );
      expect(rowsAfter.every((row) => row.enabled), isTrue);
      expect(identical(tester.element(surfaceFinder), surfaceBefore), isTrue);
      expect(identical(tester.element(rippleFinder), rippleBefore), isTrue);

      // The change completes so the switching guard releases for the next tap.
      const channel = MethodChannel('mithka/system_proxy');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async => 'direct://');
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final systemRow = find.byKey(const ValueKey('proxy-mode-system'));
      await tester.ensureVisible(systemRow);
      await tester.pump();
      await tester.tap(systemRow);
      await settle(tester);
      expect(ProxyConfig.mode(harness.prefs), ProxyMode.system);
    },
  );

  testWidgets('Android uses the enable switch and hides mode radios', (
    tester,
  ) async {
    final harness = await _prepareHarness();
    final auto = _FakeProxyAuto(prefs: harness.prefs, supported: false);
    addTearDown(auto.dispose);
    final monitor = _FakeNetworkMonitor(state: 'connectionStateReady');
    addTearDown(monitor.dispose);
    await pumpProxyView(
      tester,
      harness: harness,
      platform: TargetPlatform.android,
      autoProxy: auto,
      monitor: monitor,
    );

    expect(find.byKey(const ValueKey('proxy-enable-switch')), findsOneWidget);
    expect(find.byKey(const ValueKey('proxy-mode-disabled')), findsNothing);
    expect(find.byKey(const ValueKey('proxy-mode-system')), findsNothing);
    expect(find.byKey(const ValueKey('proxy-mode-custom')), findsNothing);
    expect(find.byKey(const ValueKey('proxy-ipv6')), findsOneWidget);
  });

  testWidgets('iOS uses the enable switch and hides mode radios', (
    tester,
  ) async {
    final harness = await _prepareHarness();
    final auto = _FakeProxyAuto(prefs: harness.prefs, supported: false);
    addTearDown(auto.dispose);
    final monitor = _FakeNetworkMonitor(state: 'connectionStateReady');
    addTearDown(monitor.dispose);
    await pumpProxyView(
      tester,
      harness: harness,
      platform: TargetPlatform.iOS,
      autoProxy: auto,
      monitor: monitor,
    );

    expect(find.byKey(const ValueKey('proxy-enable-switch')), findsOneWidget);
    expect(find.byKey(const ValueKey('proxy-mode-disabled')), findsNothing);
    expect(find.byKey(const ValueKey('proxy-mode-system')), findsNothing);
    expect(find.byKey(const ValueKey('proxy-mode-custom')), findsNothing);
    expect(find.byKey(const ValueKey('proxy-ipv6')), findsOneWidget);
  });

  testWidgets(
    'macOS offers disabled and custom without system or enable switch',
    (tester) async {
      final harness = await _prepareHarness();
      final auto = _FakeProxyAuto(prefs: harness.prefs, supported: false);
      addTearDown(auto.dispose);
      final monitor = _FakeNetworkMonitor(state: 'connectionStateReady');
      addTearDown(monitor.dispose);
      await pumpProxyView(
        tester,
        harness: harness,
        platform: TargetPlatform.macOS,
        autoProxy: auto,
        monitor: monitor,
      );

      expect(find.byKey(const ValueKey('proxy-mode-disabled')), findsOneWidget);
      expect(find.byKey(const ValueKey('proxy-mode-custom')), findsOneWidget);
      expect(find.byKey(const ValueKey('proxy-mode-system')), findsNothing);
      expect(find.byKey(const ValueKey('proxy-enable-switch')), findsNothing);
    },
  );

  testWidgets('Linux offers disabled, system and custom mode radios', (
    tester,
  ) async {
    final harness = await _prepareHarness();
    final auto = _FakeProxyAuto(prefs: harness.prefs, supported: false);
    addTearDown(auto.dispose);
    final monitor = _FakeNetworkMonitor(state: 'connectionStateReady');
    addTearDown(monitor.dispose);
    await pumpProxyView(
      tester,
      harness: harness,
      platform: TargetPlatform.linux,
      autoProxy: auto,
      monitor: monitor,
    );

    expect(find.byKey(const ValueKey('proxy-mode-disabled')), findsOneWidget);
    expect(find.byKey(const ValueKey('proxy-mode-system')), findsOneWidget);
    expect(find.byKey(const ValueKey('proxy-mode-custom')), findsOneWidget);
    expect(find.byKey(const ValueKey('proxy-enable-switch')), findsNothing);
  });

  testWidgets('sections keep order and add rows share the saved card', (
    tester,
  ) async {
    setSurface(tester, const Size(360, 1800));
    final harness = await _prepareHarness();
    harness.proxies.add(
      _savedProxy(id: 42, server: 'saved.example', port: 1080),
    );
    final auto = _FakeProxyAuto(prefs: harness.prefs, supported: true);
    addTearDown(auto.dispose);
    final monitor = _FakeNetworkMonitor(state: 'connectionStateReady');
    addTearDown(monitor.dispose);
    await pumpProxyView(
      tester,
      harness: harness,
      platform: TargetPlatform.android,
      autoProxy: auto,
      monitor: monitor,
    );

    final status = find.byKey(const ValueKey('proxy-status-card'));
    final mode = find.byKey(const ValueKey('proxy-disabled-card'));
    final saved = find.byKey(const ValueKey('proxy-saved-section'));
    final reconnect = find.byKey(const ValueKey('proxy-reconnect-card'));
    final autoCard = find.byKey(const ValueKey('proxy-auto-card'));
    for (final finder in [status, mode, saved, reconnect, autoCard]) {
      expect(finder, findsOneWidget);
    }
    final order = [
      tester.getTopLeft(status).dy,
      tester.getTopLeft(mode).dy,
      tester.getTopLeft(saved).dy,
      tester.getTopLeft(reconnect).dy,
      tester.getTopLeft(autoCard).dy,
    ];
    expect(order, orderedEquals([...order]..sort()));
    expect(order.toSet(), hasLength(order.length));
    expect(
      find.descendant(
        of: mode,
        matching: find.byKey(const ValueKey('proxy-ipv6')),
      ),
      findsOneWidget,
    );

    // Net card-to-card whitespace across the titled groups shares one rhythm.
    final modeRect = tester.getRect(mode);
    final statusRect = tester.getRect(status);
    Rect innerCardRect(Finder section) => tester.getRect(
      find.descendant(of: section, matching: find.byType(SettingsCard)).first,
    );
    final savedCard = innerCardRect(saved);
    final reconnectCard = innerCardRect(reconnect);
    final autoCardRect = innerCardRect(autoCard);
    final gaps = [
      savedCard.top - modeRect.bottom,
      reconnectCard.top - savedCard.bottom,
      autoCardRect.top - reconnectCard.bottom,
    ];
    for (final gap in gaps) {
      expect(gap, greaterThan(20));
      expect(gap, lessThan(60));
      expect((gap - gaps.first).abs(), lessThan(8));
    }
    expect(modeRect.top - statusRect.bottom, AppSpacing.xl);

    expect(find.byKey(const ValueKey('proxy-actions-card')), findsNothing);
    final addLabel = AppStrings.t(AppStringKeys.proxyAddProxy);
    final addFromLinkLabel = AppStrings.t(AppStringKeys.proxyAddFromLink);
    final configured = find.byKey(const ValueKey('proxy-configured-card'));
    expect(configured, findsOneWidget);
    expect(
      find.descendant(of: saved, matching: find.text(addLabel)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: saved, matching: find.text(addFromLinkLabel)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: configured, matching: find.text(addLabel)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: configured, matching: find.text(addFromLinkLabel)),
      findsOneWidget,
    );
    final savedRow = find.descendant(
      of: saved,
      matching: find.text('saved.example:1080'),
    );
    final addRow = find.descendant(of: saved, matching: find.text(addLabel));
    expect(savedRow, findsOneWidget);
    expect(
      tester.getRect(addRow).top,
      greaterThan(tester.getRect(savedRow).bottom),
    );
    final savedRect = tester.getRect(saved);
    expect(savedRect.contains(tester.getRect(addRow).center), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('auto-by-network card renders capsules, hint and taps Wi-Fi', (
    tester,
  ) async {
    setSurface(tester, const Size(360, 900));
    final harness = await _prepareHarness();
    final auto = _FakeProxyAuto(prefs: harness.prefs, supported: true);
    addTearDown(auto.dispose);
    final monitor = _FakeNetworkMonitor(state: 'connectionStateReady');
    addTearDown(monitor.dispose);
    await pumpProxyView(
      tester,
      harness: harness,
      platform: TargetPlatform.android,
      autoProxy: auto,
      monitor: monitor,
    );

    final autoCard = find.byKey(const ValueKey('proxy-auto-card'));
    expect(autoCard, findsOneWidget);
    expect(
      find.descendant(of: autoCard, matching: find.byType(SettingsSwitchRow)),
      findsNothing,
    );
    final vpn = find.byKey(const ValueKey('proxy-auto-vpn'));
    final mobile = find.byKey(const ValueKey('proxy-auto-mobile'));
    expect(vpn, findsOneWidget);
    expect(mobile, findsOneWidget);
    expect(tester.widget<AppInteractiveSurface>(vpn).toggled, isFalse);
    expect(tester.widget<AppInteractiveSurface>(mobile).toggled, isFalse);
    final wifi = find.byKey(const ValueKey('proxy-auto-wifi'));
    expect(wifi, findsOneWidget);
    expect(tester.widget<AppInteractiveSurface>(wifi).toggled, isFalse);
    expect(
      find.text(AppStrings.t(AppStringKeys.proxyAutoConditionHint)),
      findsOneWidget,
    );

    await tester.ensureVisible(wifi);
    await tester.pump();
    await tester.tap(wifi);
    await tester.pump();
    expect(auto.conditionCalls, [(kProxyAutoWifi, true)]);
    expect(auto.disableMask & kProxyAutoWifi, isNot(0));
    expect(tester.widget<AppInteractiveSurface>(wifi).toggled, isTrue);
    expect(
      find.descendant(
        of: wifi,
        matching: find.text(AppStrings.t(AppStringKeys.proxyAutoConditionWifi)),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('auto toggle turns the enable switch off without a paused row', (
    tester,
  ) async {
    setSurface(tester, const Size(360, 900));
    final harness = await seedEnabledProxy();
    final auto = _FakeProxyAuto(prefs: harness.prefs, supported: true);
    addTearDown(auto.dispose);
    final monitor = _FakeNetworkMonitor(state: 'connectionStateReady');
    addTearDown(monitor.dispose);
    await pumpProxyView(
      tester,
      harness: harness,
      platform: TargetPlatform.android,
      autoProxy: auto,
      monitor: monitor,
    );

    final autoCard = find.byKey(const ValueKey('proxy-auto-card'));
    final paused = find.byKey(const ValueKey('proxy-auto-paused-row'));
    final enableSwitch = find.byKey(const ValueKey('proxy-enable-switch'));
    expect(paused, findsNothing);
    expect(tester.widget<SettingsSwitchRow>(enableSwitch).value, isTrue);
    expect(
      find.descendant(of: autoCard, matching: find.byType(SettingsSwitchRow)),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('proxy-auto-vpn')), findsOneWidget);

    await ProxyConfig.setEnabledFlag(false, preferences: harness.prefs);
    auto.setPaused(true);
    await settle(tester);

    expect(auto.autoDisabled, isTrue);
    expect(tester.widget<SettingsSwitchRow>(enableSwitch).value, isFalse);
    expect(paused, findsNothing);
    expect(find.byKey(const ValueKey('proxy-auto-vpn')), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text(AppStrings.t(AppStringKeys.proxyAutoConditionHint)),
      200,
    );
    await tester.pump();
    expect(
      find.text(AppStrings.t(AppStringKeys.proxyAutoConditionHint)),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('status card shows unique text and no filler description', (
    tester,
  ) async {
    setSurface(tester, const Size(360, 780));
    final harness = await seedEnabledProxy();
    final auto = _FakeProxyAuto(prefs: harness.prefs, supported: false);
    addTearDown(auto.dispose);
    final monitor = _FakeNetworkMonitor(state: 'connectionStateReady');
    addTearDown(monitor.dispose);
    await pumpProxyView(
      tester,
      harness: harness,
      platform: TargetPlatform.linux,
      autoProxy: auto,
      monitor: monitor,
    );

    final status = find.byKey(const ValueKey('proxy-status-card'));
    expect(status, findsOneWidget);
    expect(
      find.text(AppStrings.t(AppStringKeys.proxyDescription)),
      findsNothing,
    );
    final texts = tester
        .widgetList<Text>(
          find.descendant(of: status, matching: find.byType(Text)),
        )
        .map((widget) => widget.data)
        .whereType<String>()
        .where((text) => text.isNotEmpty)
        .toList();
    expect(texts, isNotEmpty);
    expect(texts.toSet().length, texts.length);
    expect(texts, contains('proxy.example:1080 · SOCKS5'));
    expect(texts, isNot(contains('proxy.example:1080')));
    expect(
      find.descendant(of: status, matching: find.text('proxy.example:1080')),
      findsNothing,
    );
    expect(
      find.descendant(
        of: status,
        matching: find.text(AppStrings.t(AppStringKeys.proxyStatusViaProxy)),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: status,
        matching: find.byKey(const ValueKey('proxy-status-title')),
      ),
      findsOneWidget,
    );
    expect(
      texts,
      isNot(contains(AppStrings.t(AppStringKeys.proxyDescription))),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('countdown keeps status height and stays clear of reconnect', (
    tester,
  ) async {
    setSurface(tester, const Size(360, 780));
    final harness = await seedEnabledProxy();
    final auto = _FakeProxyAuto(prefs: harness.prefs, supported: false);
    addTearDown(auto.dispose);
    final monitor = _FakeNetworkMonitor(
      state: 'connectionStateConnecting',
      countdown: 17,
    );
    addTearDown(monitor.dispose);
    await pumpProxyView(
      tester,
      harness: harness,
      platform: TargetPlatform.linux,
      autoProxy: auto,
      monitor: monitor,
    );

    final status = find.byKey(const ValueKey('proxy-status-card'));
    final countdown = find.byKey(const ValueKey('proxy-reconnect-countdown'));
    final reconnectButton = find.byKey(const ValueKey('proxy-reconnect-now'));
    expect(countdown, findsOneWidget);
    expect(reconnectButton, findsOneWidget);
    final countdownText = tester.widget<Text>(countdown).data;
    expect(
      countdownText,
      AppStrings.t(AppStringKeys.proxyReconnectCountdown, {'value1': 17}),
    );
    final heightWithCountdown = tester.getRect(status).height;
    final countdownRect = tester.getRect(countdown);
    final buttonRect = tester.getRect(reconnectButton);
    expect(
      countdownRect.right <= buttonRect.left ||
          countdownRect.bottom <= buttonRect.top,
      isTrue,
    );

    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('proxy-status-title')))
          .data,
      AppStrings.t(AppStringKeys.proxyStatusViaProxy),
    );

    monitor.update(state: 'connectionStateReady');
    await tester.pump();
    expect(countdown, findsNothing);
    final heightWithoutCountdown = tester.getRect(status).height;
    expect((heightWithCountdown - heightWithoutCountdown).abs() < 1, isTrue);
    expect(find.text('proxy.example:1080 · SOCKS5'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('proxy-status-title')))
          .data,
      AppStrings.t(AppStringKeys.proxyStatusViaProxy),
    );
    expect(tester.takeException(), isNull);
  });
}
