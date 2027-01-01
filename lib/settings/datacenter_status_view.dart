//
//  datacenter_status_view.dart
//
//  Datacenter status — per-datacenter network latency, reachable from About.
//  Opening the page checks every datacenter once the proxy state is known;
//  a result stays fresh for two minutes, and tapping a row (or the header's
//  refresh action) forces a new measurement. One row per datacenter with a
//  coloured status line, no account traffic.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mithka/l10n/app_localizations.dart';

import '../chat/links_search/link_handler.dart';
import '../components/app_icons.dart';
import '../components/ui_components.dart';
import '../platform/datacenter_latency.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import 'network_proxy/proxy_status.dart';

/// One datacenter's live check state.
class DatacenterStatus {
  bool checking = false;
  DatacenterPingResult? result;
  DateTime? checkedAt;
}

/// Holds the per-datacenter results for the whole process so a quick return
/// to the page shows the last reading instead of re-dialing every endpoint.
class DatacenterStatusController extends ChangeNotifier {
  DatacenterStatusController({
    DatacenterLatencyTester? tester,
    DateTime Function()? clock,
  }) : _tester = tester ?? _debugTester ?? DatacenterLatencyTester(),
       _clock = clock ?? DateTime.now;

  static final DatacenterStatusController shared = DatacenterStatusController();

  /// Lets a widget test hand the shared controller a fake probe before the
  /// first page mount; production never sets it.
  static DatacenterLatencyTester? _debugTester;

  @visibleForTesting
  static void debugSetTester(DatacenterLatencyTester? tester) {
    _debugTester = tester;
  }

  /// A reading younger than this is served from cache.
  static const Duration cacheWindow = Duration(minutes: 2);

  final DatacenterLatencyTester _tester;
  final DateTime Function() _clock;
  final Map<int, DatacenterStatus> _status = {
    for (final endpoint in kTelegramDatacenters)
      endpoint.id: DatacenterStatus(),
  };

  DatacenterStatus statusOf(int id) => _status[id]!;

  /// Whether a check may dial right now. The page owns this decision: only a
  /// successful proxy reading for the current account that found no enabled
  /// proxy opens the gate. Closing it also stops batches already in flight —
  /// the tester consults it before every further sample.
  bool _probesAllowed = true;

  void allowProbes(bool allowed) {
    _probesAllowed = allowed;
  }

  Future<void> checkAll({bool force = false}) async {
    await Future.wait([
      for (final endpoint in kTelegramDatacenters)
        check(endpoint.id, force: force),
    ]);
  }

  Future<void> check(int id, {bool force = false}) async {
    final status = _status[id];
    if (status == null || status.checking) return;
    if (!_probesAllowed) return;
    final checkedAt = status.checkedAt;
    if (!force &&
        checkedAt != null &&
        _clock().difference(checkedAt) < cacheWindow) {
      return;
    }
    final endpoint = kTelegramDatacenters.firstWhere((e) => e.id == id);
    status.checking = true;
    notifyListeners();
    final result = await _tester.ping(
      endpoint,
      shouldSample: () => _probesAllowed,
    );
    status.checking = false;
    // A batch cancelled mid-flight (proxy enabled, account changed) measured
    // nothing: keep the previous reading instead of caching a false
    // "unavailable" born of the cancellation.
    if (_probesAllowed) {
      status
        ..result = result
        ..checkedAt = _clock();
    }
    notifyListeners();
  }
}

class DatacenterStatusView extends StatefulWidget {
  const DatacenterStatusView({
    super.key,
    this.controller,
    this.proxyStatus,
    this.proxyQuery,
    this.activeSlot,
    this.activeSlotChanges,
    this.connectionUpdates,
  });

  /// Injected by tests; production rides the process-wide shared controller.
  final DatacenterStatusController? controller;

  /// Injected by tests; production tracks the process-wide proxy status.
  final ProxyStatusController? proxyStatus;

  /// Reads `getProxies` for the proxy gate. Upstream's proxy snapshot cannot
  /// tell "read succeeded, no proxy" apart from "not read yet", so the gate
  /// needs its own `getProxies` read for a confirmed enabled/disabled answer.
  final ProxyStatusQueryForSlot? proxyQuery;

  final int Function()? activeSlot;
  final Stream<int>? activeSlotChanges;

  /// Connection-state updates from TDLib (public `updatesOf` API). A transition
  /// — e.g. a proxy being enabled — closes the probe gate immediately, before
  /// `getProxies` answers. Defaults to the shared client's stream in
  /// production; empty when a test controller is injected.
  final Stream<Map<String, dynamic>>? connectionUpdates;

  @override
  State<DatacenterStatusView> createState() => _DatacenterStatusViewState();
}

