//
//  list_keyboard.dart
//
//  A long list by keyboard on a computer. The whole list is one Tab stop: the
//  arrows walk its rows and Enter opens the marked one. A focus node per row
//  would make Tab a walk through hundreds of chats before it reached the
//  message box.
//

import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../platform/adaptive_platform.dart';
import '../theme/app_theme.dart';
import 'app_interactive_surface.dart';
import 'desktop_row_actions.dart';

/// Marks a row of a [ListKeyboard] and says what the keyboard can do with it.
///
/// Without [onOpen] the row does what a click on the surface in it does, and
/// without [onMenu] what a right-click does.
class ListKeyboardRow extends StatelessWidget {
  const ListKeyboardRow({
    super.key,
    required this.id,
    this.onOpen,
    this.onMenu,
    this.selected = false,
    required this.child,
  });

  final Object id;
  final VoidCallback? onOpen;

  /// Opens the row's menu at a place in global coordinates.
  final ValueChanged<Offset>? onMenu;

  /// Where the keyboard starts when it comes to the list.
  final bool selected;
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// Whether [event] asks for a menu: the menu key, Shift F10, or Control Return
/// as macOS has it.
bool isContextMenuKey(KeyEvent event) {
  final keyboard = HardwareKeyboard.instance;
  return switch (event.logicalKey) {
    LogicalKeyboardKey.contextMenu => true,
    LogicalKeyboardKey.f10 => keyboard.isShiftPressed,
    LogicalKeyboardKey.enter ||
    LogicalKeyboardKey.numpadEnter => keyboard.isControlPressed,
    _ => false,
  };
}

class ListKeyboard extends StatefulWidget {
  const ListKeyboard({super.key, this.scroll, this.field, required this.child});

  /// Null when the list has no controller of its own; the scroll view in
  /// [child] is found then.
  final ScrollController? scroll;

  /// The search field that filters the list: Down steps from it to the first
  /// row, and Up from there goes back.
  final FocusNode? field;

  /// The scroll view with [ListKeyboardRow]s in it.
  final Widget child;

  @override
  State<ListKeyboard> createState() => _ListKeyboardState();
}

typedef _Row = ({
  ListKeyboardRow row,
  Element element,
  RenderBox box,
  Rect rect,
});

class _ListKeyboardState extends State<ListKeyboard> {
  final _focus = FocusNode(debugLabel: 'List');
  final _viewportKey = GlobalKey();
  late final _order = _ListTraversalPolicy(_focus, _markedRect);
  Object? _marked;
  RenderBox? _markedBox;
  bool _focused = false;

