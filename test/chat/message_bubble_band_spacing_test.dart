//
//  message_bubble_band_spacing_test.dart
//
//  A bubble with chips hanging on the outside band leaves the same breathing
//  room as one without: the band fills the row's own bottom gap instead of
//  stacking a fresh 19dp reserve on top of both 7dp paddings, which read as a
//  hole between two consecutive messages.
//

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

  late StreamController<Map<String, dynamic>> updates;

  setUpAll(() {
    updates = StreamController<Map<String, dynamic>>.broadcast();
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 1,
        accountUserId: 1,
        query: (_) async => <String, dynamic>{'@type': 'ok'},
        send: (_) async {},
        updates: updates.stream,
      ),
    );
  });

  tearDownAll(() => updates.close());

  setUp(() => SharedPreferences.setMockInitialValues(const {}));

  ChatMessage message({int id = 1, int comments = 0, int views = 0}) =>
      ChatMessage(
        id: id,
        isOutgoing: false,
        text: 'hello',
        date: 1700000000,
        contentType: 'messageText',
        senderId: 2,
        senderName: 'Ada',
        commentCount: comments,
        viewCount: views,
      );

  Future<void> pumpPair(
    WidgetTester tester, {
    required ChatMessage first,
    required bool isGroup,
  }) async {
    final theme = ThemeController(await SharedPreferences.getInstance());
    addTearDown(theme.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
        child: MaterialApp(
          home: Scaffold(
            body: ListView(
              padding: const EdgeInsets.all(12),
              children: [
                MessageBubble(
                  message: first,
                  peerTitle: 'Channel',
                  isGroup: isGroup,
                  meId: 1,
                ),
                MessageBubble(
                  message: message(id: 2),
                  peerTitle: 'Channel',
                  isGroup: isGroup,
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

  double gapBetween(WidgetTester tester, int firstId, int secondId) {
    final first = tester.getRect(
      find.byKey(ValueKey('messageTextBubble-$firstId')),
    );
    final second = tester.getRect(
      find.byKey(ValueKey('messageTextBubble-$secondId')),
    );
    return second.top - first.bottom;
  }

  testWidgets('a reply-count chip adds one chip row, not a hole', (
    tester,
  ) async {
    await pumpPair(tester, first: message(), isGroup: true);
    final plain = gapBetween(tester, 1, 2);

    await pumpPair(tester, first: message(comments: 3), isGroup: true);
    final banded = gapBetween(tester, 1, 2);

    expect(
      banded - plain,
      lessThanOrEqualTo(16),
      reason: 'the chip row is 16dp plus its 4dp of air, not a reserved strip',
    );
    expect(
      banded - plain,
      greaterThanOrEqualTo(8),
      reason: 'the chip still needs its own 16dp of height',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a channel post counter band keeps the same rhythm', (
    tester,
  ) async {
    await pumpPair(tester, first: message(), isGroup: true);
    final plain = gapBetween(tester, 1, 2);

    await pumpPair(tester, first: message(views: 1200), isGroup: true);
    final banded = gapBetween(tester, 1, 2);

    expect(banded - plain, lessThanOrEqualTo(14));
    expect(tester.takeException(), isNull);
  });
}