class _DatacenterStatusViewState extends State<DatacenterStatusView> {
  static const _docsUrl = 'https://core.telegram.org/api/datacenter';

  late final DatacenterStatusController _controller =
      widget.controller ?? DatacenterStatusController.shared;

  late final ProxyStatusController _proxyStatus =
      widget.proxyStatus ?? ProxyStatusController.shared;

  late final ProxyStatusQueryForSlot _proxyQuery =
      widget.proxyQuery ?? TdClient.shared.queryForSlot;

  late final int Function() _activeSlotOf =
      widget.activeSlot ?? (() => TdClient.shared.activeSlot);

  StreamSubscription<int>? _slotSub;
  StreamSubscription<Map<String, dynamic>>? _connectionSub;
  late final Stream<Map<String, dynamic>> _connectionUpdates =
      widget.connectionUpdates ??
      (widget.proxyStatus == null
          ? TdClient.shared.updatesOf('updateConnectionState')
          : const Stream<Map<String, dynamic>>.empty());
  Timer? _retryTimer;
  int _gateGeneration = 0;

  /// Whether a `getProxies` re-read for the gate is in flight. While one is,
  /// further triggers coalesce into a single queued re-read
  /// [_proxyGateRefreshAgain] instead of stacking concurrent queries.
  bool _proxyGateRefreshInFlight = false;
  bool _proxyGateRefreshAgain = false;

  /// The probe dials the production datacenter addresses directly, around
  /// any configured proxy. While a proxy is on, the page must not send those
  /// direct handshakes: for a reader whose Telegram only works through the
  /// proxy, they are traffic that leaks around it. An UNKNOWN proxy state is
  /// not "off" either — a failed first read or an account switch keeps the
  /// probe closed until a successful reading of the current account lands.
  bool _proxyEnabled = false;
  bool _proxyKnown = false;

