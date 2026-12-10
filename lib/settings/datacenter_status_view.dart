//
//  datacenter_status_view.dart
//
//  数据中心状态 — per-datacenter network latency, reachable from 关于.
//  Opening the page checks every datacenter; a result stays fresh for two
//  minutes, and tapping a row (or the header's refresh action) forces a new
//  measurement. The shape mirrors the reference client's datacenter page:
//  one row per datacenter with a coloured status line, no account traffic.
//

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:mithka/l10n/app_localizations.dart';
import '../chat/links_search/link_handler.dart';
import '../components/app_icons.dart';
import '../components/ui_components.dart';
import '../platform/datacenter_latency.dart';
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

  /// A reading younger than this is served from cache, the same window the
  /// reference datacenter page keeps.
  static const Duration cacheWindow = Duration(minutes: 2);

  final DatacenterLatencyTester _tester;
  final DateTime Function() _clock;
  final Map<int, DatacenterStatus> _status = {
    for (final endpoint in kTelegramDatacenters)
      endpoint.id: DatacenterStatus(),
  };

  DatacenterStatus statusOf(int id) => _status[id]!;

  Future<void> checkAll({bool force = false}) async {
    await Future.wait([
      for (final endpoint in kTelegramDatacenters)
        check(endpoint.id, force: force),
    ]);
  }

  Future<void> check(int id, {bool force = false}) async {
    final status = _status[id];
    if (status == null || status.checking) return;
    final checkedAt = status.checkedAt;
    if (!force &&
        checkedAt != null &&
        _clock().difference(checkedAt) < cacheWindow) {
      return;
    }
    final endpoint = kTelegramDatacenters.firstWhere((e) => e.id == id);
    status.checking = true;
    notifyListeners();
    final result = await _tester.ping(endpoint);
    status
      ..checking = false
      ..result = result
      ..checkedAt = _clock();
    notifyListeners();
  }
}

class DatacenterStatusView extends StatefulWidget {
  const DatacenterStatusView({super.key, this.controller, this.proxyStatus});

  /// Injected by tests; production rides the process-wide shared controller.
  final DatacenterStatusController? controller;

  /// Injected by tests; production reads the process-wide proxy status.
  final ProxyStatusController? proxyStatus;

  @override
  State<DatacenterStatusView> createState() => _DatacenterStatusViewState();
}

class _DatacenterStatusViewState extends State<DatacenterStatusView> {
  static const _docsUrl = 'https://core.telegram.org/api/datacenter';

  late final DatacenterStatusController _controller =
      widget.controller ?? DatacenterStatusController.shared;

  late final ProxyStatusController _proxyStatus =
      widget.proxyStatus ?? ProxyStatusController.shared;

  /// The probe dials the production datacenter addresses directly, around
  /// any configured proxy. While a proxy is on, the page must not send those
  /// direct handshakes: for a reader whose Telegram only works through the
  /// proxy, they are traffic that leaks around it.
  bool _proxyEnabled = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onStatus);
    _proxyStatus.ensureTracking();
    _proxyStatus.addListener(_onProxyStatus);
    // The first probe decision waits for a proxy reading: dialing before the
    // list is known could leak a direct handshake around an enabled proxy.
    unawaited(_checkWhenProxyKnown());
  }

  Future<void> _checkWhenProxyKnown() async {
    await _proxyStatus.refresh();
    if (!mounted) return;
    final enabled = _proxyStatus.snapshot.isEnabled;
    if (enabled != _proxyEnabled) setState(() => _proxyEnabled = enabled);
    if (!enabled) unawaited(_controller.checkAll());
  }

  @override
  void dispose() {
    _controller.removeListener(_onStatus);
    _proxyStatus.removeListener(_onProxyStatus);
    super.dispose();
  }

  void _onStatus() {
    if (mounted) setState(() {});
  }

  void _onProxyStatus() {
    final enabled = _proxyStatus.snapshot.isEnabled;
    if (!mounted || enabled == _proxyEnabled) return;
    setState(() => _proxyEnabled = enabled);
    if (!enabled) unawaited(_controller.checkAll());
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
      trailingIcon: _proxyEnabled ? null : HeroAppIcons.arrowsRotate,
      onTrailing: _proxyEnabled
          ? null
          : () => unawaited(_controller.checkAll(force: true)),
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
                  onTap: _proxyEnabled
                      ? null
                      : () => unawaited(
                          _controller.check(endpoint.id, force: true),
                        ),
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
