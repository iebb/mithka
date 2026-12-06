//
//  settings_window_chrome.dart
//
//  Marks a settings surface that draws its own window chrome.
//
//  The settings window hides the native title bar and carries its own
//  minimize / maximize / close buttons inside the page area, so the headers
//  it hosts have to keep that corner clear and have to carry the window drag
//  the title bar used to provide.
//
//  Only the settings window provides this scope. The same settings pages
//  pushed inside the main window keep their ordinary headers.
//

import 'package:flutter/widgets.dart';

import '../app/desktop/desktop_window_controls.dart';
import '../app/desktop/desktop_window_drag_area.dart';

class SettingsWindowChrome extends InheritedWidget {
  const SettingsWindowChrome({
    super.key,
    this.inset = DesktopWindowControls.totalWidth,
    required super.child,
  });

  /// The room a header at the top of this subtree keeps clear at its trailing
  /// edge. A page body sits below its own header, which already cleared the
  /// corner, so it re-declares the scope with a zero inset instead of leaving
  /// a second gap in every header it embeds.
  final double inset;

  static SettingsWindowChrome? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SettingsWindowChrome>();

  @override
  bool updateShouldNotify(SettingsWindowChrome oldWidget) =>
      inset != oldWidget.inset;
}

/// The room a header inside the settings window keeps clear at its trailing
/// edge, so the caption buttons never cover the header's own actions. Outside
/// that window this is zero.
double settingsWindowChromeInset(BuildContext context) =>
    SettingsWindowChrome.maybeOf(context)?.inset ?? 0;

/// The drag the settings window's missing title bar used to provide; the drag
/// area also carries the double-click maximize and the window menu. Outside
/// that window this is [child] unchanged.
Widget settingsWindowDragRegion(BuildContext context, Widget child) {
  if (SettingsWindowChrome.maybeOf(context) == null) return child;
  return desktopWindowDragArea(child: child);
}
