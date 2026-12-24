//
//  discard_guard.dart
//
//  Asks before something typed is thrown away. It covers every way out of an
//  editor that carries no result: Cancel, Esc, a click outside the sheet, the
//  back gesture and, in a separate desktop window, the window's close button.
//

import 'package:flutter/widgets.dart';

import '../l10n/app_localizations.dart';
import 'confirm_dialog.dart';

class DiscardGuard extends StatefulWidget {
  const DiscardGuard({
    super.key,
    required this.hasContent,
    this.rebuildsWhileTyping = true,
    required this.child,
  });

  final bool Function() hasContent;

  /// False for an editor that does not rebuild on every change. It is then
  /// always asked at the moment of closing, which costs the swipe back.
  final bool rebuildsWhileTyping;
  final Widget child;

  /// The editor on screen, for the window that hosts it. A window's own close
  /// button never reaches the navigator.
  static final ValueNotifier<DiscardGuardState?> active = ValueNotifier(null);

  @override
  State<DiscardGuard> createState() => DiscardGuardState();
}

class DiscardGuardState extends State<DiscardGuard> {
  Future<bool>? _asking;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) DiscardGuard.active.value = this;
    });
  }

  @override
  void dispose() {
    if (identical(DiscardGuard.active.value, this)) {
      // Listeners may rebuild, which is not allowed while the tree unmounts.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (identical(DiscardGuard.active.value, this)) {
          DiscardGuard.active.value = null;
        }
      });
    }
    super.dispose();
  }

  /// True when the editor may close. A second attempt while the question is
  /// open waits for the same answer.
  Future<bool> mayClose() {
    if (!mounted || !widget.hasContent()) return Future.value(true);
    return _asking ??= confirmDialog(
      context,
      title: AppStringKeys.discardDraftTitle,
      message: AppStringKeys.discardDraftMessage,
      confirmText: AppStringKeys.discardDraftConfirm,
      cancelText: AppStringKeys.discardDraftKeep,
      destructive: true,
    ).whenComplete(() => _asking = null);
  }

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
    // An untouched page keeps the ordinary back swipe.
    canPop: widget.rebuildsWhileTyping && !widget.hasContent(),
    onPopInvokedWithResult: (didPop, _) async {
      if (didPop) return;
      final navigator = Navigator.of(context);
      if (await mayClose() && mounted) navigator.pop();
    },
    child: widget.child,
  );
}
