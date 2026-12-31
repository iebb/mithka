import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/components/enter_to_send.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final text = TextEditingController();
  var sent = 0;

  Future<void> show(WidgetTester tester, {required bool enterToSend}) async {
    SharedPreferences.setMockInitialValues({'enterToSend': enterToSend});
    final theme = ThemeController(await SharedPreferences.getInstance());
    addTearDown(theme.dispose);
    sent = 0;
    text.value = const TextEditingValue(
      text: 'hello',
      selection: TextSelection.collapsed(offset: 5),
    );
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: theme,
        child: MaterialApp(
          home: Scaffold(
            body: EnterToSend(
              controller: text,
              onSend: () => sent++,
              child: TextField(
                controller: text,
                autofocus: true,
                maxLines: 3,
                textInputAction: EnterToSend.action,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> enter(WidgetTester tester, {LogicalKeyboardKey? holding}) async {
    if (holding != null) await tester.sendKeyDownEvent(holding);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    if (holding != null) await tester.sendKeyUpEvent(holding);
    await tester.pump();
  }

  testWidgets(
    'Enter sends and Control+Enter starts a line, or the other way round',
    (tester) async {
      await show(tester, enterToSend: true);
      await enter(tester);
      expect((sent, text.text), (1, 'hello'));
      await enter(tester, holding: LogicalKeyboardKey.controlLeft);
      expect((sent, text.text), (1, 'hello\n'));

      await show(tester, enterToSend: false);
      await enter(tester);
      expect((sent, text.text), (0, 'hello\n'));
      await enter(tester, holding: LogicalKeyboardKey.controlLeft);
      expect(sent, 1);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('Shift+Enter and a word still being composed never send', (
    tester,
  ) async {
    await show(tester, enterToSend: true);
    await enter(tester, holding: LogicalKeyboardKey.shiftLeft);
    expect(sent, 0);
    text.value = text.value.copyWith(
      composing: const TextRange(start: 0, end: 5),
    );
    await enter(tester);
    expect(sent, 0);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
