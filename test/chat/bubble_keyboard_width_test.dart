//
//  bubble_keyboard_width_test.dart
//
//  A message that carries an inline keyboard stretches its bubble to the
//  keyboard's width: the two read as one surface, the way Telegram draws it,
//  instead of a narrow bubble with a wide button row hanging off it.
//

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/messages/message_bubble.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

ChatMessage _message({required bool withButtons}) => ChatMessage(
  id: 7,
  isOutgoing: true,
  text: 'ok',
  date: 1700000000,
  contentType: 'messageText',
  senderId: 1,
  buttonRows: withButtons
      ? [
          [
            const MessageButton(
              text: 'Yes',
              type: 'inlineKeyboardButtonTypeCallback',
            ),
            const MessageButton(
              text: 'No',
              type: 'inlineKeyboardButtonTypeCallback',
            ),
          ],
        ]
      : const [],
);

Future<void> _pump(WidgetTester tester, ChatMessage message) async {
  SharedPreferences.setMockInitialValues(const {});
  final theme = ThemeController(await SharedPreferences.getInstance());
  addTearDown(theme.dispose);
  tester.view
    ..physicalSize = const Size(1200, 2400)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider<ThemeController>.value(
      value: theme,
      child: MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              MessageBubble(
                message: message,
                peerTitle: 'Chat',
                isGroup: false,
                meId: 1,
              ),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  testWidgets('the bubble ends up as wide as its keyboard', (tester) async {
    await _pump(tester, _message(withButtons: true));
    final text = tester.getRect(
      find.byKey(const ValueKey('messageTextBubble-7')),
    );
    final button = tester.getRect(
      find.byKey(const ValueKey('message-button-Yes')),
    );
    final row = tester.getRect(find.byKey(const ValueKey('message-button-No')));
    // The keyboard spans both cells and the gap between them.
    final keyboardWidth = row.right - button.left;
    expect(text.width, greaterThanOrEqualTo(keyboardWidth - 4));
  });

  testWidgets('without buttons a short bubble stays narrow', (tester) async {
    await _pump(tester, _message(withButtons: false));
    final text = tester.getRect(
      find.byKey(const ValueKey('messageTextBubble-7')),
    );
    expect(text.width, lessThan(300));
  });
}
