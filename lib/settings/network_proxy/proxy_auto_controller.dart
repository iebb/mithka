//
//  proxy_auto_controller.dart
//
//  Auto proxy by network: when the active bearer matches one of the
//  user-selected conditions (VPN / mobile data / Wi-Fi) and a custom proxy is
//  enabled, the proxy's enabled switch is turned off automatically. When the
//  device leaves those conditions the previously enabled proxy is switched
//  back on. A manual user change (toggling the proxy, editing the endpoint,
//  switching to system/direct) clears the auto-disabled bookmark so the proxy
//  is never re-enabled against the user's explicit choice.
//
//  The auto-off bookmark persists across restarts: if the device boots on a
//  matching network the proxy stays off until the user leaves that network
//  or toggles the proxy manually.
//
//  Desktop (macOS / Windows / Linux) and web are not supported: the page gate
//  hides the whole auto-proxy card there. HarmonyOS is supported through its
//  own native bridge.
//
//  The controller owns no TDLib state itself: it routes through
//  `ProxyAutoActions` (production: `TdAutoActions`, which applies per-client
//  via `TdClient.applyProxyConfigToClient` on `proxyManagedClientIds`), so
//  every account slot keeps its own proxy decision.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../tdlib/td_client.dart';
import 'proxy_config.dart';
import 'proxy_config.dart' as proxy_config;
import 'proxy_network_bridge.dart';
import 'proxy_status.dart';

export 'proxy_config.dart'
    show autoProxyByNetworkSupported, autoProxyByNetworkSupportedFor;

/// Bitmask flags for the user-selected auto-disable conditions.
const int kProxyAutoVpn = 1;
const int kProxyAutoMobileData = 2;
const int kProxyAutoWifi = 4;

/// Whether a [ProxyNetworkSnapshot] matches the selected disable mask.
bool proxyAutoMatchesConditions(ProxyNetworkSnapshot snap, int mask) {
  if (!snap.hasNetwork) return false;
  if (mask & kProxyAutoVpn != 0 && snap.vpn) return true;
  if (mask & kProxyAutoMobileData != 0 && snap.cellular) return true;
  if (mask & kProxyAutoWifi != 0 && snap.wifi) return true;
  return false;
}

/// One account-scoped proxy application. Production routes every concrete
/// TDLib client id in `TdClient.proxyManagedClientIds`.
abstract interface class ProxyAutoActions {
  /// Concrete TDLib client ids that own parameters and are not Bot API
  /// backends — the set auto-proxy decisions apply to.
  Future<List<int>> activeClientIds();

  /// Applies [config] to [clientId] (adds/enables/disables as needed).
  Future<void> applyConfig(ProxyConfig config, int clientId);

  /// Tells the sidebar / page to re-read proxy status after a change.
  Future<void> notifyProxiesChanged();
}

/// Production actions: TDLib per-client apply + shared status refresh.
class TdAutoActions implements ProxyAutoActions {
  const TdAutoActions();

  @override
  Future<List<int>> activeClientIds() async {
    return TdClient.shared.proxyManagedClientIds.toList();
  }

  @override
  Future<void> applyConfig(ProxyConfig config, int clientId) async {
    await TdClient.shared.applyProxyConfigToClient(config, clientId);
  }

  @override
  Future<void> notifyProxiesChanged() async {
    unawaited(ProxyStatusController.shared.refresh());
  }
}

/// Persisted keys.
const String _kDisableMaskKey = 'mithka.proxy.autoDisableConditions.v1';
const String _kAutoDisabledKey = 'mithka.proxy.autoDisabledByNetwork.v1';

/// Serial evaluation guard so overlapping network snapshots never race:
/// bodies run strictly one after another on a chain that never dies on error.
class _EvalGate {
  Future<void> _tail = Future<void>.value();

  Future<void> run(Future<void> Function() body) {
    final next = _tail.then((_) => body());
    _tail = next.catchError((Object _) {});
    return next;
  }

  Future<void> get idle => _tail;
}

