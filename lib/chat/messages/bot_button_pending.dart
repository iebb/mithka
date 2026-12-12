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

import '../../components/app_interactive_surface.dart';

/// How long the pending rail stays up even when the answer beats it.
///
/// A cached bot answer can return in a few milliseconds; without a floor the
/// rail would flash for one frame, which looks like a glitch rather than an
/// acknowledgement.
const Duration botButtonPendingMinimum = Duration(milliseconds: 420);

/// How long the rail keeps waiting for the bot's edit after the answer landed.
///
/// A bot commonly answers the callback first and edits the message a beat
/// later. Dropping the indicator on the answer painted the idle button in
/// between, so the reader saw the old state flash back before the new one
/// arrived. The rail now stays up until the edited content is actually
/// mounted; this ceiling covers a bot that only answers (a toast, an alert)
/// and never edits anything.
const Duration botButtonPendingSettleLimit = Duration(milliseconds: 2500);

/// The rail's fade into the new state once the edit has landed.
const Duration botButtonPendingFade = Duration(milliseconds: 180);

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
    this.editToken = 0,
    this.keyboardToken = 0,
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

  /// The message's body revision ([ChatMessage.contentFlashToken]).
  final int editToken;

  /// The message's keyboard revision ([ChatMessage.keyboardRevision]).
  ///
  /// Together they tell the button that the bot's new content has been
  /// mounted, which is the moment its waiting state may hand over to it.
  final int keyboardToken;

  @override
  State<BotAnswerPendingButton> createState() => _BotAnswerPendingButtonState();
}

class _BotAnswerPendingButtonState extends State<BotAnswerPendingButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _rail;
  bool _pending = false;

  /// The answer is back; the rail stays up until the edit lands.
  bool _settling = false;
  bool _fading = false;
  int _pressEditToken = 0;
  int _pressKeyboardToken = 0;
  Timer? _settleTimer;
  Timer? _fadeTimer;

  @override
  void initState() {
    super.initState();
    _rail = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1150),
    );
  }

  @override
  void didUpdateWidget(covariant BotAnswerPendingButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_settling || _fading) return;
    // The edited body or keyboard is mounted in this very frame: hand the
    // waiting state straight over to it, with no idle frame in between.
    if (widget.editToken != _pressEditToken ||
        widget.keyboardToken != _pressKeyboardToken) {
      _finish();
    }
  }

  @override
  void dispose() {
    _settleTimer?.cancel();
    _fadeTimer?.cancel();
    _rail.dispose();
    super.dispose();
  }

  /// Fades the rail out and brings the label back to full strength.
  void _finish() {
    if (!_pending || _fading) return;
    _settleTimer?.cancel();
    _settleTimer = null;
    setState(() => _fading = true);
    _fadeTimer = Timer(botButtonPendingFade, () {
      if (!mounted) return;
      _rail.stop();
      _rail.value = 0;
      setState(() {
        _pending = false;
        _settling = false;
        _fading = false;
      });
    });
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
    _pressEditToken = widget.editToken;
    _pressKeyboardToken = widget.keyboardToken;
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
        _settling = true;
        if (widget.editToken != _pressEditToken ||
            widget.keyboardToken != _pressKeyboardToken) {
          // The edit beat the answer (or the minimum beat): it is already on
          // screen, so hand over now.
          _finish();
        } else {
          _settleTimer = Timer(botButtonPendingSettleLimit, _finish);
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final radius = widget.stadium
        ? BorderRadius.circular(widget.height / 2)
        : BorderRadius.circular(widget.borderRadius);
    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: AppInteractiveSurface(
        onTap: widget.onTap == null ? null : () => unawaited(_press()),
        borderRadius: radius,
        isButton: true,
        child: Container(
          decoration: BoxDecoration(
            color: widget.background,
            borderRadius: radius,
            border: widget.stadium
                ? null
                : Border.all(color: widget.border, width: 0.5),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            alignment: Alignment.center,
            children: [
              AnimatedOpacity(
                opacity: _pending && !_fading ? 0.45 : 1,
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
                  child: AnimatedOpacity(
                    opacity: _fading ? 0 : 1,
                    duration: botButtonPendingFade,
                    curve: Curves.easeOut,
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: _PendingRailPainter(
                          progress: _rail,
                          color: widget.foreground,
                        ),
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
