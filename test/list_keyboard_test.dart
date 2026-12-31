import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/components/app_interactive_surface.dart';
import 'package:mithka/components/list_keyboard.dart';
import 'package:mithka/theme/app_theme.dart';

void main() {
  testWidgets('a long list is one Tab stop with its own arrows', (
    tester,
  ) async {
    final scroll = ScrollController();
    final after = FocusNode();
    addTearDown(scroll.dispose);
    addTearDown(after.dispose);
    final opened = <Object>[];
    final menus = <Object>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          platform: TargetPlatform.macOS,
          extensions: [AppColors.light],
        ),
        home: Column(
          children: [
            SizedBox(
              height: 300,
              child: ListKeyboard(
                scroll: scroll,
                child: ListView.builder(
                  controller: scroll,
                  itemCount: 40,
                  itemBuilder: (_, index) => ListKeyboardRow(
                    id: index,
                    selected: index == 2,
                    onOpen: () => opened.add(index),
                    onMenu: (_) => menus.add(index),
                    child: SizedBox(height: 60, child: Text('row $index')),
                  ),
                ),
              ),
            ),
            Focus(focusNode: after, child: const SizedBox(height: 40)),
          ],
        ),
      ),
    );
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pump();
      await tester.pump();
    }

    // It starts at the open one.
    await press(LogicalKeyboardKey.tab);
    await press(LogicalKeyboardKey.enter);
    expect(opened, [2]);

    // The list follows the arrows.
    for (var i = 0; i < 6; i++) {
      await press(LogicalKeyboardKey.arrowDown);
    }
    await press(LogicalKeyboardKey.enter);
    expect(opened.last, 8);
    expect(scroll.offset, 9 * 60 - 300);

    await press(LogicalKeyboardKey.end);
    await press(LogicalKeyboardKey.enter);
    expect(opened.last, 39);
    await press(LogicalKeyboardKey.home);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await press(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(menus, [0]);
    expect(opened.last, 39);

    await press(LogicalKeyboardKey.tab);
    expect(after.hasPrimaryFocus, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('the search field above leads into the rows and back', (
    tester,
  ) async {
    final field = FocusNode();
    addTearDown(field.dispose);
    final opened = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          platform: TargetPlatform.macOS,
          extensions: [AppColors.light],
        ),
        home: Scaffold(
          body: Column(
            children: [
              TextField(focusNode: field, autofocus: true),
              Expanded(
                child: ListKeyboard(
                  field: field,
                  child: ListView.builder(
                    itemCount: 40,
                    itemBuilder: (_, index) => ListKeyboardRow(
                      id: index,
                      child: AppInteractiveSurface(
                        onTap: () => opened.add(index),
                        child: SizedBox(height: 60, child: Text('$index')),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pump();
    }

    await press(LogicalKeyboardKey.arrowDown);
    expect(field.hasFocus, isFalse);
    await press(LogicalKeyboardKey.arrowDown);
    await press(LogicalKeyboardKey.enter);
    expect(opened, [1], reason: 'Enter does what a click on the row does');
    await press(LogicalKeyboardKey.arrowUp);
    await press(LogicalKeyboardKey.arrowUp);
    expect(field.hasFocus, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
