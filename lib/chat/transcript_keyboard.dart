//
//  transcript_keyboard.dart
//
//  Messages by keyboard on a computer. The whole list is one Tab stop: the
//  arrows walk the messages, Enter opens the menu of the marked one, and Tab
//  goes through what can be opened inside it. A focus node per message would cost every
//  row something while scrolling, and make Tab a walk through the history.
//

import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../components/list_keyboard.dart';
import '../platform/adaptive_platform.dart';
import '../theme/app_theme.dart';
import 'message_parts.dart';

class TranscriptKeyboard extends StatefulWidget {
  const TranscriptKeyboard({
    super.key,
    required this.rows,
    required this.viewportKey,
    required this.scroll,
    required this.onScroll,
    required this.canPick,
    required this.onActivate,
    required this.onLeave,
    required this.contextOf,
    required this.child,
    this.topInset = 8,
  });

  /// The laid-out rows by message id, see `TranscriptEntryBoundary`.
  final Map<int, RenderBox> rows;
  final GlobalKey viewportKey;
  final ScrollController scroll;

  /// Scrolls by this many points, the way a mouse wheel does.
  final ValueChanged<double> onScroll;

  /// False for rows without a menu, such as "joined the group".
  final bool Function(int messageId) canPick;

  /// Enter on a message; the visible part of its row, in global coordinates.
  final void Function(int messageId, Rect row) onActivate;

  /// Escape: back to the message box.
  final VoidCallback onLeave;

  /// Where a message is built, or null when nothing in it can be opened now.
  final BuildContext? Function(int messageId) contextOf;

  /// What floats over the top of the list.
  final double topInset;
  final Widget child;

  @override
  State<TranscriptKeyboard> createState() => _TranscriptKeyboardState();
}

typedef _Row = ({int id, double top, double bottom});

class _TranscriptKeyboardState extends State<TranscriptKeyboard> {
  static const _bottomInset = 8.0;

  final _focus = FocusNode(debugLabel: 'Messages');
  late final _order = _TranscriptTraversalPolicy(_focus);
  int? _marked;
  bool _focused = false;

  /// The part of the marked message the keyboard is on, and its number.
  MessagePart? _part;
  int _partIndex = -1;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  RenderBox? get _viewport {
    final box = widget.viewportKey.currentContext?.findRenderObject();
    return box is RenderBox && box.attached && box.hasSize ? box : null;
  }

  Rect? _rectOf(int? id) {
    final viewport = _viewport;
    final box = widget.rows[id];
    if (viewport == null || box == null || !box.attached || !box.hasSize) {
      return null;
    }
    return box.localToGlobal(Offset.zero, ancestor: viewport) & box.size;
  }

  /// The whole interface can be scaled, so a size counts only after it.
  Rect _global(RenderBox viewport, Rect rect) =>
      MatrixUtils.transformRect(viewport.getTransformTo(null), rect);

  Rect? _markedRect() {
    final viewport = _viewport;
    final rect = _rectOf(_marked);
    return viewport == null || rect == null ? null : _global(viewport, rect);
  }

  List<_Row> _pickable() {
    final rows = <_Row>[];
    for (final id in widget.rows.keys) {
      final rect = _rectOf(id);
      if (rect == null || !widget.canPick(id)) continue;
      rows.add((id: id, top: rect.top, bottom: rect.bottom));
    }
    return rows..sort((a, b) => a.top.compareTo(b.top));
  }

  /// The newest message that can be seen.
  int? _newestInView() {
    final height = _viewport?.size.height;
    if (height == null) return null;
    int? id;
    for (final row in _pickable()) {
      if (row.top < height - _bottomInset && row.bottom > widget.topInset) {
        id = row.id;
      }
    }
    return id;
  }

  void _onFocusChange(bool focused) {
    // Tab came here, or a menu gave the keyboard back.
    final primary = focused && _focus.hasPrimaryFocus;
    if (primary) {
      final rect = _rectOf(_marked);
      final height = _viewport?.size.height ?? 0;
      if (rect == null || rect.bottom <= 0 || rect.top >= height) {
        _marked = _newestInView();
        _leavePart();
      }
    }
    if (_focused != primary) setState(() => _focused = primary);
  }

  void _leavePart() {
    _part = null;
    _partIndex = -1;
  }

  /// Goes to the next part of the marked message; false past either end.
  bool _stepPart(int direction) {
    final viewport = _viewport;
    final id = _marked;
    final row = id == null ? null : widget.contextOf(id);
    if (viewport == null || row == null) return false;
    final parts = messagePartsOf(row, viewport);
    final next = _partIndex + direction;
    // Backwards from the message itself is out of the list.
    if (next < -1 || next >= parts.length) {
      if (_part != null) setState(_leavePart);
      return false;
    }
    setState(() {
      _partIndex = next;
      _part = next < 0 ? null : parts[next];
    });
    final rects = _part?.rectsIn(viewport) ?? const [];
    if (rects.isNotEmpty) {
      final rect = rects.reduce((a, b) => a.expandToInclude(b));
      final over = rect.top - widget.topInset - 4;
      final under = rect.bottom - (viewport.size.height - _bottomInset - 4);
      if (over < 0 || under > 0) {
        widget.onScroll(over < 0 ? over : math.min(under, over));
      }
    }
    return true;
  }

