import 'dart:async';
import 'dart:io';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:multi_window_manager/multi_window_manager.dart';

/// How far a mouse has to travel before a drag area that answers clicks takes
/// the pointer. The framework's own threshold for a mouse is 2 px, which a
/// quick click easily exceeds, and the window manager needs a few more pixels
/// before it moves the window anyway.
const double _clickSafePanSlop = 8;

Widget desktopWindowDragArea({
  required Widget child,
  bool answersClicks = false,
}) {
  if (!Platform.isMacOS && !Platform.isWindows && !Platform.isLinux) {
    return child;
  }
  if (!answersClicks) return DragToMoveArea(child: child);
  return RawGestureDetector(
    behavior: HitTestBehavior.translucent,
    excludeFromSemantics: true,
    gestures: <Type, GestureRecognizerFactory>{
      _ClickSafePanGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<_ClickSafePanGestureRecognizer>(
            _ClickSafePanGestureRecognizer.new,
            (recognizer) {
              recognizer.onStart = (_) =>
                  unawaited(MultiWindowManager.current.startDragging());
            },
          ),
      TapGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
            () => TapGestureRecognizer(
              allowedButtonsFilter: (buttons) =>
                  buttons == kSecondaryMouseButton,
            ),
            (recognizer) {
              recognizer.onSecondaryTap = () async {
                if (Platform.isMacOS) return;
                await MultiWindowManager.current.popUpWindowMenu();
              };
            },
          ),
    },
    child: child,
  );
}

/// The window drag for a surface that answers clicks: it waits for a wider
/// movement before it takes the pointer, so a shaky click still reaches the
/// surface.
class _ClickSafePanGestureRecognizer extends PanGestureRecognizer {
  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    switch (pointerDeviceKind) {
      case PointerDeviceKind.mouse:
      case PointerDeviceKind.stylus:
      case PointerDeviceKind.invertedStylus:
        return globalDistanceMoved.abs() > _clickSafePanSlop;
      case PointerDeviceKind.unknown:
      case PointerDeviceKind.touch:
      case PointerDeviceKind.trackpad:
        return super.hasSufficientGlobalDistanceToAccept(
          pointerDeviceKind,
          deviceTouchSlop,
        );
    }
  }
}
