import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../components/app_icons.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';

/// Formats the time left on a send restriction as a ticking clock: `9:41`,
/// `3:09:41`, or a localized day count followed by `03:09:41`.
String formatSendRestrictionRemaining(
  int seconds, {
  String Function(String key, Map<String, Object?> placeholders)? translate,
}) {
  final total = seconds < 0 ? 0 : seconds;
  final days = total ~/ Duration.secondsPerDay;
  final hours = total % Duration.secondsPerDay ~/ Duration.secondsPerHour;
  final minutes = total % Duration.secondsPerHour ~/ Duration.secondsPerMinute;
  final secs = total % Duration.secondsPerMinute;
  String two(int value) => value.toString().padLeft(2, '0');
  if (days > 0) {
    final clock = '${two(hours)}:${two(minutes)}:${two(secs)}';
    return (translate ?? AppStrings.t)(AppStringKeys.chatYouAreMutedDaysClock, {
      'value1': days,
      'value2': clock,
    });
  }
  if (hours > 0) return '$hours:${two(minutes)}:${two(secs)}';
  return '$minutes:${two(secs)}';
}

/// The disabled-composer label for a member whose messages are restricted.
/// A timed restriction counts down every second and reports [onExpired] once
/// its end time passes; an open-ended one shows [reason] alone.
class SendRestrictionCountdown extends StatefulWidget {
  const SendRestrictionCountdown({
    super.key,
    required this.reason,
    required this.untilDate,
    this.onExpired,
    this.now = DateTime.now,
  });

  final String reason;

  /// Unix time the restriction ends; 0 or less means no end date.
  final int untilDate;

  final VoidCallback? onExpired;

  final DateTime Function() now;

  @override
  State<SendRestrictionCountdown> createState() =>
      _SendRestrictionCountdownState();
}

class _SendRestrictionCountdownState extends State<SendRestrictionCountdown> {
  Timer? _ticker;
  bool _reportedExpiry = false;

  int get _remainingSeconds =>
      widget.untilDate - widget.now().millisecondsSinceEpoch ~/ 1000;

  @override
  void initState() {
    super.initState();
    _restart();
  }

  @override
  void didUpdateWidget(SendRestrictionCountdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.untilDate != widget.untilDate) _restart();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  void _restart() {
    _ticker?.cancel();
    _ticker = null;
    _reportedExpiry = false;
    if (widget.untilDate <= 0) return;
    if (_remainingSeconds <= 0) {
      _reportExpiry();
      return;
    }
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (_remainingSeconds <= 0) {
        _ticker?.cancel();
        _ticker = null;
        _reportExpiry();
      }
      setState(() {});
    });
  }

  void _reportExpiry() {
    if (_reportedExpiry) return;
    _reportedExpiry = true;
    final onExpired = widget.onExpired;
    if (onExpired == null) return;
    scheduleMicrotask(() {
      if (mounted) onExpired();
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final l10n = context.l10n;
    final remaining = widget.untilDate > 0 ? _remainingSeconds : 0;
    final text = remaining > 0
        ? l10n.t(AppStringKeys.chatYouAreMutedRemaining, {
            'value1': formatSendRestrictionRemaining(
              remaining,
              translate: l10n.t,
            ),
          })
        : widget.reason;
    final style = TextStyle(
      fontSize: 14,
      color: c.textSecondary,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppIcon(HeroAppIcons.ban, size: AppIconSize.md, color: c.textSecondary),
        const SizedBox(width: 6),
        Flexible(
          child: Text(text, style: style, textAlign: TextAlign.center),
        ),
      ],
    );
  }
}
