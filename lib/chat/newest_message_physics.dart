import 'package:flutter/widgets.dart';

/// Keeps the newest message in view when the list gets a new height.
///
/// A list keeps its offset from the top, so a smaller window, a bar over the
/// list or a taller message box covered the messages someone was reading at the
/// bottom. This answers inside the layout, before the first wrong frame.
class NewestMessagePhysics extends ClampingScrollPhysics {
  const NewestMessagePhysics({super.parent});

  @override
  NewestMessagePhysics applyTo(ScrollPhysics? ancestor) =>
      NewestMessagePhysics(parent: buildParent(ancestor));

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    final rested =
        (oldPosition.maxScrollExtent - oldPosition.pixels).abs() <= 1;
    if (rested &&
        !isScrolling &&
        oldPosition.viewportDimension != newPosition.viewportDimension) {
      return newPosition.maxScrollExtent;
    }
    return super.adjustPositionForNewDimensions(
      oldPosition: oldPosition,
      newPosition: newPosition,
      isScrolling: isScrolling,
      velocity: velocity,
    );
  }
}
