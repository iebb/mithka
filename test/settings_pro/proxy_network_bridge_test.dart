import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/settings/network_proxy/proxy_network_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'handleNativeCall pushes snapshots and dedupes identical maps',
    () async {
      final transport = ChannelProxyNetworkTransport(
        channel: const MethodChannel('mithka/proxy_network_test_push'),
      );
      final received = <ProxyNetworkSnapshot>[];
      final sub = transport.snapshots.listen(received.add);

      await transport.handleNativeCall(
        const MethodCall('onNetworkChanged', {
          'vpn': true,
          'cellular': false,
          'wifi': false,
          'hasNetwork': true,
        }),
      );
      await transport.handleNativeCall(
        const MethodCall('onNetworkChanged', {
          'vpn': true,
          'cellular': false,
          'wifi': false,
          'hasNetwork': true,
        }),
      );
      await transport.handleNativeCall(
        const MethodCall('otherMethod', <String, Object>{}),
      );
      await transport.handleNativeCall(
        const MethodCall('onNetworkChanged', {
          'vpn': false,
          'cellular': true,
          'wifi': false,
          'hasNetwork': true,
        }),
      );

      expect(received, hasLength(2));
      expect(received.first.vpn, isTrue);
      expect(received.last.cellular, isTrue);

      await sub.cancel();
      await transport.stop();
    },
  );

  test(
    'current/start/stop map to getCurrent/start/stop and start pushes',
    () async {
      final calls = <String>[];
      const channel = MethodChannel('mithka/proxy_network');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call.method);
            if (call.method == 'start' || call.method == 'getCurrent') {
              return {
                'vpn': false,
                'cellular': false,
                'wifi': true,
                'hasNetwork': true,
              };
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final transport = ChannelProxyNetworkTransport();
      final received = <ProxyNetworkSnapshot>[];
      final sub = transport.snapshots.listen(received.add);

      await transport.start();
      expect(received, hasLength(1));
      expect(received.single.wifi, isTrue);

      final snap = await transport.current();
      expect(snap.wifi, isTrue);

      // After stop(), a restart must still deliver events.
      await transport.stop();
      await transport.start();
      expect(received.length, greaterThanOrEqualTo(2));

      expect(
        calls,
        containsAllInOrder(['start', 'getCurrent', 'stop', 'start']),
      );
      await sub.cancel();
      await transport.stop();
    },
  );

  test(
    'current() falls back to offline defaults on MissingPluginException',
    () async {
      const channel = MethodChannel('mithka/proxy_network_missing_test');
      final transport = ChannelProxyNetworkTransport(channel: channel);
      // No mock handler registered -> MissingPluginException.
      final snap = await transport.current();
      expect(snap.hasNetwork, isFalse);
      expect(snap.vpn, isFalse);
      expect(snap.wifi, isFalse);
      expect(snap.cellular, isFalse);
      await transport.stop();
    },
  );

  test('native bridge contracts exist on Android, iOS and OHOS', () {
    String read(String path) => File(path).readAsStringSync();

    final kotlin = read(
      'android/app/src/main/kotlin/ad/neko/mithka/ProxyNetworkPlugin.kt',
    );
    expect(kotlin, contains('package ad.neko.mithka'));
    expect(kotlin, contains('registerDefaultNetworkCallback'));
    expect(kotlin, contains('TRANSPORT_VPN'));
    expect(kotlin, contains('NET_CAPABILITY_INTERNET'));
    expect(kotlin, contains('onNetworkChanged'));
    expect(
      read('android/app/src/main/kotlin/ad/neko/mithka/MainActivity.kt'),
      contains('ProxyNetworkPlugin'),
    );

    final swift = read('ios/Runner/ProxyNetworkBridge.swift');
    expect(swift, contains('import Network'));
    expect(swift, contains('NWPathMonitor'));
    expect(swift, contains('usesInterfaceType(.wifi)'));
    expect(swift, contains('utun'));
    expect(
      read('ios/Runner/AppDelegate.swift'),
      contains('ProxyNetworkBridge(messenger:'),
    );
    final pbxproj = read('ios/Runner.xcodeproj/project.pbxproj');
    expect(
      RegExp(
        r'^\t\t[0-9A-F]{24} /\* ProxyNetworkBridge\.swift in Sources \*/ = \{isa = PBXBuildFile;',
        multiLine: true,
      ).allMatches(pbxproj).length,
      1,
    );
    expect(
      RegExp(
        r'^\t\t[0-9A-F]{24} /\* ProxyNetworkBridge\.swift \*/ = \{isa = PBXFileReference;',
        multiLine: true,
      ).allMatches(pbxproj).length,
      1,
    );
    expect(
      RegExp(
        r'^\t+[0-9A-F]{24} /\* ProxyNetworkBridge\.swift \*/,$',
        multiLine: true,
      ).allMatches(pbxproj).length,
      1,
    );
    expect(
      RegExp(
        r'^\t+[0-9A-F]{24} /\* ProxyNetworkBridge\.swift in Sources \*/,$',
        multiLine: true,
      ).allMatches(pbxproj).length,
      1,
    );

    final ets = read(
      'ohos/entry/src/main/ets/mithka/MithkaProxyNetworkPlugin.ets',
    );
    expect(ets, contains('mithka/proxy_network'));
    expect(ets, contains('BEARER_VPN'));
    expect(ets, contains('BEARER_WIFI'));
    expect(ets, contains('BEARER_CELLULAR'));
    expect(ets, contains('getNetCapabilitiesSync'));
    expect(ets, contains('getAllNetsSync'));
    expect(ets, contains('invokeMethod'));
    expect(
      read('ohos/entry/src/main/ets/entryability/EntryAbility.ets'),
      contains('MithkaProxyNetworkPlugin()'),
    );
    expect(
      read('ohos/entry/src/main/module.json5'),
      contains('ohos.permission.GET_NETWORK_INFO'),
    );
  });
}
