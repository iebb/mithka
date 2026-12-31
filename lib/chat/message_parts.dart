//
//  message_parts.dart
//
//  What can be opened inside a message: photos, files, links, votes, the reply
//  quote. Looked up in the one message the keyboard stands on, and only when a
//  key asks for it, so a row costs nothing extra while the list scrolls.
//

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../components/app_interactive_surface.dart';
import '../components/ui_components.dart';

/// What the tap area right under this is to the keyboard.
class MessagePartHint extends StatelessWidget {
  /// Not a part: the bubble itself, whose tap only shows the time.
  const MessagePartHint.none({super.key, required this.child}) : last = false;

  /// After everything else: the avatar.
  const MessagePartHint.last({super.key, required this.child}) : last = true;

  final bool last;
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

class MessagePart {
  const MessagePart._(
    this._box, {
    this.range,
    this.open,
    this.adjust,
    this.last = false,
  });

  final RenderBox _box;

  /// The letters of a link, when only they are the part.
  final TextSelection? range;
  final VoidCallback? open;

  /// A position bar has nothing to open; left and right move it.
  final ValueChanged<int>? adjust;
  final bool last;

  /// Where it is now, in the coordinates of [ancestor]. Empty once it is gone.
  List<Rect> rectsIn(RenderBox ancestor) {
    final box = _box;
    if (!box.attached || !box.hasSize || !ancestor.attached) return const [];
    final transform = box.getTransformTo(ancestor);
    final range = this.range;
    return [
      if (range == null || box is! RenderParagraph)
        MatrixUtils.transformRect(transform, Offset.zero & box.size)
      else
        for (final line in box.getBoxesForSelection(range))
          MatrixUtils.transformRect(transform, line.toRect()),
    ];
  }
}

/// The parts of the message built at [context], in reading order.
List<MessagePart> messagePartsOf(BuildContext context, RenderBox viewport) {
  final row = context.findRenderObject();
  if (row is! RenderBox || !row.attached || !row.hasSize) return const [];
  final bounds = MatrixUtils.transformRect(
    row.getTransformTo(viewport),
    Offset.zero & row.size,
  ).inflate(1);
  final found = <({MessagePart part, Rect rect})>[];

  void add(MessagePart part) {
    final rects = part.rectsIn(viewport);
    if (rects.isEmpty) return;
    final rect = rects.reduce((a, b) => a.expandToInclude(b));
    // A slide that is swiped away, or a part folded up to nothing.
    if (rect.shortestSide < 4 || !bounds.contains(rect.center)) return;
    // Of two areas in the same place the inner one gets the click.
    found
      ..removeWhere(
        (other) =>
            (other.rect.topLeft - rect.topLeft).distance < 3 &&
            (other.rect.bottomRight - rect.bottomRight).distance < 3,
      )
      ..add((part: part, rect: rect));
  }

  void visit(Element element, MessagePartHint? hint) {
    final widget = element.widget;
    switch (widget) {
      case MessagePartHint():
        element.visitChildren((child) => visit(child, widget));
        return;
      case Offstage(offstage: true) ||
          IgnorePointer(ignoring: true) ||
          AbsorbPointer(absorbing: true):
        return;
      case AppValueScrubber(:final onChanged):
        final box = element.findRenderObject();
        if (onChanged != null && box is RenderBox) {
          add(MessagePart._(box, adjust: widget.adjust));
        }
        return;
      case AppInteractiveSurface(:final onTap, :final enabled):
        final box = element.findRenderObject();
        if (onTap != null && enabled && box is RenderBox) {
          add(MessagePart._(box, open: onTap));
        }
      case GestureDetector(:final onTap, :final excludeFromSemantics):
        final box = element.findRenderObject();
        final counts = hint == null || hint.last;
        if (onTap != null &&
            counts &&
            !excludeFromSemantics &&
            box is RenderBox) {
          add(MessagePart._(box, open: onTap, last: hint?.last ?? false));
        }
        // The hint was for this one, not for what it holds.
        element.visitChildren((child) => visit(child, null));
        return;
      case RichText():
        final box = element.renderObject;
        if (box is RenderParagraph) {
          for (final link in _linksOf(box.text)) {
            add(MessagePart._(box, range: link.range, open: link.open));
          }
        }
    }
    element.visitChildren((child) => visit(child, hint));
  }

  (context as Element).visitChildren((child) => visit(child, null));
  found.sort((a, b) {
    if (a.part.last != b.part.last) return a.part.last ? 1 : -1;
    final down = a.rect.top - b.rect.top;
    return down.abs() > 8
        ? down.sign.toInt()
        : a.rect.left.compareTo(b.rect.left);
  });
  return [for (final entry in found) entry.part];
}

List<({TextSelection range, VoidCallback open})> _linksOf(InlineSpan text) {
  final links = <({TextSelection range, VoidCallback open})>[];
  var offset = 0;
  text.visitChildren((span) {
    if (span is PlaceholderSpan) {
      offset++;
      return true;
    }
    if (span is! TextSpan) return true;
    final length = span.text?.length ?? 0;
    final recognizer = span.recognizer;
    if (length > 0 && recognizer is TapGestureRecognizer) {
      if (recognizer.onTap case final open?) {
        final before = links.lastOrNull;
        // A link with a bold word in it is still one link.
        final joined = before != null && before.range.end == offset;
        if (joined) links.removeLast();
        links.add((
          range: TextSelection(
            baseOffset: joined ? before.range.start : offset,
            extentOffset: offset + length,
          ),
          open: joined ? before.open : open,
        ));
      }
    }
    offset += length;
    return true;
  });
  return links;
}