  /// Counts scrolling, for the ring to follow.
  final _moved = ValueNotifier(0);

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addEarlyKeyEventHandler(_onFieldKey);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_onFieldKey);
    _moved.dispose();
    _focus.dispose();
    super.dispose();
  }

  RenderBox? get _viewport {
    final box = _viewportKey.currentContext?.findRenderObject();
    return box is RenderBox && box.attached && box.hasSize ? box : null;
  }

  Rect? _rectOf(RenderBox? box) {
    final viewport = _viewport;
    if (viewport == null || box == null || !box.attached || !box.hasSize) {
      return null;
    }
    return MatrixUtils.transformRect(
      box.getTransformTo(viewport),
      Offset.zero & box.size,
    );
  }

  Rect? _markedRect() {
    final viewport = _viewport;
    final rect = _rectOf(_markedBox);
    if (viewport == null || rect == null) return null;
    return MatrixUtils.transformRect(viewport.getTransformTo(null), rect);
  }

  /// The rows that are built, from the top.
  List<_Row> _rows() {
    final rows = <_Row>[];
    void visit(Element element) {
      if (element.widget case final ListKeyboardRow row) {
        final box = element.findRenderObject();
        if (box is RenderBox) {
          final rect = _rectOf(box);
          if (rect != null && rect.height > 0) {
            rows.add((row: row, element: element, box: box, rect: rect));
          }
        }
        return;
      }
      element.visitChildren(visit);
    }

    (_viewportKey.currentContext as Element?)?.visitChildren(visit);
    return rows..sort((a, b) => a.rect.top.compareTo(b.rect.top));
  }

  void _mark(_Row? row) => setState(() {
    _marked = row?.row.id;
    _markedBox = row?.box;
  });

  bool _inView(Rect rect) =>
      rect.bottom > 1 && rect.top < (_viewport?.size.height ?? 0) - 1;

  void _onFocusChange(bool focused) {
    final primary = focused && _focus.hasPrimaryFocus;
    if (primary) {
      final rows = _rows().where((row) => _inView(row.rect)).toList();
      final kept = rows.where((row) => row.row.id == _marked).firstOrNull;
      // The open chat first; the list is entered to go to another one.
      final start =
          rows.where((row) => row.row.selected).firstOrNull ??
          (_position?.axisDirection == AxisDirection.up
              ? rows.lastOrNull
              : rows.where((row) => row.rect.top >= -1).firstOrNull) ??
          rows.firstOrNull;
      _marked = (kept ?? start)?.row.id;
      _markedBox = (kept ?? start)?.box;
    }
    if (_focused != primary) setState(() => _focused = primary);
  }

  ScrollPosition? get _position {
    final scroll = widget.scroll;
    if (scroll != null) return scroll.hasClients ? scroll.position : null;
    ScrollPosition? found;
    void visit(Element element) {
      if (found != null) return;
      if (element case StatefulElement(
        :final ScrollableState state,
      ) when state.position.axis == Axis.vertical) {
        found = state.position;
        return;
      }
      element.visitChildren(visit);
    }

    (_viewportKey.currentContext as Element?)?.visitChildren(visit);
    return found;
  }

  void _scrollBy(double delta) {
    final position = _position;
    if (position == null || delta == 0) return;
    // A list that grows from the bottom counts upwards.
    if (position.axisDirection == AxisDirection.up) delta = -delta;
    position.jumpTo(
      (position.pixels + delta).clamp(
        position.minScrollExtent,
        math.max(position.minScrollExtent, position.maxScrollExtent),
      ),
    );
  }

  void _show(Rect rect) {
    final height = _viewport?.size.height ?? 0;
    if (rect.top < 0) {
      _scrollBy(rect.top);
    } else if (rect.bottom > height) {
      _scrollBy(rect.bottom - height);
    }
  }

  void _step(int direction) {
    final rows = _rows();
    if (rows.isEmpty) return;
    final index = rows.indexWhere((row) => row.row.id == _marked);
    if (index < 0) {
      _mark(rows.where((row) => _inView(row.rect)).firstOrNull);
      return;
    }
    if (index == 0 && direction < 0 && widget.field?.context != null) {
      widget.field!.requestFocus();
      return;
    }
    final next = (index + direction).clamp(0, rows.length - 1);
    _mark(rows[next]);
    // At the very top the search row or the archive above comes along.
    if (next == index && direction < 0) {
      _scrollBy(-rows[next].rect.height);
    } else {
      _show(rows[next].rect);
    }
  }

  void _page(double delta, {required bool toEnd}) {
    _scrollBy(delta);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_focused) return;
      final rows = _rows().where((row) => _inView(row.rect)).toList();
      if (rows.isEmpty) return;
      final row = toEnd ? rows.last : rows.first;
      _mark(row);
      _show(row.rect);
    });
  }

  /// Down in the search field, before the text gets it.
  KeyEventResult _onFieldKey(KeyEvent event) {
    final field = widget.field;
    if (field == null ||
        !field.hasPrimaryFocus ||
        event is KeyUpEvent ||
        event.logicalKey != LogicalKeyboardKey.arrowDown ||
        HardwareKeyboard.instance.logicalKeysPressed.any(_modifiers.contains)) {
      return KeyEventResult.ignored;
    }
    // While a word is being composed the arrows choose among its candidates.
    final composing = field.context
        ?.findAncestorStateOfType<EditableTextState>()
        ?.textEditingValue
        .composing;
    if (composing != null && composing.isValid && !composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    if (_rows().isEmpty) return KeyEventResult.ignored;
    _marked = null;
    _focus.requestFocus();
    return KeyEventResult.handled;
  }

  static final _modifiers = {
    LogicalKeyboardKey.shiftLeft,
    LogicalKeyboardKey.shiftRight,
    LogicalKeyboardKey.controlLeft,
    LogicalKeyboardKey.controlRight,
    LogicalKeyboardKey.altLeft,
    LogicalKeyboardKey.altRight,
    LogicalKeyboardKey.metaLeft,
    LogicalKeyboardKey.metaRight,
  };

  /// The first [T] inside [row], which is the widget that makes it a row.
  static T? _inside<T extends Widget>(Element row, bool Function(T) test) {
    T? found;
    void visit(Element element) {
      if (found != null) return;
      if (element.widget case final T widget when test(widget)) {
        found = widget;
        return;
      }
      element.visitChildren(visit);
    }

    row.visitChildren(visit);
    return found;
  }

  static AppInteractiveSurface? _surface(_Row row) =>
      _inside<AppInteractiveSurface>(row.element, (surface) => surface.enabled);

  static VoidCallback? _openerOf(_Row row) =>
      row.row.onOpen ?? _surface(row)?.onTap;

  ValueChanged<Offset>? _menuOf(_Row row) {
    if (row.row.onMenu case final menu?) return menu;
    final region = _inside<DesktopRowActionRegion>(
      row.element,
      (region) => region.actions.isNotEmpty,
    );
    if (region != null) {
      return (at) => showDesktopRowActionMenu(
        context,
        globalPosition: at,
        actions: region.actions,
      );
    }
    final surface = _surface(row);
    final menu = surface?.onSecondaryTap ?? surface?.onLongPress;
    return menu == null ? null : (_) => menu();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || !_focus.hasPrimaryFocus) {
      return KeyEventResult.ignored;
    }
    final row = _rows().where((row) => row.row.id == _marked).firstOrNull;
    if (isContextMenuKey(event)) {
      final viewport = _viewport;
      final menu = row == null ? null : _menuOf(row);
      if (row == null || viewport == null || menu == null) {
        return KeyEventResult.ignored;
      }
      if (event is KeyDownEvent) {
        menu(viewport.localToGlobal(row.rect.center));
      }
      return KeyEventResult.handled;
    }
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isMetaPressed ||
        keyboard.isControlPressed ||
        keyboard.isAltPressed) {
      return KeyEventResult.ignored;
    }
    final height = _viewport?.size.height ?? 0;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowUp:
        _step(-1);
      case LogicalKeyboardKey.arrowDown:
        _step(1);
      case LogicalKeyboardKey.pageUp:
        _page(-height * 0.85, toEnd: false);
      case LogicalKeyboardKey.pageDown:
        _page(height * 0.85, toEnd: true);
      case LogicalKeyboardKey.home:
        _page(double.negativeInfinity, toEnd: false);
      case LogicalKeyboardKey.end:
        _page(double.infinity, toEnd: true);
      case LogicalKeyboardKey.enter ||
          LogicalKeyboardKey.numpadEnter ||
          LogicalKeyboardKey.space:
        if (event is KeyDownEvent && row != null) _openerOf(row)?.call();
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
          // A list in a sheet is only as tall as its rows.
          fit: StackFit.passthrough,
          children: [
            NotificationListener<ScrollUpdateNotification>(
              onNotification: (_) {
                if (_focused) _moved.value++;
                return false;
              },
              child: KeyedSubtree(key: _viewportKey, child: widget.child),
            ),
            if (_focused && _marked != null)
              Positioned.fill(
                child: IgnorePointer(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      key: const ValueKey('list-keyboard-mark'),
                      painter: KeyboardMarkPainter(
                        rect: () => _rectOf(_markedBox),
                        color: context.colors.linkBlue,
                        repaint: _moved,
                      ),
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

/// The ring around the row the keyboard is on. Rows move without a rebuild, so
/// the place is read while painting.
class KeyboardMarkPainter extends CustomPainter {
  KeyboardMarkPainter({
    required this.rect,
    this.part,
    required this.color,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final Rect? Function() rect;

  /// Something inside the row, which then has the ring instead.
  final List<Rect> Function()? part;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final row = rect();
    if (row == null) return;
    canvas.clipRect(Offset.zero & size);
    final shape = RRect.fromRectAndRadius(
      // Rows on a card end where the card does.
      Rect.fromLTRB(
        math.max(5, row.left),
        row.top - 1,
        math.min(size.width - 5, row.right),
        row.bottom + 1,
      ),
      const Radius.circular(AppRadius.control),
    );
    final parts = part?.call() ?? const <Rect>[];
    canvas.drawRRect(
      shape,
      Paint()..color = color.withValues(alpha: parts.isEmpty ? 0.10 : 0.06),
    );
    if (parts.isEmpty) {
      canvas.drawRRect(
        shape,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = color,
      );
      return;
    }
    for (final rect in parts) {
      final ring = RRect.fromRectAndRadius(
        rect.inflate(3),
        const Radius.circular(AppRadius.sm),
      );
      // White under it: a bubble can have the very colour of the ring.
      for (final (width, ink) in [
        (4.0, const Color(0xFFFFFFFF)),
        (2.0, color),
      ]) {
        canvas.drawRRect(
          ring,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = width
            ..color = ink,
        );
      }
    }
  }

  @override
  bool shouldRepaint(KeyboardMarkPainter oldDelegate) => true;
}

/// What stands above the rows, then the list as one stop, then the buttons
/// inside the marked row, then out.
class _ListTraversalPolicy extends ReadingOrderTraversalPolicy {
  _ListTraversalPolicy(this.list, this.markedRect);

  final FocusNode list;
  final Rect? Function() markedRect;

  @override
  Iterable<FocusNode> sortDescendants(
    Iterable<FocusNode> descendants,
    FocusNode currentNode,
  ) {
    final marked = markedRect();
    bool inRow(FocusNode node) =>
        node.context?.findAncestorWidgetOfExactType<ListKeyboardRow>() != null;
    // The row itself is what the list stands for already.
    bool isButton(Rect rect) =>
        marked != null &&
        marked.contains(rect.center) &&
        rect.width * rect.height < marked.width * marked.height * 0.5;
    final above = <FocusNode>[];
    final inside = <FocusNode>[];
    for (final node in descendants) {
      if (node == list) continue;
      if (!inRow(node)) {
        above.add(node);
      } else if (node == currentNode || isButton(node.rect)) {
        inside.add(node);
      }
    }
    return [
      ...super.sortDescendants(above, currentNode),
      if (descendants.contains(list)) list,
      ...super.sortDescendants(inside, currentNode),
    ];
  }
}
