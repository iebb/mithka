//
//  message_button_pending_test.dart
//
//  A bot keyboard button inside a real bubble: only a callback button waits on
//  the server, its press is not repeatable while it waits, and the badge keeps
//  its corner on the full-width cell (the rail is added inside the same box, so
//  nothing about the keyboard moves).
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/messages/bot_button_pending.dart';
import 'package:mithka/chat/messages/message_bubble.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

ChatMessage _message(List<MessageButton> buttons) => ChatMessage(
  id: 7,
  isOutgoing: false,
  text: 'Pick one',
  date: 1700000000,
  contentType: 'messageText',
  senderId: 1,
  buttonRows: [buttons],
);

Future<void> _pump(
  WidgetTester tester,
  ChatMessage message, {
  required Future<void> Function(ChatMessage, MessageButton) onButtonTap,
}) async {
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
                peerTitle: 'Bot',
                isGroup: false,
                meId: 1,
                onButtonTap: onButtonTap,
              ),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 100));
}

Finder _railIn(Finder button) => find.descendant(
  of: button,
  matching: find.byWidgetPredicate(
    (widget) =>
        widget is CustomPaint &&
        widget.painter.runtimeType.toString() == '_PendingRailPainter',
  ),
);

void main() {
  testWidgets('a callback button waits, a URL button does not', (tester) async {
    final answer = Completer<void>();
    var taps = 0;
    await _pump(
      tester,
      _message(const [
        MessageButton(
          text: 'Confirm',
          type: 'inlineKeyboardButtonTypeCallback',
        ),
        MessageButton(
          text: 'Docs',
          type: 'inlineKeyboardButtonTypeUrl',
          url: 'https://t.me',
        ),
      ]),
      onButtonTap: (message, button) {
        taps++;
        return button.isCallback ? answer.future : Future<void>.value();
      },
    );

    final confirm = find.byKey(const ValueKey('message-button-Confirm'));
    final docs = find.byKey(const ValueKey('message-button-Docs'));
    expect(_railIn(confirm), findsNothing);

    await tester.tap(confirm);
    await tester.pump();
    expect(_railIn(confirm), findsOneWidget);
    expect(_railIn(docs), findsNothing);

    // A second press while the answer travels must not send it twice.
    await tester.tap(confirm);
    await tester.pump();
    expect(taps, 1);

    // A local button never shows the rail and stays repeatable.
    await tester.tap(docs);
    await tester.pump();
    expect(taps, 2);
    expect(_railIn(docs), findsNothing);

    answer.complete();
    await tester.pump();
    await tester.pump(botButtonPendingMinimum);
    await tester.pump();
    // The answer is back but no edit has landed: the button keeps waiting
    // instead of flashing its idle look before the new content arrives.
    expect(_railIn(confirm), findsOneWidget);
    await tester.pump(botButtonPendingSettleLimit);
    await tester.pump(botButtonPendingFade);
    await tester.pump();
    expect(_railIn(confirm), findsNothing);
  });

  testWidgets('the waiting button hands over to the edited keyboard', (
    tester,
  ) async {
    final answer = Completer<void>();
    final message = _message(const [
      MessageButton(text: 'Confirm', type: 'inlineKeyboardButtonTypeCallback'),
    ]);
    Future<void> tap(ChatMessage m, MessageButton b) => answer.future;
    await _pump(tester, message, onButtonTap: tap);
    final confirm = find.byKey(const ValueKey('message-button-Confirm'));

    await tester.tap(confirm);
    await tester.pump();
    expect(_railIn(confirm), findsOneWidget);

    answer.complete();
    await tester.pump();
    await tester.pump(botButtonPendingMinimum);
    await tester.pump();
    expect(_railIn(confirm), findsOneWidget);

    // The bot's edit replaces the keyboard: the rail fades straight into the
    // new state, with no idle frame in between.
    message.keyboardRevision++;
    await _pump(tester, message, onButtonTap: tap);
    expect(_railIn(confirm), findsOneWidget);
    await tester.pump(botButtonPendingFade);
    await tester.pump();
    expect(_railIn(confirm), findsNothing);
  });

  testWidgets('the badge stays in the cell corner while pending', (
    tester,
  ) async {
    final answer = Completer<void>();
    await _pump(
      tester,
      _message(const [
        MessageButton(
          text: 'Open',
          type: 'inlineKeyboardButtonTypeWebApp',
          url: 'https://t.me',
        ),
      ]),
      onButtonTap: (message, button) => answer.future,
    );
    final cell = tester.getRect(
      find.byKey(const ValueKey('message-button-Open')),
    );
    final badge = tester.getRect(
      find.byKey(const ValueKey('message-button-badge-Open')),
    );
    // The badge belongs to the cell's top-right corner, not to the label.
    expect(cell.right - badge.right, lessThan(10));
    expect(badge.top - cell.top, lessThan(10));
    answer.complete();
    await tester.pump(botButtonPendingMinimum);
  });
}
