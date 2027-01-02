//
//  network_change_monitor.dart
//
//  Re-asserts TDLib's network type when the device's interfaces change.
//
//  TDLib retries a failed connection by itself, but a socket orphaned by a
//  network change — Wi-Fi dropping for mobile data, a VPN going down, a new
//  default route — can sit in its retry backoff for a long time, and the
//  client then reads as "never reconnects" until the app is restarted.
//  `setNetworkType` is the lever that makes TDLib close what it holds and dial
//  again, so this monitor watches the address set and nudges it on every
//  change, and again when a connection has been dialling for too long on a
//  device that does have an address.
//

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../tdlib/td_client.dart';

class NetworkChangeMonitor extends ChangeNotifier with WidgetsBindingObserver {
  NetworkChangeMonitor({
    Future<String?> Function()? readInterfaces,
    void Function()? refreshNetwork,
    void Function()? refreshSystemProxy,
    String? Function()? connectionState,
    DateTime Function()? clock,
    this.pollInterval = const Duration(seconds: 4),
    this.stalledAfter = const Duration(seconds: 20),
    this.reconnectIntervalSecondsOverride,
  }) : _readInterfaces = readInterfaces ?? _deviceInterfaceSignature,
       _refreshSystemProxy =
           refreshSystemProxy ?? TdClient.shared.refreshSystemProxy,
       _connectionState =
           connectionState ?? (() => TdClient.shared.activeConnectionState),
       _now = clock ?? DateTime.now {
    _refreshNetwork = refreshNetwork ?? _defaultRefreshNetwork;
  }

  static final NetworkChangeMonitor shared = NetworkChangeMonitor();

  static const String reconnectIntervalKey =
      'mithka.network.reconnectIntervalSeconds';
  static const int minReconnectIntervalSeconds = 5;
  static const int maxReconnectIntervalSeconds = 120;
  static const int defaultReconnectIntervalSeconds = 20;

  /// Snaps [value] to a 5-second step and clamps it to 5–120 seconds.
  static int normalizeReconnectIntervalSeconds(int value) {
    final n = ((value / 5).round() * 5).toInt();
    return n < minReconnectIntervalSeconds
        ? minReconnectIntervalSeconds
        : n > maxReconnectIntervalSeconds
        ? maxReconnectIntervalSeconds
        : n;
  }

  /// Connection states in which TDLib is actively trying to reach a route
  /// (including through a proxy) rather than sitting idle or ready.
  static bool isDiallingConnectionState(String? state) =>
      state == 'connectionStateConnecting' ||
      state == 'connectionStateWaitingForNetwork' ||
      state == 'connectionStateConnectingToProxy';

  /// How often the interface set is sampled. A Wi-Fi or VPN hand-off takes a
  /// few seconds, so a shorter sample only spends syscalls.
  final Duration pollInterval;

  /// Default budget a dialling connection may sit before it is redialled;
  /// also the default reconnect interval when no preference is stored.
  final Duration stalledAfter;

  /// Test seam for overriding the default reconnect interval.
  final int? reconnectIntervalSecondsOverride;

  final Future<String?> Function() _readInterfaces;
  late final void Function() _refreshNetwork;
  final void Function() _refreshSystemProxy;
  final String? Function() _connectionState;
  final DateTime Function() _now;

  /// Whether the device holds any address, or null before the first look and
  /// where it cannot be told.
  ValueListenable<bool?> get hasAddress => _hasAddress;
  final _hasAddress = ValueNotifier<bool?>(null);

  Timer? _timer;
  Timer? _secondTimer;
  String? _signature;
  DateTime? _diallingSince;
  DateTime? _stallStartedAt;
  DateTime? _lastRefreshAt;
  String? _lastNotifiedKey;
  int? _reconnectIntervalSeconds;
  bool _started = false;
  bool _pollInFlight = false;
  bool _pollAgainRequested = false;
  bool _manualRedial = false;

  bool get isRunning => _started;

  /// Effective reconnect interval in seconds (persisted override or default).
  int get reconnectIntervalSeconds =>
      _reconnectIntervalSeconds ??
      reconnectIntervalSecondsOverride ??
      stalledAfter.inSeconds;

  String? get connectionState => _connectionState();

  bool get hasNetworkAddress => _signature != null && _signature!.isNotEmpty;

  bool get networkKnown => _signature != null;

