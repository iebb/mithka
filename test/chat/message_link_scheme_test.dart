//
//  message_link_scheme_test.dart
//
//  A URL in a message body is one link, scheme included, the way the
//  reference client's Linkify pass covers it: even when an entity boundary
//  falls inside the run (a bold word touching it, a `Url` entity that only
//  covers the host), every piece of the URL — `https://` first — is styled
//  and tappable as the full link.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/messages/message_bubble.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/app_theme.dart';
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
        query: (request) async => switch (request['@type']) {
          'getCustomEmojiStickers' => <String, dynamic>{
            '@type': 'stickers',
            'stickers': const <Map<String, dynamic>>[],
          },
          _ => throw StateError('Unexpected TDLib request: $request'),
        },
        send: (_) async {},
        updates: updates.stream,
      ),
    );
  });

  tearDownAll(() => updates.close());

  Future<void> pumpBubble(
    WidgetTester tester,
    String text, {
    List<MessageTextEntity> entities = const [],
  }) async {
    SharedPreferences.setMockInitialValues(const {});
    final preferences = await SharedPreferences.getInstance();
    final theme = ThemeController(preferences);
    addTearDown(theme.dispose);
    final message = ChatMessage(
      id: 7,
      isOutgoing: false,
      text: text,
      date: 1,
      textEntities: entities,
      contentType: 'messageText',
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
                onLongPress: (_, _, _) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }

  /// The styled link pieces of the painted paragraph, as (text, isLink,
  /// hasRecognizer).
  List<(String, bool, bool)> linkPieces(WidgetTester tester) {
    final rich = tester
        .widgetList<RichText>(find.byType(RichText))
        .firstWhere((r) => r.text.toPlainText().contains('example.com'));
    final out = <(String, bool, bool)>[];
    rich.text.visitChildren((span) {
      if (span is TextSpan && (span.text ?? '').isNotEmpty) {
        final color = span.style?.color;
        final isLink = color == AppColors.light.linkBlue;
        out.add((span.text!, isLink, span.recognizer != null));
      }
      return true;
    });
    return out;
  }

  testWidgets('a bold word touching a URL keeps the whole link, scheme too', (
    tester,
  ) async {
    const text = '看https://example.com/abc这里';
    // Bold covers "看https" — an entity boundary lands inside the URL, after
    // "https" (the URL itself runs from index 1).
    await pumpBubble(
      tester,
      text,
      entities: const [
        MessageTextEntity(offset: 0, length: 7, type: 'textEntityTypeBold'),
        MessageTextEntity(offset: 1, length: 23, type: 'textEntityTypeUrl'),
      ],
    );
    final pieces = linkPieces(tester);
    final linkText = pieces.where((p) => p.$2).map((p) => p.$1).join();
    expect(
      linkText,
      'https://example.com/abc',
      reason:
          'every piece of the URL, the scheme included, is the link: $pieces',
    );
    for (final piece in pieces.where((p) => p.$2)) {
      expect(piece.$3, isTrue, reason: 'piece "${piece.$1}" is tappable');
    }
    expect(
      pieces.any((p) => p.$1.startsWith('https') && p.$3),
      isTrue,
      reason: 'the "https:" fragment before the boundary is still the link',
    );
  });

  testWidgets('a Url entity that covers only the host still links the scheme', (
    tester,
  ) async {
    const text = '打开 https://example.com/abc 看看';
    final start = text.indexOf('https');
    // TDLib-style entity that (wrongly) starts after the scheme.
    await pumpBubble(
      tester,
      text,
      entities: const [
        MessageTextEntity(offset: 11, length: 15, type: 'textEntityTypeUrl'),
      ],
    );
    final pieces = linkPieces(tester);
    final linkText = pieces.where((p) => p.$2).map((p) => p.$1).join();
    expect(
      linkText,
      'https://example.com/abc',
      reason: 'the scheme fragment joins the link: $pieces (start=$start)',
    );
    expect(
      pieces.any((p) => p.$1.trimLeft() == 'https://' && p.$3),
      isTrue,
      reason: 'the leading https:// is tappable as the link',
    );
  });

  testWidgets('a text-link label keeps its own target, not a raw URL', (
    tester,
  ) async {
    const text = '打开 https://example.com 看看';
    await pumpBubble(
      tester,
      text,
      entities: const [
        MessageTextEntity(
          offset: 3,
          length: 19,
          type: 'textEntityTypeTextUrl',
          url: 'https://example.com/hidden',
        ),
      ],
    );
    final pieces = linkPieces(tester);
    final linkText = pieces.where((p) => p.$2).map((p) => p.$1).join();
    expect(linkText, 'https://example.com');
    expect(pieces.where((p) => p.$2).every((p) => p.$3), isTrue);
  });
}
