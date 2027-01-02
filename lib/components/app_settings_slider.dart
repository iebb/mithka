import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../theme/app_motion.dart';
import '../theme/app_theme.dart';

/// Shared Mithka value slider for app settings: a 48 px touch lane with an
/// 8 px capsule track, a brand gradient fill, optional 3.5 px step dots and a
/// 24 px brand thumb ringed in the card colour so it stays legible both on
/// the brand track and on a card surface.
class AppSettingsSlider extends StatefulWidget {
  const AppSettingsSlider({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.semanticLabel,
    this.onChanged,
    this.onChangeEnd,
    this.divisions,
    this.step,
    this.semanticValue,
    this.semanticValueFormatter,
    this.showTicks = true,
    this.compact = false,
    this.focusNode,
    this.thumbKey,
  }) : assert(min < max),
       assert(divisions == null || divisions > 0),
       assert(step == null || step > 0);

  final double value;
  final double min;
  final double max;

  /// Null renders a dimmed, inert slider.
  final ValueChanged<double>? onChanged;

  /// Fires once a tap, drag or key adjustment settles.
  final ValueChanged<double>? onChangeEnd;

  /// Even steps across [min]..[max]; preferred over [step] when both are set.
  final int? divisions;
  final double? step;

  final String semanticLabel;
  final String? semanticValue;
  final String Function(double value)? semanticValueFormatter;

  /// Draws step dots when [divisions] is small enough to read (<= 32).
  final bool showTicks;

  /// 44 px lane instead of 48 px.
  final bool compact;
  final FocusNode? focusNode;

  /// Overrides the thumb's widget key when a surface exposes its own name.
  final Key? thumbKey;

  @override
  State<AppSettingsSlider> createState() => _AppSettingsSliderState();
}

class _AppSettingsSliderState extends State<AppSettingsSlider> {
  static const double _thumbDiameter = 24;
  static const double _thumbRadius = _thumbDiameter / 2;
  static const double _trackHeight = 8;
  static const double _tickDiameter = 3.5;
  static const int _maxTickDivisions = 32;

  bool _dragging = false;
  double? _dragValue;

  double get _range => widget.max - widget.min;

  double _snap(double raw) {
    final clamped = raw.clamp(widget.min, widget.max).toDouble();
    final divisions = widget.divisions;
    if (divisions != null) {
      final index = ((clamped - widget.min) / _range * divisions).round();
      return (widget.min + _range * index / divisions).clamp(
        widget.min,
        widget.max,
      );
    }
    final step = widget.step;
    if (step != null) {
      final index = ((clamped - widget.min) / step).round();
      return (widget.min + step * index).clamp(widget.min, widget.max);
    }
    return clamped;
  }

  double get _adjustment {
    final divisions = widget.divisions;
    if (divisions != null) return _range / divisions;
    return widget.step ?? _range / 20;
  }

  double _valueAtDx(double dx, double width, bool rtl) {
    final span = (width - _thumbRadius * 2).clamp(1.0, double.infinity);
    final fraction = ((dx - _thumbRadius) / span).clamp(0.0, 1.0);
    return _snap(widget.min + _range * (rtl ? 1 - fraction : fraction));
  }

  String _format(double value) =>
      widget.semanticValueFormatter?.call(value) ??
      '${(((value - widget.min) / _range).clamp(0.0, 1.0) * 100).round()}%';

  double _stepped(int direction) {
    final base = _dragging ? (_dragValue ?? widget.value) : widget.value;
    return _snap(base + _adjustment * direction);
  }

  void _adjust(int direction) {
    if (widget.onChanged == null) return;
    final next = _stepped(direction);
    widget.onChanged?.call(next);
    widget.onChangeEnd?.call(next);
  }

  void _jumpToEdge(bool start) {
    if (widget.onChanged == null) return;
    final next = start ? widget.min : widget.max;
    widget.onChanged?.call(next);
    widget.onChangeEnd?.call(next);
  }

