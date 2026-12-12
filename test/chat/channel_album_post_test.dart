//
//  channel_album_post_test.dart
//
//  A channel post's card bottom belongs to its band (views, forwards, and the
//  comment row when the post has one). The clock has to live there too instead
//  of tucking itself into the caption's corner and reading as a second footer,
//  and the channel's avatar hangs beside the FIRST line of the post — the
//  artwork — not beside the caption's last line.
//

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/messages/image_media_album_bubble.dart';
import 'package:mithka/components/photo_avatar.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _cardKey = ValueKey('messageImageAlbumCard-1');

ChatMessage _photo(int id, {String text = ''}) => ChatMessage(
  id: id,
  isOutgoing: false,
  senderId: 7,
  senderName: 'Channel',
  senderIsChat: true,
  text: text,
  date: 1700000000 + id,
  contentType: 'messagePhoto',
  mediaAlbumId: 91,
  image: TdFileRef(id: id),
  imageWidth: 320,
  imageHeight: 240,
);

Widget _album({
  required bool isChannelPost,
  bool channelHasLinkedDiscussion = false,
  String caption =
      'A caption long enough to wrap over a line or two in the card, so the '
      'clock has a line that could hold it and the avatar has room to sit '
      'next to the wrong row.',
}) => ImageMediaAlbumBubble(
  messages: [
    _photo(1, text: caption),
    _photo(2),
    _photo(3),
  ],
  peerTitle: 'Channel',
  isGroup: true,
  showChannelPostStats: isChannelPost,
  isChannelPost: isChannelPost,
  channelHasLinkedDiscussion: channelHasLinkedDiscussion,
  showCommentAttachment: isChannelPost,
  meId: 42,
  imageBuilder: (_, message, _, _) => const ColoredBox(color: Colors.blue),
);

Future<void> _pump(WidgetTester tester, Widget child) async {
  SharedPreferences.setMockInitialValues({
    'alwaysShowMessageTime': true,
    'showChannelPostStats': true,
  });
  final theme = ThemeController(await SharedPreferences.getInstance());
  addTearDown(theme.dispose);
  tester.view
    ..physicalSize = const Size(1170, 2532)
    ..devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider<ThemeController>.value(
      value: theme,
      child: MaterialApp(
        theme: ThemeData(extensions: [AppColors.light]),
        locale: const Locale('en'),
        localizationsDelegates: const [AppLocalizations.delegate],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: 340, child: child),
          ),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  testWidgets('a channel post keeps its clock in the band, not the caption', (
    tester,
  ) async {
    await _pump(tester, _album(isChannelPost: true));

    final card = tester.getRect(find.byKey(_cardKey));
    expect(
      find.byKey(const ValueKey('messageAlbumCaptionClock')),
      findsNothing,
      reason: 'a channel post never parks the clock inside its caption',
    );
    final bandClock = find.byKey(const ValueKey('messageAlbumBandClock'));
    expect(bandClock, findsOneWidget);
    final clock = tester.getRect(bandClock);
    expect(
      clock.top,
      greaterThanOrEqualTo(card.bottom - 0.5),
      reason: 'the clock is in the band under the card, not in the card',
    );
    expect(
      clock.top - card.bottom,
      closeTo(2, 1.5),
      reason: 'the band clock hangs the 2px a bare album keeps',
    );
  });

  testWidgets('a group album keeps the clock inside its caption', (
    tester,
  ) async {
    // The channel rule must not leak into an ordinary group album.
    await _pump(tester, _album(isChannelPost: false));

    final card = tester.getRect(find.byKey(_cardKey));
    final captionClock = find.byKey(const ValueKey('messageAlbumCaptionClock'));
    expect(captionClock, findsOneWidget);
    final clock = tester.getRect(captionClock);
    expect(clock.top, greaterThan(card.center.dy));
    expect(clock.bottom, lessThanOrEqualTo(card.bottom + 0.5));
  });

  testWidgets('a channel post with a comment row keeps the band clock', (
    tester,
  ) async {
    await _pump(
      tester,
      _album(isChannelPost: true, channelHasLinkedDiscussion: true),
    );

    expect(
      find.byKey(const ValueKey('messageAlbumCaptionClock')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('messageAlbumBandClock')), findsOneWidget);
  });

  testWidgets('the channel avatar hangs beside the artwork, not the caption', (
    tester,
  ) async {
    await _pump(tester, _album(isChannelPost: true));

    final card = tester.getRect(find.byKey(_cardKey));
    final header = tester.getRect(
      find.byKey(const ValueKey('messageSenderHeader-1')),
    );
    final avatar = tester.getRect(find.byType(PhotoAvatar));
    // Top-aligned with the post's first line — the channel name above the card,
    // exactly where a text bubble's avatar sits.
    expect(
      (avatar.top - header.top).abs(),
      lessThan(12),
      reason: 'the avatar lines up with the sender header, not the caption',
    );
    expect(avatar.top, lessThan(card.top));
    expect(
      avatar.center.dy,
      lessThan(card.center.dy),
      reason: 'the face must not drift down beside the caption',
    );
  });
}
