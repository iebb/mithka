//
//  reorder_drag.dart
//
//  Dragging something to another place. A mouse picks it up at once; a finger
//  holds first, since it may only want to scroll.
//

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../platform/adaptive_platform.dart';
import '../platform/app_haptics.dart';

/// A row of a `ReorderableListView` that can be dragged anywhere on it.
class ReorderDragListener extends ReorderableDragStartListener {
  const ReorderDragListener({
    super.key,
    required super.child,
    required super.index,
    super.enabled,
  });

  @override
  MultiDragGestureRecognizer createRecognizer() => isDesktopTargetPlatform()
      ? super.createRecognizer()
      : DelayedMultiDragGestureRecognizer(debugOwner: this);
}

/// A `Draggable` with the same rule.
class ReorderDraggable<T extends Object> extends Draggable<T> {
  const ReorderDraggable({
    super.key,
    required super.child,
    required super.feedback,
    super.data,
    super.axis,
    super.childWhenDragging,
    super.dragAnchorStrategy,
    super.maxSimultaneousDrags,
    super.onDragStarted,
    super.onDragUpdate,
    super.onDragEnd,
  });

  @override
  MultiDragGestureRecognizer createRecognizer(
    GestureMultiDragStartCallback onStart,
  ) {
    if (isDesktopTargetPlatform()) return super.createRecognizer(onStart);
    return DelayedMultiDragGestureRecognizer(
        allowedButtonsFilter: allowedButtonsFilter,
      )
      ..onStart = (position) {
        final drag = onStart(position);
        if (drag != null) unawaited(AppHaptics.tap());
        return drag;
      };
  }
}