  bool get _probesActive => _proxyKnown && !_proxyEnabled;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onStatus);
    _controller.allowProbes(false);
    _proxyStatus.ensureTracking();
    _proxyStatus.addListener(_onProxyStatus);
    final slotChanges =
        widget.activeSlotChanges ??
        (widget.proxyStatus == null
            ? TdClient.shared.subscribeActiveSlotChanges()
            : const Stream<int>.empty());
    _slotSub = slotChanges.listen(_onSlotChanged);
    _connectionSub = _connectionUpdates.listen(_onConnectionUpdate);
    unawaited(_refreshProxyGate());
  }

  @override
  void dispose() {
    // Leaving the page closes the gate too: a batch still in flight must not
    // keep dialing after the surface that authorised it is gone.
    _gateGeneration++;
    _retryTimer?.cancel();
    _controller.allowProbes(false);
    _controller.removeListener(_onStatus);
    _proxyStatus.removeListener(_onProxyStatus);
    _connectionSub?.cancel();
    _slotSub?.cancel();
    super.dispose();
  }

  void _onStatus() {
    if (mounted) setState(() {});
  }

  void _onProxyStatus() {
    if (!mounted) return;
    // The proxy list or link may have moved; keep any pause notice up, but
    // close the gate until a fresh getProxies read confirms the list.
    _applyProxyState(known: false, enabled: _proxyEnabled);
    unawaited(_refreshProxyGate());
  }

  /// A TDLib connection-state transition (e.g. a proxy being enabled or
  /// disabled) arrived. Close the probe gate immediately — before awaiting
  /// `getProxies` — so a batch already in flight cannot start further direct
  /// handshakes after the proxy is active. Then re-read the proxy list to
  /// confirm the new state.
  void _onConnectionUpdate(Map<String, dynamic> _) {
    if (!mounted) return;
    _applyProxyState(known: false, enabled: _proxyEnabled);
    unawaited(_refreshProxyGate());
  }

  void _onSlotChanged(int slot) {
    if (!mounted) return;
    _applyProxyState(known: false, enabled: false);
    unawaited(_refreshProxyGate());
  }

  Future<void> _refreshProxyGate() async {
    // Coalesce overlapping triggers: only one getProxies re-read is ever in
    // flight; further triggers queue a single re-read once it completes.
    if (_proxyGateRefreshInFlight) {
      _proxyGateRefreshAgain = true;
      return;
    }
    _proxyGateRefreshInFlight = true;
    try {
      // Close the gate synchronously on every (re)trigger, before any await,
      // so a proxy transition can never leave the probe open while getProxies
      // is in flight.
      if (mounted) _applyProxyState(known: false, enabled: _proxyEnabled);
      final generation = ++_gateGeneration;
      final slot = _activeSlotOf();
      final enabled = await _readEnabledProxy(slot);
      if (!mounted ||
          generation != _gateGeneration ||
          _activeSlotOf() != slot) {
        return;
      }
      if (enabled == null) {
        // A failed read never claims "no proxy". If a read is still pending
        // upstream notification (a failed first read can produce the same
        // snapshot as a later empty list), retry while this page stays open.
        _applyProxyState(known: false, enabled: _proxyEnabled);
        _scheduleRetry();
        return;
      }
      _retryTimer?.cancel();
      _retryTimer = null;
      _applyProxyState(known: true, enabled: enabled);
    } finally {
      _proxyGateRefreshInFlight = false;
      if (_proxyGateRefreshAgain) {
        _proxyGateRefreshAgain = false;
        unawaited(_refreshProxyGate());
      }
    }
  }

  void _scheduleRetry() {
    _retryTimer?.cancel();
    _retryTimer = Timer(const Duration(seconds: 2), () {
      _retryTimer = null;
      if (mounted && !_proxyKnown) unawaited(_refreshProxyGate());
    });
  }

  Future<bool?> _readEnabledProxy(int slot) async {
    try {
      final response = await _proxyQuery({'@type': 'getProxies'}, slot);
      final readings = proxyReadingsFrom(response);
      if (readings == null) return null;
      for (final reading in readings) {
        if (reading.isEnabled) return true;
      }
      return false;
    } catch (_) {
      return null;
    }
  }

  void _applyProxyState({required bool known, required bool enabled}) {
    if (!mounted) return;
    if (known != _proxyKnown || enabled != _proxyEnabled) {
      setState(() {
        _proxyKnown = known;
        _proxyEnabled = enabled;
      });
    }
    _controller.allowProbes(_probesActive);
    if (_probesActive) unawaited(_controller.checkAll());
  }

  String _locationLabel(int id) => switch (id) {
    1 || 3 => AppStrings.t(AppStringKeys.datacenterMiami),
    2 || 4 => AppStrings.t(AppStringKeys.datacenterAmsterdam),
    _ => AppStrings.t(AppStringKeys.datacenterSingapore),
  };

  String _statusLabel(DatacenterStatus status) {
    if (status.checking) {
      return AppStrings.t(AppStringKeys.datacenterChecking);
    }
    final result = status.result;
    if (result == null) return '';
    if (!result.available) {
      return AppStrings.t(AppStringKeys.datacenterUnavailable);
    }
    final ping = AppStrings.t(AppStringKeys.datacenterPing, {
      'value1': result.latencyMs.toString(),
    });
    final state = result.slow
        ? AppStringKeys.datacenterSlow
        : AppStringKeys.datacenterAvailable;
    return '${AppStrings.t(state)} · $ping';
  }

  Color _statusColor(DatacenterStatus status, AppColors colors) {
    if (status.checking || status.result == null) return colors.textTertiary;
    if (!status.result!.available || status.result!.slow) {
      return AppTheme.tagRed;
    }
    return AppTheme.cloverGreen;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.datacenterStatus),
      trailing: _probesActive
          ? HeaderIconAction(
              icon: HeroAppIcons.arrowsRotate,
              label: AppStringKeys.datacenterStatus,
              onTap: () => unawaited(_controller.checkAll(force: true)),
            )
          : null,
      child: SettingsListView(
        children: [
          SettingsCard(
            children: [
              Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      AppStrings.t(AppStringKeys.datacenterStatusIntro),
                      style: AppTextStyle.footnote(c.textSecondary),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      AppStrings.t(AppStringKeys.datacenterDirectNote),
                      style: AppTextStyle.footnote(c.textSecondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (_proxyEnabled) ...[
            const SizedBox(height: AppSpacing.lg),
            SettingsCard(
              children: [
                Padding(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  child: Text(
                    AppStrings.t(AppStringKeys.datacenterProxyPaused),
                    style: AppTextStyle.footnote(c.textSecondary),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          SettingsCard.rows(
            rows: [
              for (final endpoint in kTelegramDatacenters)
                SettingsRow(
                  key: ValueKey('datacenter-status-${endpoint.id}'),
                  title: AppStrings.t(AppStringKeys.datacenterRowTitle, {
                    'value1': endpoint.id.toString(),
                    'value2': endpoint.name,
                    'value3': _locationLabel(endpoint.id),
                  }),
                  showChevron: false,
                  trailing: Text(
                    _statusLabel(_controller.statusOf(endpoint.id)),
                    style: AppTextStyle.footnote(
                      _statusColor(_controller.statusOf(endpoint.id), c),
                    ),
                  ),
                  onTap: _probesActive
                      ? () => unawaited(
                          _controller.check(endpoint.id, force: true),
                        )
                      : null,
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          SettingsCard.rows(
            rows: [
              SettingsRow(
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.globe),
                title: AppStrings.t(AppStringKeys.datacenterDocs),
                onTap: () => openLink(context, _docsUrl),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
