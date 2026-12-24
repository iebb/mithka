import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../l10n/app_localizations.dart';
import '../platform/adaptive_platform.dart';
import '../theme/app_motion.dart';
import '../theme/app_theme.dart';
import 'app_icons.dart';
import 'app_interactive_surface.dart';

/// A row that scrolls sideways hides whatever does not fit, and on a desktop
/// nothing says so. This puts an arrow on each side that still has more.
/// [child] is the sideways scroll view; [color] is the surface behind it.
class StripArrows extends StatefulWidget {
  const StripArrows({super.key, required this.color, required this.child});

  final Color color;
  final Widget child;

  @override
  State<StripArrows> createState() => _StripArrowsState();
}

class _StripArrowsState extends State<StripArrows> {
  static const _button = 24.0;
  static const _fade = 12.0;

  ScrollPosition? _position;
  var _before = false;
  var _after = false;

  bool _onMetrics(ScrollMetrics metrics, BuildContext? source) {
    if (metrics.axis != Axis.horizontal || source == null) return false;
    _position = Scrollable.maybeOf(source)?.position;
    final before = metrics.extentBefore > 1;
    final after = metrics.extentAfter > 1;
    if (before == _before && after == _after) return false;
    void apply() {
      if (!mounted) return;
      setState(() {
        _before = before;
        _after = after;
      });
    }

    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) => apply());
    } else {
      apply();
    }
    return false;
  }

  void _move(int direction) {
    final position = _position;
    if (position == null || !position.hasPixels) return;
    final target =
        (position.pixels + direction * position.viewportDimension * 0.8).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        );
    if (AppMotion.isReduced(context)) {
      position.jumpTo(target);
    } else {
      position.animateTo(
        target,
        duration: AppMotion.responsive,
        curve: AppMotion.emphasized,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!isDesktopTargetPlatform()) return widget.child;
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) => _onMetrics(n.metrics, n.context),
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) => _onMetrics(n.metrics, n.context),
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            widget.child,
            if (_before) _arrow(start: true),
            if (_after) _arrow(start: false),
          ],
        ),
      ),
    );
  }

  Widget _arrow({required bool start}) {
    final ltr = Directionality.of(context) == TextDirection.ltr;
    final label =
        (start
                ? AppStringKeys.musicPlayerPreviousTrack
                : AppStringKeys.musicPlayerNextTrack)
            .l10n(context);
    final clear = widget.color.withValues(alpha: 0);
    return PositionedDirectional(
      start: start ? 0 : null,
      end: start ? null : 0,
      top: 0,
      bottom: 0,
      width: _button + _fade,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: start
                ? AlignmentDirectional.centerEnd
                : AlignmentDirectional.centerStart,
            end: start
                ? AlignmentDirectional.centerStart
                : AlignmentDirectional.centerEnd,
            colors: [clear, widget.color],
            stops: const [0, _fade / (_button + _fade)],
          ),
        ),
        child: Align(
          alignment: start
              ? AlignmentDirectional.centerStart
              : AlignmentDirectional.centerEnd,
          child: AppInteractiveSurface(
            semanticLabel: label,
            isButton: true,
            onTap: () => _move(start ? -1 : 1),
            borderRadius: BorderRadius.circular(AppRadius.md),
            child: SizedBox(
              width: _button,
              height: double.infinity,
              child: Center(
                child: AppIcon(
                  start == ltr
                      ? HeroAppIcons.chevronLeft
                      : HeroAppIcons.chevronRight,
                  size: AppIconSize.sm,
                  color: context.colors.textSecondary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
