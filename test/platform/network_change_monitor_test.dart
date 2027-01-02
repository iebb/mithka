import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/platform/network_change_monitor.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('NetworkChangeMonitor interval', () {
    test('default reconnectIntervalSeconds is 20 (stalledAfter)', () {
      final monitor = NetworkChangeMonitor(
        readInterfaces: () async => 'wlan0|192.168.1.5',
        refreshNetwork: () {},
        refreshSystemProxy: () {},
      );
      addTearDown(monitor.dispose);
      expect(monitor.reconnectIntervalSeconds, 20);
      expect(monitor.reconnectIntervalSeconds, monitor.stalledAfter.inSeconds);
    });

    test('normalizeReconnectIntervalSeconds snaps and clamps to 5–120', () {
      final cases = {
        4: 5,
        0: 5,
        -999: 5,
        7: 5,
        8: 10,
        17: 15,
        20: 20,
        120: 120,
        999: 120,
      };
      cases.forEach((input, expected) {
        expect(
          NetworkChangeMonitor.normalizeReconnectIntervalSeconds(input),
          expected,
          reason: '$input',
        );
      });
    });

    test('setReconnectIntervalSeconds(11) persists snapped value 10', () async {
      SharedPreferences.setMockInitialValues(const {});
      final monitor = NetworkChangeMonitor(
        readInterfaces: () async => '',
        refreshNetwork: () {},
        refreshSystemProxy: () {},
      );
      addTearDown(monitor.dispose);
      await monitor.setReconnectIntervalSeconds(11);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(NetworkChangeMonitor.reconnectIntervalKey), 10);
      expect(monitor.reconnectIntervalSeconds, 10);
    });

    test('reconnects at a 15s interval including ConnectingToProxy', () async {
      SharedPreferences.setMockInitialValues(const {});
      var now = DateTime(2026, 1, 1, 12);
      var refreshes = 0;
      final monitor = NetworkChangeMonitor(
        readInterfaces: () async => 'wlan0|192.168.1.5',
        refreshNetwork: () => refreshes++,
        refreshSystemProxy: () {},
        connectionState: () => 'connectionStateConnectingToProxy',
        clock: () => now,
      );
      addTearDown(monitor.dispose);
      await monitor.setReconnectIntervalSeconds(15);
      await monitor.poll();
      expect(refreshes, 0);

      now = now.add(const Duration(seconds: 14));
      await monitor.poll();
      expect(refreshes, 0);

      now = now.add(const Duration(seconds: 1));
      await monitor.poll();
      expect(refreshes, 1);
      expect(monitor.reconnectCountdownSeconds, 15);
    });

    test('reconnectNow restarts the interval window', () async {
      SharedPreferences.setMockInitialValues(const {});
      var now = DateTime(2026, 1, 1, 12);
      var refreshes = 0;
      final monitor = NetworkChangeMonitor(
        readInterfaces: () async => 'wlan0|192.168.1.5',
        refreshNetwork: () => refreshes++,
        refreshSystemProxy: () {},
        connectionState: () => 'connectionStateConnecting',
        clock: () => now,
      );
      addTearDown(monitor.dispose);
      await monitor.poll();
      now = now.add(const Duration(seconds: 7));
      monitor.reconnectNow();
      expect(refreshes, 1);
      expect(monitor.reconnectCountdownSeconds, 20);

      now = now.add(const Duration(seconds: 20));
      await monitor.poll();
      expect(refreshes, 2);
    });

    test(
      'connectionStateReady never auto-reconnects and has no countdown',
      () async {
        SharedPreferences.setMockInitialValues(const {});
        var now = DateTime(2026, 1, 1, 12);
        var refreshes = 0;
        final monitor = NetworkChangeMonitor(
          readInterfaces: () async => 'wlan0|192.168.1.5',
          refreshNetwork: () => refreshes++,
          refreshSystemProxy: () {},
          connectionState: () => 'connectionStateReady',
          clock: () => now,
        );
        addTearDown(monitor.dispose);
        await monitor.poll();
        now = now.add(const Duration(seconds: 60));
        await monitor.poll();
        expect(refreshes, 0);
        expect(monitor.reconnectCountdownSeconds, isNull);
      },
    );

    test(
      'no network address never redials; signature change redials once',
      () async {
        SharedPreferences.setMockInitialValues(const {});
        var signature = '';
        var now = DateTime(2026, 1, 1, 12);
        var refreshes = 0;
        final monitor = NetworkChangeMonitor(
          readInterfaces: () async => signature,
          refreshNetwork: () => refreshes++,
          refreshSystemProxy: () {},
          connectionState: () => 'connectionStateConnecting',
          clock: () => now,
        );
        addTearDown(monitor.dispose);
        await monitor.poll();
        now = now.add(const Duration(minutes: 2));
        await monitor.poll();
        expect(monitor.hasNetworkAddress, isFalse);
        expect(monitor.reconnectCountdownSeconds, isNull);
        expect(refreshes, 0);

        signature = 'wlan0|192.168.1.5';
        await monitor.poll();
        expect(monitor.hasNetworkAddress, isTrue);
        expect(refreshes, 1);
        await monitor.poll();
        expect(refreshes, 1);
      },
    );

    test('loadPreferences loads stored 25s interval and uses it', () async {
      SharedPreferences.setMockInitialValues(const {
        NetworkChangeMonitor.reconnectIntervalKey: 25,
      });
      var now = DateTime(2026, 1, 1, 12);
      var refreshes = 0;
      final monitor = NetworkChangeMonitor(
        readInterfaces: () async => 'wlan0|192.168.1.5',
        refreshNetwork: () => refreshes++,
        refreshSystemProxy: () {},
        connectionState: () => 'connectionStateConnectingToProxy',
        clock: () => now,
      );
      addTearDown(monitor.dispose);
      await monitor.loadPreferences();
      expect(monitor.reconnectIntervalSeconds, 25);

      await monitor.poll();
      now = now.add(const Duration(seconds: 24));
      await monitor.poll();
      expect(refreshes, 0);
      now = now.add(const Duration(seconds: 1));
      await monitor.poll();
      expect(refreshes, 1);
    });
  });
}
