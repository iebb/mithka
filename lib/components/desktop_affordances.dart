//
//  desktop_affordances.dart
//
//  What a mouse and keyboard expect and touch does not: Esc closes whatever is
//  on top, and an icon without a caption says what it is on hover.
//

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../platform/adaptive_platform.dart';

/// Calls [onDismiss] when Esc is pressed while [child] is on screen.
///
/// It listens ahead of the focus tree instead of taking focus, so a menu opened
/// from the composer closes without the caret ever leaving the message.
class EscapeToDismiss extends StatefulWidget {
  const EscapeToDismiss({
    super.key,
    required this.onDismiss,
    required this.child,
    this.enabled = true,
    this.whileTyping = true,
  });

  final VoidCallback onDismiss;
  final Widget child;
  final bool enabled;

  /// False leaves Escape to the text field that has the caret. A page should
  /// not close under someone who only meant to drop a suggestion.
  final bool whileTyping;

  @override
  State<EscapeToDismiss> createState() => _EscapeToDismissState();
}

class _EscapeToDismissState extends State<EscapeToDismiss> {
  /// Every early key handler hears every key, so one press would close a menu
  /// and the page under it. Only the newest one that can act does.
  static final List<_EscapeToDismissState> _open = [];

  @override
  void initState() {
    super.initState();
    _open.add(this);
    FocusManager.instance.addEarlyKeyEventHandler(_handleKey);
  }

  @override
  void dispose() {
    _open.remove(this);
    FocusManager.instance.removeEarlyKeyEventHandler(_handleKey);
    super.dispose();
  }

  bool get _canAct {
    if (!widget.enabled) return false;
    // A dialog opened on top of this one is the one to close.
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    // A tab or a pane that is kept alive but not shown must stay as it is.
    if (!TickerMode.valuesOf(context).enabled) return false;
    if (widget.whileTyping) return true;
    final focus = FocusManager.instance.primaryFocus?.context;
    return focus?.findAncestorWidgetOfExactType<EditableText>() == null;
  }

  KeyEventResult _handleKey(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        !identical(_open.where((entry) => entry._canAct).lastOrNull, this)) {
      return KeyEventResult.ignored;
    }
    widget.onDismiss();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// A hover label for an icon-only control. Touch platforms get [child] as is:
/// there a tooltip would claim the long press.
class DesktopTooltip extends StatelessWidget {
  const DesktopTooltip({super.key, required this.message, required this.child});

  final String? message;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final text = message;
    if (text == null || text.isEmpty || !isDesktopTargetPlatform()) {
      return child;
    }
    return Tooltip(
      message: text,
      waitDuration: const Duration(milliseconds: 450),
      // The control already carries this as its semantic label.
      excludeFromSemantics: true,
      child: child,
    );
  }
}

/// Width that shows the longest of [labels] whole. Fixed menu widths cut German
/// and French entries off.
double menuWidthForLabels(
  BuildContext context, {
  required Iterable<String> labels,
  required TextStyle style,
  required double chrome,
  required double min,
  double max = 320,
}) {
  final painter = TextPainter(
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  );
  var widest = 0.0;
  for (final label in labels) {
    painter
      ..text = TextSpan(
        text: label,
        style: DefaultTextStyle.of(context).style.merge(style),
      )
      ..layout();
    if (painter.width > widest) widest = painter.width;
  }
  painter.dispose();
  return (widest.ceilToDouble() + 1 + chrome).clamp(min, max);
}
