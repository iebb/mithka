//
//  proxy_proxy_platform_options_test.dart
//
//  Pure platform capability checks behind the proxy page's mode controls.
//

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/settings/network_proxy/proxy_config.dart';

void main() {
  group('system proxy support', () {
    test('only Android, Linux, Windows and OHOS resolve system proxies', () {
      expect(systemProxySupportedOnPlatform(TargetPlatform.android), isTrue);
      expect(systemProxySupportedOnPlatform(TargetPlatform.linux), isTrue);
      expect(systemProxySupportedOnPlatform(TargetPlatform.windows), isTrue);
      expect(
        systemProxySupportedOnPlatform(TargetPlatform.android, ohos: true),
        isTrue,
      );
      expect(
        systemProxySupportedOnPlatform(TargetPlatform.linux, ohos: true),
        isTrue,
      );

      expect(systemProxySupportedOnPlatform(TargetPlatform.iOS), isFalse);
      expect(systemProxySupportedOnPlatform(TargetPlatform.macOS), isFalse);
      expect(
        systemProxySupportedOnPlatform(TargetPlatform.android, isWeb: true),
        isFalse,
      );
      expect(
        systemProxySupportedOnPlatform(TargetPlatform.linux, isWeb: true),
        isFalse,
      );
      expect(
        systemProxySupportedOnPlatform(
          TargetPlatform.iOS,
          ohos: true,
          isWeb: true,
        ),
        isFalse,
      );
    });
  });

  group('proxy mode options', () {
    test('Android, iOS and OHOS use the enable switch instead of radios', () {
      for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
        final options = proxyModeOptionsForPlatform(platform);
        expect(options, isEmpty);
        expect(options, isNot(contains(ProxyMode.disabled)));
        expect(options, isNot(contains(ProxyMode.system)));
        expect(options, isNot(contains(ProxyMode.custom)));
        expect(proxyEnableSwitchForPlatform(platform), isTrue);
      }

      final ohos = proxyModeOptionsForPlatform(
        TargetPlatform.android,
        ohos: true,
      );
      expect(ohos, isEmpty);
      expect(ohos, isNot(contains(ProxyMode.disabled)));
      expect(
        proxyEnableSwitchForPlatform(TargetPlatform.android, ohos: true),
        isTrue,
      );
      expect(
        proxyModeOptionsForPlatform(TargetPlatform.linux, ohos: true),
        isEmpty,
      );
    });

    test('macOS hides system mode and keeps disabled plus custom', () {
      expect(proxyModeOptionsForPlatform(TargetPlatform.macOS), [
        ProxyMode.disabled,
        ProxyMode.custom,
      ]);
      expect(
        proxyModeOptionsForPlatform(TargetPlatform.macOS),
        isNot(contains(ProxyMode.system)),
      );
      expect(proxyEnableSwitchForPlatform(TargetPlatform.macOS), isFalse);
    });

    test('Linux and Windows offer disabled, system and custom modes', () {
      for (final platform in [TargetPlatform.linux, TargetPlatform.windows]) {
        expect(proxyModeOptionsForPlatform(platform), [
          ProxyMode.disabled,
          ProxyMode.system,
          ProxyMode.custom,
        ]);
        expect(proxyEnableSwitchForPlatform(platform), isFalse);
      }
    });

    test('web never exposes system mode or the mobile enable switch', () {
      expect(proxyModeOptionsForPlatform(TargetPlatform.linux, isWeb: true), [
        ProxyMode.disabled,
        ProxyMode.custom,
      ]);
      expect(
        proxyEnableSwitchForPlatform(TargetPlatform.android, isWeb: true),
        isFalse,
      );
    });
  });
}
