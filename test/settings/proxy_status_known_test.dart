//
//  proxy_status_known_test.dart
//
//  A connection update or proxy mutation can arrive before getProxies answers
//  for the active slot. The snapshot must stay unknown until a successful read
//  lands, otherwise the datacenter probe treats a stale/empty list as "no
//  proxy" and dials around an enabled proxy.
//

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/settings/network_proxy/proxy_status.dart';

void main() {
  Map<String, dynamic> connectionState(String type) => {
    '@type': 'updateConnectionState',
    'state': {'@type': type},
  };

  test('stays unknown until the refreshed proxy list lands', () async {
    final updates = StreamController<Map<String, dynamic>>.broadcast();
    addTearDown(updates.close);
    final nextRead = Completer<Map<String, dynamic>>();
    var reads = 0;
    final proxy = ProxyStatusController.forTesting(
      queryForSlot: (request, slot) async {
        if (request['@type'] == 'getProxies') {
          reads++;
          if (reads == 1) return {'@type': 'proxies', 'proxies': []};
          return nextRead.future;
        }
        return {
          '@type': 'connectionState',
          'state': {'@type': 'connectionStateReady'},
        };
      },
      activeSlot: () => 0,
      connectionUpdates: updates.stream,
    );
    addTearDown(proxy.dispose);
    proxy.ensureTracking();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(proxy.snapshot.known, isTrue);

    // A connection state push says the proxy list may have moved before the
    // refreshed getProxies answer arrives.
    updates.add(connectionState('connectionStateUpdating'));
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(proxy.snapshot.known, isFalse);

    nextRead.complete({'@type': 'proxies', 'proxies': []});
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(proxy.snapshot.known, isTrue);
  });

  test(
    'a proxy mutation keeps the state unknown until the list is read',
    () async {
      final nextRead = Completer<Map<String, dynamic>>();
      var reads = 0;
      final proxy = ProxyStatusController.forTesting(
        queryForSlot: (request, slot) async {
          if (request['@type'] == 'getProxies') {
            reads++;
            if (reads == 1) return {'@type': 'proxies', 'proxies': []};
            return nextRead.future;
          }
          return {
            '@type': 'connectionState',
            'state': {'@type': 'connectionStateReady'},
          };
        },
        activeSlot: () => 0,
      );
      addTearDown(proxy.dispose);
      proxy.ensureTracking();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(proxy.snapshot.known, isTrue);

      proxy.proxiesChanged();
      expect(proxy.snapshot.known, isFalse);

      nextRead.complete({'@type': 'proxies', 'proxies': []});
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(proxy.snapshot.known, isTrue);
    },
  );
}
