import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/app/desktop/desktop_panel_dialog.dart';
import 'package:mithka/components/desktop_affordances.dart';
import 'package:mithka/theme/app_theme.dart';

void main() {
  Widget host(Widget child) => MaterialApp(
    theme: ThemeData(extensions: [AppColors.light]),
    home: Scaffold(body: child),
  );

  testWidgets('Esc dismisses while a text field keeps the focus', (
    tester,
  ) async {
    final field = FocusNode();
    addTearDown(field.dispose);
    var dismissed = 0;
    await tester.pumpWidget(
      host(
        EscapeToDismiss(
          onDismiss: () => dismissed++,
          child: TextField(focusNode: field, autofocus: true),
        ),
      ),
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(dismissed, 1);
    expect(field.hasFocus, isTrue);
  });

  testWidgets('Esc in a panel goes back a page, then closes it', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showDesktopPanel<void>(
              context,
              builder: (_) => Builder(
                builder: (inner) => TextButton(
                  onPressed: () => Navigator.of(inner).push(
                    MaterialPageRoute<void>(builder: (_) => const Text('two')),
                  ),
                  child: const Text('one'),
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('one'));
    await tester.pumpAndSettle();
    expect(find.text('two'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('two'), findsNothing);
    expect(find.text('one'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('one'), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });
}
