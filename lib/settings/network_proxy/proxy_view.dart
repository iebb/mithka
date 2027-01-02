//
//  proxy_view.dart
//
//  代理 — connection proxy settings backed by TDLib (getProxies / addProxy /
//  enableProxy / disableProxy / removeProxy / testProxy). System, direct and custom modes plus
//  the list of configured proxies (tap to enable; the active one carries a
//  brand checkmark; every row carries its own availability chip), a 测试全部
//  action that probes each saved proxy, a 删除不可用的代理 action once a probe
//  has failed, and an 添加代理 row that opens a full-page custom editor.
//  SOCKS5 / HTTP / MTProto / Web.
//
//  Reached from the sidebar AND from the login screen's own 代理 shortcut, so
//  the client behind it may still be opening its database (a fresh add-account
//  slot): until the first getProxies answers, the page keeps its waiting state
//  and re-reads on the client's first pushed update instead of rendering an
//  empty list that would read as "nothing saved".
//
//  A saved proxy list lives in the TDLib client — for a slot that has not
//  signed in yet, that client answers getProxies from its own database as soon
//  as setTdlibParameters ran, so the login screen's page reads exactly what the
//  sidebar page reads. Only the 连接状态 half of the chip needs a link; a
//  not-yet-connected client reports no state, which is why the status
//  controller reports an unknown connection state rather than a failure.
//

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../components/app_confirm_dialog.dart';
import '../../components/app_dialog.dart';
import '../../components/app_icons.dart';
import '../../components/app_interactive_surface.dart';
import '../../components/app_settings_slider.dart';
import '../../components/error_toast.dart';
import '../../components/settings_selection_row.dart';
import '../../components/toast.dart';
import '../../components/ui_components.dart';
import '../../platform/network_change_monitor.dart';
import '../../platform/ohos_support.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';
import '../../theme/app_theme.dart';
import 'proxy_auto_controller.dart';
import 'proxy_config.dart';
import 'proxy_status.dart';
import 'system_proxy.dart';

/// Human-facing connection status shown by the proxy page's hero card.
enum ProxyConnectionStatus {
  offline,
  viaProxy,
  direct,
  connecting,
  notConnected,
}

/// Maps a TDLib connection state and whether a proxy is carrying traffic to a
/// human status. Once past `connectingToProxy` the tunnel itself exists, so
/// `connecting` with an active proxy still means "connected via proxy".
ProxyConnectionStatus proxyConnectionStatusFor({
  required String? state,
  required bool deviceOffline,
  required bool proxyActive,
}) {
  if (deviceOffline || state == 'connectionStateWaitingForNetwork') {
    return ProxyConnectionStatus.offline;
  }
  return switch (state) {
    'connectionStateReady' || 'connectionStateUpdating' =>
      proxyActive
          ? ProxyConnectionStatus.viaProxy
          : ProxyConnectionStatus.direct,
    'connectionStateConnecting' =>
      proxyActive
          ? ProxyConnectionStatus.viaProxy
          : ProxyConnectionStatus.connecting,
    'connectionStateConnectingToProxy' => ProxyConnectionStatus.connecting,
    _ => ProxyConnectionStatus.notConnected,
  };
}

/// The concrete TDLib client a proxy page's rows belong to.
///
/// Proxy ids are account-scoped: id 42 in one account is a different row from
/// id 42 in another. A page that outlives an account switch — the confirmation
/// dialog is the long await — must keep every read and every removal on the
/// account whose rows the user is looking at.
abstract interface class ProxyViewOwner {
  int get clientId;

  /// Query bound to [clientId]. It never resolves the foreground account.
  Future<Map<String, dynamic>> query(Map<String, dynamic> request);

  /// False once the user switched accounts, this slot's client was replaced or
  /// closed, or shutdown started.
  bool get isCurrent;

  /// Applies the locally saved proxy config to this owner's client, never to
  /// whichever account happens to be in the foreground.
  Future<void> applySavedProxy();

  /// Applies [config] to this owner's client, never to the foreground account.
  Future<void> applyProxyConfig(ProxyConfig config);
}

/// Supplies the owner a proxy page runs against.
abstract interface class ProxyViewAccounts {
  static const ProxyViewAccounts defaultAccounts = TdProxyViewAccounts();

  /// The registry the pinned owners come from.
  TdClient get registry;

  /// Null when nothing can be pinned: nothing logged in, shutdown already
  /// running, or a client replaced between the reads.
  ProxyViewOwner? pinActiveOwner();

  /// Foreground account changes, so a page pinned to the old account re-reads
  /// instead of keeping another account's rows on screen.
  Stream<int> get activeSlotChanges;
}

final class _TdProxyViewOwner implements ProxyViewOwner {
  _TdProxyViewOwner(this._client, this._slot, this._clientId);

  final TdClient _client;
  final int _slot;
  final int _clientId;

  @override
  int get clientId => _clientId;

  @override
  Future<Map<String, dynamic>> query(Map<String, dynamic> request) =>
      _client.queryTo(request, _clientId);

  @override
  bool get isCurrent =>
      !_client.isShuttingDown &&
      _client.clientId(_slot) == _clientId &&
      _client.activeClientId == _clientId;

  @override
  Future<void> applySavedProxy() => _client.applySavedProxyToClient(_clientId);

  @override
  Future<void> applyProxyConfig(ProxyConfig config) =>
      _client.applyProxyConfigToClient(config, _clientId);
}

/// Production registry: pins the foreground account's concrete client the way
/// the switcher reads each account's identity, without retaining anything.
///
/// Tests pass a private [TdClient.forTesting] registry so the same pinning and
/// query path runs against synthetic bindings.
final class TdProxyViewAccounts implements ProxyViewAccounts {
  const TdProxyViewAccounts([this._client]);

  final TdClient? _client;

  @override
  TdClient get registry => _client ?? TdClient.shared;

  @override
  ProxyViewOwner? pinActiveOwner() {
    final client = registry;
    if (client.isShuttingDown) return null;
    final slot = client.activeSlot;
    final clientId = client.activeClientId;
    if (clientId == 0) return null;
    // A session swap or a QR reset can replace the slot's client between those
    // two reads; pinning that would page an account nobody looked at.
    if (client.clientId(slot) != clientId) return null;
    return _TdProxyViewOwner(client, slot, clientId);
  }

  @override
  Stream<int> get activeSlotChanges => registry.subscribeActiveSlotChanges();
}

class ProxyView extends StatefulWidget {
  const ProxyView({
    super.key,
    this.accounts = ProxyViewAccounts.defaultAccounts,
    this.networkMonitor,
    this.proxyAutoController,
    this.targetPlatform,
  });

  final ProxyViewAccounts accounts;

  /// Reconnect/network-change monitor behind the status card and reconnect
  /// slider; defaults to the process-wide shared monitor.
  final NetworkChangeMonitor? networkMonitor;

  /// Test seam for auto-proxy-by-network; defaults to the shared controller.
  final ProxyAutoController? proxyAutoController;

  /// Test seam for platform-dependent mode controls; defaults to the host.
  final TargetPlatform? targetPlatform;

  @override
  State<ProxyView> createState() => _ProxyViewState();
}

class _ProxyViewState extends State<ProxyView> {
  StreamSubscription<Map<String, dynamic>>? _clientWakeSub;
  StreamSubscription<int>? _slotSub;
  List<Map<String, dynamic>> _proxies = [];
  bool _loading = true;
  ProxyMode _mode = ProxyMode.system;
  bool _preferIpv6 = false;
  bool _changing = false;
  bool _redialing = false;

  /// False until a getProxies read actually answered. The list lives inside
  /// the TDLib client, and a client still opening its database — the fresh
  /// slot behind the login screen's add-account flow — cannot answer yet:
  /// TDLib 1.8.69 queues a pre-parameters read with no reply at all, so
  /// "no answer" must never render as "no proxy".
  bool _clientReady = false;
  int _loadGeneration = 0;

  /// Bumped when the network route or the live proxy status moves, so probe
  /// verdicts measured on an old bearer never paint on the new one.
  int _networkEpoch = 0;
  String _monitorRouteKey = '';

  /// The account whose rows are on screen. Every read and every mutation for
  /// this page runs against it, never against whichever account is foreground
  /// when the request finally leaves.
  ProxyViewOwner? _owner;

  /// Bumped whenever the page stops owning the rows it pinned, so answers and
  /// confirmation batches started under a previous owner are discarded even if
  /// the same account later returns to the foreground.
  int _ownerGeneration = 0;

