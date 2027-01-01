//
//  connection_notice.dart
//
//  Says when Telegram cannot be reached. A computer showed nothing at all: the
//  list, an open chat and a page that kept loading looked the same as online.
//

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../l10n/app_localizations.dart';
import '../platform/network_change_monitor.dart';
import '../settings/network_proxy/proxy_status.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import 'app_icons.dart';
import 'app_interactive_surface.dart';
import 'ui_components.dart';

enum ConnectionProblem {
  offline(AppStringKeys.proxyStatusUnreachable),
  connecting(AppStringKeys.presenceConnecting);

  const ConnectionProblem(this.labelKey);
  final String labelKey;
}

/// What keeps the account from Telegram, or null. An unknown state claims
/// nothing.
///
/// TDLib only reports a missing network after it was told about one, and dials
/// on for ever otherwise, so [hasAddress] decides between the two.
@visibleForTesting
ConnectionProblem? connectionProblemFor(
  String? stateType, {
  bool? hasAddress,
}) => switch (stateType) {
  null || 'connectionStateReady' || 'connectionStateUpdating' => null,
  'connectionStateWaitingForNetwork' => ConnectionProblem.offline,
  _ when hasAddress == false => ConnectionProblem.offline,
  _ => ConnectionProblem.connecting,
};

/// Rebuilds with the active account's [ConnectionProblem].
///
/// A short redial is nothing to report, so a problem has to last [patience]
/// before it shows; the end of one shows at once.
class ConnectionProblemBuilder extends StatefulWidget {
  const ConnectionProblemBuilder({
    super.key,
    required this.builder,
    this.patience = const Duration(seconds: 2),
  });

  final Widget Function(BuildContext context, ConnectionProblem? problem)
  builder;
  final Duration patience;

  @override
  State<ConnectionProblemBuilder> createState() =>
      _ConnectionProblemBuilderState();
}

class _ConnectionProblemBuilderState extends State<ConnectionProblemBuilder> {
  final _hasAddress = NetworkChangeMonitor.shared.hasAddress;
  late final StreamSubscription<Map<String, dynamic>> _states;
  late final StreamSubscription<int> _slots;
  Timer? _patience;
  ConnectionProblem? _shown;

  @override
  void initState() {
    super.initState();
    _states = TdClient.shared
        .updatesOf('updateConnectionState')
        .listen((update) => _read(update.obj('state')?.type));
    _slots = TdClient.shared.subscribeActiveSlotChanges().listen(
      (_) => _readLatest(),
    );
    _hasAddress.addListener(_readLatest);
    _readLatest();
  }

  @override
  void dispose() {
    _patience?.cancel();
    unawaited(_states.cancel());
    unawaited(_slots.cancel());
    _hasAddress.removeListener(_readLatest);
    super.dispose();
  }

  void _readLatest() => _read(TdClient.shared.activeConnectionState);

  void _read(String? stateType) {
    final problem = connectionProblemFor(
      stateType,
      hasAddress: _hasAddress.value,
    );
    if (problem == null || _shown != null) {
      _patience?.cancel();
      _patience = null;
      if (problem != _shown && mounted) setState(() => _shown = problem);
      return;
    }
    _patience ??= Timer(widget.patience, () {
      _patience = null;
      final now = connectionProblemFor(
        TdClient.shared.activeConnectionState,
        hasAddress: _hasAddress.value,
      );
      if (mounted && now != null) setState(() => _shown = now);
    });
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _shown);
}

/// A line above a list while there is no connection, and nothing otherwise.
class ConnectionStrip extends StatelessWidget {
  const ConnectionStrip({super.key, this.onOpenProxy});

  /// Offered while a proxy is on, since that is then the likely cause.
  final VoidCallback? onOpenProxy;

  @override
  Widget build(BuildContext context) => ConnectionProblemBuilder(
    builder: (context, problem) {
      if (problem == null) return const SizedBox.shrink();
      final c = context.colors;
      final offline = problem == ConnectionProblem.offline;
      final label = AppStrings.t(problem.labelKey);
      return Semantics(
        container: true,
        liveRegion: true,
        child: Container(
          key: const ValueKey('connection-strip'),
          constraints: const BoxConstraints(minHeight: 34),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.xs,
          ),
          color: offline
              ? Color.alphaBlend(
                  AppTheme.tagRed.withValues(alpha: 0.10),
                  c.background,
                )
              : c.insetFill,
          child: Row(
            children: [
              if (offline)
                AppIcon(
                  HeroAppIcons.exclamationCircle,
                  size: 16,
                  color: AppTheme.tagRed,
                )
              else
                ExcludeSemantics(
                  child: AppActivityIndicator(size: 14, color: c.textSecondary),
                ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.footnote(c.textPrimary),
                ),
              ),
              if (onOpenProxy case final open?) _proxyLink(context, open),
            ],
          ),
        ),
      );
    },
  );

  Widget _proxyLink(BuildContext context, VoidCallback open) =>
      ListenableBuilder(
        listenable: ProxyStatusController.shared,
        builder: (context, _) =>
            switch (ProxyStatusController.shared.snapshot.indicator) {
              ProxyIndicator.none ||
              ProxyIndicator.off => const SizedBox.shrink(),
              _ => AppInteractiveSurface(
                key: const ValueKey('connection-strip-proxy'),
                onTap: open,
                borderRadius: BorderRadius.circular(AppRadius.sm),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                    vertical: AppSpacing.xxs,
                  ),
                  child: Text(
                    AppStrings.t(AppStringKeys.proxyTitle),
                    style: AppTextStyle.footnote(context.colors.linkBlue),
                  ),
                ),
              ),
            },
      );
}