/// Controller: one per app (shared), or injected for tests.
class ProxyAutoController extends ChangeNotifier {
  static const String disableMaskKey = _kDisableMaskKey;
  static const String autoDisabledKey = _kAutoDisabledKey;
  static const int vpnFlag = kProxyAutoVpn;
  static const int mobileDataFlag = kProxyAutoMobileData;
  static const int wifiFlag = kProxyAutoWifi;
  static bool autoProxyByNetworkSupportedFor(
    TargetPlatform platform, {
    bool ohos = false,
    bool isWeb = kIsWeb,
  }) => proxy_config.autoProxyByNetworkSupportedFor(
    platform,
    ohos: ohos,
    isWeb: isWeb,
  );

  ProxyAutoController._();

  static final ProxyAutoController shared = ProxyAutoController._();

  /// Test constructor: inject transport, actions and preference store.
  ProxyAutoController.forTesting({
    required this._network,
    required this._actions,
    required this._prefs,
  }) {
    _autoDisabled = _prefs?.getBool(_kAutoDisabledKey) ?? false;
    _wasDisabled = _autoDisabled;
    _listenToSnapshots();
  }

  ProxyNetworkTransport? _network;
  ProxyAutoActions? _actions;
  SharedPreferences? _prefs;

  int _disableMask = 0;

  /// Bitmask of user-selected conditions (VPN | mobile | wifi).
  int get disableMask => _disableMask;

  bool _autoDisabled = false;

  /// Internal bookmark: the auto feature turned the proxy switch off.
  bool get autoDisabled => _autoDisabled;

  ProxyNetworkSnapshot? _networkSnapshot;

  /// Last bearer reading from the host, or null before the first update.
  ProxyNetworkSnapshot? get networkSnapshot => _networkSnapshot;

  bool _started = false;
  StreamSubscription<ProxyNetworkSnapshot>? _sub;
  final _gate = _EvalGate();

  /// Whether the current host can run auto-proxy at all.
  bool get supportsAutoProxyByNetwork => autoProxyByNetworkSupported();

  @visibleForTesting
  Future<void> get debugIdle => _gate.idle;

  /// Initialize from persisted prefs. Idempotent.
  Future<void> initialize({
    required ProxyNetworkTransport network,
    required ProxyAutoActions actions,
    required SharedPreferences prefs,
  }) async {
    if (_started) return;
    _network = network;
    _actions = actions;
    _prefs = prefs;

    _disableMask = _prefs!.getInt(_kDisableMaskKey) ?? 0;
    _autoDisabled = _prefs!.getBool(_kAutoDisabledKey) ?? false;
    // A restored bookmark means the last applied decision was "off"; without
    // this, the first non-matching snapshot after a restart compares false ==
    // false and skips restoring the switch.
    _wasDisabled = _autoDisabled;

    if (_disableMask != 0) {
      await _startNetwork();
    }
    _listenToSnapshots();
    _started = true;
    notifyListeners();
  }

  /// Select/deselect one condition flag. Persists and re-evaluates. All
  /// state transitions run on [_gate] so rapid condition toggles never race
  /// snapshot evaluations or overlap proxy apply calls.
  Future<void> setCondition(int flag, bool enabled) async {
    if (_prefs == null) return;
    await _gate.run(() async {
      final prefs = _prefs;
      if (prefs == null) return;
      final newMask = enabled ? _disableMask | flag : _disableMask & ~flag;
      if (newMask == _disableMask) return;
      _disableMask = newMask;
      await prefs.setInt(_kDisableMaskKey, newMask);
      if (newMask == 0) {
        await _stopNetwork();
        if (_autoDisabled) await _applyProxyDisable(false);
      } else {
        await _startNetworkIfNeeded();
        await _evaluateOnGate();
      }
      notifyListeners();
    });
  }

