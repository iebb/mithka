//
//  auto_start_permission.dart
//
//  The OEM autostart switch ("自启动" on MIUI/HyperOS, "应用启动管理" on EMUI,
//  ColorOS/OriginOS equivalents). Android has no public permission for it;
//  the switch decides whether the system may start the process on its own,
//  which is what keeps background delivery alive after the task is swiped.
//

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Whether the settings row should be offered.
///
/// [granted] is null on a ROM that does not expose the state: there the row
/// is a one-shot pointer to the vendor page and retires once [requested].
@visibleForTesting
bool shouldOfferAutoStart({
  required bool canOpen,
  required bool? granted,
  required bool requested,
}) {
  if (!canOpen) return false;
  if (granted == true) return false;
  if (granted == false) return true;
  return !requested;
}

/// Reads and opens the device's autostart switch.
///
/// The value is a platform fact, not a preference, so it is refreshed from the
/// system (init and every resume) rather than persisted: the user can revoke
/// it in the vendor's settings at any time, and the row must come back.
class AutoStartPermission extends ChangeNotifier {
  AutoStartPermission._();

  static final AutoStartPermission shared = AutoStartPermission._();

  static const MethodChannel _channel = MethodChannel('mithka/push');

  /// Null when the ROM has no readable autostart state.
  bool? _granted;
  bool _requested = false;
  bool _canOpen = false;

  bool? get granted => _granted;
  bool get canOpen => _canOpen;

  bool get shouldOffer => shouldOfferAutoStart(
    canOpen: _canOpen,
    granted: _granted,
    requested: _requested,
  );

  Future<void> refresh() async {
    try {
      final value = await _channel.invokeMapMethod<String, dynamic>(
        'autoStartState',
      );
      final granted = value?['granted'];
      final requested = value?['requested'] == true;
      final canOpen = value?['canOpen'] == true;
      if (granted == _granted &&
          requested == _requested &&
          canOpen == _canOpen) {
        return;
      }
      _granted = granted is bool ? granted : null;
      _requested = requested;
      _canOpen = canOpen;
      notifyListeners();
    } on MissingPluginException {
      _setUnavailable();
    } on PlatformException {
      _setUnavailable();
    }
  }

  /// Opens the vendor page. Returns after the user leaves it, then re-reads
  /// the state, because the switch may have been left off.
  Future<void> request() async {
    try {
      await _channel.invokeMethod<bool>('openAutoStartSettings');
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
    await refresh();
  }

  void _setUnavailable() {
    if (!_canOpen && _granted == null) return;
    _canOpen = false;
    _granted = null;
    notifyListeners();
  }
}
