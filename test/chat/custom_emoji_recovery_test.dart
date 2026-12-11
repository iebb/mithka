import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/stickers/custom_emoji.dart';
import 'package:mithka/components/photo_avatar.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_image_loader.dart';

void main() {
  const batchDelay = Duration(milliseconds: 40);
  final batches = <List<String>>[];
  late Future<List<Map<String, dynamic>>> Function(List<String>) answer;

  Map<String, dynamic> sticker(String id) => {
    'full_type': {'custom_emoji_id': id},
    'format': {'@type': 'stickerFormatWebp'},
    'sticker': {'id': int.parse(id)},
  };

  Widget cells(List<int> ids) => Directionality(
    textDirection: TextDirection.ltr,
    child: MediaQuery(
      data: const MediaQueryData(),
      child: Row(
        children: [
          for (final id in ids) CustomEmojiView(id: id, fallbackText: '🌟'),
        ],
      ),
    ),
  );

  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 1,
        accountUserId: 1,
        updates: const Stream.empty(),
        send: (_) async {},
        query: (request) async {
          if (request['@type'] != 'getCustomEmojiStickers') {
            throw StateError('Unexpected request: $request');
          }
          final ids = List<String>.from(request['custom_emoji_ids'] as List);
          batches.add(ids);
          return {'@type': 'stickers', 'stickers': await answer(ids)};
        },
      ),
    );
  });

  setUp(() {
    batches.clear();
    CustomEmojiCenter.shared.reset();
    for (final id in [11, 12]) {
      TdFileCenter.shared.rememberForTest(1, id, 'assets/app_icon.png');
    }
  });

  testWidgets('visible cells share one lookup and retry only missing IDs', (
    tester,
  ) async {
    final first = Completer<List<Map<String, dynamic>>>();
    answer = (ids) async =>
        batches.length == 1 ? await first.future : [sticker('12')];
    await tester.pumpWidget(cells([11, 12]));
    await tester.pump(batchDelay);
    await tester.pumpWidget(cells([11, 12, 12]));
    await tester.pump(batchDelay);
    expect(find.text('🌟'), findsNWidgets(3));
    expect(batches, [
      ['11', '12'],
    ]);

    first.complete([
      sticker('11'),
      {
        'full_type': {'custom_emoji_id': '12'},
      },
    ]);
    await tester.pump();
    await tester.pump();
    expect(find.byType(TDImage), findsOneWidget);
    expect(find.text('🌟'), findsNWidgets(2));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(batchDelay);
    await tester.pump();
    expect(batches, [
      ['11', '12'],
      ['12'],
    ]);
    expect(find.byType(TDImage), findsNWidgets(3));
    expect(find.text('🌟'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'failed lookup keeps the glyph, stops retrying, and recovers on reopen',
    (tester) async {
      answer = (_) async => throw StateError('temporarily unavailable');
      await tester.pumpWidget(cells([11]));
      await tester.pump(batchDelay);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(batchDelay);
      await tester.pump(const Duration(seconds: 10));
      expect(batches.length, 2);
      expect(find.text('🌟'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      answer = (_) async => [sticker('11')];
      await tester.pumpWidget(cells([11]));
      await tester.pump(batchDelay);
      await tester.pump();
      expect(find.byType(TDImage), findsOneWidget);
      expect(batches.length, 3);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