  /// Whole seconds until the next automatic redial while dialling with an
  /// address; null when no redial is pending.
  int? get reconnectCountdownSeconds {
    if (!isDiallingConnectionState(_connectionState()) || !hasNetworkAddress) {
      return null;
    }
    final now = _now();
    final stallBase = _lastRefreshAt ?? _stallStartedAt ?? now;
    final elapsedMs = now.difference(stallBase).inMilliseconds;
    if (elapsedMs <= 0) return reconnectIntervalSeconds;
    final remainingMs = reconnectIntervalSeconds * 1000 - elapsedMs;
    if (remainingMs <= 0) return 0;
    return (remainingMs / 1000).ceil();
  }

  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    unawaited(loadPreferences());
    unawaited(poll());
    _timer = Timer.periodic(pollInterval, (_) => unawaited(poll()));
    _secondTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _onSecondTick(),
    );
  }

  void stop() {
    if (!_started) return;
    _started = false;
    _timer?.cancel();
    _timer = null;
    _secondTimer?.cancel();
    _secondTimer = null;
    WidgetsBinding.instance.removeObserver(this);
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }

  /// Loads the persisted reconnect interval without writing it back.
  Future<void> loadPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getInt(reconnectIntervalKey);
      if (raw == null) return;
      _reconnectIntervalSeconds = normalizeReconnectIntervalSeconds(raw);
      _lastNotifiedKey = null;
      notifyListeners();
    } catch (_) {
      // Preferences unavailable: keep the default interval.
    }
  }

  /// Persists and applies a new reconnect interval, restarting the window of
  /// an in-progress dialling attempt.
  Future<void> setReconnectIntervalSeconds(int seconds) async {
    final normalized = normalizeReconnectIntervalSeconds(seconds);
    _reconnectIntervalSeconds = normalized;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(reconnectIntervalKey, normalized);
    } catch (_) {}
    if (_diallingSince != null ||
        isDiallingConnectionState(_connectionState())) {
      _stallStartedAt = _now();
    }
    _lastNotifiedKey = null;
    notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Interface changes that happened while the app was paused are only
    // visible now; a background timer can also have been throttled.
    if (state == AppLifecycleState.resumed) {
      if (hasNetworkAddress || !networkKnown) _refreshSystemProxy();
      unawaited(poll());
    }
  }

  /// Samples the interface set once, then re-dials on a change or a stall.
  /// Overlapping calls are coalesced: one sample runs at a time and a burst of
  /// triggers requests at most one follow-up sample with fresh data.
  @visibleForTesting
  Future<void> poll() async {
    if (_pollInFlight) {
      _pollAgainRequested = true;
      return;
    }
    _pollInFlight = true;
    try {
      do {
        _pollAgainRequested = false;
        await _pollOnce();
      } while (_pollAgainRequested);
    } finally {
      _pollInFlight = false;
    }
  }

  Future<void> _pollOnce() async {
    final signature = await _readInterfaces();
    if (signature == null) return;
    final previous = _signature;
    _signature = signature;
    _hasAddress.value = signature.isNotEmpty;
    if (previous != null && signature != previous) {
      if (signature.isEmpty) {
        // Device lost all interface addresses (Wi-Fi off / airplane mode):
        // TDLib already sees no network. Redialling while offline only burns
        // retry attempts; we redial once when a real address returns.
        debugPrint('🌐 [Mithka] network offline ($previous -> no address)');
        _diallingSince = null;
        _emitIfChanged();
        return;
      }
      debugPrint(
        '🌐 [Mithka] network change: ${_shortSignature(previous)} -> '
        '${_shortSignature(signature)}',
      );
      _redial();
      _emitIfChanged();
      return;
    }
    _checkStalledDialling(signature.isNotEmpty);
    _emitIfChanged();
  }

  static String _shortSignature(String signature) =>
      signature.split(',').map((e) => e.split('|').first).join(',');

  void _defaultRefreshNetwork() {
    final sig = _signature ?? '';
    final networkType = sig.isEmpty
        ? 'networkTypeOther'
        : (sig.contains('wlan') || sig.contains('wifi') || sig.contains('eth'))
        ? 'networkTypeWiFi'
        : (sig.contains('rmnet') ||
              sig.contains('ccmni') ||
              sig.contains('wwan'))
        ? 'networkTypeMobile'
        : 'networkTypeOther';
    TdClient.shared.refreshNetwork(
      networkType: networkType,
      hasNetwork: hasNetworkAddress,
      force: _manualRedial,
    );
  }

  /// Forces an immediate redial and restarts the automatic reconnect window.
  void reconnectNow() {
    _manualRedial = true;
    try {
      _redial();
    } finally {
      _manualRedial = false;
    }
    _emitIfChanged();
    notifyListeners();
  }

  void _onSecondTick() {
    final address = _signature != null && _signature!.isNotEmpty;
    if (address) _checkStalledDialling(address);
    _emitIfChanged();
  }

  void _checkStalledDialling(bool hasAddress) {
    final state = _connectionState();
    final dialling = isDiallingConnectionState(state);
    if (!dialling || !hasAddress) {
      _diallingSince = null;
      return;
    }
    final now = _now();
    _diallingSince ??= now;
    final interval = Duration(seconds: reconnectIntervalSeconds);
    final base = _stallStartedAt ?? _diallingSince!;
    if (now.difference(base) < interval) return;
    final last = _lastRefreshAt;
    if (last != null && now.difference(last) < interval) return;
    debugPrint('network change: connection stalled in $state, redialling');
    _redial();
    _emitIfChanged();
  }

  void _redial() {
    _diallingSince = null;
    _stallStartedAt = _now();
    _lastRefreshAt = _now();
    if (hasNetworkAddress) _refreshSystemProxy();
    _refreshNetwork();
  }

  void _emitIfChanged() {
    final key =
        '${_connectionState()}|$reconnectCountdownSeconds|'
        '$reconnectIntervalSeconds|$hasNetworkAddress|$networkKnown';
    if (key == _lastNotifiedKey) return;
    _lastNotifiedKey = key;
    notifyListeners();
  }

  /// Every non-loopback address the device currently holds, sorted so the
  /// same set always signs the same string. An empty device (airplane mode,
  /// no route) signs an empty string.
  static Future<String?> _deviceInterfaceSignature() async {
    try {
      final interfaces = await NetworkInterface.list();
      final parts = <String>[
        for (final interface in interfaces)
          for (final address in interface.addresses)
            '${interface.name}|${address.address}',
      ]..sort();
      return parts.join(',');
    } catch (_) {
      return null;
    }
  }
}
