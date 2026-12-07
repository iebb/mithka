//
//  settings_window_chrome.dart
//
//  Marks a surface that draws its own window chrome.
//
//  A window that hides the native title bar carries its own minimize /
//  maximize / close buttons inside the page area, so the headers it hosts
//  have to keep that corner clear and have to carry the window drag the
//  title bar used to provide.
//
//  Every desktop utility window and the standalone chat window provide this
//  scope. The same pages pushed inside the main window keep their ordinary
//  headers.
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

/// The room a header at the top of a window that draws its own chrome keeps
/// clear at its trailing edge, so the caption buttons never cover the header's
/// own actions. Outside such a window this is zero.
double settingsWindowChromeInset(BuildContext context) =>
    SettingsWindowChrome.maybeOf(context)?.inset ?? 0;

/// The drag a window's missing title bar used to provide; the drag area also
/// carries the double-click maximize and the window menu. Outside such a
/// window this is [child] unchanged. [answersClicks] marks a surface that
/// handles a click of its own, so the drag leaves the double click alone and
/// tolerates a shaky click.
Widget settingsWindowDragRegion(
  BuildContext context,
  Widget child, {
  bool answersClicks = false,
}) {
  if (SettingsWindowChrome.maybeOf(context) == null) return child;
  return desktopWindowDragArea(child: child, answersClicks: answersClicks);
}
