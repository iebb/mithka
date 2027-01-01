import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'refreshNetwork sends one real setNetworkType and no networkTypeNone pulse',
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
      expect(types, isNot(contains('networkTypeNone')));
      expect(types, ['networkTypeOther']);
    },
  );
}
