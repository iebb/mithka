//
//  bot_button_pending.dart
//
//  A message keyboard button that shows it is waiting for the bot.
//
//  `getCallbackQueryAnswer` is a server round trip: on a slow mobile network
//  a tap can take a second or two to answer, and a button that looks exactly
//  the same before and after the tap reads as "nothing happened" — readers tap
//  it again, sending the same callback twice. The pending rail fills that gap
//  without changing the button's layout, so the keyboard never reflows.
//

import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';

/// How long the pending rail stays up even when the answer beats it.
///
/// A cached bot answer can return in a few milliseconds; without a floor the
/// rail would flash for one frame, which looks like a glitch rather than an
/// acknowledgement.
const Duration botButtonPendingMinimum = Duration(milliseconds: 420);

/// A message button whose tap may wait on the bot.
///
/// Only a callback button waits — a URL, a copy-text button or a reply-keyboard
/// entry answers locally, and [awaitsAnswer] keeps the rail off those.
class BotAnswerPendingButton extends StatefulWidget {
  const BotAnswerPendingButton({
    super.key,
    required this.child,
    required this.onTap,
    required this.background,
    required this.foreground,
    required this.border,
    required this.borderRadius,
    required this.height,
    this.width,
    this.awaitsAnswer = false,
    this.stadium = false,
  });

  final Widget child;
  final Future<void> Function()? onTap;
  final Color background;
  final Color foreground;
  final Color border;

  /// Corner radius for a keyboard cell; ignored when [stadium] is set.
  final double borderRadius;
  final double height;
  final double? width;

  /// Whether this tap waits for a server answer.
  final bool awaitsAnswer;

  /// Rich-message button rows use stadium pills instead of rounded cells.
  final bool stadium;

  @override
  State<BotAnswerPendingButton> createState() => _BotAnswerPendingButtonState();
}

class _BotAnswerPendingButtonState extends State<BotAnswerPendingButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _rail;
  bool _pending = false;

  @override
  void initState() {
    super.initState();
    _rail = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1150),
    );
  }

  @override
  void dispose() {
    _rail.dispose();
    super.dispose();
  }

  Future<void> _press() async {
    final onTap = widget.onTap;
    if (onTap == null) return;
    // A second tap while the first answer is still travelling would send the
    // same callback again; the button is inert until it answers.
    if (_pending) return;
    if (!widget.awaitsAnswer) {
      await onTap();
      return;
    }
    setState(() => _pending = true);
    unawaited(_rail.repeat());
    final startedAt = clock.now();
    try {
      await onTap();
    } finally {
      final elapsed = clock.now().difference(startedAt);
      final remaining = botButtonPendingMinimum - elapsed;
      if (remaining > Duration.zero) await Future<void>.delayed(remaining);
      if (mounted) {
        _rail.stop();
        _rail.value = 0;
        setState(() => _pending = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final shape = widget.stadium
        ? const StadiumBorder()
        : RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(widget.borderRadius),
            side: BorderSide(color: widget.border, width: 0.5),
          );
    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: Material(
        color: widget.background,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          customBorder: shape,
          onTap: widget.onTap == null ? null : () => unawaited(_press()),
          child: Stack(
            alignment: Alignment.center,
            children: [
              AnimatedOpacity(
                opacity: _pending ? 0.45 : 1,
                duration: const Duration(milliseconds: 140),
                curve: Curves.easeOut,
                child: widget.child,
              ),
              if (_pending)
                Positioned(
                  left: 9,
                  right: 9,
                  bottom: 3,
                  height: 2,
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: _PendingRailPainter(
                        progress: _rail,
                        color: widget.foreground,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A hairline rail with a soft comet running along it, left to right.
class _PendingRailPainter extends CustomPainter {
  _PendingRailPainter({required this.progress, required this.color})
    : super(repaint: progress);

  final Animation<double> progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = Radius.circular(size.height);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, radius),
      Paint()..color = color.withValues(alpha: 0.14),
    );
    final segment = math.max(size.width * 0.32, 12.0);
    final travel = math.max(size.width - segment, 0.0);
    final t = Curves.easeInOutCubic.transform(progress.value);
    final left = travel * t;
    final rect = Rect.fromLTWH(left, 0, segment, size.height);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, radius),
      Paint()
        ..shader = LinearGradient(
          colors: [
            color.withValues(alpha: 0),
            color.withValues(alpha: 0.62),
            color.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromLTWH(left, 0, segment, size.height)),
    );
  }

  @override
  bool shouldRepaint(covariant _PendingRailPainter oldDelegate) =>
      oldDelegate.color != color;
}
