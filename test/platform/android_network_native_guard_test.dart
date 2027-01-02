//
//  proxy_android_network_native_guard_test.dart
//
//  Static contracts for the Android Wi-Fi toggle crash fix: network callbacks
//  marshal to the main Handler, ConnectivityManager calls and unregistration
//  are guarded against Throwable, and MainActivity disposes any prior plugin
//  before creating a new one on attach.
//

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _blockBetween(String source, String start, String end) {
  final from = source.indexOf(start);
  expect(from, greaterThanOrEqualTo(0), reason: 'missing $start');
  final to = source.indexOf(end, from + start.length);
  expect(to, greaterThan(from), reason: 'missing $end after $start');
  return source.substring(from, to);
}

void main() {
  const pluginPath =
      'android/app/src/main/kotlin/ad/neko/mithka/ProxyNetworkPlugin.kt';
  const activityPath =
      'android/app/src/main/kotlin/ad/neko/mithka/MainActivity.kt';
  const webProxyPath =
      'android/app/src/main/kotlin/ad/neko/mithka/WebProxyBridge.kt';

  group('ProxyNetworkPlugin native contracts', () {
    test('uses mithka package and expected bridge keys', () {
      final source = File(pluginPath).readAsStringSync();
      expect(source, contains('package ad.neko.mithka'));
      expect(source, isNot(contains('package x.')));
      for (final key in ['vpn', 'cellular', 'wifi', 'hasNetwork']) {
        expect(source, contains('"$key"'));
      }
      expect(source, contains('registerDefaultNetworkCallback'));
      expect(source, contains('onNetworkChanged'));
    });

    test('marshals every NetworkCallback body onto mainHandler', () {
      final source = File(pluginPath).readAsStringSync();
      final onAvailable = _blockBetween(
        source,
        'override fun onAvailable',
        'override fun onCapabilitiesChanged',
      );
      final onCapabilitiesChanged = _blockBetween(
        source,
        'override fun onCapabilitiesChanged',
        'override fun onLost',
      );
      final onLost = _blockBetween(
        source,
        'override fun onLost',
        'manager.registerDefaultNetworkCallback(nextCallback)',
      );

      for (final block in [onAvailable, onCapabilitiesChanged, onLost]) {
        expect(
          block.contains('postToMain') || block.contains('mainHandler.post'),
          isTrue,
          reason: block,
        );
        expect(block.contains('channel.invokeMethod'), isFalse, reason: block);
      }
    });

    test('guards snapshot reads, unregistration and main pushes', () {
      final source = File(pluginPath).readAsStringSync();
      final current = _blockBetween(
        source,
        'private fun currentSnapshot()',
        'private fun safePostSnapshot()',
      );
      expect(current, contains('try {'));
      expect(current, contains('catch ('));

      final stop = _blockBetween(
        source,
        'fun stop() {',
        'private fun postToMain',
      );
      expect(stop, contains('unregisterNetworkCallback'));
      expect(stop, contains('try {'));
      expect(stop, isNot(contains('removeCallbacksAndMessages')));
      expect(stop, contains('catch ('));

      expect(source, contains('channel.invokeMethod'));
      final push = _blockBetween(source, 'private fun pushSnapshot(', '\n}');
      expect(push, contains('try {'));
      expect(push, contains('catch (t: Throwable)'));
    });
  });

  group('MainActivity plugin lifecycle', () {
    test('disposes previous ProxyNetworkPlugin before creating a new one', () {
      final source = File(activityPath).readAsStringSync();
      final configure = _blockBetween(
        source,
        'override fun configureFlutterEngine(',
        'override fun ',
      );
      final disposeIndex = configure.indexOf('proxyNetworkPlugin?.dispose()');
      final createIndex = configure.indexOf(
        'proxyNetworkPlugin = ProxyNetworkPlugin(',
      );
      expect(disposeIndex, greaterThanOrEqualTo(0));
      expect(createIndex, greaterThan(disposeIndex));

      final cleanup = _blockBetween(
        source,
        'override fun cleanUpFlutterEngine(',
        'override fun onDestroy(',
      );
      expect(cleanup, contains('proxyNetworkPlugin?.dispose()'));
      expect(cleanup, contains('proxyNetworkPlugin = null'));
    });
  });

  group('WebProxyBridge destroy hardening', () {
    test('Carrier.destroy wraps WebView teardown in try/catch', () {
      final source = File(webProxyPath).readAsStringSync();
      final destroy = _blockBetween(source, 'fun destroy() {', '\n        }');
      expect(destroy, contains('view.destroy()'));
      expect(destroy, contains('catch (_: Throwable)'));
    });
  });
}
