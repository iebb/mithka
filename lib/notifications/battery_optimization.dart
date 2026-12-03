//
//  battery_optimization.dart
//
//  Android's battery saver and the OEM variants of it (MIUI, EMUI, ColorOS)
//  stop a foreground service from holding the update socket even when the
//  service itself is correct. The system offers an exemption per app; this
//  wraps the two calls the settings row needs.
//

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Reads and requests the "ignore battery optimizations" exemption.
///
/// The value is a platform fact, not a preference, so it is refreshed from the
/// system rather than persisted: the user can revoke it in Settings at any
/// time, and the row must show that.
class BatteryOptimizationStatus extends ChangeNotifier {
  BatteryOptimizationStatus._();

  static final BatteryOptimizationStatus shared = BatteryOptimizationStatus._();

  static const MethodChannel _channel = MethodChannel('mithka/push');

  /// Null until the first successful read, and on platforms without the
  /// concept — the row is hidden rather than showing a wrong answer.
  bool? _exempt;
  bool? get exempt => _exempt;

  Future<void> refresh() async {
    try {
      final value = await _channel.invokeMethod<bool>(
        'isIgnoringBatteryOptimizations',
      );
      if (value == _exempt) return;
      _exempt = value;
      notifyListeners();
    } on MissingPluginException {
      _setUnknown();
    } on PlatformException {
      _setUnknown();
    }
  }

  /// Opens the system dialog. Returns after the user answers, then re-reads
  /// the state, because the dialog can be dismissed without granting anything.
  Future<void> request() async {
    try {
      await _channel.invokeMethod<void>('requestIgnoreBatteryOptimizations');
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
    await refresh();
  }

  void _setUnknown() {
    if (_exempt == null) return;
    _exempt = null;
    notifyListeners();
  }
}
