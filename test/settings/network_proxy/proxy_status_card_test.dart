import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/platform/network_change_monitor.dart';
import 'package:mithka/settings/network_proxy/proxy_config.dart';
import 'package:mithka/settings/network_proxy/proxy_status.dart';
import 'package:mithka/settings/network_proxy/proxy_view.dart';
import 'package:mithka/settings/network_proxy/system_proxy.dart';
import 'package:mithka/tdlib/td_bindings.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/l10n_fixtures.dart';

class _StatusBindings implements TdBindings {
  _StatusBindings(this._client);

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  L10nFixtures.load().install();

  setUp(() {
    ProxyConfig.debugSecureRead = (key) async => null;
    ProxyConfig.debugSecureWrite = (key, value) async {};
  });

  tearDown(() {
    ProxyConfig.debugSecureRead = null;
    ProxyConfig.debugSecureWrite = null;
    debugDefaultTargetPlatformOverride = null;
    ProxyStatusController.shared.debugReset();
  });

  testWidgets('status card renders a live human status title key', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(const {});
    final prefs = await SharedPreferences.getInstance();
    final dir = Directory.systemTemp.createTempSync('mithka_status_card');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final client = TdClient.forTesting();
    client.prepareForTesting(
      prefs: prefs,
      supportDir: dir.path,
      bindings: _StatusBindings(client),
      queryOverride: (request, clientId) async {
        if (request['@type'] == 'getProxies') {
          return {'@type': 'proxies', 'total_count': 0, 'proxies': <dynamic>[]};
        }
        if (request['@type'] == 'getConnectionState') {
          return {
            '@type': 'connectionState',
            'state': {'@type': 'connectionStateReady'},
          };
        }
        return {'@type': 'ok'};
      },
    );
    final slot = client.addSlot();
    client.setActive(slot);

    final theme = ThemeController(prefs);
    addTearDown(theme.dispose);
    final monitor = NetworkChangeMonitor(
      readInterfaces: () async => 'wlan0|192.168.1.5',
      refreshNetwork: () {},
      refreshSystemProxy: () {},
      connectionState: () => 'connectionStateReady',
    );
    addTearDown(monitor.dispose);
    await monitor.poll();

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
            targetPlatform: TargetPlatform.android,
          ),
        ),
      ),
    );
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.byKey(const ValueKey('proxy-status-card')), findsOneWidget);
    expect(find.byKey(const ValueKey('proxy-status-title')), findsOneWidget);
    expect(find.byKey(const ValueKey('proxy-status-icon-box')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test(
    'resolve refuses unsupported hosts before touching the channel',
    () async {
      const channel = MethodChannel('mithka/system_proxy');
      var calls = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls++;
            return 'http://127.0.0.1:8080';
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );

      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await expectLater(SystemProxy.resolve(), throwsUnsupportedError);
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await expectLater(SystemProxy.resolve(), throwsUnsupportedError);
      expect(calls, 0);
    },
  );
}
