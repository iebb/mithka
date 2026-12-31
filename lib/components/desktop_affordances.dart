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
  }) : menu = false,
       field = null;

  /// For a menu: the arrow keys and Tab also walk its commands, and Enter runs
  /// the one they stopped on. The caret stays where it was until the first of
  /// those keys, and goes back there when the menu closes.
  const EscapeToDismiss.menu({
    super.key,
    required this.onDismiss,
    required this.child,
    this.enabled = true,
    this.field,
  }) : whileTyping = true,
       menu = true;

  /// Null leaves Escape to whatever is under this.
  final VoidCallback? onDismiss;
  final Widget child;
  final bool enabled;

  /// False leaves Escape to the text field that has the caret. A page should
  /// not close under someone who only meant to drop a suggestion.
  final bool whileTyping;
  final bool menu;

  /// The text field a list of results hangs under. Down goes from it to the
  /// first result and Up goes back; every other key stays with the text.
  final FocusNode? field;

  @override
  State<EscapeToDismiss> createState() => _EscapeToDismissState();
}

class _EscapeToDismissState extends State<EscapeToDismiss> {
  /// Every early key handler hears every key, so one press would close a menu
  /// and the page under it. Only the newest one that can act does.
  static final List<_EscapeToDismissState> _open = [];

  final _commands = FocusScopeNode(debugLabel: 'Menu commands');
  FocusNode? _focusBefore;

  @override
  void initState() {
    super.initState();
    _open.add(this);
    FocusManager.instance.addEarlyKeyEventHandler(_handleKey);
  }

  @override
  void didUpdateWidget(EscapeToDismiss oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A menu that is animating away must not hold on to the keyboard.
    if (oldWidget.enabled && !widget.enabled) _giveFocusBack();
  }

