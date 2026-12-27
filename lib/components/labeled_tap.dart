//
//  labeled_tap.dart
//
//  A picture that works as a button: an icon, a colour swatch, a photo tile.
//

import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import 'app_interactive_surface.dart';
import 'desktop_affordances.dart';

/// Gives a control without text a name. Screen readers say [label], a mouse
/// shows it on hover, and Tab, Enter and the focus ring come along, none of
/// which a bare [GestureDetector] has.
class LabeledTap extends StatelessWidget {
  const LabeledTap({
    super.key,
    required this.label,
    required this.onTap,
    required this.child,
    this.onLongPress,
    this.selected,
    this.explainOnHover = true,
    this.borderRadius,
  });

  final String label;

  /// Null shows the control as disabled.
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool? selected;

  /// Off for swatches and photos, where the name says no more than the picture.
  final bool explainOnHover;
  final BorderRadiusGeometry? borderRadius;
  final Widget child;

  @override
  Widget build(BuildContext context) => DesktopTooltip(
    message: explainOnHover ? label : null,
    child: AppInteractiveSurface(
      semanticLabel: label,
      selected: selected,
      enabled: onTap != null,
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: borderRadius ?? BorderRadius.circular(AppRadius.md),
      child: child,
    ),
  );
}
