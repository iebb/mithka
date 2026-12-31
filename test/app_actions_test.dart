import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/components/app_actions.dart';

void main() {
  testWidgets('Tab leaves a pane that has nothing to focus', (tester) async {
    final list = FocusNode();
    addTearDown(list.dispose);
    await tester.pumpWidget(
      MaterialApp(
        actions: appActions,
        home: Row(
          children: [
            Focus(
              focusNode: list,
              child: const SizedBox(width: 100, height: 100),
            ),
            Expanded(
              child: Navigator(
                onGenerateRoute: (_) => MaterialPageRoute<void>(
                  builder: (_) => const Text('No chat is open'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(list.hasFocus, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(list.hasFocus, isTrue);
  });
}
