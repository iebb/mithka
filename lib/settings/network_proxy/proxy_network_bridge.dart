//
//  proxy_network_bridge.dart
//
//  Native bridge for proxy-by-network: the host tells Dart whether the active
//  bearer is VPN / mobile data / Wi-Fi and whether the device currently has any
//  network, so Dart can disable the enabled custom proxy when the user's
//  selected conditions match and restore it when they stop matching.
//
//  The channel name is `mithka/proxy_network`. Host methods:
//
//    start      -> returns current snapshot map {vpn, cellular, wifi, hasNetwork}
//    getCurrent -> returns current snapshot map
//    stop       -> null
//
//  Host pushes async events:
//    onNetworkChanged -> {vpn, cellular, wifi, hasNetwork}
//
//  Platform implementations live in:
//    android:  android/app/src/main/kotlin/ad/neko/mithka/ProxyNetworkPlugin.kt
//    ios:      ios/Runner/ProxyNetworkBridge.swift
//    ohos:     ohos/entry/src/main/ets/mithka/MithkaProxyNetworkPlugin.ets
//  All three register on channel `mithka/proxy_network`.

import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// One network reading. All booleans are false when unknown/offline.
@immutable
class ProxyNetworkSnapshot {
  const ProxyNetworkSnapshot({
    required this.vpn,
    required this.cellular,
    required this.wifi,
    required this.hasNetwork,
  });

  final bool vpn;
  final bool cellular;
  final bool wifi;
  final bool hasNetwork;

  Map<String, Object?> toMap() => <String, Object?>{
    'vpn': vpn,
    'cellular': cellular,
    'wifi': wifi,
    'hasNetwork': hasNetwork,
  };

  factory ProxyNetworkSnapshot.fromMap(Map<Object?, Object?> m) =>
      ProxyNetworkSnapshot(
        vpn: m['vpn'] == true,
        cellular: m['cellular'] == true,
        wifi: m['wifi'] == true,
        hasNetwork: m['hasNetwork'] == true,
      );

  @override
  bool operator ==(Object other) =>
      other is ProxyNetworkSnapshot &&
      other.vpn == vpn &&
      other.cellular == cellular &&
      other.wifi == wifi &&
      other.hasNetwork == hasNetwork;

  @override
  int get hashCode => Object.hash(vpn, cellular, wifi, hasNetwork);

  @override
  String toString() =>
      'ProxyNetworkSnapshot(vpn:$vpn cellular:$cellular wifi:$wifi hasNetwork:$hasNetwork)';
}

/// Transport between Dart and the host's network bearer monitor.
abstract interface class ProxyNetworkTransport {
  /// Current snapshot. May throw `MissingPluginException` on hosts without
  /// an implementation; callers degrade to all-false.
  Future<ProxyNetworkSnapshot> current({bool force = false});

  /// Start listening for bearer changes. Returns the current snapshot.
  Future<void> start();

  /// Stop listening.
  Future<void> stop();

  /// Deliver a host-pushed `onNetworkChanged` event.
  Future<void> handleNativeCall(MethodCall call);

  /// Live stream of snapshots; emits the current value on every change.
  Stream<ProxyNetworkSnapshot> get snapshots;
}

const MethodChannel kProxyNetworkChannel = MethodChannel(
  'mithka/proxy_network',
);

const ProxyNetworkSnapshot _offlineSnapshot = ProxyNetworkSnapshot(
  vpn: false,
  cellular: false,
  wifi: false,
  hasNetwork: false,
);

/// Production transport: one MethodChannel to the host, one broadcast
/// controller for pushed snapshot events.
class ChannelProxyNetworkTransport implements ProxyNetworkTransport {
  ChannelProxyNetworkTransport({MethodChannel? channel})
    : _channel = channel ?? kProxyNetworkChannel {
    _controller = StreamController<ProxyNetworkSnapshot>.broadcast(sync: true);
    _channel.setMethodCallHandler(handleNativeCall);
  }

  final MethodChannel _channel;
  late final StreamController<ProxyNetworkSnapshot> _controller;
  ProxyNetworkSnapshot? _lastEmitted;

  @override
  Future<ProxyNetworkSnapshot> current({bool force = false}) async {
    try {
      final map = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'getCurrent',
      );
      final snapshot = _parse(map);
      if (snapshot != null) return snapshot;
    } on MissingPluginException {
      // Desktop / web have no bridge.
    } on PlatformException {
      // Native side not ready yet.
    }
    return _offlineSnapshot;
  }

  @override
  Future<void> start() async {
    try {
      final map = await _channel.invokeMethod<Map<dynamic, dynamic>>('start');
      final snapshot = _parse(map) ?? await current(force: true);
      _emit(snapshot);
    } on MissingPluginException {
      // No bridge on this host.
    } on PlatformException {
      // Native side failed to start.
    }
  }

  @override
  Future<void> stop() async {
    _lastEmitted = null;
    try {
      await _channel.invokeMethod<void>('stop');
    } on MissingPluginException {
      // No bridge on this host.
    } on PlatformException {
      // Already stopped.
    }
    // Keep the broadcast stream and handler alive so the controller can be
    // restarted when a condition is re-enabled later.
  }

  @override
  Future<void> handleNativeCall(MethodCall call) async {
    try {
      if (call.method == 'onNetworkChanged') {
        final snapshot = _parse(call.arguments);
        if (snapshot != null) _emit(snapshot);
      }
    } catch (error) {
      debugPrint('🌐 [Mithka] ignored invalid network snapshot event: $error');
    }
  }

  void _emit(ProxyNetworkSnapshot snapshot) {
    if (snapshot == _lastEmitted || _controller.isClosed) return;
    _lastEmitted = snapshot;
    try {
      _controller.add(snapshot);
    } catch (error) {
      debugPrint('🌐 [Mithka] network snapshot listener failed: $error');
    }
  }

  ProxyNetworkSnapshot? _parse(dynamic arguments) {
    try {
      if (arguments is! Map) return null;
      for (final key in const ['vpn', 'cellular', 'wifi', 'hasNetwork']) {
        final value = arguments[key];
        if (value != null && value is! bool) return null;
      }
      return ProxyNetworkSnapshot.fromMap(arguments.cast<Object?, Object?>());
    } catch (_) {
      return null;
    }
  }

  @override
  Stream<ProxyNetworkSnapshot> get snapshots => _controller.stream;
}