  void _step(int direction) {
    if (_part != null) setState(_leavePart);
    final height = _viewport?.size.height;
    if (height == null || !widget.scroll.hasClients) return;
    final rows = _pickable();
    final index = rows.indexWhere((row) => row.id == _marked);
    if (index < 0) {
      setState(() => _marked = _newestInView());
      return;
    }
    final page = height - widget.topInset - _bottomInset;
    // A message longer than the window is read to its end first.
    final hidden = direction > 0
        ? rows[index].bottom - height
        : -rows[index].top;
    if (hidden > 1) {
      widget.onScroll(direction * math.min(hidden + _bottomInset, page * 0.8));
      return;
    }
    final next = index + direction;
    if (next < 0 || next >= rows.length) {
      // Older messages load as the list nears its end.
      widget.onScroll(direction * page * 0.5);
      return;
    }
    final row = rows[next];
    setState(() => _marked = row.id);
    final over = row.top - widget.topInset;
    final under = row.bottom - (height - _bottomInset);
    if (direction < 0 && over < 0) {
      // Of a long one, its end: that is where reading upwards arrives.
      widget.onScroll(math.max(over, math.min(under, 0)));
    } else if (direction > 0 && under > 0) {
      widget.onScroll(math.min(under, math.max(over, 0)));
    }
  }

  void _page(int direction) {
    final height = _viewport?.size.height;
    if (height == null || !widget.scroll.hasClients) return;
    if (_part != null) setState(_leavePart);
    widget.onScroll(direction * height * 0.85);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_focused) return;
      final rect = _rectOf(_marked);
      if (rect != null && rect.bottom > 0 && rect.top < height) return;
      setState(() => _marked = _newestInView());
    });
  }

  void _activate({bool menu = false}) {
    if (_part case final part? when !menu) {
      part.open?.call();
      return;
    }
    final rect = _markedRect();
    final viewport = _viewport;
    final id = _marked;
    if (rect == null || viewport == null || id == null) return;
    final view = _global(viewport, Offset.zero & viewport.size);
    if (!rect.overlaps(view)) return;
    widget.onActivate(id, rect.intersect(view));
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    // Keys meant for a button or a text selection inside a message pass by.
    if (event is KeyUpEvent || !_focus.hasPrimaryFocus) {
      return KeyEventResult.ignored;
    }
    if (isContextMenuKey(event)) {
      if (event is KeyDownEvent) _activate(menu: true);
      return KeyEventResult.handled;
    }
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isMetaPressed ||
        keyboard.isControlPressed ||
        keyboard.isAltPressed) {
      return KeyEventResult.ignored;
    }
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowUp:
        _step(-1);
      case LogicalKeyboardKey.arrowDown:
        _step(1);
      case LogicalKeyboardKey.pageUp:
        _page(-1);
      case LogicalKeyboardKey.pageDown:
        _page(1);
      case LogicalKeyboardKey.enter ||
          LogicalKeyboardKey.numpadEnter ||
          LogicalKeyboardKey.space:
        if (event is KeyDownEvent) _activate();
      case LogicalKeyboardKey.tab:
        // Past the last part Tab goes on to the message box.
        return _stepPart(keyboard.isShiftPressed ? -1 : 1)
            ? KeyEventResult.handled
            : KeyEventResult.ignored;
      case LogicalKeyboardKey.arrowLeft || LogicalKeyboardKey.arrowRight:
        final adjust = _part?.adjust;
        if (adjust == null) return KeyEventResult.ignored;
        adjust(event.logicalKey == LogicalKeyboardKey.arrowRight ? 1 : -1);
      case LogicalKeyboardKey.escape:
        if (_part != null) {
          setState(_leavePart);
        } else {
          widget.onLeave();
        }
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    if (!isDesktopTargetPlatform()) return widget.child;
    return FocusTraversalGroup(
      policy: _order,
      child: Focus(
        focusNode: _focus,
        includeSemantics: false,
        onFocusChange: _onFocusChange,
        onKeyEvent: _onKey,
        child: Stack(
          fit: StackFit.expand,
          children: [
            widget.child,
            if (_focused && _marked != null)
              IgnorePointer(
                child: RepaintBoundary(
                  child: CustomPaint(
                    key: const ValueKey('transcript-keyboard-mark'),
                    painter: KeyboardMarkPainter(
                      rect: () => _rectOf(_marked),
                      part: () {
                        final viewport = _viewport;
                        return viewport == null
                            ? const []
                            : _part?.rectsIn(viewport) ?? const [];
                      },
                      color: context.colors.linkBlue,
                      repaint: widget.scroll,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The list is one stop: Tab inside a message is [_TranscriptKeyboardState]'s
/// own doing. Without this Tab went to a button far above the window and
/// dragged the list there.
class _TranscriptTraversalPolicy extends ReadingOrderTraversalPolicy {
  _TranscriptTraversalPolicy(this.list);

  final FocusNode list;

  @override
  Iterable<FocusNode> sortDescendants(
    Iterable<FocusNode> descendants,
    FocusNode currentNode,
  ) => [
    if (descendants.contains(list)) list,
    // Clicked with the mouse, a button or a text has the keyboard as well.
    if (currentNode != list && descendants.contains(currentNode)) currentNode,
  ];
}
