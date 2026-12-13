import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/platform/application_exit_coordinator.dart';
import 'package:mithka/tdlib/td_bindings.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ClosingBindings implements TdBindings {
  _ClosingBindings(this.client);
  final TdClient client;
  final List<String> requests = [];
  int _next = 100;

  @override
  int createClientId() => _next++;

  @override
  String? receive(double timeout) => null;

  @override
  void send(int clientId, String request) {
    final type = (jsonDecode(request) as Map)['@type'] as String;
    requests.add(type);
    if (type == 'close') {
      for (final state in [
        'authorizationStateClosing',
        'authorizationStateClosed',
      ]) {
        client.routeUpdateForTesting({
          '@type': 'updateAuthorizationState',
          '@client_id': clientId,
          'authorization_state': {'@type': state},
        });
      }
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Quit before TDLib startup needs no initialized preferences', () async {
    final client = TdClient.forTesting();
    expect(await client.shutdown(), isTrue);
  });

  test(
    'Quit drains all clients without sending the login UI a logout',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final dir = Directory.systemTemp.createTempSync('mithka-quit');
      addTearDown(() => dir.deleteSync(recursive: true));
      final client = TdClient.forTesting();
      final bindings = _ClosingBindings(client);
      client.prepareForTesting(
        prefs: prefs,
        supportDir: dir.path,
        bindings: bindings,
      );
      final slot = client.addSlot();
      client.addSlot();
      client.setActive(slot);
      final savedSlots = prefs.getStringList('drachma.accountSlots');
      final received = <Map<String, dynamic>>[];
      final sub = client
          .updatesOf('updateAuthorizationState')
          .listen(received.add);
      addTearDown(sub.cancel);

      client.routeUpdateForTesting({
        '@type': 'updateAuthorizationState',
        '@client_id': client.activeClientId,
        'authorization_state': {'@type': 'authorizationStateReady'},
      });
      await Future<void>.delayed(Duration.zero);
      expect(received, hasLength(1));
      received.clear();
      final shutdown = client.shutdown();
      expect(client.shutdown(), same(shutdown));
      expect(await shutdown, isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(received, isEmpty);
      expect(bindings.requests.where((type) => type == 'close'), hasLength(2));
      expect(bindings.requests, isNot(contains('logOut')));
      expect(prefs.getStringList('drachma.accountSlots'), savedSlots);
      expect(prefs.getInt('drachma.activeSlot'), slot);
    },
  );

  test('application exit waits for a successful graceful shutdown', () async {
    final shutdown = Completer<bool>();
    var completed = false;

    final response = applicationExitResponse(() => shutdown.future);
    unawaited(response.then((_) => completed = true));
    await Future<void>.delayed(Duration.zero);

    expect(completed, isFalse);
    shutdown.complete(true);
    expect(await response, AppExitResponse.exit);
  });

  test(
    'application exit is cancelled when native clients remain open',
    () async {
      expect(
        await applicationExitResponse(() async => false),
        AppExitResponse.cancel,
      );
    },
  );

  test('application exit is cancelled when shutdown throws', () async {
    expect(
      await applicationExitResponse(() async => throw StateError('failed')),
      AppExitResponse.cancel,
    );
  });
}
