import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/chat_view_model.dart';
import 'package:mithka/chat/media/media_prefetch.dart';
import 'package:mithka/chat/media/self_destruct_viewer.dart';
import 'package:mithka/tdlib/message_self_destruct.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/app_theme.dart';

Map<String, dynamic> _photo({
  required int id,
  String type = 'messageSelfDestructTypeImmediately',
  double openedFor = 0,
  bool outgoing = false,
}) => {
  '@type': 'message',
  'id': id,
  'chat_id': 7,
  'date': 1798150000,
  'is_outgoing': outgoing,
  'self_destruct_type': {'@type': type, 'self_destruct_time': 10},
  'self_destruct_in': openedFor,
  'content': {
    '@type': 'messagePhoto',
    'is_secret': true,
    'caption': {'@type': 'formattedText', 'text': ''},
    'photo': {
      '@type': 'photo',
      'sizes': [
        {
          '@type': 'photoSize',
          'width': 800,
          'height': 600,
          'photo': {'@type': 'file', 'id': 5, 'size': 10},
        },
      ],
    },
  },
};

void main() {
  test('nothing but its own viewer can reach the picture', () {
    final raw = _photo(id: 1);
    final message = TDParse.message(raw)!;
    expect(message.selfDestruct?.viewOnce, isTrue);
    expect(message.image, isNull);
    expect(message.previewImage, isNull);
    expect(message.isAlbumVisualMedia, isFalse);
    expect(
      MediaPrefetch.candidatesOfTdContent(
        raw['content'] as Map<String, dynamic>,
      ),
      isEmpty,
    );
  });

  test('a timed photo keeps its seconds, a sent one stays visible', () {
    final timed = TDParse.message(
      _photo(id: 2, type: 'messageSelfDestructTypeTimer', openedFor: 4.5),
    )!;
    expect(timed.selfDestruct?.seconds, 10);
    expect(timed.selfDestruct?.left, 4.5);
    final sent = TDParse.message(_photo(id: 3, outgoing: true))!;
    expect(sent.selfDestruct, isNull);
    expect(sent.image, isNotNull);
  });

  test('what was opened once is gone, here and after a restart', () {
    final message = TDParse.message(_photo(id: 4))!;
    MessageSelfDestruct.markSpent(message);
    final again = TDParse.message(_photo(id: 4))!;
    expect(again.selfDestruct, isNull);
    expect(again.image, isNull);
    expect(again.contentType, 'messageExpiredPhoto');
    final restarted = TDParse.message(_photo(id: 5, openedFor: 100))!;
    expect(restarted.contentType, 'messageExpiredPhoto');
  });

  test('the picture leaves the chat when Telegram says it expired', () {
    for (final type in ['messageExpiredPhoto', 'messageExpiredVideo']) {
      expect(
        mediaContentUpdateNeedsRefresh(contentType: type, isSending: false),
        isTrue,
      );
    }
  });

  testWidgets('a picture that never arrived counts as not opened', (
    tester,
  ) async {
    var opened = 0;
    var spent = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: [AppColors.light]),
        home: SelfDestructViewer(
          media: TDParse.message(_photo(id: 6))!.selfDestruct!,
          accountSlot: 0,
          resolve: () async => null,
          onOpened: () => opened++,
          onSpent: () => spent++,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    expect((opened, spent), (0, 0));
  });
}
