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

import 'package:flutter/widgets.dart';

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

  final Map<Orientation, double> _heights = {};
  Orientation? _orientation;
  double? _previousInset;

  /// Feeds the current bottom view inset into the record. Call on every
  /// MediaQuery change: the running maximum over the keyboard's opening
  /// animation is the height it settles at, and the closing animation must
  /// not lower it.
  void observe(double inset, Orientation orientation) {
    if (orientation != _orientation) {
      _orientation = orientation;
      _previousInset = null;
    }
    final previous = _previousInset;
    _previousInset = inset;
    if (inset <= 0) return;
    // The keyboard is closing (or the reader is dragging it down): keep the
    // full height it reached.
    if (previous != null && inset < previous) return;
    if (inset < minKeyboardHeight) return;
    final stored = _heights[orientation];
    if (stored == null || inset > stored) _heights[orientation] = inset;
  }

  /// The last keyboard height seen in [orientation], or null when none has
  /// been measured on this device yet.
  double? heightFor(Orientation orientation) => _heights[orientation];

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
    _heights.clear();
    _orientation = null;
    _previousInset = null;
  }
}
