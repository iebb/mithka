//
//  media_album_grid_test.dart
//
//  Telegram albums never hide a member behind a "+N" cover: every item the
//  album carries is rendered as its own tile, both in chat bubbles and in the
//  channel/moments feed.
//

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/messages/image_media_album_bubble.dart';
import 'package:mithka/chat/messages/media_album_layout.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/moments/moments_view.dart';
import 'package:mithka/tdlib/td_image_loader.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

int _fileId(int id) => 9000 + id;

ChatMessage _photo(int id) => ChatMessage(
  id: id,
  chatId: -1001234,
  isOutgoing: false,
  senderId: 7,
  senderName: 'Channel',
  senderIsChat: true,
  text: '',
  date: 1700000000 + id,
  contentType: 'messagePhoto',
  mediaAlbumId: 91,
  image: TdFileRef(id: _fileId(id)),
  imageWidth: 320,
  imageHeight: 240,
);

Future<void> _pump(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(390, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final theme = ThemeController(await SharedPreferences.getInstance());
  addTearDown(theme.dispose);
  await tester.pumpWidget(
    ChangeNotifierProvider<ThemeController>.value(
      value: theme,
      child: MaterialApp(
        theme: ThemeData(extensions: [AppColors.light]),
        locale: const Locale('en'),
        localizationsDelegates: const [AppLocalizations.delegate],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(
              size: Size(390, 1600),
              disableAnimations: true,
            ),
            child: child,
          ),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  testWidgets('a ten-item album renders every tile without a +N cover', (
    tester,
  ) async {
    final messages = [for (var id = 1; id <= 10; id++) _photo(id)];
    await _pump(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 360,
          child: ImageMediaAlbumBubble(
            messages: messages,
            peerTitle: 'Chat',
            isGroup: false,
            meId: 42,
            imageBuilder: (_, _, _, _) => const ColoredBox(color: Colors.blue),
          ),
        ),
      ),
    );

    for (var id = 1; id <= 10; id++) {
      expect(
        find.byKey(ValueKey('messageImageAlbumTile-$id')),
        findsOneWidget,
        reason: 'album member $id',
      );
    }
    expect(find.textContaining('+'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('the album layout places every item the album carries', () {
    final layout = buildTelegramMediaAlbumLayout(
      items: [
        for (var i = 0; i < 10; i++)
          const MediaAlbumItem(width: 320, height: 240),
      ],
      maxWidth: 320,
      gap: 4,
    );
    expect(layout.tiles, hasLength(10));
    for (final tile in layout.tiles) {
      expect(tile.width, greaterThan(0));
      expect(tile.height, greaterThan(0));
    }
  });

  testWidgets('a channel album never covers a member with a +N mask', (
    tester,
  ) async {
    const pngBase64 =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';
    final messages = [for (var id = 1; id <= 10; id++) _photo(id)];
    final dir = Directory.systemTemp.createTempSync('mithka-album-grid');
    addTearDown(() => dir.deleteSync(recursive: true));
    for (final message in messages) {
      final file = File('${dir.path}/${message.id}.png')
        ..writeAsBytesSync(base64Decode(pngBase64));
      TdFileCenter.shared.rememberForTest(0, _fileId(message.id), file.path);
    }
    final channel = ChatSummary(
      id: -1001234,
      title: 'Channel',
      lastMessage: '',
      lastMessageId: 10,
      date: 1700000010,
      unreadCount: 0,
      order: 1,
      isMuted: false,
      kind: ChatKind.channel,
    );
    await _pump(
      tester,
      ChannelPostRow(
        post: ChannelPost(
          channel: channel,
          message: messages.first,
          accountSlot: 0,
          messages: messages,
        ),
        meName: 'Me',
        showInlineReply: false,
        showInlineComments: false,
      ),
    );

    for (var id = 1; id <= 10; id++) {
      expect(
        find.byKey(ValueKey('moments-media-$id')),
        findsOneWidget,
        reason: 'channel album member $id',
      );
    }
    expect(find.textContaining('+'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 30));
  });
}
