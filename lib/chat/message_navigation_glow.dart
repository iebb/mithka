import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The light sweep that confirms a jump to a replied-to message.
///
/// A reply jump used to paint a flat brand wash over the destination. The
/// reference client's landing mark is a short light effect, so this draws a
/// soft beam that travels from the left edge towards the right exactly once,
/// over a faint tint that rises and falls with it. The beam is additive, so
/// the message underneath keeps its own colours while the light passes over.
class MessageNavigationGlow extends StatefulWidget {
  const MessageNavigationGlow({
    super.key,
    required this.color,
    this.duration = const Duration(milliseconds: 800),
  });

  /// Theme colour of the light (the app's brand/accent).
  final Color color;
  final Duration duration;

  @override
  State<MessageNavigationGlow> createState() => _MessageNavigationGlowState();
}

class _MessageNavigationGlowState extends State<MessageNavigationGlow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
  )..forward();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) => CustomPaint(
            painter: MessageNavigationGlowPainter(
              progress: Curves.easeOutCubic.transform(_controller.value),
              color: widget.color,
            ),
          ),
        ),
      ),
    );
  }
}

@visibleForTesting
class MessageNavigationGlowPainter extends CustomPainter {
  MessageNavigationGlowPainter({required this.progress, required this.color});

  /// 0 = beam off the left edge, 1 = beam off the right edge.
  final double progress;
  final Color color;

  /// The beam's centre for a [width]-wide row. Testable so a regression can
  /// prove the light really travels left-to-right instead of just fading.
  double beamCenterX(double width) => width * (-0.15 + 2.3 * progress);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final t = progress.clamp(0.0, 1.0);
    // A single attack/decay envelope: the tint is absent at both ends and
    // strongest while the beam crosses the middle of the row.
    final envelope = math.sin(math.pi * t);
    if (envelope <= 0) return;
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()..color = color.withValues(alpha: 0.07 * envelope),
    );

    final width = math.max(size.width * 0.55, 180.0);
    final beam = Rect.fromCenter(
      center: Offset(beamCenterX(size.width), size.height / 2),
      width: width,
      height: size.height,
    );
    final shader = LinearGradient(
      colors: [
        color.withValues(alpha: 0),
        color.withValues(alpha: 0.34 * envelope),
        color.withValues(alpha: 0),
      ],
      stops: const [0, 0.5, 1],
    ).createShader(beam);
    canvas.drawRect(
      beam,
      Paint()
        ..shader = shader
        ..blendMode = BlendMode.plus
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14),
    );
  }

  @override
  bool shouldRepaint(MessageNavigationGlowPainter old) =>
      old.progress != progress || old.color != color;
}
