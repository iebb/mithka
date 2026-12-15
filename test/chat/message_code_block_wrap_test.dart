// A code / shell block wraps at the bubble width instead of scrolling on one
// horizontal line. The reference client's pre block hid the tail of a long
// command off-screen behind a sideways drag; here every character is laid out
// and the block grows taller, never wider than the bubble.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/messages/message_bubble.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final updates = StreamController<Map<String, dynamic>>.broadcast();
  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async => switch (request['@type']) {
          'getCustomEmojiStickers' => {
            '@type': 'stickers',
            'stickers': const <Map<String, dynamic>>[],
          },
          _ => {'@type': 'ok'},
        },
        send: (_) async {},
        updates: updates.stream,
      ),
    );
  });
  tearDownAll(() async {
    await TdClient.shared.closeProxy();
    await updates.close();
  });

  Future<void> pumpCode(WidgetTester tester, String code) async {
    SharedPreferences.setMockInitialValues(const {});
    final theme = ThemeController(await SharedPreferences.getInstance());
    addTearDown(theme.dispose);
    final message = ChatMessage(
      id: 7,
      isOutgoing: false,
      text: code,
      date: 1,
      contentType: 'messageText',
      textEntities: [
        MessageTextEntity(
          offset: 0,
          length: code.length,
          type: 'textEntityTypePreCode',
          language: 'shell',
        ),
      ],
    );
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: MessageBubble(
                message: message,
                peerTitle: 'Chat',
                isGroup: false,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets(
    'a long code block wraps at the bubble width, no sideways scroll',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      // One unbreakable 252-char run: it must wrap by character at the bubble
      // width rather than ride a single horizontally-scrollable line.
      final long = 'abcdefghijklmnopqrstuvwxyz0123456789' * 7;
      await pumpCode(tester, long);
      final block = find.byKey(
        ValueKey('message-code-block-7-0-${long.length}'),
      );
      expect(block, findsOneWidget);

      // No horizontal scroll hides the tail of the command off-screen.
      expect(
        find.descendant(
          of: block,
          matching: find.byWidgetPredicate(
            (w) =>
                w is SingleChildScrollView &&
                w.scrollDirection == Axis.horizontal,
          ),
        ),
        findsNothing,
      );

      final longHeight = tester.getSize(block).height;
      // The block never grows wider than the bubble / screen.
      expect(tester.getSize(block).width, lessThanOrEqualTo(390));

      // A one-line code block is a single line tall; the long run wrapped onto
      // several lines, so it is clearly taller. Restoring the horizontal scroll
      // collapses it back to one line and this fails.
      await pumpCode(tester, 'ls');
      final shortBlock = find.byKey(const ValueKey('message-code-block-7-0-2'));
      expect(shortBlock, findsOneWidget);
      final shortHeight = tester.getSize(shortBlock).height;
      expect(longHeight, greaterThan(shortHeight * 1.5));
    },
  );
}
