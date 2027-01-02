import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../components/app_interactive_surface.dart';
import '../../components/app_settings_slider.dart';
import '../../components/ui_components.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';

/// UI choices only. The controller's older API/storage range is unchanged.
abstract final class InterfaceScaleSteps {
  static const double min = .5;
  static const double max = 2.2;
  static const int divisions = 17;
  static const double reset = 1;

  static List<double> get values => [
    for (var percent = 50; percent <= 220; percent += 10) percent / 100,
  ];

  static double atFraction(double fraction) =>
      (50 + (fraction.clamp(0.0, 1.0) * divisions).round() * 10) / 100;

  // Tolerance removes only sqrt/square round-trip noise at a grid boundary.
  static double? next(double value) {
    for (final step in values) {
      if (step > value + 1e-10) return step;
    }
    return null;
  }

  static double? previous(double value) {
    for (final step in values.reversed) {
      if (step < value - 1e-10) return step;
    }
    return null;
  }

  /// Show custom preferences, not the nearest offered stop. Strip only double
  /// round-trip noise (e.g. sqrt(1.1)^2), retaining fractional percentages.
  static String percent(double value) {
    final digits = (value * 100).toStringAsFixed(8);
    return '${digits.replaceFirst(RegExp(r'\.?0+$'), '')}%';
  }

  /// Logical screen points AFTER the root's render transform, not device
  /// pixels and not 44 virtual points at a reduced interface size.
  static double targetExtent(double renderedScale) =>
      math.max(44, 44 / renderedScale);
}

/// Project-owned discrete slider. A custom in-range value has its real thumb
/// position; an out-of-range legacy value has no misleading endpoint thumb.
/// Building this widget never normalizes or writes its supplied value.
class InterfaceScaleControl extends StatefulWidget {
  const InterfaceScaleControl({
    super.key,
    required this.value,
    required this.renderedScale,
    required this.onChanged,
  });

  final double value;
  final double renderedScale;
  final ValueChanged<double> onChanged;

  @override
  State<InterfaceScaleControl> createState() => _InterfaceScaleControlState();
}

class _InterfaceScaleControlState extends State<InterfaceScaleControl> {
  double get value => widget.value;
  double get renderedScale => widget.renderedScale;
  ValueChanged<double> get onChanged => widget.onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final title = AppStrings.t(AppStringKeys.appearanceInterfaceSize);
    final resetLabel = AppStrings.t(AppStringKeys.resetInterfaceScale);
    final previous = InterfaceScaleSteps.previous(value);
    final next = InterfaceScaleSteps.next(value);
    final extent = InterfaceScaleSteps.targetExtent(renderedScale);
    final percent = InterfaceScaleSteps.percent(value);

    Widget button(
      String key,
      String label,
      String text,
      VoidCallback? action,
    ) => AppInteractiveSurface(
      key: ValueKey(key),
      semanticLabel: label,
      enabled: action != null,
      onTap: action,
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: ConstrainedBox(
        constraints: BoxConstraints(minWidth: extent, minHeight: extent),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Text(
              text,
              textAlign: TextAlign.center,
              softWrap: true,
              style: AppTextStyle.body(
                action == null ? colors.textTertiary : colors.linkBlue,
              ),
            ),
          ),
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: AppSpacing.md,
            runSpacing: AppSpacing.xs,
            children: [
              Text(title, style: AppTextStyle.bodyLarge(colors.textPrimary)),
              Text(
                percent,
                key: const ValueKey('interface-scale-value'),
                style: SettingsMetrics.title(colors.textSecondary),
              ),
            ],
          ),
          SizedBox(
            height: math.max(44, extent),
            child: AppSettingsSlider(
              key: const ValueKey('interface-scale-slider'),
              thumbKey: const ValueKey('interface-scale-thumb'),
              compact: true,
              value: value,
              min: InterfaceScaleSteps.min,
              max: InterfaceScaleSteps.max,
              divisions: InterfaceScaleSteps.divisions,
              semanticLabel: title,
              semanticValue: percent,
              semanticValueFormatter: InterfaceScaleSteps.percent,
              onChanged: onChanged,
            ),
          ),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              button(
                'interface-scale-decrease',
                previous == null
                    ? '$title: −'
                    : '$title: ${InterfaceScaleSteps.percent(previous)}',
                '−',
                previous == null ? null : () => onChanged(previous),
              ),
              button(
                'interface-scale-reset',
                resetLabel,
                resetLabel,
                () => onChanged(InterfaceScaleSteps.reset),
              ),
              button(
                'interface-scale-increase',
                next == null
                    ? '$title: +'
                    : '$title: ${InterfaceScaleSteps.percent(next)}',
                '+',
                next == null ? null : () => onChanged(next),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: AppSpacing.xs,
              runSpacing: AppSpacing.xs,
              children: [
                Text('50%', style: AppTextStyle.footnote(colors.textSecondary)),
                Text(
                  '220%',
                  style: AppTextStyle.footnote(colors.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
