//
//  desktop_panel_dialog.dart
//
//  Shows a settings-style page as a panel over the main window. A page pushed
//  as a plain route covers the rail and the open chat; the panel keeps both in
//  view and has its own navigator, so sub-pages open inside it.
//

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../components/app_interactive_surface.dart';
import '../../components/desktop_affordances.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';

/// Resolves to whatever the page passes to `Navigator.pop`, so an editor can be
/// shown in a panel exactly as it is pushed on a phone.
Future<T?> showDesktopPanel<T>(
  BuildContext context, {
  required WidgetBuilder builder,
}) => Navigator.of(
  context,
  rootNavigator: true,
).push<T>(desktopPanelRoute<T>(context, builder: builder));

/// A caller tied to an account can remove this exact route on sign-out,
/// even when another dialog is above it.
RawDialogRoute<T> desktopPanelRoute<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  Size size = const Size(600, 560),
}) => RawDialogRoute<T>(
  barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
  barrierColor: const Color(0x66000000),
  transitionDuration: const Duration(milliseconds: 160),
  transitionBuilder: (_, animation, _, child) =>
      FadeTransition(opacity: animation, child: child),
  pageBuilder: (context, _, _) => _DesktopPanel(builder: builder, size: size),
);

class _DesktopPanel extends StatefulWidget {
  const _DesktopPanel({required this.builder, required this.size});

  final Size size;

  final WidgetBuilder builder;

  @override
  State<_DesktopPanel> createState() => _DesktopPanelState();
}

/// Counts the pages above the panel's first one.
class _PanelDepth extends NavigatorObserver {
  final ValueNotifier<int> pages = ValueNotifier(0);

  // Navigator reports its first route while it is still building.
  void _change(int by) =>
      WidgetsBinding.instance.addPostFrameCallback((_) => pages.value += by);

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute != null) _change(1);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute != null) _change(-1);
  }
}

class _DesktopPanelState extends State<_DesktopPanel> {
  final _depth = _PanelDepth();
  final _navigator = GlobalKey<NavigatorState>();

  /// Esc steps back one page, and closes the panel from its first one.
  Future<void> _escape() async {
    final inner = _navigator.currentState;
    if (inner != null && inner.canPop()) {
      await inner.maybePop();
    } else if (mounted) {
      await Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final window = MediaQuery.sizeOf(context);
    return EscapeToDismiss(
      onDismiss: () => unawaited(_escape()),
      child: Center(
        child: Container(
          width: math.min(
            widget.size.width,
            window.width - AppSpacing.section * 2,
          ),
          height: math.min(
            widget.size.height,
            window.height - AppSpacing.section * 2,
          ),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: c.groupedBackground,
            borderRadius: BorderRadius.circular(AppRadius.card),
            boxShadow: const [
              BoxShadow(
                color: Color(0x33000000),
                blurRadius: 32,
                offset: Offset(0, 12),
              ),
            ],
          ),
          child: Column(
            children: [
              Expanded(
                child: Navigator(
                  key: _navigator,
                  observers: [_depth],
                  onGenerateRoute: (settings) {
                    final first = MaterialPageRoute<Object?>(
                      settings: settings,
                      builder: widget.builder,
                    );
                    unawaited(
                      first.popped.then((result) {
                        if (mounted) Navigator.of(this.context).pop(result);
                      }),
                    );
                    return first;
                  },
                ),
              ),
              // A sub-page has its own back and save; a Done beside them would
              // close the panel and drop what was typed.
              ValueListenableBuilder(
                valueListenable: _depth.pages,
                builder: (context, pages, child) =>
                    pages == 0 ? child! : const SizedBox.shrink(),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(height: AppMetric.divider, color: c.divider),
                    Padding(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      child: Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: AppInteractiveSurface(
                          key: const ValueKey('desktop-panel-done'),
                          semanticLabel: AppStrings.t(
                            AppStringKeys.addMembersDone,
                          ),
                          onTap: () => Navigator.of(context).pop(),
                          borderRadius: BorderRadius.circular(
                            AppRadius.control,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.xl,
                              vertical: AppSpacing.sm,
                            ),
                            child: Text(
                              AppStrings.t(AppStringKeys.addMembersDone),
                              style: AppTextStyle.callout(
                                AppTheme.brand,
                                weight: AppTextWeight.medium,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
