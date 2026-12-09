import 'package:flutter/widgets.dart';
import 'desktop_window_drag_area_stub.dart'
    if (dart.library.io) 'desktop_window_drag_area_io.dart'
    as implementation;

/// Adds native window dragging on supported desktop platforms while remaining
/// safe to import from mobile and web builds.
///
/// [answersClicks] marks a surface that already handles a click of its own,
/// such as a chat title that opens the chat's details. The drag then leaves
/// the double-click maximize out, because a double click there is two of the
/// surface's own clicks, and it waits for a wider movement before it takes
/// the pointer, so a slightly shaky click still lands on the surface.
Widget desktopWindowDragArea({
  required Widget child,
  bool answersClicks = false,
}) => implementation.desktopWindowDragArea(
  child: child,
  answersClicks: answersClicks,
);
