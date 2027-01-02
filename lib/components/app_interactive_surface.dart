import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../platform/adaptive_platform.dart';
import '../theme/app_motion.dart';
import '../theme/app_theme.dart';
import 'app_press_ripple.dart';

/// Project-owned pointer, keyboard, focus, and touch behavior for controls.
///
/// The visual child remains entirely app-owned. This widget only adds the
/// interaction contract desktop users expect while retaining touch ripple,
/// long-press, and secondary-click support.
class AppInteractiveSurface extends StatefulWidget {
  const AppInteractiveSurface({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.onSecondaryTap,
    this.semanticLabel,
    this.semanticValue,
    this.selected,
    this.toggled,
    this.checked,
    this.expanded,
    this.isButton,
    this.enabled = true,
    this.autofocus = false,
    this.focusNode,
    this.borderRadius = BorderRadius.zero,
    this.mouseCursor = SystemMouseCursors.click,
    this.showHover = true,
    this.hoverColor,
    this.showFocusRing = true,
    this.pressFeedback = true,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onSecondaryTap;
  final String? semanticLabel;
  final String? semanticValue;
  final bool? selected;
  final bool? toggled;
  final bool? checked;
  final bool? expanded;
  final bool? isButton;
  final bool enabled;
  final bool autofocus;
  final FocusNode? focusNode;
  final BorderRadiusGeometry borderRadius;
  final MouseCursor mouseCursor;
  final bool showHover;

  /// Replaces the neutral hover tint where that would blend into the page.
  final Color? hoverColor;
  final bool showFocusRing;

  /// Whether a press paints the expanding ripple overlay. Controls that draw
  /// their own selection highlight (such as folder tabs) can opt out.
  final bool pressFeedback;

  @override
  State<AppInteractiveSurface> createState() => _AppInteractiveSurfaceState();
}

class _AppInteractiveSurfaceState extends State<AppInteractiveSurface> {
  bool _hovered = false;
  bool _focused = false;

  bool get _canActivate => widget.enabled && widget.onTap != null;
  bool get _hasControlContract =>
      widget.onTap != null ||
      widget.onLongPress != null ||
      widget.onSecondaryTap != null ||
      widget.semanticLabel != null ||
      widget.semanticValue != null ||
      widget.selected != null ||
      widget.toggled != null ||
      widget.checked != null ||
      widget.expanded != null ||
      widget.isButton != null;
  bool get _isInteractive =>
      widget.enabled &&
      (widget.onTap != null ||
          widget.onLongPress != null ||
          widget.onSecondaryTap != null);

  @override
  Widget build(BuildContext context) {
    if (!_hasControlContract) return widget.child;

    final colors = context.colors;
    final overlayColor = _focused
        ? colors.linkBlue.withValues(alpha: 0.07)
        : _hovered && widget.showHover
        ? widget.hoverColor ??
              CardHoverTint.maybeOf(context) ??
              colors.textPrimary.withValues(alpha: 0.045)
        : Colors.transparent;
    final focusBorder = _focused && widget.showFocusRing
        ? Border.all(color: colors.linkBlue, width: 2)
        : null;

    Widget pressable(Widget child) => GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTap: _canActivate ? widget.onTap : null,
      onLongPress: widget.onLongPress,
      // Nobody thinks to hold a mouse button down, so on a desktop a
      // right-click reaches whatever a long press does.
      onSecondaryTap:
          widget.onSecondaryTap ??
          (isDesktopTargetPlatform() ? widget.onLongPress : null),
      child: child,
    );
    final body = Stack(
      fit: StackFit.passthrough,
      children: [
        widget.child,
        if (overlayColor.a > 0 || focusBorder != null)
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedContainer(
                duration: AppMotion.duration(context, AppMotion.quick),
                curve: AppMotion.standard,
                decoration: BoxDecoration(
                  color: overlayColor,
                  borderRadius: widget.borderRadius,
                  border: focusBorder,
                ),
              ),
            ),
          ),
      ],
    );
    final content = _isInteractive
        ? widget.pressFeedback
              ? AppPressRipple(
                  borderRadius: widget.borderRadius,
                  child: pressable(body),
                )
              : pressable(body)
        : widget.child;

    return Semantics(
      // A button inside a row needs a node of its own. Without it the button
      // joins the texts beside it, and a screen reader offers the whole row as
      // "Download".
      container:
          context.getInheritedWidgetOfExactType<_InsideSurface>() != null,
      label: widget.semanticLabel,
      value: widget.semanticValue,
      excludeSemantics: widget.semanticLabel != null,
      button:
          widget.isButton ?? (widget.toggled == null && widget.checked == null),
      enabled: widget.enabled,
      selected: widget.selected,
      toggled: widget.toggled,
      checked: widget.checked,
      expanded: widget.expanded,
      onTap: _canActivate ? widget.onTap : null,
      onLongPress: widget.enabled ? widget.onLongPress : null,
      child: FocusableActionDetector(
        enabled: _canActivate,
        autofocus: widget.autofocus,
        focusNode: widget.focusNode,
        mouseCursor: _isInteractive ? widget.mouseCursor : MouseCursor.defer,
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false):
              ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space, includeRepeats: false):
              ActivateIntent(),
        },
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              if (_canActivate) widget.onTap!();
              return null;
            },
          ),
        },
        onShowHoverHighlight: (value) {
          if (_hovered != value) setState(() => _hovered = value);
        },
        onShowFocusHighlight: (value) {
          if (_focused != value) setState(() => _focused = value);
        },
        child: _InsideSurface(child: content),
      ),
    );
  }
}

/// The hover colour of everything on a settings card.
///
/// The neutral hover grey is nearly the page colour, which made a card holding
/// one row look as if it had vanished.
class CardHoverTint extends InheritedWidget {
  const CardHoverTint({super.key, required super.child});

  static Color get color => AppTheme.brand.withValues(alpha: 0.07);

  static Color? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CardHoverTint>() == null
      ? null
      : color;

  @override
  bool updateShouldNotify(CardHoverTint oldWidget) => false;
}

/// Tells a surface that it sits inside another one.
class _InsideSurface extends InheritedWidget {
  const _InsideSurface({required super.child});

  @override
  bool updateShouldNotify(_InsideSurface oldWidget) => false;
}
