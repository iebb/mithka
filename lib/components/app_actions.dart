//
//  app_actions.dart
//
//  What the keyboard does everywhere in a window, whatever is on screen.
//

import 'package:flutter/widgets.dart';

/// The framework's own actions, with a Tab key that also leaves an empty pane.
///
/// A page with nothing to focus keeps the focus for itself, and Tab stays
/// there for good. That is how the main window starts: no chat is open, and
/// the pane beside the list is empty. Every window's app takes these.
final Map<Type, Action<Intent>> appActions = {
  ...WidgetsApp.defaultActions,
  NextFocusIntent: _NextFocus(),
  PreviousFocusIntent: _PreviousFocus(),
};

class _NextFocus extends NextFocusAction {
  @override
  bool invoke(NextFocusIntent intent) =>
      _leaveEmptyPane((scope) => scope.nextFocus()) ?? super.invoke(intent);
}

class _PreviousFocus extends PreviousFocusAction {
  @override
  bool invoke(PreviousFocusIntent intent) =>
      _leaveEmptyPane((scope) => scope.previousFocus()) ?? super.invoke(intent);
}

bool _isEmpty(FocusScopeNode scope) =>
    !scope.traversalDescendants.any((node) => node is! FocusScopeNode);

/// Null when the focus is not in an empty pane.
bool? _leaveEmptyPane(bool Function(FocusScopeNode around) move) {
  final pane = FocusManager.instance.primaryFocus;
  if (pane is! FocusScopeNode || !_isEmpty(pane)) return null;
  final context = pane.context;
  // Behind a dialog there is nothing to go to, empty as it may be.
  if (context == null || ModalRoute.of(context) is PopupRoute) return null;
  final root = FocusManager.instance.rootScope;
  for (
    var around = pane.enclosingScope;
    around != null && around != root;
    around = around.enclosingScope
  ) {
    if (_isEmpty(around)) continue;
    pane.unfocus();
    return move(around);
  }
  return null;
}