  /// The last probe verdict per proxy id, keyed by the TDLib proxy id. Only a
  /// probe or a live link state ever writes here; removing a proxy drops its
  /// entry with it. Cleared when the page adopts another account, because ids
  /// are only unique inside one account.
  final Map<int, ProxyCheckResult> _checks = {};
  final Map<int, int> _checkEpochs = {};

  /// One counter per proxy id, bumped every time a fresh probe starts, so an
  /// answer that belongs to a probe the user has since re-run is discarded.
  final Map<int, int> _checkGeneration = {};

  /// The reduced verdict of the testProxy currently in flight per (client,
  /// proxy id). Two taps, or a tap racing 测试全部, share this one request
  /// instead of issuing a second testProxy for the same proxy; the client id
  /// keeps another account's id 42 from joining this account's probe.
  final Map<(int, int), Future<ProxyCheckResult>> _pendingChecks = {};

  /// What the probe itself is told to wait, and how long the page waits past
  /// that before it gives up on a client that stopped answering.
  static const Duration _probeTimeout = Duration(seconds: 5);
  static const Duration _probeAnswerGrace = Duration(seconds: 2);

  TargetPlatform get _platform =>
      widget.targetPlatform ?? defaultTargetPlatform;

  bool get _supportsAutoProxyByNetwork =>
      widget.proxyAutoController?.supportsAutoProxyByNetwork ??
      autoProxyByNetworkSupportedFor(_platform, ohos: isOhosTarget);

  NetworkChangeMonitor get _monitor =>
      widget.networkMonitor ?? NetworkChangeMonitor.shared;

  ProxyAutoController get _autoProxy =>
      widget.proxyAutoController ?? ProxyAutoController.shared;

  int _nextCheckGeneration(int id) =>
      _checkGeneration[id] = (_checkGeneration[id] ?? 0) + 1;

  /// Whether [owner] still owns this page and the answer captured under
  /// [ownerGeneration] still describes what the user is looking at.
  bool _isOwnerCurrent(ProxyViewOwner owner, int ownerGeneration) =>
      mounted && ownerGeneration == _ownerGeneration && owner.isCurrent;

  @override
  void initState() {
    super.initState();
    // The chips read the shared status for an enabled proxy that has not been
    // probed yet, so this surface keeps that meter tracking too — the same
    // call the sidebar shortcut makes, and idempotent.
    ProxyStatusController.shared.ensureTracking();
    ProxyStatusController.shared.addListener(_onProxyStatusChanged);
    _monitor.addListener(_onMonitorChanged);
    _autoProxy.addListener(_onAutoProxyChanged);
    _monitorRouteKey = _routeKey;
    _load();
    _listenForClientWake();
    _slotSub = widget.accounts.activeSlotChanges.listen(
      (_) => _onForegroundChanged(),
    );
  }

  @override
  void dispose() {
    ProxyStatusController.shared.removeListener(_onProxyStatusChanged);
    _monitor.removeListener(_onMonitorChanged);
    _autoProxy.removeListener(_onAutoProxyChanged);
    unawaited(_clientWakeSub?.cancel());
    unawaited(_slotSub?.cancel());
    super.dispose();
  }

  String get _routeKey =>
      '${_monitor.connectionState}|${_monitor.hasNetworkAddress}|'
      '${_monitor.networkKnown}';

  void _onMonitorChanged() {
    if (!mounted) return;
    setState(() {
      // Countdown ticks notify every second; only an actual route/state move
      // invalidates probe verdicts measured on the old route.
      final routeKey = _routeKey;
      if (routeKey != _monitorRouteKey) {
        _monitorRouteKey = routeKey;
        _networkEpoch++;
        _checks.clear();
        _checkEpochs.clear();
      }
    });
  }

  void _onProxyStatusChanged() {
    if (!mounted) return;
    setState(() => _networkEpoch++);
  }

  void _onAutoProxyChanged() {
    if (!mounted) return;
    setState(() {});
    unawaited(_syncProxyModeFromPrefs());
  }

