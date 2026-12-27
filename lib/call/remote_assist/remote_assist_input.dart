//
//  remote_assist_input.dart
//
//  Both ends of remote input: turning Flutter's events into messages on the
//  controlling computer, and replaying them on the controlled one.
//

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:mithka_call/mithka_call.dart';

import 'remote_assist_protocol.dart';

abstract interface class RemoteInputSink {
  void apply(List<RemoteInputEvent> events, CallDisplay display);

  /// Lets go of every key and button, so nothing stays pressed.
  void releaseAll();
}

/// Replays input into the local system.
class SystemRemoteInput implements RemoteInputSink {
  const SystemRemoteInput();

  @override
  void apply(List<RemoteInputEvent> events, CallDisplay display) {
    // The last pixel, not the edge past it, which belongs to the next screen.
    double x(int value) =>
        display.x + value / remoteAssistCoordinateScale * (display.width - 1);
    double y(int value) =>
        display.y + value / remoteAssistCoordinateScale * (display.height - 1);
    for (final event in events) {
      switch (event) {
        case RemotePointerMove():
          RemoteInput.move(x(event.x), y(event.y));
        case RemotePointerButton():
          RemoteInput.button(event.button, event.down, x(event.x), y(event.y));
        case RemoteScroll():
          RemoteInput.scroll(event.dx, event.dy);
        case RemoteKey():
          final code = hostKeyCode(event.usage);
          if (code != null) RemoteInput.key(code, event.down);
        case RemoteReleaseAll():
          RemoteInput.releaseAll();
      }
    }
  }

  @override
  void releaseAll() => RemoteInput.releaseAll();
}

final Map<int, int> _hostKeyCodes = _invert(
  Platform.isMacOS
      ? kMacOsToPhysicalKey
      : Platform.isWindows
      ? kWindowsToPhysicalKey
      : kLinuxToPhysicalKey,
);

Map<int, int> _invert(Map<int, PhysicalKeyboardKey> table) => {
  for (final MapEntry(:key, :value) in table.entries) value.usbHidUsage: key,
};

/// This system's own key code for a physical key, or null when it has none.
int? hostKeyCode(int usbHidUsage) => _hostKeyCodes[usbHidUsage];

/// Collects one controller's input and sends it in order. Moves are merged:
/// only where the pointer ended up matters, and a slow link must not replay
/// where it has been.
class RemoteInputEncoder {
  RemoteInputEncoder(
    this._send, {
    this.interval = const Duration(milliseconds: 12),
  });

  final bool Function(List<RemoteInputEvent> events) _send;
  final Duration interval;
  final _queue = <RemoteInputEvent>[];
  final _keys = <int>{};
  int _buttons = 0;
  Timer? _timer;
  bool _disposed = false;

  static const _buttonOrder = [
    kPrimaryButton,
    kSecondaryButton,
    kMiddleMouseButton,
    kBackMouseButton,
    kForwardMouseButton,
  ];

  static final _modifiers = {
    PhysicalKeyboardKey.metaLeft.usbHidUsage,
    PhysicalKeyboardKey.metaRight.usbHidUsage,
    PhysicalKeyboardKey.controlLeft.usbHidUsage,
    PhysicalKeyboardKey.controlRight.usbHidUsage,
    PhysicalKeyboardKey.altLeft.usbHidUsage,
    PhysicalKeyboardKey.altRight.usbHidUsage,
    PhysicalKeyboardKey.shiftLeft.usbHidUsage,
    PhysicalKeyboardKey.shiftRight.usbHidUsage,
  };

  /// Maps a point in the view to the shared screen, whose picture is centred in
  /// it. Null outside the picture unless [clamp] is set, as during a drag.
  static (int, int)? project(
    Offset position,
    Size view,
    Size picture, {
    bool clamp = false,
  }) {
    if (view.isEmpty || picture.isEmpty) return null;
    final fitted = applyBoxFit(BoxFit.contain, picture, view).destination;
    final origin = Offset(
      (view.width - fitted.width) / 2,
      (view.height - fitted.height) / 2,
    );
    var x = (position.dx - origin.dx) / fitted.width;
    var y = (position.dy - origin.dy) / fitted.height;
    if (clamp) {
      x = x.clamp(0, 1).toDouble();
      y = y.clamp(0, 1).toDouble();
    }
    if (x < 0 || x > 1 || y < 0 || y > 1) return null;
    return (
      (x * remoteAssistCoordinateScale).round(),
      (y * remoteAssistCoordinateScale).round(),
    );
  }

  bool get isDragging => _buttons != 0;

  void pointer((int, int) at, int buttons) {
    final (x, y) = at;
    final changed = buttons ^ _buttons;
    if (changed == 0) {
      if (_queue.isNotEmpty && _queue.last is RemotePointerMove) {
        _queue.removeLast();
      }
      _queue.add(RemotePointerMove(x, y));
      _schedule();
      return;
    }
    for (final (index, mask) in _buttonOrder.indexed) {
      if (changed & mask != 0) {
        _queue.add(RemotePointerButton(index, buttons & mask != 0, x, y));
      }
    }
    _buttons = buttons;
    flush();
  }

  void scroll(double dx, double dy) {
    if (_queue.isNotEmpty) {
      if (_queue.last case RemoteScroll(dx: final oldX, dy: final oldY)) {
        _queue.removeLast();
        dx += oldX;
        dy += oldY;
      }
    }
    _queue.add(RemoteScroll(dx, dy));
    _schedule();
  }

  void key(int usage, bool down) {
    if (down) {
      _keys.add(usage);
      _queue.add(RemoteKey(usage, true));
    } else if (_keys.remove(usage)) {
      // macOS never reports letting go of a key held together with Command, so
      // letting go of Command lets go of those too.
      if (usage == PhysicalKeyboardKey.metaLeft.usbHidUsage ||
          usage == PhysicalKeyboardKey.metaRight.usbHidUsage) {
        for (final other in _keys.difference(_modifiers)) {
          _keys.remove(other);
          _queue.add(RemoteKey(other, false));
        }
      }
      _queue.add(RemoteKey(usage, false));
    }
    flush();
  }

  void releaseAll() {
    if (_keys.isEmpty && _buttons == 0) return;
    _keys.clear();
    _buttons = 0;
    _queue.add(const RemoteReleaseAll());
    flush();
  }

  void _schedule() {
    if (_disposed) return;
    _timer ??= Timer(interval, flush);
  }

  void flush() {
    _timer?.cancel();
    _timer = null;
    if (_queue.isEmpty) return;
    final events = List.of(_queue);
    _queue.clear();
    _send(events);
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    _queue.clear();
  }
}
