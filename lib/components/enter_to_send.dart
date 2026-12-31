//
//  enter_to_send.dart
//
//  What Enter does in a box that sends a message or a comment.
//

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../platform/adaptive_platform.dart';
import '../theme/theme_controller.dart';

class SendMessageIntent extends Intent {
  const SendMessageIntent();
}

class InsertLineBreakIntent extends Intent {
  const InsertLineBreakIntent();
}

/// Enter sends or starts a new line, as the user chose; Control+Enter does the
/// other one, and Command+Enter always sends on a Mac. Shift+Enter is left to
/// the text field, which starts a new line.
Map<ShortcutActivator, Intent> enterToSendShortcuts({
  required bool enterToSend,
  required bool macOS,
}) {
  const send = SendMessageIntent();
  const lineBreak = InsertLineBreakIntent();
  return {
    for (final key in const [
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.numpadEnter,
    ]) ...{
      SingleActivator(key): enterToSend ? send : lineBreak,
      SingleActivator(key, control: true): enterToSend ? lineBreak : send,
      if (macOS) SingleActivator(key, meta: true, includeRepeats: false): send,
    },
  };
}

/// Gives a small message box the same Enter key as the main one.
///
/// Only a hardware keyboard needs it. On a phone the box keeps the send key of
/// its on-screen keyboard; pass [action] to the text field for both.
class EnterToSend extends StatelessWidget {
  const EnterToSend({
    super.key,
    required this.controller,
    required this.onSend,
    required this.child,
  });

  final TextEditingController controller;
  final VoidCallback onSend;
  final Widget child;

  static TextInputAction get action => isDesktopTargetPlatform()
      ? TextInputAction.newline
      : TextInputAction.send;

  @override
  Widget build(BuildContext context) {
    if (!isDesktopTargetPlatform()) return child;
    final enterToSend =
        context.select<ThemeController?, bool?>((t) => t?.enterToSend) ?? true;
    return Shortcuts(
      shortcuts: enterToSendShortcuts(
        enterToSend: enterToSend,
        macOS: defaultTargetPlatform == TargetPlatform.macOS,
      ),
      child: Actions(
        actions: {
          SendMessageIntent: _UnlessComposing<SendMessageIntent>(
            controller,
            onSend,
          ),
          InsertLineBreakIntent: _UnlessComposing<InsertLineBreakIntent>(
            controller,
            _insertLineBreak,
          ),
        },
        child: child,
      ),
    );
  }

  void _insertLineBreak() {
    final value = controller.value;
    final at = value.selection.isValid
        ? value.selection
        : TextSelection.collapsed(offset: value.text.length);
    controller.value = TextEditingValue(
      text: value.text.replaceRange(at.start, at.end, '\n'),
      selection: TextSelection.collapsed(offset: at.start + 1),
    );
  }
}

/// Enter confirms the word being composed first, as in Chinese or Japanese.
class _UnlessComposing<T extends Intent> extends Action<T> {
  _UnlessComposing(this.controller, this.run);

  final TextEditingController controller;
  final VoidCallback run;

  @override
  bool isEnabled(T intent) {
    final composing = controller.value.composing;
    return !composing.isValid || composing.isCollapsed;
  }

  @override
  Object? invoke(T intent) {
    run();
    return null;
  }
}