  // Out of the tree it cannot act, and asking whether it may would throw.
  @override
  void deactivate() {
    _open.remove(this);
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _open.add(this);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_handleKey);
    _giveFocusBack();
    _commands.dispose();
    super.dispose();
  }

  void _giveFocusBack() {
    final before = _focusBefore;
    _focusBefore = null;
    // Results close because one was opened, which decides where to go next.
    if (widget.field != null) return;
    if (before?.context != null && _commands.hasFocus) before!.requestFocus();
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
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final escape = event.logicalKey == LogicalKeyboardKey.escape;
    final top = _open.where(
      (entry) => entry._canAct && (!escape || entry.widget.onDismiss != null),
    );
    if (!identical(top.lastOrNull, this)) return KeyEventResult.ignored;
    if (escape) {
      if (event is! KeyDownEvent) return KeyEventResult.ignored;
      widget.onDismiss!();
      return KeyEventResult.handled;
    }
    return widget.menu
        ? _handleMenuKey(event.logicalKey)
        : KeyEventResult.ignored;
  }

  KeyEventResult _handleMenuKey(LogicalKeyboardKey key) {
    final inside = _commands.hasFocus
        ? FocusManager.instance.primaryFocus
        : null;
    final field = widget.field;
    if (field != null && inside == null) {
      if (!field.hasFocus || key != LogicalKeyboardKey.arrowDown) {
        return KeyEventResult.ignored;
      }
    }
    final typing =
        inside?.context?.findAncestorWidgetOfExactType<EditableText>() != null;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      // With nothing picked yet, Enter would send the message under the menu.
      return inside == null ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final (row, column) = switch (key) {
      LogicalKeyboardKey.arrowDown => (1, 0),
      LogicalKeyboardKey.arrowUp => (-1, 0),
      LogicalKeyboardKey.arrowRight when !typing => (0, rtl ? -1 : 1),
      LogicalKeyboardKey.arrowLeft when !typing => (0, rtl ? 1 : -1),
      _ => (0, 0),
    };
    final tab = key == LogicalKeyboardKey.tab;
    if (row == 0 && column == 0 && !tab) return KeyEventResult.ignored;

    final rows = _commandRows();
    if (rows.isEmpty) return KeyEventResult.handled;
    final backwards = tab
        ? HardwareKeyboard.instance.isShiftPressed
        : row < 0 || column < 0;
    final at = rows.indexWhere((nodes) => nodes.contains(inside));
    if (field != null && row < 0 && at == 0) {
      field.requestFocus();
      return KeyEventResult.handled;
    }
    // A long list builds only the rows near the screen, so its last row must
    // not wrap to whichever row happens to be built first.
    if (field != null && row > 0 && at == rows.length - 1) {
      return KeyEventResult.handled;
    }
    final FocusNode next;
    if (at < 0) {
      next = backwards ? rows.last.first : rows.first.first;
    } else if (tab) {
      final all = [for (final nodes in rows) ...nodes];
      next = all[(all.indexOf(inside!) + (backwards ? -1 : 1)) % all.length];
    } else if (row != 0) {
      final nodes = rows[(at + row) % rows.length];
      final x = inside!.rect.center.dx;
      next = nodes.reduce(
        (a, b) =>
            (b.rect.center.dx - x).abs() < (a.rect.center.dx - x).abs() ? b : a,
      );
    } else {
      final nodes = rows[at];
      next = nodes[(nodes.indexOf(inside!) + column) % nodes.length];
    }
    if (inside == null) _focusBefore = FocusManager.instance.primaryFocus;
    next.requestFocus();
    if (next.context case final target?) {
      Scrollable.ensureVisible(
        target,
        alignmentPolicy: backwards
            ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
            : ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    }
    return KeyEventResult.handled;
  }

  /// The commands as they are laid out: rows from the top, each in reading
  /// order. A row of reactions above the commands is one row.
  List<List<FocusNode>> _commandRows() {
    final nodes = [
      for (final node in _commands.traversalDescendants)
        if (node.context != null &&
            !node.rect.isEmpty &&
            // A node around the menu is not one of its commands.
            !node.descendants.any((child) => child.canRequestFocus))
          node,
    ]..sort((a, b) => a.rect.center.dy.compareTo(b.rect.center.dy));
    final rows = <List<FocusNode>>[];
    for (final node in nodes) {
      final last = rows.lastOrNull;
      if (last != null &&
          node.rect.center.dy < last.first.rect.bottom - 1 &&
          node.rect.left != last.first.rect.left) {
        last.add(node);
      } else {
        rows.add([node]);
      }
    }
    for (final row in rows) {
      row.sort((a, b) => a.rect.left.compareTo(b.rect.left));
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) => widget.menu
      ? FocusScope(
          node: _commands,
          includeSemantics: false,
          child: widget.child,
        )
      : widget.child;
}

/// The hand over something that can be clicked. A message lets its text be
/// selected, so the name of a file had the text cursor and a photo the arrow,
/// and only links showed that a click does something.
class TapCursor extends StatelessWidget {
  const TapCursor({super.key, this.enabled = true, required this.child});

  final bool enabled;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!isDesktopTargetPlatform()) return child;
    const hand = SystemMouseCursors.click;
    return MouseRegion(
      cursor: enabled ? hand : MouseCursor.defer,
      // Selectable text sets a cursor of its own and asks this one for it.
      child: DefaultSelectionStyle.merge(
        mouseCursor: enabled ? hand : null,
        child: child,
      ),
    );
  }
}

/// The text cursor over a paragraph that can be selected. [Text] brings its
/// own; a bare [RichText] showed the arrow, as if nothing could be marked.
class SelectableTextCursor extends StatelessWidget {
  const SelectableTextCursor({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!isDesktopTargetPlatform()) return child;
    return MouseRegion(
      cursor: SelectionContainer.maybeOf(context) == null
          ? MouseCursor.defer
          : DefaultSelectionStyle.of(context).mouseCursor ??
                SystemMouseCursors.text,
      child: child,
    );
  }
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
