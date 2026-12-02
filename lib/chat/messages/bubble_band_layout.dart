import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// A bubble with its outside band laid out as one block.
///
/// The band is exactly as wide as the bubble, so the clock and the counters it
/// carries close on the message's own right edge instead of the chat's — a
/// short message used to leave its marks floating a screen away. When the band
/// needs more room than the bubble gives it (a one-word message with a pile of
/// reactions) it grows, up to the width available, rather than squeezing its
/// reactions one to a line.
class BubbleBandLayout extends MultiChildRenderObjectWidget {
  const BubbleBandLayout({
    super.key,
    required this.air,
    required this.alignEnd,
    required super.children,
  });

  /// The gap between the bubble and the band.
  final double air;

  /// Whether the bubble hugs the block's trailing edge (outgoing messages).
  final bool alignEnd;

  @override
  RenderObject createRenderObject(BuildContext context) => RenderBubbleBand(
    air: air,
    alignEnd: alignEnd,
    textDirection: Directionality.maybeOf(context),
  );

  @override
  void updateRenderObject(BuildContext context, RenderBubbleBand renderObject) {
    renderObject
      ..air = air
      ..alignEnd = alignEnd
      ..textDirection = Directionality.maybeOf(context);
  }
}

class _BandParentData extends ContainerBoxParentData<RenderBox> {}

class RenderBubbleBand extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _BandParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _BandParentData> {
  RenderBubbleBand({
    required this.air,
    required this.alignEnd,
    this.textDirection,
  });

  double air;
  bool alignEnd;
  TextDirection? textDirection;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _BandParentData) {
      child.parentData = _BandParentData();
    }
  }

  @override
  void performLayout() {
    final bubble = firstChild!;
    final band = childAfter(bubble)!;
    bubble.layout(constraints.loosen(), parentUsesSize: true);

    var bandWidth = bubble.size.width;
    final available = constraints.hasBoundedWidth
        ? constraints.maxWidth
        : double.infinity;
    if (bandWidth < available) {
      // A band that cannot fit beside the bubble's width takes the room it
      // needs: its reaction chips stay at their natural size and simply run
      // onto the next line.
      final needed = band.getMaxIntrinsicWidth(double.infinity);
      if (needed.isFinite && needed > bandWidth) {
        bandWidth = math.min(needed, available);
      }
    }
    band.layout(
      BoxConstraints(minWidth: bandWidth, maxWidth: bandWidth),
      parentUsesSize: true,
    );

    final width = math.max(bubble.size.width, band.size.width);
    size = constraints.constrain(
      Size(width, bubble.size.height + air + band.size.height),
    );
    (bubble.parentData! as _BandParentData).offset = Offset(
      alignEnd ? width - bubble.size.width : 0,
      0,
    );
    (band.parentData! as _BandParentData).offset = Offset(
      0,
      bubble.size.height + air,
    );
  }

  @override
  double computeMinIntrinsicWidth(double height) => 0;

  @override
  double computeMaxIntrinsicWidth(double height) {
    final bubble = firstChild;
    final band = bubble == null ? null : childAfter(bubble);
    if (bubble == null || band == null) return 0;
    return math.max(
      bubble.getMaxIntrinsicWidth(height),
      band.getMaxIntrinsicWidth(height),
    );
  }

  @override
  double computeMinIntrinsicHeight(double width) {
    final bubble = firstChild;
    final band = bubble == null ? null : childAfter(bubble);
    if (bubble == null || band == null) return 0;
    return bubble.getMinIntrinsicHeight(width) +
        air +
        band.getMinIntrinsicHeight(width);
  }

  @override
  double computeMaxIntrinsicHeight(double width) {
    final bubble = firstChild;
    final band = bubble == null ? null : childAfter(bubble);
    if (bubble == null || band == null) return 0;
    return bubble.getMaxIntrinsicHeight(width) +
        air +
        band.getMaxIntrinsicHeight(width);
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final bubble = firstChild;
    final band = bubble == null ? null : childAfter(bubble);
    if (bubble == null || band == null) return constraints.smallest;
    final bubbleSize = bubble.getDryLayout(constraints.loosen());
    final bandSize = band.getDryLayout(
      BoxConstraints(maxWidth: bubbleSize.width),
    );
    return constraints.constrain(
      Size(
        math.max(bubbleSize.width, bandSize.width),
        bubbleSize.height + air + bandSize.height,
      ),
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);
}
