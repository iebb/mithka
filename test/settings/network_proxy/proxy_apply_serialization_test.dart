import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/settings/network_proxy/proxy_config.dart';
import 'package:mithka/tdlib/td_bindings.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingBindings implements TdBindings {
  final List<(int, Map<String, dynamic>)> sent = [];
  int _nextClientId = 100;

  @override
  int createClientId() => _nextClientId++;

  @override
  void send(int clientId, String request) {
    sent.add((clientId, jsonDecode(request) as Map<String, dynamic>));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'refreshNetwork dedupes repeated automatic type and honors force',
    () async {
      SharedPreferences.setMockInitialValues(const {});
      final prefs = await SharedPreferences.getInstance();
      final dir = Directory.systemTemp.createTempSync(
        'mithka_refresh_dedupe_test',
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

      List<String> typesSent() => [
        for (final (_, req) in bindings.sent)
          if (req['@type'] == 'setNetworkType')
            (req['type'] as Map<String, dynamic>)['@type'] as String,
      ];

      client.refreshNetwork(networkType: 'networkTypeWiFi');
      expect(typesSent(), ['networkTypeWiFi']);

      // Same non-forced refresh inside the dedupe window is skipped.
      client.refreshNetwork(networkType: 'networkTypeWiFi');
      expect(typesSent(), ['networkTypeWiFi']);

      // A bearer change is sent immediately, without a networkTypeNone pulse.
      client.refreshNetwork(networkType: 'networkTypeMobile');
      expect(typesSent(), ['networkTypeWiFi', 'networkTypeMobile']);

      // hasNetwork: false sends networkTypeNone, and force bypasses the dedupe.
      client.refreshNetwork(hasNetwork: false);
      expect(typesSent(), [
        'networkTypeWiFi',
        'networkTypeMobile',
        'networkTypeNone',
      ]);
      client.refreshNetwork(force: true);
      expect(typesSent().last, 'networkTypeOther');
    },
  );

  test(
    'overlapping proxy config applies run strictly one after another',
    () async {
      SharedPreferences.setMockInitialValues(const {});
      final prefs = await SharedPreferences.getInstance();
      final dir = Directory.systemTemp.createTempSync(
        'mithka_apply_serialization_test',
      );
      final client = TdClient.forTesting();
      final bindings = _RecordingBindings();

      var inFlight = 0;
      var maxInFlight = 0;
      final getProxiesLog = <int>[];
      var getProxiesCalls = 0;

      client.prepareForTesting(
        prefs: prefs,
        supportDir: dir.path,
        bindings: bindings,
        queryOverride: (request, clientId) async {
          switch (request['@type']) {
            case 'getProxies':
              inFlight++;
              if (inFlight > maxInFlight) maxInFlight = inFlight;
              final index = ++getProxiesCalls;
              getProxiesLog.add(index);
              await Future<void>.delayed(const Duration(milliseconds: 30));
              inFlight--;
              return {
                '@type': 'proxies',
                'total_count': 0,
                'proxies': <dynamic>[],
              };
            case 'addProxy':
              return {
                '@type': 'addedProxy',
                'id': 42,
                'proxy': request['proxy'],
              };
            default:
              return {'@type': 'ok'};
          }
        },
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

      final slot = client.addSlot();
      client.setActive(slot);

      const config = ProxyConfig(
        configured: true,
        enabled: true,
        type: 'socks5',
        server: 'proxy.example',
        port: 1080,
      );

      final first = client.applyProxyConfigToClient(
        config,
        client.activeClientId,
      );
      final second = client.applyProxyConfigToClient(
        config,
        client.activeClientId,
      );
      await Future.wait([first, second]);

      expect(maxInFlight, 1);
      expect(getProxiesLog, [1, 2]);
    },
  );
}
