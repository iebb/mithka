import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Each Windows engine has its own view. The top-level HWND receives theme
/// broadcasts even when the embedded Flutter view misses the change.
class WindowsAppearance extends ValueNotifier<Brightness?> {
  WindowsAppearance() : super(null);

  static final shared = WindowsAppearance();
  static const _channel = MethodChannel('mithka/windows_appearance');

  Future<void> initialize() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') _update(call.arguments);
    });
    try {
      final initial = await _channel.invokeMethod<bool>('isDark');
      // A newer change can arrive while the first reply is in flight.
      if (value == null) _update(initial);
    } on MissingPluginException {
      // A runner without the channel still has Flutter's platform brightness.
    } on PlatformException {
      // A failed system read should never delay the first window.
    }
  }

  void _update(Object? dark) {
    if (dark is bool) value = dark ? Brightness.dark : Brightness.light;
  }

  Widget wrap(Widget child) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return child;
    return ValueListenableBuilder<Brightness?>(
      valueListenable: this,
      child: child,
      builder: (context, brightness, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(platformBrightness: brightness),
        child: child!,
      ),
    );
  }
}
