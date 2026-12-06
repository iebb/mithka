import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// The outside band of a message: the marks block and the reaction pills.
///
/// The marks — the send time, the view/forward counters, the reply count, the
/// edited and ghost chips — keep their natural size and settle on the bubble's
/// trailing edge. The pills flow from the leading edge beside them; whatever
/// does not fit runs onto the next line, and every line stays flush with the
/// bubble's leading edge.
///
/// A bubble narrower than the marks cannot hold them at its trailing edge, so
/// the marks start at its leading edge instead. They are never scaled down to
/// fit: a shrunk clock is unreadable, which is exactly what the old
/// `FittedBox(scaleDown)` band did whenever a reaction shared the line.
class MessageBandFlow extends MultiChildRenderObjectWidget {
  MessageBandFlow({
    super.key,
    this.marks,
    this.chips = const <Widget>[],
    this.gap = 4,
    this.runGap = 4,
  }) : super(children: [?marks, ...chips]);

  /// The block that closes on the bubble's trailing edge. It is child 0.
  final Widget? marks;

  /// The pills that flow from the leading edge.
  final List<Widget> chips;

  /// Air between two neighbours on one line.
  final double gap;

  /// Air between two lines of pills.
  final double runGap;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderMessageBandFlow(hasMarks: marks != null, gap: gap, runGap: runGap);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderMessageBandFlow renderObject,
  ) {
    renderObject
      ..hasMarks = marks != null
      ..gap = gap
      ..runGap = runGap;
  }
}

class _BandFlowParentData extends ContainerBoxParentData<RenderBox> {}

double _capacity(int line, double firstLineRoom, double available) =>
    line == 0 ? firstLineRoom : available;

/// Width, height and per-child offsets of one band measurement.
class _BandFlowMetrics {
  const _BandFlowMetrics(this.size, this.offsets);

  final Size size;

  /// One offset per child, in child order.
  final List<Offset> offsets;
}

class RenderMessageBandFlow extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _BandFlowParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _BandFlowParentData> {
  RenderMessageBandFlow({
    required this.hasMarks,
    required this.gap,
    required this.runGap,
  });

  /// Whether child 0 is a marks block (otherwise every child is a pill).
  bool hasMarks;
  double gap;
  double runGap;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _BandFlowParentData) {
      child.parentData = _BandFlowParentData();
    }
  }

  @override
  void performLayout() {
    final metrics = _measure(constraints, (child) {
      child.layout(const BoxConstraints(), parentUsesSize: true);
      return child.size;
    });
    size = constraints.constrain(metrics.size);
    var index = 0;
    for (
      RenderBox? child = firstChild;
      child != null;
      child = childAfter(child)
    ) {
      (child.parentData! as _BandFlowParentData).offset =
          metrics.offsets[index];
      index++;
    }
  }

  /// Lays the band out at [constraints]' width.
  ///
  /// Every child is measured at its natural size first — the marks are never
  /// squeezed, and a pill never shrinks to share a line.
  _BandFlowMetrics _measure(
    BoxConstraints constraints,
    Size Function(RenderBox child) measure,
  ) {
    final children = <RenderBox>[];
    for (
      RenderBox? child = firstChild;
      child != null;
      child = childAfter(child)
    ) {
      children.add(child);
    }
    if (children.isEmpty) return const _BandFlowMetrics(Size.zero, <Offset>[]);
    final marksBox = hasMarks ? children.first : null;
    final chipBoxes = hasMarks ? children.skip(1).toList() : children;
    final marksSize = marksBox == null ? Size.zero : measure(marksBox);
    final chipSizes = [for (final chip in chipBoxes) measure(chip)];

    final maxWidth = constraints.hasBoundedWidth
        ? constraints.maxWidth
        : double.infinity;
    // The band is as wide as the bubble; an unbounded parent (an intrinsic
    // query) falls back to the marks' own width.
    final available = maxWidth.isFinite
        ? maxWidth
        : math.max(marksSize.width, 0.0);
    final marksFit = marksSize.width <= available + 0.01;
    final firstLineRoom = marksBox == null
        ? available
        : marksFit
        ? math.max(0.0, available - marksSize.width - gap)
        : 0.0;

    // The pills share the marks' line only when the WHOLE set fits beside
    // them. A partial fit — one pill beside the clock and the rest below —
    // reads as a misalignment, so a set that does not fit stays together on a
    // row of its own and leaves the marks' line to the marks.
    final setWidth =
        chipSizes.fold<double>(0, (sum, chip) => sum + chip.width) +
        gap * math.max(0, chipSizes.length - 1);
    final shareMarksLine =
        firstLineRoom > 0 && setWidth <= firstLineRoom + 0.01;

    // Assign each pill to a line. Line 0 is the marks' line and its capacity
    // is whatever the marks leave on it.
    final lineOf = <int>[];
    var line = shareMarksLine ? 0 : 1;
    var cursor = 0.0;
    for (final chip in chipSizes) {
      if (cursor > 0 &&
          cursor + chip.width >
              _capacity(line, firstLineRoom, available) + 0.01) {
        line += 1;
        cursor = 0;
      }
      lineOf.add(line);
      cursor += chip.width + gap;
    }
    final lineCount = lineOf.isEmpty ? 1 : lineOf.last + 1;

    final heights = List<double>.filled(lineCount, 0);
    if (marksBox != null) heights[0] = marksSize.height;
    for (var i = 0; i < chipSizes.length; i++) {
      heights[lineOf[i]] = math.max(heights[lineOf[i]], chipSizes[i].height);
    }
    final tops = List<double>.filled(lineCount, 0);
    for (var i = 1; i < lineCount; i++) {
      tops[i] = tops[i - 1] + heights[i - 1] + runGap;
    }
    final height = tops[lineCount - 1] + heights[lineCount - 1];

    final offsets = <Offset>[
      if (marksBox != null)
        Offset(marksFit ? available - marksSize.width : 0, 0),
    ];
    final cursors = List<double>.filled(lineCount, 0);
    for (var i = 0; i < chipSizes.length; i++) {
      final at = lineOf[i];
      offsets.add(Offset(cursors[at], tops[at]));
      cursors[at] += chipSizes[i].width + gap;
    }
    return _BandFlowMetrics(
      Size(math.max(available, marksSize.width), height),
      offsets,
    );
  }

  @override
  double computeMinIntrinsicWidth(double height) => 0;

  @override
  double computeMaxIntrinsicWidth(double height) {
    var width = 0.0;
    for (
      RenderBox? child = firstChild;
      child != null;
      child = childAfter(child)
    ) {
      width = math.max(width, child.getMaxIntrinsicWidth(height));
    }
    return width;
  }

  @override
  double computeMinIntrinsicHeight(double width) => _dryHeight(width);

  @override
  double computeMaxIntrinsicHeight(double width) => _dryHeight(width);

  double _dryHeight(double width) {
    if (!width.isFinite) return 0;
    final metrics = _measure(
      BoxConstraints.tightFor(width: width),
      (child) => child.getDryLayout(const BoxConstraints()),
    );
    return metrics.size.height;
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.constrain(
    _measure(
      constraints,
      (child) => child.getDryLayout(const BoxConstraints()),
    ).size,
  );

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);
}