  void _finishDrag() {
    final dragValue = _dragValue;
    _dragValue = null;
    if (_dragging) {
      setState(() => _dragging = false);
    }
    if (dragValue != null) {
      widget.onChangeEnd?.call(dragValue);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final enabled = widget.onChanged != null;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final brand = AppTheme.brand;
    final divisions = widget.divisions;
    final showTicks =
        widget.showTicks &&
        divisions != null &&
        divisions > 0 &&
        divisions <= _maxTickDivisions;
    final progress = ((widget.value - widget.min) / _range).clamp(0.0, 1.0);
    // Out-of-range legacy values (e.g. a custom interface scale outside the
    // UI's offered stops) must not paint a misleading endpoint thumb.
    final showThumb = widget.value >= widget.min && widget.value <= widget.max;
    final canIncrease = enabled && widget.value < widget.max - 1e-9;
    final canDecrease = enabled && widget.value > widget.min + 1e-9;
    final increased = _stepped(1);
    final decreased = _stepped(-1);
    final laneHeight = widget.compact ? 44.0 : 48.0;

    return FocusableActionDetector(
      focusNode: widget.focusNode,
      enabled: enabled,
      shortcuts: _settingsSliderShortcuts,
      actions: <Type, Action<Intent>>{
        _SettingsSliderAdjustIntent:
            CallbackAction<_SettingsSliderAdjustIntent>(
              onInvoke: (intent) {
                _adjust(intent.direction);
                return null;
              },
            ),
        _SettingsSliderEdgeIntent: CallbackAction<_SettingsSliderEdgeIntent>(
          onInvoke: (intent) {
            _jumpToEdge(intent.start);
            return null;
          },
        ),
      },
      child: Semantics(
        slider: true,
        enabled: enabled,
        label: widget.semanticLabel,
        value: widget.semanticValue ?? _format(widget.value),
        increasedValue: canIncrease ? _format(increased) : null,
        decreasedValue: canDecrease ? _format(decreased) : null,
        onIncrease: canIncrease ? () => _adjust(1) : null,
        onDecrease: canDecrease ? () => _adjust(-1) : null,
        child: Opacity(
          opacity: enabled ? 1 : 0.45,
          child: SizedBox(
            height: laneHeight,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                final height = constraints.maxHeight;
                final span = (width - _thumbRadius * 2).clamp(
                  1.0,
                  double.infinity,
                );
                final thumbCenterX = rtl
                    ? width - _thumbRadius - span * progress
                    : _thumbRadius + span * progress;
                final fillWidth = span * progress;
                final fillLeft = rtl
                    ? width - _thumbRadius - fillWidth
                    : _thumbRadius;

                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  onTapUp: enabled
                      ? (details) {
                          final next = _valueAtDx(
                            details.localPosition.dx,
                            width,
                            rtl,
                          );
                          widget.onChanged?.call(next);
                          widget.onChangeEnd?.call(next);
                        }
                      : null,
                  onHorizontalDragStart: enabled
                      ? (details) {
                          final next = _valueAtDx(
                            details.localPosition.dx,
                            width,
                            rtl,
                          );
                          setState(() {
                            _dragging = true;
                            _dragValue = next;
                          });
                          widget.onChanged?.call(next);
                        }
                      : null,
                  onHorizontalDragUpdate: enabled
                      ? (details) {
                          final next = _valueAtDx(
                            details.localPosition.dx,
                            width,
                            rtl,
                          );
                          if (next == _dragValue) return;
                          _dragValue = next;
                          widget.onChanged?.call(next);
                        }
                      : null,
                  onHorizontalDragEnd: enabled ? (_) => _finishDrag() : null,
                  onHorizontalDragCancel: enabled ? _finishDrag : null,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned(
                        left: _thumbRadius,
                        width: span,
                        top: (height - _trackHeight) / 2,
                        height: _trackHeight,
                        child: DecoratedBox(
                          key: const ValueKey('app-settings-slider-track'),
                          decoration: BoxDecoration(
                            color: colors.insetFill,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ),
                      Positioned(
                        left: fillLeft,
                        width: fillWidth,
                        top: (height - _trackHeight) / 2,
                        height: _trackHeight,
                        child: DecoratedBox(
                          key: const ValueKey(
                            'app-settings-slider-active-track',
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(4),
                            gradient: LinearGradient(
                              begin: rtl
                                  ? Alignment.centerRight
                                  : Alignment.centerLeft,
                              end: rtl
                                  ? Alignment.centerLeft
                                  : Alignment.centerRight,
                              colors: [brand.withValues(alpha: 0.68), brand],
                            ),
                          ),
                        ),
                      ),
                      if (showTicks)
                        for (var index = 1; index < divisions; index++)
                          Positioned(
                            left:
                                (rtl
                                    ? width -
                                          _thumbRadius -
                                          span * index / divisions
                                    : _thumbRadius + span * index / divisions) -
                                _tickDiameter / 2,
                            top: (height - _tickDiameter) / 2,
                            width: _tickDiameter,
                            height: _tickDiameter,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: index / divisions <= progress + 1e-6
                                    ? colors.card
                                    : brand.withValues(alpha: 0.32),
                              ),
                            ),
                          ),
                      if (showThumb)
                        Positioned(
                          left: thumbCenterX - _thumbRadius,
                          top: (height - _thumbDiameter) / 2,
                          width: _thumbDiameter,
                          height: _thumbDiameter,
                          child: AnimatedScale(
                            scale: _dragging ? 1.08 : 1,
                            duration: AppMotion.duration(
                              context,
                              AppMotion.quick,
                            ),
                            curve: AppMotion.standard,
                            child: DecoratedBox(
                              key:
                                  widget.thumbKey ??
                                  const ValueKey('app-settings-slider-thumb'),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: brand,
                                border: Border.all(
                                  color: colors.card,
                                  width: 3,
                                ),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x33000000),
                                    blurRadius: 6,
                                    offset: Offset(0, 2),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsSliderAdjustIntent extends Intent {
  const _SettingsSliderAdjustIntent(this.direction);
  final int direction;
}

class _SettingsSliderEdgeIntent extends Intent {
  const _SettingsSliderEdgeIntent(this.start);
  final bool start;
}

const Map<ShortcutActivator, Intent> _settingsSliderShortcuts = {
  SingleActivator(LogicalKeyboardKey.arrowLeft): _SettingsSliderAdjustIntent(
    -1,
  ),
  SingleActivator(LogicalKeyboardKey.arrowDown): _SettingsSliderAdjustIntent(
    -1,
  ),
  SingleActivator(LogicalKeyboardKey.arrowRight): _SettingsSliderAdjustIntent(
    1,
  ),
  SingleActivator(LogicalKeyboardKey.arrowUp): _SettingsSliderAdjustIntent(1),
  SingleActivator(LogicalKeyboardKey.home): _SettingsSliderEdgeIntent(true),
  SingleActivator(LogicalKeyboardKey.end): _SettingsSliderEdgeIntent(false),
};
