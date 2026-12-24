import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/app/desktop/desktop_panel_dialog.dart';
import 'package:mithka/components/app_interactive_surface.dart';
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

  testWidgets('a menu is walked with the arrows and gives the caret back', (
    tester,
  ) async {
    final field = FocusNode();
    addTearDown(field.dispose);
    final ran = <String>[];
    var sent = 0;
    var open = true;
    late StateSetter rebuild;
    Widget command(String name) => AppInteractiveSurface(
      semanticLabel: name,
      onTap: () {
        ran.add(name);
        rebuild(() => open = false);
      },
      child: SizedBox(width: 200, height: 30, child: Text(name)),
    );
    await tester.pumpWidget(
      host(
        Column(
          children: [
            TextField(
              focusNode: field,
              autofocus: true,
              onSubmitted: (_) => sent++,
            ),
            StatefulBuilder(
              builder: (context, setState) {
                rebuild = setState;
                return !open
                    ? const SizedBox()
                    : EscapeToDismiss.menu(
                        onDismiss: () => setState(() => open = false),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(children: [command('like'), command('love')]),
                            command('reply'),
                            command('copy'),
                          ],
                        ),
                      );
              },
            ),
          ],
        ),
      ),
    );
    await tester.pump();

    // Nothing is picked yet: Enter reaches neither the message nor a command.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect((sent, ran.length, field.hasFocus), (0, 0, true));

    Future<String?> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pump();
      return FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<AppInteractiveSurface>()
          ?.semanticLabel;
    }

    expect(await press(LogicalKeyboardKey.arrowDown), 'like');
    expect(await press(LogicalKeyboardKey.arrowRight), 'love');
    expect(await press(LogicalKeyboardKey.arrowDown), 'reply');
    expect(await press(LogicalKeyboardKey.tab), 'copy');
    expect(await press(LogicalKeyboardKey.arrowDown), 'like');
    expect(await press(LogicalKeyboardKey.arrowUp), 'copy');

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(ran, ['copy']);
    expect(field.hasFocus, isTrue);
  });

  testWidgets('results under a search field leave Enter to the text', (
    tester,
  ) async {
    final field = FocusNode();
    addTearDown(field.dispose);
    final opened = <String>[];
    var searched = 0;
    await tester.pumpWidget(
      host(
        Column(
          children: [
            TextField(
              focusNode: field,
              autofocus: true,
              onSubmitted: (_) {
                searched++;
                field.requestFocus();
              },
            ),
            EscapeToDismiss.menu(
              field: field,
              onDismiss: () {},
              child: Column(
                children: [
                  for (final name in ['first', 'second'])
                    AppInteractiveSurface(
                      semanticLabel: name,
                      onTap: () => opened.add(name),
                      child: SizedBox(
                        width: 200,
                        height: 30,
                        child: Text(name),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(field.hasFocus, isTrue);

    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect((searched, opened.length), (1, 0));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(field.hasFocus, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(field.hasFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(opened, ['first']);
  });
}
