//
//  reply_quote_rule.dart
//
//  The 3dp rule on a reply quote's leading edge.
//
//  A sender whose accent carries a SECOND colour (a collectible / premium
//  accent) must not get a gradient wash or a gradient name — the reference
//  client (exteraGram's ReplyMessageLine, draw_reply_line_pattern) keeps the
//  rule a flat colour and puts the extra colours into the rule itself as a
//  repeating stripe pattern:
//
//    * 6.33dp of the first colour,
//    * 6.33dp of each extra colour,
//    * the remainder of the tile is the first colour again,
//    * tile = 6.33 + 6.33 * (colours - 1) + 3 + 3.33 dp,
//    * the whole tile is sheared 45 and scrolled upward at ~30dp/s.
//
//  One colour stays a plain rule, so nothing changes for the built-in
//  accents 0-6.
//

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

class ReplyQuoteRule extends StatefulWidget {
  const ReplyQuoteRule({
    super.key,
    required this.colors,
    this.width = 3,
    this.loading = false,
    this.reversed = false,
  });

  /// The quoted author's accent palette: one colour, or two/three for a
  /// collectible accent.
  final List<Color> colors;
  final double width;

  /// Whether to march the pattern. The reference only advances the offset
  /// while the message is still being sent — at rest the stripes stand
  /// still, so a chat full of collectible accents is not a screen of
  /// perpetual motion.
  final bool loading;

  /// Outgoing rules start a little further down the tile, as in the
  /// reference (its `reversedOut ? 100 : 0` offset).
  final bool reversed;

  @override
  State<ReplyQuoteRule> createState() => _ReplyQuoteRuleState();
}

class _ReplyQuoteRuleState extends State<ReplyQuoteRule>
    with SingleTickerProviderStateMixin {
  AnimationController? _scroll;

  bool get _striped => widget.colors.length > 1;

  @override
  void initState() {
    super.initState();
    if (_scrolling) _armScroll();
  }

  bool get _scrolling => _striped && widget.loading;

  void _armScroll() {
    // 30dp/s, like the reference: one tile every ~422ms (2 colours) or ~633ms.
    final period = ReplyQuoteRulePainter.periodFor(widget.colors.length);
    _scroll = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: (period / 30 * 1000).round()),
    )..repeat();
  }

  @override
  void didUpdateWidget(covariant ReplyQuoteRule oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_scrolling && _scroll == null) {
      _armScroll();
    } else if (!_scrolling && _scroll != null) {
      _scroll!.dispose();
      _scroll = null;
    }
  }

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_striped) return ColoredBox(color: widget.colors.first);
    final scroll = _scroll;
    final baseDp = widget.reversed ? ReplyQuoteRulePainter.reversedOffset : 0.0;
    if (scroll == null) {
      return CustomPaint(
        painter: ReplyQuoteRulePainter(
          colors: widget.colors,
          scroll: 0,
          baseDp: baseDp,
        ),
        child: const SizedBox.expand(),
      );
    }
    return AnimatedBuilder(
      animation: scroll,
      builder: (context, _) => CustomPaint(
        painter: ReplyQuoteRulePainter(
          colors: widget.colors,
          scroll: scroll.value,
          baseDp: baseDp,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class ReplyQuoteRulePainter extends CustomPainter {
  ReplyQuoteRulePainter({
    required this.colors,
    required this.scroll,
    this.baseDp = 0,
  });

  final List<Color> colors;

  /// 0..1 of one tile: the pattern marches upward by a full period per cycle.
  final double scroll;

  /// A fixed vertical offset, in dp, that does not depend on the tile height.
  final double baseDp;

  /// `reversedOut ? 100 : 0` in the reference, i.e. 3dp of its 30dp/s scale.
  static const double reversedOffset = 3;

  static const double barHeight = 6.33;
  static const double _tail = 3.33;
  static const double _mid = 3;

  /// The tile height for [count] colours.
  static double periodFor(int count) {
    if (count <= 1) return barHeight;
    final extra = count >= 3 ? barHeight : 0;
    return barHeight + extra + _mid + _tail;
  }

  /// The stripes of one tile, top to bottom: (height, colour).
  static List<(double, Color)> bands(List<Color> colors) {
    if (colors.length <= 1) return [(periodFor(1), colors.first)];
    final period = periodFor(colors.length);
    final gap = period - barHeight * (colors.length - 1);
    return [
      (gap, colors.first),
      for (final color in colors.skip(1)) (barHeight, color),
    ];
  }

  @override
  void paint(Canvas canvas, Size size) {
    final period = periodFor(colors.length);
    final tile = bands(colors);
    final paint = Paint()..isAntiAlias = true;

    canvas.save();
    canvas.clipRect(Offset.zero & size);
    // The reference skews the tile 45 (column x reads y + x); on a 3dp rule
    // that shear is what makes the stripes read as moving diagonals.
    canvas.transform((Matrix4.skewY(1)).storage);
    final shift = -(scroll * period) - baseDp;
    for (var top = shift - period; top < size.height + period; top += period) {
      var y = top;
      for (final (height, color) in tile) {
        paint.color = color;
        canvas.drawRect(Rect.fromLTWH(0, y, size.width, height + 0.5), paint);
        y += height;
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant ReplyQuoteRulePainter oldDelegate) =>
      oldDelegate.scroll != scroll ||
      oldDelegate.baseDp != baseDp ||
      !listEquals(oldDelegate.colors, colors);
}
