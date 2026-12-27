//
//  reduced_motion.dart
//
//  The system's "Reduce motion" setting. Flutter's own switch for this,
//  MediaQuery.disableAnimations, is only filled in on Android: iOS reports the
//  setting as a separate flag, and the macOS engine does not report it at all.
//

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Whether the system asks for less motion. One per engine, so each desktop
/// window follows the setting too.
class ReducedMotion extends ValueNotifier<bool> with WidgetsBindingObserver {
  ReducedMotion._() : super(false) {
    WidgetsBinding.instance.addObserver(this);
    _readFlags();
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.macOS) _readMacOS();
  }

  static ReducedMotion? _shared;
  static ReducedMotion get shared => _shared ??= ReducedMotion._();

  static const _channel = MethodChannel('mithka/reduced_motion');

  bool _flag = false;
  bool _native = false;

  @override
  void didChangeAccessibilityFeatures() => _readFlags();

  void _readFlags() {
    _flag = WidgetsBinding
        .instance
        .platformDispatcher
        .accessibilityFeatures
        .reduceMotion;
    value = _flag || _native;
  }

  Future<void> _readMacOS() async {
    var changed = false;
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'changed') return;
      changed = true;
      _setNative(call.arguments);
    });
    try {
      final initial = await _channel.invokeMethod<bool>('isReduced');
      // A newer change can arrive while the first reply is in flight.
      if (!changed) _setNative(initial);
    } on MissingPluginException {
      // A runner without the channel keeps the animations.
    } on PlatformException {
      // As above: a failed read must not break the window.
    }
  }

  void _setNative(Object? reduced) {
    if (reduced is! bool) return;
    _native = reduced;
    value = _flag || _native;
  }
}