  /// Call on every explicit user proxy change: toggling on/off, switching
  /// modes, editing the endpoint, adding/removing a proxy. Clears the
  /// auto-disabled state so a matching network does not immediately re-disable
  /// a proxy the user just turned on.
  Future<void> onManualProxyChange() async {
    if (_prefs == null) return;
    await _gate.run(() async {
      final prefs = _prefs;
      if (prefs == null) return;
      _autoDisabled = false;
      // Remember the current network decision so a matching network does not
      // immediately re-disable a proxy the user just turned back on.
      _wasDisabled =
          _networkSnapshot != null &&
          proxyAutoMatchesConditions(_networkSnapshot!, _disableMask);
      await prefs.setBool(_kAutoDisabledKey, false);
      notifyListeners();
    });
  }

  /// Re-evaluate against [snap]. Skips re-application when the disable
  /// decision is unchanged from the last evaluation.
  Future<void> evaluate(ProxyNetworkSnapshot? snap) async {
    if (_actions == null) return;
    if (snap != null) _networkSnapshot = snap;
    await _gate.run(_evaluateOnGate);
  }

  /// Must be called while holding [_gate].
  Future<void> _evaluateOnGate() async {
    final current = _networkSnapshot;
    if (current == null || _actions == null) return;
    if (!current.hasNetwork) {
      // Offline is not an exit from the disable condition: keep the proxy
      // as-is until a real bearer reading arrives.
      notifyListeners();
      return;
    }
    final disable = proxyAutoMatchesConditions(current, _disableMask);
    if (disable == _wasDisabled) return;
    _wasDisabled = disable;
    await _applyProxyDisable(disable);
  }

  bool _wasDisabled = false;

  void _onNetworkSnapshot(ProxyNetworkSnapshot snap) {
    if (_networkSnapshot == snap) return;
    _networkSnapshot = snap;
    notifyListeners();
    unawaited(evaluate(snap));
  }

  void _listenToSnapshots() {
    if (_sub != null || _network == null) return;
    _sub = _network!.snapshots.listen(_onNetworkSnapshot);
  }

  Future<void> _startNetwork() async {
    if (_started) return;
    await _network?.start();
    _listenToSnapshots();
    _started = true;
  }

  Future<void> _startNetworkIfNeeded() async {
    if (_started) return;
    await _startNetwork();
  }

  Future<void> _stopNetwork() async {
    await _sub?.cancel();
    _sub = null;
    await _network?.stop();
    _started = false;
    _networkSnapshot = null;
  }

  /// Flips the persisted enabled switch and applies it to every managed client.
  Future<void> _applyProxyDisable(bool disable) async {
    if (_actions == null || _prefs == null) return;

    final config = await ProxyConfig.load(preferences: _prefs!);

    if (disable) {
      // Never turn off a proxy the user already turned off.
      if (_autoDisabled || !config.enabled) return;
      await _prefs!.setBool(_kAutoDisabledKey, true);
      await ProxyConfig.setEnabledFlag(false, preferences: _prefs!);
      _autoDisabled = true;
      final effective = config.copyWith(enabled: false);
      final ids = await _actions!.activeClientIds();
      for (final id in ids) {
        try {
          await _actions!.applyConfig(effective, id);
        } catch (_) {
          // One account failing must not strand the rest.
        }
      }
      await _actions!.notifyProxiesChanged();
      notifyListeners();
    } else {
      if (!_autoDisabled) return;
      // Nothing valid to restore: only clear the auto-off bookmark.
      if (!config.configured ||
          config.server.trim().isEmpty ||
          config.port <= 0) {
        await _prefs!.setBool(_kAutoDisabledKey, false);
        _autoDisabled = false;
        notifyListeners();
        return;
      }
      await _prefs!.setBool(_kAutoDisabledKey, false);
      await ProxyConfig.setEnabledFlag(true, preferences: _prefs!);
      _autoDisabled = false;
      final effective = config.copyWith(enabled: true);
      final ids = await _actions!.activeClientIds();
      for (final id in ids) {
        try {
          await _actions!.applyConfig(effective, id);
        } catch (_) {}
      }
      await _actions!.notifyProxiesChanged();
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _network?.stop();
    super.dispose();
  }
}
