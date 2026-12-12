import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// A bubble with its outside band laid out as one block.
///
/// The band is exactly as wide as the bubble, so whatever it carries closes on
/// the message's own edge instead of the chat's — a short message used to leave
/// its marks floating a screen away. The band never widens the block: a marks
/// block wider than a one-word bubble starts at the bubble's leading edge (see
/// `MessageBandFlow`) rather than pushing the block into the transcript's
/// gutter.
class BubbleBandLayout extends MultiChildRenderObjectWidget {
  const BubbleBandLayout({
    super.key,
    required this.air,
    required this.alignEnd,
    required super.children,
    this.bandWidth,
  });

  /// The gap between the bubble and the band.
  final double air;

  /// Whether the bubble hugs the block's trailing edge (outgoing messages).
  final bool alignEnd;

  /// A band narrower than its bubble, pinned to the same edge.
  ///
  /// A sticker that answers another message stacks its reply marker over the
  /// artwork; the marker keeps a readable floor width, so for a narrow sticker
  /// the block is wider than the picture. The band must still close on the
  /// PICTURE's edge, not on the marker's, so it is laid out at this width and
  /// pinned to the edge the artwork hugs.
  final double? bandWidth;

  @override
  RenderObject createRenderObject(BuildContext context) => RenderBubbleBand(
    air: air,
    alignEnd: alignEnd,
    bandWidth: bandWidth,
    textDirection: Directionality.maybeOf(context),
  );

  @override
  void updateRenderObject(BuildContext context, RenderBubbleBand renderObject) {
    renderObject
      ..air = air
      ..alignEnd = alignEnd
      ..bandWidth = bandWidth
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
    this.bandWidth,
    this.textDirection,
  });

  double air;
  bool alignEnd;
  double? bandWidth;
  TextDirection? textDirection;

  /// The band's own width: never wider than the bubble it hangs under.
  double _bandWidthFor(double bubbleWidth) =>
      math.min(bandWidth ?? bubbleWidth, bubbleWidth);

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _BandParentData) {
      child.parentData = _BandParentData();
    }
  }

  Size _measure(
    BoxConstraints constraints,
    Size Function(RenderBox child, BoxConstraints constraints) layout,
  ) {
    final bubble = firstChild;
    final band = bubble == null ? null : childAfter(bubble);
    if (bubble == null || band == null) return constraints.smallest;
    final bubbleSize = layout(bubble, constraints.loosen());
    // The band is pinned to the bubble's own width: its marks close on the
    // message's edge, and a wider marks block simply overflows the narrow
    // bubble from its leading edge instead of stretching the row.
    final bandSize = layout(
      band,
      BoxConstraints.tightFor(width: _bandWidthFor(bubbleSize.width)),
    );
    return constraints.constrain(
      Size(bubbleSize.width, bubbleSize.height + air + bandSize.height),
    );
  }

  @override
  void performLayout() {
    final bubble = firstChild!;
    final band = childAfter(bubble)!;
    bubble.layout(constraints.loosen(), parentUsesSize: true);
    final width = bubble.size.width;
    final bandWidth = _bandWidthFor(width);
    band.layout(
      BoxConstraints.tightFor(width: bandWidth),
      parentUsesSize: true,
    );
    size = constraints.constrain(
      Size(width, bubble.size.height + air + band.size.height),
    );
    (bubble.parentData! as _BandParentData).offset = Offset(
      alignEnd ? size.width - width : 0,
      0,
    );
    (band.parentData! as _BandParentData).offset = Offset(
      alignEnd ? width - bandWidth : 0,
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
  Size computeDryLayout(BoxConstraints constraints) => _measure(
    constraints,
    (child, childConstraints) => child.getDryLayout(childConstraints),
  );

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);
}
