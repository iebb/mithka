//
//  composer_panel_metrics.dart
//
//  Remembers the IME's last settled height so the composer's docked panels
//  (the + tools sheet, the emoji/sticker picker and the voice recorder) can
//  open as tall as the keyboard they replace.
//
//  A docked panel that opens at its own arbitrary height resizes the
//  transcript on every switch between keyboard and panel; matching the
//  keyboard keeps the feed exactly where the reader left it, and the panel's
//  contents lay themselves out against that height.
//

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ComposerPanelKeyboardMetrics {
  ComposerPanelKeyboardMetrics._();

  static final ComposerPanelKeyboardMetrics instance =
      ComposerPanelKeyboardMetrics._();

  /// Insets below this are strips (a floating keyboard toolbar or another
  /// system inset), not a keyboard worth matching.
  static const double minKeyboardHeight = 120;

  /// The smallest panel height that still fits a row of tools.
  static const double minPanelHeight = 160;

  /// A panel never takes more than this share of the screen height.
  static const double maxPanelScreenFraction = 0.62;

  SharedPreferences? _prefs;
  Timer? _saveTimer;
  final Map<Orientation, double> _heights = {};
  final Map<Orientation, double> _restingBottomInsets = {};
  Orientation? _orientation;
  double? _previousInset;
  bool _closing = false;

  static String _key(Orientation orientation) =>
      'composer.keyboardHeight.v1.${orientation.name}';

  /// Restore the raw logical inset before the first chat can open. The safe
  /// area and available panel space are measured again in the current window.
  void initialize(SharedPreferences prefs) {
    _prefs = prefs;
    for (final orientation in Orientation.values) {
      final saved = prefs.get(_key(orientation));
      if (saved is double && saved.isFinite && saved >= minKeyboardHeight) {
        _heights[orientation] ??= saved;
      }
    }
  }

  /// Feeds the current bottom view inset (and the bottom padding the layout
  /// sees) into the record. Call on every MediaQuery change.
  ///
  /// The keyboard's height is the inset it settles at, so every value seen
  /// while the inset grows replaces the stored one — the same rule the
  /// reference client applies when it updates its keyboard height on every
  /// size change. A height remembered from an earlier, taller keyboard (a
  /// suggestion bar, another IME) would make a docked panel taller than the
  /// keyboard it replaces, and the composer would hop by that difference on
  /// every switch. While the keyboard closes (or is dragged down) the stored
  /// height stays as it was.
  void observe(double inset, Orientation orientation, {double? bottomPadding}) {
    if (!inset.isFinite) return;
    if (orientation != _orientation) {
      _orientation = orientation;
      _previousInset = null;
      _closing = false;
    }
    final previous = _previousInset;
    _previousInset = inset;
    if (inset != previous) _saveTimer?.cancel();
    if (inset <= 0) {
      _closing = false;
      // With the keyboard away the layout's bottom padding is the resting
      // inset (the home indicator); remember it. A docked panel opens above
      // that inset, exactly where the keyboard's top edge was.
      if (bottomPadding != null && bottomPadding >= 0) {
        _restingBottomInsets[orientation] = bottomPadding;
      }
      return;
    }
    // The keyboard is closing (or the reader is dragging it down): keep the
    // height it had. The latch stays until the keyboard is gone: the platform
    // repeats the same (already lower) inset over several callbacks per frame
    // while it slides away, and those repeats must not read as a new height.
    if ((previous != null && inset < previous) || _closing) {
      _closing = true;
      return;
    }
    if (inset < minKeyboardHeight) return;
    _heights[orientation] = inset;

    // Follow each opening frame in memory, but persist only a stable inset.
    // A closing animation or rotation cancels an unfinished measurement.
    final prefs = _prefs;
    if (prefs == null || inset == previous) return;
    final key = _key(orientation);
    if (prefs.get(key) == inset) return;
    _saveTimer = Timer(const Duration(milliseconds: 200), () async {
      try {
        await prefs.setDouble(key, inset);
      } on Object {
        // The in-memory measurement still works if storage is unavailable.
      }
    });
  }

  /// The last keyboard height seen in [orientation], or null when none has
  /// been measured on this device yet.
  double? heightFor(Orientation orientation) => _heights[orientation];

  /// The bottom padding observed while no keyboard was up, in [orientation].
  ///
  /// Panel heights derive from this resting value rather than the live
  /// `MediaQuery.padding`, which does not hold still while a keyboard
  /// animates (Android reports it as 0 the whole time an IME is visible and
  /// jumps to the home indicator's height once the IME is gone): a panel
  /// height computed from the live value changed by that inset in the last
  /// frame of the animation, moving the composer by it.
  double? restingBottomInsetFor(Orientation orientation) =>
      _restingBottomInsets[orientation];

  /// The height a docked panel should take for a keyboard of [keyboardHeight]
  /// when the panel's bottom edge sits [bottomSafeArea] above the screen edge
  /// (the keyboard covers that inset, the panel does not).
  double panelHeightFor({
    required double keyboardHeight,
    required double bottomSafeArea,
    required double screenHeight,
  }) {
    final available = keyboardHeight - bottomSafeArea;
    final ceiling = screenHeight * maxPanelScreenFraction;
    return available.clamp(
      minPanelHeight,
      ceiling < minPanelHeight ? minPanelHeight : ceiling,
    );
  }

  @visibleForTesting
  void resetForTesting() {
    _saveTimer?.cancel();
    _saveTimer = null;
    _prefs = null;
    _heights.clear();
    _restingBottomInsets.clear();
    _orientation = null;
    _previousInset = null;
    _closing = false;
  }
}