  Future<void> _syncProxyModeFromPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final nextMode = ProxyConfig.mode(
      prefs,
      legacyEnabled: _mode == ProxyMode.custom,
    );
    if (nextMode == _mode) return;
    setState(() => _mode = nextMode);
  }

  /// Whether the device itself has no network right now.
  bool get _deviceOffline {
    if (isOfflineConnectionState(_monitor.connectionState)) return true;
    if (_monitor.networkKnown && !_monitor.hasNetworkAddress) return true;
    return ProxyStatusController.shared.snapshot.indicator ==
        ProxyIndicator.unreachable;
  }

  /// Pushed TDLib connection state, from the monitor when known and from the
  /// shared status meter's last reading otherwise.
  String? get _liveConnectionState {
    final state = _monitor.connectionState;
    if (state != null) return state;
    return switch (ProxyStatusController.shared.snapshot.indicator) {
      ProxyIndicator.connected => 'connectionStateReady',
      ProxyIndicator.connecting => 'connectionStateConnectingToProxy',
      ProxyIndicator.unreachable => 'connectionStateWaitingForNetwork',
      _ => null,
    };
  }

  /// The foreground account changed. Drop the old owner's verdicts and any
  /// confirmation batch that was captured against it before re-reading the
  /// account now on screen.
  void _onForegroundChanged() {
    if (!mounted) return;
    setState(() {
      _owner = null;
      _ownerGeneration++;
      _networkEpoch++;
      _checks.clear();
      _checkEpochs.clear();
      _checkGeneration.clear();
      _pendingChecks.clear();
    });
    unawaited(_load());
  }

  /// Re-reads on the first pushed authorization/connection state while the
  /// page is still waiting on its read. The parameters bootstrap runs before
  /// these updates fan out, so the re-read lands past TDLib's queue and gets
  /// answered once the database is open. Event-driven: nothing polls.
  void _listenForClientWake() {
    _clientWakeSub = widget.accounts.registry
        .updatesOfAny(const [
          'updateAuthorizationState',
          'updateConnectionState',
        ])
        .listen((_) => unawaited(_load()));
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    final ownerGeneration = _ownerGeneration;
    final owner = widget.accounts.pinActiveOwner();
    if (owner == null) {
      // No client to pin yet (the login screen before parameters). Keep the
      // waiting state; the wake listener re-reads when the client reports in.
      if (mounted && _clientReady) setState(() => _loading = false);
      return;
    }
    // Every mutation on this page lands here, and the sidebar shortcut reads
    // the same list: tell it the ground moved instead of leaving it to notice
    // on the next reconnect.
    ProxyStatusController.shared.proxiesChanged();
    try {
      final res = await owner.query({'@type': 'getProxies'});
      // A read answered for an account the page no longer owns — or one a
      // newer read has superseded — must not paint over the foreground list.
      if (!mounted || generation != _loadGeneration || !owner.isCurrent) {
        return;
      }
      final prefs = await SharedPreferences.getInstance();
      final slot = widget.accounts.registry.slotForClient(owner.clientId);
      if (slot == null ||
          generation != _loadGeneration ||
          !_isOwnerCurrent(owner, ownerGeneration)) {
        return;
      }
      final list = SystemProxy.customRows(
        prefs,
        slot,
        res.objects('proxies') ?? const <Map<String, dynamic>>[],
      );
      // One pool for the whole app: this account's TDLib rows feed the pool,
      // and pool rows this account has never seen are added here (disabled).
      final reconciled = await _reconcileProxyPool(
        owner,
        list,
        generation,
        ownerGeneration,
      );
      if (reconciled == null) return;
      final liveIds = {
        for (final proxy in reconciled) proxy.integer('id') ?? 0,
      };
      setState(() {
        if (_owner?.clientId != owner.clientId) {
          // Proxy ids are account-scoped, so a verdict from the previous
          // account must never label this account's identically numbered row.
          _owner = owner;
          _ownerGeneration++;
          _networkEpoch++;
          _checks.clear();
          _checkEpochs.clear();
          _checkGeneration.clear();
          _pendingChecks.clear();
        } else {
          _owner = owner;
        }
        _proxies = reconciled;
        _preferIpv6 = prefs.getBool(ProxyConfig.ipv6Key) ?? false;
        _mode = ProxyConfig.mode(
          prefs,
          legacyEnabled: reconciled.any(
            (row) => row.boolean('is_enabled') ?? false,
          ),
        );
        _clientReady = true;
        _loading = false;
        // A proxy that is gone must not leave a verdict behind for an id
        // TDLib may hand to a different proxy later.
        _checks.removeWhere((id, _) => !liveIds.contains(id));
        _checkEpochs.removeWhere((id, _) => !liveIds.contains(id));
        _checkGeneration.removeWhere((id, _) => !liveIds.contains(id));
      });
      // The client answers: nothing can still be pending behind the wake
      // listener, so it stops loading the page on every pushed state.
      final wakeSub = _clientWakeSub;
      _clientWakeSub = null;
      if (wakeSub != null) unawaited(wakeSub.cancel());
    } catch (_) {
      // A client that has not answered yet must keep its waiting state: the
      // wake listener re-reads the moment the client reports in, and showing
      // "no proxies" here would be a lie about a list nobody has read.
      if (mounted && _clientReady) setState(() => _loading = false);
    }
  }

  /// Reconciles this account's TDLib proxy list with the app-wide pool:
  /// rows this account already had join the pool, rows the pool knows but
  /// this account does not are added (disabled), and rows deleted from the
  /// pool elsewhere (tombstoned) are removed here too. Returns the list to
  /// paint, or null when the page stopped owning this read.
  Future<List<Map<String, dynamic>>?> _reconcileProxyPool(
    ProxyViewOwner owner,
    List<Map<String, dynamic>> list,
    int generation,
    int ownerGeneration,
  ) async {
    final pool = await ProxyPool.load();
    if (!_isOwnerCurrent(owner, ownerGeneration) ||
        generation != _loadGeneration) {
      return null;
    }
    final present = <String>{};
    final doomedIds = <int>[];
    var poolChanged = false;
    for (final proxy in list) {
      final config = ProxyConfig.fromTdProxy(proxy);
      if (pool.isTombstoned(config)) {
        doomedIds.add(proxy.integer('id') ?? 0);
        continue;
      }
      present.add(ProxyPool.signatureFor(config));
      poolChanged = pool.add(config) || poolChanged;
    }
    var accountChanged = false;
    for (final config in List<ProxyConfig>.of(pool.entries)) {
      if (present.contains(ProxyPool.signatureFor(config))) continue;
      if (!_isOwnerCurrent(owner, ownerGeneration)) return null;
      try {
        await owner.query({
          '@type': 'addProxy',
          'proxy': config.tdProxy,
          'enable': false,
        });
        accountChanged = true;
      } catch (_) {
        // One rejected row must not strand the rest of the pool.
      }
    }
    for (final id in doomedIds) {
      if (!_isOwnerCurrent(owner, ownerGeneration)) return null;
      try {
        await owner.query({'@type': 'removeProxy', 'proxy_id': id});
        accountChanged = true;
      } catch (_) {}
    }
    if (poolChanged) await pool.save();
    if (!accountChanged) return list;
    if (!_isOwnerCurrent(owner, ownerGeneration) ||
        generation != _loadGeneration) {
      return null;
    }
    final res = await owner.query({'@type': 'getProxies'});
    if (!_isOwnerCurrent(owner, ownerGeneration) ||
        generation != _loadGeneration) {
      return null;
    }
    final prefs = await SharedPreferences.getInstance();
    final slot = widget.accounts.registry.slotForClient(owner.clientId);
    if (slot == null ||
        generation != _loadGeneration ||
        !_isOwnerCurrent(owner, ownerGeneration)) {
      return null;
    }
    return SystemProxy.customRows(
      prefs,
      slot,
      res.objects('proxies') ?? const <Map<String, dynamic>>[],
    );
  }

  /// Only a probe's own verdict counts as unavailable here, and only while
  /// the device has a network: a probe made offline is never evidence that a
  /// proxy is dead, so bulk delete never opens during airplane mode or on a
  /// dead Wi-Fi link.
  bool _probeFailed(Map<String, dynamic> proxy) {
    if (_deviceOffline) return false;
    final check = _checks[proxy.integer('id') ?? 0];
    return check?.status == ProxyCheckStatus.unavailable;
  }

  int get _unavailableCount => _proxies.where(_probeFailed).length;

  int get _probingCount => _checks.values
      .where((check) => check.status == ProxyCheckStatus.testing)
      .length;

  Future<void> _enable(Map<String, dynamic> proxy, {bool reload = true}) async {
    final owner = _owner;
    if (owner == null || !owner.isCurrent) return;
    if (!ProxyConfig.isSupportedTdProxy(proxy)) return;
    final ownerGeneration = _ownerGeneration;
    final id = proxy.integer('id') ?? 0;
    unawaited(_autoProxy.onManualProxyChange());
    try {
      await owner.query({'@type': 'enableProxy', 'proxy_id': id});
      if (_isOwnerCurrent(owner, ownerGeneration)) {
        await ProxyConfig.save(ProxyConfig.fromTdProxy(proxy));
        await owner.applySavedProxy();
      }
    } catch (_) {}
    if (reload) unawaited(_load());
  }

  Future<void> _change({ProxyMode? mode, bool? ipv6}) async {
    final owner = _owner;
    if (_changing || owner == null || !owner.isCurrent) return;
    if (mode != null && mode == _mode) return;
    if (ipv6 != null && ipv6 == _preferIpv6) return;
    // Custom mode with nothing saved opens the editor instead of running a
    // half-applied mode change; do not hold _changing across navigation.
    if (mode == ProxyMode.custom && _proxies.isEmpty) {
      await _add();
      return;
    }
    final generation = _ownerGeneration;
    unawaited(_autoProxy.onManualProxyChange());
    setState(() {
      _changing = true;
      if (mode != null) _mode = mode;
    });
    try {
      if (ipv6 != null) {
        await owner.query(ProxyConfig.ipv6Request(ipv6));
        final prefs = await SharedPreferences.getInstance();
        if (!_isOwnerCurrent(owner, generation)) return;
        await prefs.setBool(ProxyConfig.ipv6Key, ipv6);
      } else if (mode == ProxyMode.system) {
        await widget.accounts.registry.selectSystemProxy(owner.clientId);
      } else if (mode == ProxyMode.disabled) {
        await owner.query({'@type': 'disableProxy'});
        if (!_isOwnerCurrent(owner, generation)) return;
        await ProxyConfig.disable();
        await owner.applySavedProxy();
      } else if (mode == ProxyMode.custom) {
        final saved = await ProxyConfig.load();
        if (!mounted || !_isOwnerCurrent(owner, generation)) return;
        final match =
            _proxies.where(saved.matchesTdProxy).firstOrNull ??
            (_proxies.length == 1 ? _proxies.single : null);
        if (match == null) {
          showToast(context, AppStrings.t(AppStringKeys.proxyChooseSaved));
        } else {
          await _enable(match, reload: false);
        }
      }
    } catch (_) {
      if (mounted && _isOwnerCurrent(owner, generation)) {
        showToast(context, AppStrings.t(AppStringKeys.proxyChangeFailed));
      }
    } finally {
      // Await the reload AFTER the TDLib write has committed so the mode read
      // back from prefs matches what the user just chose (never a bounce).
      if (_isOwnerCurrent(owner, generation)) await _load();
      if (mounted) setState(() => _changing = false);
    }
  }

  Future<void> _setProxyEnabled(bool on) async {
    if (_changing) return;
    if (!on) {
      await _change(mode: ProxyMode.disabled);
      return;
    }
    if (_proxies.isEmpty) {
      await _add();
    } else {
      await _change(mode: ProxyMode.custom);
    }
  }

  Future<void> _remove(int id) async {
    final owner = _owner;
    if (owner == null || !owner.isCurrent) return;
    final ownerGeneration = _ownerGeneration;
    final removed = _proxies.firstWhere(
      (proxy) => proxy.integer('id') == id,
      orElse: () => const <String, dynamic>{},
    );
    final wasEnabled =
        _mode == ProxyMode.custom && (removed.boolean('is_enabled') ?? false);
    final ok = await showAppConfirmDialog(
      context,
      title: AppStringKeys.proxyDeleteProxy,
      confirmText: AppStringKeys.chatDelete,
      destructive: true,
    );
    // The dialog is the long await: an account switch while it was open means
    // the row the user confirmed belongs to an account this page no longer
    // owns, so the removal is dropped rather than applied to its replacement.
    if (!ok || !_isOwnerCurrent(owner, ownerGeneration)) return;
    if (wasEnabled) unawaited(_autoProxy.onManualProxyChange());
    setState(() => _checks.remove(id));
    _checkEpochs.remove(id);
    var removedNow = false;
    try {
      await owner.query({'@type': 'removeProxy', 'proxy_id': id});
      removedNow = true;
    } catch (error) {
      if (mounted) showErrorToast(context, error);
    }
    if (removedNow &&
        removed.isNotEmpty &&
        _isOwnerCurrent(owner, ownerGeneration)) {
      // Deletion is app-wide: drop it from the shared pool so another
      // account's page cannot hand the same row back.
      try {
        final pool = await ProxyPool.load();
        pool.remove(ProxyConfig.fromTdProxy(removed));
        await pool.save();
      } catch (_) {}
    }
    if (removedNow &&
        _mode == ProxyMode.system &&
        (removed.boolean('is_enabled') ?? false) &&
        _isOwnerCurrent(owner, ownerGeneration)) {
      await owner.applySavedProxy();
    }
    if (removedNow && wasEnabled && _isOwnerCurrent(owner, ownerGeneration)) {
      try {
        await ProxyConfig.disable();
      } catch (_) {}
      if (_isOwnerCurrent(owner, ownerGeneration)) {
        try {
          await owner.applySavedProxy();
        } catch (_) {}
      }
    }
    unawaited(_load());
  }

  /// Removes every proxy whose last probe failed. The button only exists while
  /// at least one row reads as unavailable, so this never runs empty.
  Future<void> _removeUnavailable() async {
    final owner = _owner;
    if (owner == null || !owner.isCurrent) return;
    final ownerGeneration = _ownerGeneration;
    final doomed = [
      for (final proxy in _proxies)
        if (_probeFailed(proxy)) proxy,
    ];
    if (doomed.isEmpty) return;
    // Capture the exact batch the user is confirming. Proxy ids are only
    // meaningful inside [owner], so the batch stays pinned to that account
    // through the dialog and through every removal in the loop.
    final doomedIds = {for (final proxy in doomed) proxy.integer('id') ?? 0};
    final enabledIds = {
      for (final proxy in doomed)
        if (proxy.boolean('is_enabled') ?? false) proxy.integer('id') ?? 0,
    };
    final ok = await showAppConfirmDialog(
      context,
      title: AppStringKeys.proxyDeleteUnavailable,
      message: AppStringKeys.proxyDeleteUnavailableMessage,
      confirmText: AppStringKeys.chatDelete,
      destructive: true,
    );
    // A switch while the dialog was open drops the whole batch: ids from the
    // old account name unrelated rows in the new one.
    if (!ok || !_isOwnerCurrent(owner, ownerGeneration)) return;
    if (enabledIds.isNotEmpty) {
      unawaited(_autoProxy.onManualProxyChange());
    }
    setState(() {
      for (final id in doomedIds) {
        _checks.remove(id);
        _checkEpochs.remove(id);
      }
    });
    var removedEnabled = false;
    for (final id in doomedIds) {
      // Another account taking the foreground abandons whatever is left of
      // this batch instead of aiming it at the new account's rows.
      if (!_isOwnerCurrent(owner, ownerGeneration)) break;
      try {
        await owner.query({'@type': 'removeProxy', 'proxy_id': id});
        if (enabledIds.contains(id)) removedEnabled = true;
      } catch (_) {
        // One failed removal must not abandon the rest of the batch.
      }
    }
    // The batch is app-wide as well: tombstone every confirmed row so another
    // account cannot re-add it from its own TDLib copy.
    try {
      final pool = await ProxyPool.load();
      for (final proxy in doomed) {
        pool.remove(ProxyConfig.fromTdProxy(proxy));
      }
      await pool.save();
    } catch (_) {}
    // The saved config and its re-apply belong to the account whose enabled
    // row was actually removed, never to the account now in the foreground.
    if (removedEnabled &&
        _mode == ProxyMode.system &&
        _isOwnerCurrent(owner, ownerGeneration)) {
      await owner.applySavedProxy();
    } else if (removedEnabled && _isOwnerCurrent(owner, ownerGeneration)) {
      try {
        await ProxyConfig.disable();
      } catch (_) {}
      if (_isOwnerCurrent(owner, ownerGeneration)) {
        try {
          await owner.applySavedProxy();
        } catch (_) {}
      }
    }
    unawaited(_load());
  }

  /// Probes one saved proxy. The answer to `testProxy` is the probe's own
  /// verdict — TDLib completes it only after the socks/HTTP/MTProto handshake
  /// with the datacenter behind the proxy finished, or the request's own
  /// timeout expired — so the elapsed round trip is the latency reported.
  Future<void> _testProxy(Map<String, dynamic> proxy) async {
    final owner = _owner;
    if (owner == null || !owner.isCurrent) return;
    final ownerGeneration = _ownerGeneration;
    final epoch = _networkEpoch;
    final id = proxy.integer('id') ?? 0;
    // A row that is already being probed keeps the attempt it started with:
    // one testProxy per proxy id, however often the row is tapped.
    final inFlight = _checks[id]?.status == ProxyCheckStatus.testing;
    if (!inFlight) {
      final generation = _nextCheckGeneration(id);
      setState(() {
        _checks[id] = const ProxyCheckResult(ProxyCheckStatus.testing);
        _checkEpochs[id] = epoch;
      });
      final outcome = await _probe(proxy, owner);
      if (!_isCurrentCheck(id, generation, owner, ownerGeneration) ||
          epoch != _networkEpoch) {
        return;
      }
      setState(() {
        _checks[id] = outcome;
        _checkEpochs[id] = epoch;
      });
      return;
    }
    // A test-all pressed while a row's own tap is still waiting joins it
    // rather than issuing a second testProxy for the same proxy.
    final pending = _pendingChecks[(owner.clientId, id)];
    if (pending == null) return;
    final outcome = await pending;
    if (!_isCurrentCheck(id, null, owner, ownerGeneration) ||
        epoch != _networkEpoch ||
        _checks[id]?.status != ProxyCheckStatus.testing) {
      return;
    }
    setState(() {
      _checks[id] = outcome;
      _checkEpochs[id] = epoch;
    });
  }

  /// One `testProxy` round trip, reduced to a verdict. The request carries the
  /// saved proxy's own type (SOCKS5 / HTTP credentials, MTProto secret) and the
  /// probe's own timeout; TDLib answers `ok` once the handshake with the
  /// datacenter behind the proxy finished, or a 400 whose message names the
  /// failure ('Timeout expired', 'Connection refused', ...).
  Future<ProxyCheckResult> _probe(
    Map<String, dynamic> proxy,
    ProxyViewOwner owner,
  ) {
    final id = proxy.integer('id') ?? 0;
    final proxyDetails = ProxyConfig.tdProxyDetails(proxy);
    final stopwatch = Stopwatch()..start();
    final reduced = owner
        .query({
          '@type': 'testProxy',
          'proxy': proxyDetails,
          'dc_id': kProxyTestDcId,
          'timeout': _probeTimeout.inSeconds.toDouble(),
        })
        // The answer normally arrives on its own: the request is asynchronous
        // and this only bounds a client that stops reading altogether.
        .timeout(_probeTimeout + _probeAnswerGrace)
        .then<ProxyCheckResult>(
          (_) => ProxyCheckResult(
            ProxyCheckStatus.available,
            latency: stopwatch.elapsed,
          ),
          onError: (Object error) async => ProxyCheckResult(
            failedProbeStatus(
              deviceOffline: _deviceOffline || await _deviceOfflineFor(owner),
            ),
            error: _probeErrorMessage(error),
          ),
        );
    final key = (owner.clientId, id);
    _pendingChecks[key] = reduced;
    return reduced.whenComplete(() => _pendingChecks.remove(key));
  }

  /// Whether the device itself has no network right now, checked against
  /// TDLib too so a Wi-Fi/VPN drop mid-probe is never blamed on the proxy.
  Future<bool> _deviceOfflineFor(ProxyViewOwner owner) async {
    if (_deviceOffline) return true;
    try {
      final res = await owner
          .query({'@type': 'getConnectionState'})
          .timeout(const Duration(seconds: 1));
      return isOfflineConnectionState(res.type);
    } catch (_) {
      return false;
    }
  }

  /// The message TDLib gave for a failed probe, so the chip says why. A 400 is
  /// TDLib's own failure; anything else is the client losing the request.
  static String _probeErrorMessage(Object error) {
    if (error is TdError) {
      final message = error.message.trim();
      if (message.isNotEmpty) return message;
    }
    if (error is TimeoutException) {
      return AppStrings.t(AppStringKeys.proxyCheckTimeout);
    }
    return AppStrings.t(AppStringKeys.proxyCheckFailed);
  }

  /// Probes every saved proxy; each row keeps its own request and its own
  /// verdict, and the page stays interactive while they land.
  void _testAll() {
    for (final proxy in List<Map<String, dynamic>>.of(_proxies)) {
      unawaited(_testProxy(proxy));
    }
  }

  /// Whether an answer still describes the row it was asked for: the same id,
  /// the same probe attempt (when one is given), and the same still-owned
  /// client. A reconnect or account switch mid-probe must not paint its answer.
  bool _isCurrentCheck(
    int id,
    int? generation,
    ProxyViewOwner owner,
    int ownerGeneration,
  ) =>
      _isOwnerCurrent(owner, ownerGeneration) &&
      (generation == null || generation == _checkGeneration[id]) &&
      _proxies.any((proxy) => proxy.integer('id') == id);

  ProxyCheckResult _stateFor(Map<String, dynamic> proxy) {
    final id = proxy.integer('id') ?? 0;
    final fresh = _checkEpochs[id] == _networkEpoch ? _checks[id] : null;
    if (proxy.boolean('is_enabled') ?? false) {
      return proxyCheckForEnabledLink(
        connectionState: _liveConnectionState,
        freshProbe: fresh,
      );
    }
    // Non-enabled rows only show verdicts measured on the current route; a
    // network change drops them back to unknown until the user tests again.
    return fresh ?? const ProxyCheckResult(ProxyCheckStatus.unknown);
  }

  Future<void> _add() async {
    // While the client is still opening (login flow), the editor must save
    // offline first — a live addProxy would sit in the same pre-parameters
    // queue as the page's own initial read. The saved config is applied to
    // the client as soon as its parameters land.
    final added = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ProxyEditView(allowOfflineSave: !_clientReady),
      ),
    );
    if (added == true) {
      unawaited(_autoProxy.onManualProxyChange());
      unawaited(_load());
    }
  }

  Future<void> _addFromLink() async {
    final owner = _owner;
    if (owner == null || !owner.isCurrent) return;
    final ownerGeneration = _ownerGeneration;
    final result = await showAppTextEntryDialog(
      context,
      title: AppStrings.t(AppStringKeys.proxyAddFromLinkTitle),
      actionLabel: AppStrings.t(AppStringKeys.proxyAddProxy),
      cancelLabel: AppStrings.t(AppStringKeys.countryPickerCancel),
      hint: AppStrings.t(AppStringKeys.proxyAddFromLinkHint),
      allowEmpty: false,
    );
    if (result == null || result.isEmpty) return;
    if (!_isOwnerCurrent(owner, ownerGeneration)) return;

    final config = ProxyConfig.fromTelegramUrl(result);
    if (config == null) {
      if (mounted) {
        showToast(context, AppStrings.t(AppStringKeys.proxyAddFailed));
      }
      return;
    }

    try {
      await owner.applyProxyConfig(config);
      await ProxyConfig.save(config);
      unawaited(_autoProxy.onManualProxyChange());
      try {
        final pool = await ProxyPool.load();
        pool.add(config);
        await pool.save();
      } catch (_) {}
      unawaited(_load());
    } catch (_) {
      if (mounted) {
        showToast(context, AppStrings.t(AppStringKeys.proxyAddFailed));
      }
    }
  }

  static String _typeLabel(Map<String, dynamic> proxy) {
    final details = ProxyConfig.tdProxyDetails(proxy);
    return switch (details.obj('type')?.type) {
      'proxyTypeSocks5' => 'SOCKS5',
      'proxyTypeHttp' => 'HTTP',
      'proxyTypeMtproto' => 'MTProto',
      'proxyTypeWeb' => 'Web',
      _ => AppStrings.t(AppStringKeys.proxyTitle),
    };
  }

  static AppIconData _typeIcon(Map<String, dynamic> proxy) {
    final details = ProxyConfig.tdProxyDetails(proxy);
    return switch (details.obj('type')?.type) {
      'proxyTypeHttp' => HeroAppIcons.networkWired,
      'proxyTypeMtproto' => HeroAppIcons.shieldHalved,
      'proxyTypeWeb' => HeroAppIcons.wifi,
      _ => HeroAppIcons.globe,
    };
  }

  void _reconnectNow() {
    if (_redialing || _changing) return;
    setState(() => _redialing = true);
    _monitor.reconnectNow();
    // Release the transient working guard on the next microtask: the monitor
    // already restarted the redial window synchronously.
    unawaited(
      Future<void>.microtask(() {
        if (mounted) setState(() => _redialing = false);
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.proxyTitle),
      onBack: () => Navigator.of(context).pop(),
      child: _loading
          ? const Center(child: AppActivityIndicator(size: 24))
          : SettingsListView(
              children: [
                _statusCard(),
                const SizedBox(height: AppSpacing.xl),
                // 开关/模式、IPv6 与代理列表紧跟连接状态卡片。
                _modeSection(),
                const SizedBox(height: AppSpacing.sm),
                _savedProxiesSection(),
                const SizedBox(height: AppSpacing.sm),
                _reconnectSection(),
                if (_supportsAutoProxyByNetwork) ...[
                  const SizedBox(height: AppSpacing.sm),
                  _autoProxySection(),
                  SettingsNote(
                    text: AppStrings.t(AppStringKeys.proxyAutoConditionHint),
                  ),
                ],
                const SizedBox(height: AppSpacing.lg),
                SettingsNote(
                  text: AppStrings.t(AppStringKeys.proxyDescription),
                ),
              ],
            ),
    );
  }

  // ── Connection status card ──────────────────────────────────────────────

  Widget _statusCard() {
    final c = context.colors;
    final enabledProxy = _proxies
        .where((row) => row.boolean('is_enabled') ?? false)
        .firstOrNull;
    final snapshot = ProxyStatusController.shared.snapshot;
    final state = _monitor.connectionState ?? _liveConnectionState;
    final proxyActive =
        enabledProxy != null ||
        (snapshot.isEnabled && snapshot.known) ||
        _mode == ProxyMode.custom;
    final status = proxyConnectionStatusFor(
      state: state,
      deviceOffline: _deviceOffline,
      proxyActive: proxyActive,
    );

    final (
      Color statusColor,
      AppIconData statusIcon,
      String titleKey,
    ) = switch (status) {
      ProxyConnectionStatus.offline => (
        AppTheme.tagRed,
        HeroAppIcons.signal,
        AppStringKeys.proxyStatusUnreachable,
      ),
      ProxyConnectionStatus.viaProxy => (
        AppTheme.onlineDot,
        HeroAppIcons.shieldHalved,
        AppStringKeys.proxyStatusViaProxy,
      ),
      ProxyConnectionStatus.direct => (
        AppTheme.onlineDot,
        HeroAppIcons.globe,
        AppStringKeys.proxyStatusConnected,
      ),
      ProxyConnectionStatus.connecting => (
        const Color(0xFFE8A100),
        HeroAppIcons.arrowsRotate,
        AppStringKeys.proxyStatusConnecting,
      ),
      ProxyConnectionStatus.notConnected => (
        c.textTertiary,
        HeroAppIcons.networkWired,
        AppStringKeys.proxyStatusNotConnected,
      ),
    };
    final statusTitle = AppStrings.t(titleKey);

    final typeLabel = enabledProxy != null
        ? _typeLabel(enabledProxy)
        : AppStrings.t(AppStringKeys.proxyTitle);
    final address = enabledProxy != null
        ? '${detailsServer(enabledProxy)}:${detailsPort(enabledProxy)}'
        : snapshot.address;

    final countdown = _monitor.reconnectCountdownSeconds;
    final dialling = NetworkChangeMonitor.isDiallingConnectionState(
      _monitor.connectionState,
    );
    final showCountdown = dialling && countdown != null && countdown > 0;
    final canRedial =
        !_changing &&
        !_redialing &&
        _monitor.connectionState != 'connectionStateReady';

    // Line 2 lives in a fixed 18dp slot: countdown while dialling, or the
    // endpoint + protocol once connected via proxy, so neither a state change
    // nor a countdown tick ever changes the card's height.
    final String lineTwo = showCountdown
        ? AppStrings.t(AppStringKeys.proxyReconnectCountdown, {
            'value1': countdown,
          })
        : (proxyActive && address.isNotEmpty ? '$address · $typeLabel' : '');
    final lineTwoStyle = AppTextStyle.footnote(
      c.textSecondary,
    ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]);

    return SettingsPanel(
      key: const ValueKey('proxy-status-card'),
      padding: EdgeInsets.symmetric(
        horizontal: SettingsMetrics.inset,
        vertical: AppSpacing.xl,
      ),
      child: Row(
        children: [
          Container(
            key: const ValueKey('proxy-status-icon-box'),
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: statusColor.withValues(alpha: 0.11),
              borderRadius: BorderRadius.circular(AppRadius.card),
            ),
            child: Center(
              child: AppIcon(statusIcon, size: 19, color: statusColor),
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: SizedBox(
              height: 44,
              child: Center(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: statusColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Flexible(
                          child: Text(
                            statusTitle,
                            key: const ValueKey('proxy-status-title'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.title(c.textPrimary),
                          ),
                        ),
                      ],
                    ),
                    if (lineTwo.isNotEmpty) ...[
                      const SizedBox(height: AppSpacing.xxs),
                      SizedBox(
                        height: 18,
                        width: double.infinity,
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(
                            lineTwo,
                            key: showCountdown
                                ? const ValueKey('proxy-reconnect-countdown')
                                : null,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: lineTwoStyle,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          _reconnectButton(canRedial),
        ],
      ),
    );
  }

  static String detailsServer(Map<String, dynamic> proxy) =>
      ProxyConfig.tdProxyDetails(proxy).str('server') ?? '';

  static int detailsPort(Map<String, dynamic> proxy) =>
      ProxyConfig.tdProxyDetails(proxy).integer('port') ?? 0;

  Widget _reconnectButton(bool enabled) {
    final c = context.colors;
    final fg = enabled ? AppTheme.brand : c.textTertiary;
    return AppInteractiveSurface(
      key: const ValueKey('proxy-reconnect-now'),
      semanticLabel: AppStrings.t(AppStringKeys.proxyReconnectNow),
      enabled: enabled,
      onTap: enabled ? _reconnectNow : null,
      borderRadius: BorderRadius.circular(AppRadius.pill),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        decoration: BoxDecoration(
          color: AppTheme.brand.withValues(alpha: enabled ? 0.10 : 0.06),
          borderRadius: BorderRadius.circular(AppRadius.pill),
        ),
        child: _redialing
            ? const AppActivityIndicator(size: 16)
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppIcon(HeroAppIcons.arrowsRotate, size: 15, color: fg),
                  const SizedBox(width: AppSpacing.xs),
                  Text(
                    AppStrings.t(AppStringKeys.proxyReconnectNow),
                    style: AppTextStyle.caption(
                      fg,
                      weight: AppTextWeight.medium,
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  // ── Mode card ───────────────────────────────────────────────────────────

  bool get _isMobileSwitchMode =>
      proxyEnableSwitchForPlatform(_platform, ohos: isOhosTarget);

  Widget _modeSection() {
    final ipv6Row = SettingsSwitchRow(
      key: const ValueKey('proxy-ipv6'),
      title: AppStrings.t(AppStringKeys.proxyPreferIpv6),
      value: _preferIpv6,
      leading: const SettingsLeadingIcon(icon: HeroAppIcons.networkWired),
      onChanged: (value) {
        if (_changing || value == _preferIpv6) return;
        unawaited(_change(ipv6: value));
      },
    );

    if (_isMobileSwitchMode) {
      final enabledProxy = _proxies
          .where((row) => row.boolean('is_enabled') ?? false)
          .firstOrNull;
      // Mobile has no separate mode radios: ON means a custom proxy is active
      // (or system proxy mode is active on Android), OFF means disabled.
      final isOn =
          _mode == ProxyMode.custom ||
          (_mode == ProxyMode.system && enabledProxy != null);
      return SettingsCard.rows(
        key: const ValueKey('proxy-disabled-card'),
        rows: [
          SettingsSwitchRow(
            key: const ValueKey('proxy-enable-switch'),
            title: AppStrings.t(AppStringKeys.proxyEnabled),
            value: isOn,
            leading: const SettingsLeadingIcon(icon: HeroAppIcons.shieldHalved),
            onChanged: (value) {
              if (_changing || value == isOn) return;
              unawaited(_setProxyEnabled(value));
            },
          ),
          ipv6Row,
        ],
      );
    }

    final options = proxyModeOptionsForPlatform(_platform, ohos: isOhosTarget);
    final selectedMode = options.isEmpty
        ? ProxyMode.disabled
        : (options.contains(_mode) ? _mode : options.first);
    final rows = [
      for (final mode in options)
        _modeRow(mode, switch (mode) {
          ProxyMode.disabled => AppStringKeys.proxyDisabled,
          ProxyMode.system => AppStringKeys.proxySystem,
          ProxyMode.custom => AppStringKeys.proxyCustom,
        }, selected: mode == selectedMode),
      ipv6Row,
    ];
    if (options.isEmpty) {
      return SettingsCard.rows(
        key: const ValueKey('proxy-disabled-card'),
        rows: rows,
      );
    }
    return SettingsSection(
      key: const ValueKey('proxy-disabled-card'),
      titleKey: AppStringKeys.proxyModeSection,
      rows: rows,
    );
  }

  Widget _modeRow(ProxyMode mode, String title, {required bool selected}) {
    final failed =
        mode == ProxyMode.system &&
        _owner != null &&
        widget.accounts.registry.systemProxyUnavailable(_owner!.clientId);
    final leadingIcon = switch (mode) {
      ProxyMode.disabled => HeroAppIcons.slash,
      ProxyMode.system => HeroAppIcons.networkWired,
      ProxyMode.custom => HeroAppIcons.shieldHalved,
    };
    return SettingsChoiceRow(
      key: ValueKey('proxy-mode-${mode.name}'),
      title: AppStrings.t(title),
      selected: selected,
      subtitle: failed
          ? AppStrings.t(AppStringKeys.proxySystemUnavailable)
          : null,
      leading: SettingsLeadingIcon(icon: leadingIcon),
      // Keep `enabled` at its default true: toggling it swaps the
      // AppInteractiveSurface subtree mid-gesture, which is the tap flicker.
      onTap: () {
        if (selected || _changing) return;
        unawaited(_change(mode: mode));
      },
    );
  }

  // ── Auto-by-network card ────────────────────────────────────────────────

  Widget _autoProxySection() {
    final auto = _autoProxy;
    final mask = auto.disableMask;
    return SettingsSection(
      key: const ValueKey('proxy-auto-card'),
      titleKey: AppStringKeys.proxyAutoSection,
      rows: [
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: SettingsMetrics.inset,
            vertical: AppSpacing.lg,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Wrap(
                spacing: AppSpacing.md,
                runSpacing: AppSpacing.md,
                children: [
                  _autoChip(
                    keyName: 'vpn',
                    icon: HeroAppIcons.shieldHalved,
                    label: AppStrings.t(AppStringKeys.proxyAutoConditionVpn),
                    selected: mask & kProxyAutoVpn != 0,
                    onTap: () => unawaited(
                      auto.setCondition(
                        kProxyAutoVpn,
                        mask & kProxyAutoVpn == 0,
                      ),
                    ),
                  ),
                  _autoChip(
                    keyName: 'mobile',
                    icon: HeroAppIcons.signal,
                    label: AppStrings.t(AppStringKeys.proxyAutoConditionMobile),
                    selected: mask & kProxyAutoMobileData != 0,
                    onTap: () => unawaited(
                      auto.setCondition(
                        kProxyAutoMobileData,
                        mask & kProxyAutoMobileData == 0,
                      ),
                    ),
                  ),
                  _autoChip(
                    keyName: 'wifi',
                    icon: HeroAppIcons.wifi,
                    label: AppStrings.t(AppStringKeys.proxyAutoConditionWifi),
                    selected: mask & kProxyAutoWifi != 0,
                    onTap: () => unawaited(
                      auto.setCondition(
                        kProxyAutoWifi,
                        mask & kProxyAutoWifi == 0,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _autoChip({
    required String keyName,
    required AppIconData icon,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final c = context.colors;
    final fg = selected ? Colors.white : c.textPrimary;
    final radius = BorderRadius.circular(AppRadius.pill);
    return AppInteractiveSurface(
      key: ValueKey('proxy-auto-$keyName'),
      semanticLabel: label,
      toggled: selected,
      onTap: onTap,
      borderRadius: radius,
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
        decoration: BoxDecoration(
          color: selected ? AppTheme.brand : c.insetFill,
          borderRadius: radius,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(
              icon,
              size: 15,
              color: selected ? Colors.white : c.textSecondary,
            ),
            const SizedBox(width: AppSpacing.xs),
            Text(
              label,
              style: AppTextStyle.footnote(
                fg,
                weight: selected ? AppTextWeight.medium : null,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Auto-reconnect card ─────────────────────────────────────────────────

  Widget _reconnectSection() {
    final c = context.colors;
    final interval = _monitor.reconnectIntervalSeconds
        .clamp(
          NetworkChangeMonitor.minReconnectIntervalSeconds,
          NetworkChangeMonitor.maxReconnectIntervalSeconds,
        )
        .toInt();
    final rangeStyle = AppTextStyle.caption(c.textTertiary);
    return SettingsSection(
      key: const ValueKey('proxy-reconnect-card'),
      titleKey: AppStringKeys.proxyReconnectSection,
      rows: [
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(
            SettingsMetrics.inset,
            AppSpacing.lg,
            SettingsMetrics.inset,
            AppSpacing.md,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const SettingsLeadingIcon(icon: HeroAppIcons.clock),
                  const SizedBox(width: AppSpacing.lg),
                  Expanded(
                    child: Text(
                      AppStrings.t(AppStringKeys.proxyReconnectInterval),
                      style: SettingsMetrics.title(c.textPrimary),
                    ),
                  ),
                  Text(
                    AppStrings.t(AppStringKeys.proxyReconnectIntervalValue, {
                      'value1': interval,
                    }),
                    key: const ValueKey('proxy-reconnect-interval-value'),
                    style:
                        AppTextStyle.callout(
                          AppTheme.brand,
                          weight: AppTextWeight.medium,
                        ).copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                  ),
                ],
              ),
              AppSettingsSlider(
                key: const ValueKey('proxy-reconnect-slider'),
                compact: true,
                min: NetworkChangeMonitor.minReconnectIntervalSeconds
                    .toDouble(),
                max: NetworkChangeMonitor.maxReconnectIntervalSeconds
                    .toDouble(),
                divisions: 23,
                value: interval.toDouble(),
                semanticLabel: AppStrings.t(
                  AppStringKeys.proxyReconnectInterval,
                ),
                semanticValueFormatter: (value) => AppStrings.t(
                  AppStringKeys.proxyReconnectIntervalValue,
                  {'value1': value.round()},
                ),
                onChanged: (value) => unawaited(
                  _monitor.setReconnectIntervalSeconds(value.round()),
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    AppStrings.t(AppStringKeys.proxyReconnectIntervalValue, {
                      'value1':
                          NetworkChangeMonitor.minReconnectIntervalSeconds,
                    }),
                    style: rangeStyle,
                  ),
                  Text(
                    AppStrings.t(AppStringKeys.proxyReconnectIntervalValue, {
                      'value1':
                          NetworkChangeMonitor.maxReconnectIntervalSeconds,
                    }),
                    style: rangeStyle,
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ── Saved proxies card ──────────────────────────────────────────────────

  Widget _savedProxiesSection() {
    final offlineKnown = _monitor.networkKnown && !_monitor.hasNetworkAddress;
    final rows = <Widget>[
      if (_unavailableCount > 0 && !offlineKnown) _removeUnavailableRow(),
      for (final proxy in _proxies) _proxyRow(proxy),
      _addRow(),
      _addFromLinkRow(),
    ];
    return Column(
      key: const ValueKey('proxy-saved-section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(
            SettingsMetrics.inset,
            AppSpacing.xxl,
            SettingsMetrics.inset,
            AppSpacing.sm,
          ),
          child: Row(
            children: [
              Flexible(
                child: Text(
                  AppStrings.t(AppStringKeys.proxySavedSection),
                  style: TextStyle(
                    fontSize: AppTextSize.footnote,
                    color: context.colors.textSecondary,
                  ),
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                ),
              ),
              const Spacer(),
              if (_proxies.isNotEmpty) ...[_testAllAction()],
            ],
          ),
        ),
        SettingsCard.rows(
          // Only name the card when it actually holds configured proxies; the
          // empty state still offers the add rows without claiming a saved row.
          key: _proxies.isEmpty
              ? null
              : const ValueKey('proxy-configured-card'),
          rows: rows,
        ),
      ],
    );
  }

  Widget _testAllAction() => AppInteractiveSurface(
    key: const ValueKey('proxy-test-all'),
    semanticLabel: AppStringKeys.proxyTestAll.l10n(context),
    enabled: _probingCount == 0,
    onTap: _probingCount == 0 ? _testAll : null,
    borderRadius: BorderRadius.circular(AppRadius.control),
    child: Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xs,
        vertical: AppSpacing.xxs,
      ),
      child: _probingCount > 0
          ? const AppActivityIndicator(size: 18)
          : Text(
              AppStrings.t(AppStringKeys.proxyTestAll),
              style: AppTextStyle.body(
                AppTheme.brand,
                weight: AppTextWeight.medium,
              ),
            ),
    ),
  );

  /// The row's second line: its type, plus latency or the failure behind a
  /// real unavailable verdict — never an offline-device error.
  String _rowSubtitle(Map<String, dynamic> proxy, ProxyCheckResult check) {
    final type = _typeLabel(proxy);
    if (check.status == ProxyCheckStatus.unavailable &&
        !_deviceOffline &&
        check.error != null) {
      return '$type · ${check.error}';
    }
    if (check.status == ProxyCheckStatus.available && check.latency != null) {
      return '$type · ${AppStrings.t(AppStringKeys.proxyCheckLatency, {'value1': check.latency!.inMilliseconds})}';
    }
    return type;
  }

  Widget _proxyRow(Map<String, dynamic> proxy) {
    final c = context.colors;
    final details = ProxyConfig.tdProxyDetails(proxy);
    final id = proxy.integer('id') ?? 0;
    final enabled =
        _mode == ProxyMode.custom && (proxy.boolean('is_enabled') ?? false);
    final server = details.str('server') ?? '';
    final port = details.integer('port') ?? 0;
    final check = _stateFor(proxy);
    final type = details.obj('type');
    final path = type?.type == 'proxyTypeWeb' ? type?.str('path') ?? '' : '';
    return SettingsRow(
      title: '$server:$port${path.isEmpty ? '' : '/$path'}',
      subtitle: _rowSubtitle(proxy, check),
      leading: SettingsLeadingIcon(
        icon: _typeIcon(proxy),
        color: enabled ? AppTheme.brand : c.textTertiary,
      ),
      showChevron: false,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (enabled) ...[
            AppIcon(HeroAppIcons.check, size: 18, color: AppTheme.brand),
            const SizedBox(width: AppSpacing.sm),
          ],
          _ProxyCheckChip(result: check),
          const SizedBox(width: AppSpacing.sm),
          AppInteractiveSurface(
            key: ValueKey('proxy-remove-$id'),
            semanticLabel: AppStringKeys.chatInfoRemove.l10n(context),
            onTap: () => _remove(id),
            borderRadius: BorderRadius.circular(AppRadius.sm),
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.xs),
              child: AppIcon(
                HeroAppIcons.circleMinus,
                size: AppIconSize.xl,
                color: AppTheme.tagRed.withValues(alpha: 0.85),
              ),
            ),
          ),
        ],
      ),
      onTap: () =>
          enabled ? unawaited(_testProxy(proxy)) : unawaited(_enable(proxy)),
    );
  }

  /// Destructive bulk action, present only while a probe verdict marks at
  /// least one row unavailable — so it can never be pressed with nothing to do.
  Widget _removeUnavailableRow() {
    return SettingsRow(
      key: const ValueKey('proxy-delete-unavailable'),
      title: AppStrings.t(AppStringKeys.proxyDeleteUnavailable),
      leading: SettingsLeadingIcon(
        icon: HeroAppIcons.trash,
        color: AppTheme.tagRed,
      ),
      titleColor: AppTheme.tagRed,
      showChevron: false,
      onTap: _removeUnavailable,
    );
  }

  Widget _addRow() {
    return SettingsRow(
      title: AppStrings.t(AppStringKeys.proxyAddProxy),
      leading: const SettingsLeadingIcon(icon: HeroAppIcons.plus),
      titleColor: AppTheme.brand,
      showChevron: false,
      onTap: _add,
    );
  }

  Widget _addFromLinkRow() {
    return SettingsRow(
      title: AppStrings.t(AppStringKeys.proxyAddFromLink),
      leading: const SettingsLeadingIcon(icon: HeroAppIcons.link),
      titleColor: AppTheme.brand,
      showChevron: false,
      onTap: _addFromLink,
    );
  }
}

/// One proxy row's availability pill: a colored dot or spinner plus the
/// verdict, painting the values [ProxyCheckStatus] describes. Every state has
/// its own key so a test can pin which one a row renders.
class _ProxyCheckChip extends StatelessWidget {
  const _ProxyCheckChip({required this.result});

  final ProxyCheckResult result;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final (Color color, Widget marker, String label) = switch (result.status) {
      ProxyCheckStatus.unknown => (
        c.textTertiary,
        AppIcon(
          HeroAppIcons.circleInfo,
          size: AppIconSize.sm,
          color: c.textTertiary,
        ),
        AppStrings.t(AppStringKeys.proxyCheckUnknown),
      ),
      ProxyCheckStatus.testing => (
        AppTheme.brand,
        AppActivityIndicator(size: 12, color: AppTheme.brand),
        AppStrings.t(AppStringKeys.proxyCheckTesting),
      ),
      ProxyCheckStatus.available => (
        AppTheme.onlineDot,
        AppIcon(
          HeroAppIcons.check,
          size: AppIconSize.sm,
          color: AppTheme.onlineDot,
        ),
        result.latency == null
            ? AppStrings.t(AppStringKeys.proxyCheckAvailable)
            : AppStrings.t(AppStringKeys.proxyCheckLatency, {
                'value1': result.latency!.inMilliseconds,
              }),
      ),
      ProxyCheckStatus.unavailable => (
        AppTheme.tagRed,
        AppIcon(
          HeroAppIcons.triangleExclamation,
          size: AppIconSize.sm,
          color: AppTheme.tagRed,
        ),
        AppStrings.t(AppStringKeys.proxyCheckUnavailable),
      ),
      ProxyCheckStatus.offline => (
        c.textTertiary,
        AppIcon(
          HeroAppIcons.circleInfo,
          size: AppIconSize.sm,
          color: c.textTertiary,
        ),
        AppStrings.t(AppStringKeys.proxyStatusUnreachable),
      ),
    };
    return Container(
      key: ValueKey('proxy-check-${result.status.name}'),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          marker,
          const SizedBox(width: AppSpacing.xs + 1),
          Text(label, style: AppTextStyle.caption(color)),
        ],
      ),
    );
  }
}

/// Full-page custom add-proxy editor — type segments + borderless fields.
class ProxyEditView extends StatefulWidget {
  const ProxyEditView({super.key, this.allowOfflineSave = false});

  final bool allowOfflineSave;

  @override
  State<ProxyEditView> createState() => _ProxyEditViewState();
}

class _ProxyEditViewState extends State<ProxyEditView> {
  String _type = 'socks5';
  final _server = TextEditingController();
  final _port = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _secret = TextEditingController();
  final _path = TextEditingController();
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    for (final ctl in [_server, _port, _username, _password, _secret, _path]) {
      ctl.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    for (final ctl in [_server, _port, _username, _password, _secret, _path]) {
      ctl.dispose();
    }
    super.dispose();
  }

  bool get _valid {
    final server = _server.text.trim();
    final port = _type == 'web' ? 443 : int.tryParse(_port.text.trim()) ?? 0;
    if (_type == 'web') {
      return ProxyConfig.isValidWebProxy(
        server.toLowerCase(),
        port,
        _path.text.trim(),
        _secret.text.trim(),
      );
    }
    if (server.isEmpty || port <= 0 || port > 65535) return false;
    if (_type == 'mtproto') return _secret.text.trim().isNotEmpty;
    return true;
  }

  ProxyConfig get _config => ProxyConfig(
    configured: true,
    enabled: true,
    type: _type,
    server: _type == 'web'
        ? _server.text.trim().toLowerCase()
        : _server.text.trim(),
    port: _type == 'web' ? 443 : int.parse(_port.text.trim()),
    username: _username.text.trim(),
    password: _password.text.trim(),
    secret: _type == 'web'
        ? _secret.text.trim().toLowerCase()
        : _secret.text.trim(),
    path: _path.text.trim(),
  );

  Future<void> _save() async {
    if (!_valid || _saving) return;
    setState(() => _saving = true);
    final config = _config;
    try {
      if (widget.allowOfflineSave) {
        // The login page can advance to code/password entry immediately. Wait
        // for the proxy to reach the active TDLib client before leaving it.
        await ProxyConfig.save(config);
        await TdClient.shared.applySavedProxyToActive();
      } else {
        await TdClient.shared.applyProxyConfig(config);
        await ProxyConfig.save(config);
      }
      // The saved list is app-wide: even an offline save must reach the pool,
      // otherwise another account's proxy page never learns the endpoint.
      try {
        final pool = await ProxyPool.load();
        pool.add(config);
        await pool.save();
      } catch (_) {}
      // Opened straight from a settings link this page has no ProxyView above
      // it to report the change, so the sidebar shortcut hears it here.
      ProxyStatusController.shared.proxiesChanged();
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      debugPrint('🌐 [Mithka] add proxy failed: $error');
      if (mounted) {
        setState(() => _saving = false);
        showToast(context, AppStrings.t(AppStringKeys.proxyAddFailed));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final mtproto = _type == 'mtproto' || _type == 'web';
    final web = _type == 'web';
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.proxyAddProxy),
      onBack: () => Navigator.of(context).pop(),
      trailing: SettingsHeaderAction(
        label: AppStringKeys.accentColorPickerSave,
        enabled: _valid,
        working: _saving,
        onTap: _save,
      ),
      child: SettingsListView(
        children: [
          _typeSelector(),
          const SizedBox(height: AppSpacing.xl),
          _card([
            _field(
              _server,
              AppStrings.t(AppStringKeys.proxyServer),
              web ? 'relay.example' : AppStrings.t(AppStringKeys.proxyHostOrIp),
            ),
            if (web)
              SettingsRow(
                title: AppStrings.t(AppStringKeys.proxyPort),
                trailing: const Text('443'),
                showChevron: false,
              )
            else
              _field(
                _port,
                AppStrings.t(AppStringKeys.proxyPort),
                '1-65535',
                number: true,
              ),
            if (web)
              _field(
                _path,
                AppStrings.t(AppStringKeys.proxyPath),
                AppStrings.t(AppStringKeys.proxyOptional),
              ),
          ]),
          const SizedBox(height: AppSpacing.xl),
          if (mtproto)
            _card([
              _field(
                _secret,
                AppStrings.t(AppStringKeys.proxySecret),
                'secret',
              ),
            ])
          else
            _card([
              _field(
                _username,
                AppStrings.t(AppStringKeys.editProfileUsername),
                AppStrings.t(AppStringKeys.proxyOptional),
              ),
              _field(
                _password,
                AppStrings.t(AppStringKeys.proxyPassword),
                AppStrings.t(AppStringKeys.proxyOptional),
                secure: true,
              ),
            ]),
        ],
      ),
    );
  }

  Widget _typeSelector() {
    final types = [
      ('socks5', 'SOCKS5'),
      ('http', 'HTTP'),
      ('mtproto', 'MTProto'),
      if (ProxyConfig.supportsWebProxy) ('web', 'Web'),
    ];
    final selectedLabel = types.firstWhere((entry) => entry.$1 == _type).$2;
    return SettingsCard.rows(
      key: const ValueKey('proxy-type-card'),
      rows: [
        SettingsSelectionRow<String>(
          key: const ValueKey('proxy-type-selector'),
          title: AppStrings.t(AppStringKeys.mediaMetadataType),
          value: selectedLabel,
          menuTitle: AppStrings.t(AppStringKeys.mediaMetadataType),
          menuKey: const ValueKey('proxy-type-menu'),
          options: [
            for (final type in types)
              SettingsSelectionOption<String>(
                id: 'proxy-type-${type.$1}',
                value: type.$1,
                label: type.$2,
              ),
          ],
          isSelected: (value) => value == _type,
          onSelected: (value) => setState(() => _type = value),
        ),
      ],
    );
  }

  Widget _card(List<Widget> children) {
    return SettingsCard.rows(
      rows: children,
      dividerInset: AppMetric.settingsTextDividerInset,
    );
  }

  Widget _field(
    TextEditingController controller,
    String label,
    String hint, {
    bool number = false,
    bool secure = false,
  }) {
    final c = context.colors;
    return SettingsFieldRow(
      label: label,
      field: TextField(
        controller: controller,
        obscureText: secure,
        keyboardType: number ? TextInputType.number : null,
        inputFormatters: number
            ? [FilteringTextInputFormatter.digitsOnly]
            : null,
        autocorrect: false,
        enableSuggestions: false,
        textAlign: TextAlign.right,
        style: SettingsMetrics.title(c.textPrimary),
        cursorColor: AppTheme.brand,
        decoration: InputDecoration(
          isCollapsed: true,
          border: InputBorder.none,
          hintText: hint,
          hintStyle: SettingsMetrics.title(c.textTertiary),
        ),
      ),
    );
  }
}
