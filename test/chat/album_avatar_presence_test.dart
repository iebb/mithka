//
//  album_avatar_presence_test.dart
//
//  The album avatar carries the same presence dot a single-message bubble
//  shows, gated on showAvatarOnlineStatus: a group album reads the FIRST
//  sender's presence, a private-chat album the peer's. With the setting off,
//  or on an outgoing album, the avatar draws no dot at all.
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

ChatMessage _photo(
  int id, {
  bool outgoing = false,
  AvatarPresence presence = AvatarPresence.none,
}) => ChatMessage(
  id: id,
  isOutgoing: outgoing,
  senderId: outgoing ? 1 : 7,
  senderName: outgoing ? null : 'Alice',
  senderPresence: presence,
  text: '',
  date: 1700000000 + id,
  contentType: 'messagePhoto',
  mediaAlbumId: 91,
  image: TdFileRef(id: id),
  imageWidth: 320,
  imageHeight: 240,
);

Future<void> _pump(
  WidgetTester tester, {
  required bool isGroup,
  required bool showAvatarOnlineStatus,
  bool outgoing = false,
  AvatarPresence firstPresence = AvatarPresence.none,
  AvatarPresence secondPresence = AvatarPresence.none,
  AvatarPresence peerPresence = AvatarPresence.none,
}) async {
  SharedPreferences.setMockInitialValues(const {});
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
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 340,
              child: ImageMediaAlbumBubble(
                messages: [
                  _photo(1, outgoing: outgoing, presence: firstPresence),
                  _photo(2, outgoing: outgoing, presence: secondPresence),
                ],
                peerTitle: isGroup ? 'Group' : 'Alice',
                isGroup: isGroup,
                meId: 1,
                showAvatarOnlineStatus: showAvatarOnlineStatus,
                peerPresence: peerPresence,
                imageBuilder: (_, message, _, _) =>
                    const ColoredBox(color: Colors.blue),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 100));
}

AvatarPresence _avatarPresence(WidgetTester tester) =>
    tester.widget<PhotoAvatar>(find.byType(PhotoAvatar).first).onlinePresence;

void main() {
  testWidgets('a group album dots the FIRST sender, not the rest', (
    tester,
  ) async {
    await _pump(
      tester,
      isGroup: true,
      showAvatarOnlineStatus: true,
      firstPresence: AvatarPresence.online,
      secondPresence: AvatarPresence.within15Minutes,
      peerPresence: AvatarPresence.within30Minutes,
    );

    expect(_avatarPresence(tester), AvatarPresence.online);
    expect(
      find.byKey(const ValueKey('avatar-presence-online')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('avatar-presence-within15Minutes')),
      findsNothing,
      reason: 'the second tile\'s presence must not stand in for the first',
    );
    expect(
      find.byKey(const ValueKey('avatar-presence-within30Minutes')),
      findsNothing,
      reason: 'a group album reads the sender, never the chat peer',
    );
  });

  testWidgets('a private-chat album dots the peer, not the sender cache', (
    tester,
  ) async {
    await _pump(
      tester,
      isGroup: false,
      showAvatarOnlineStatus: true,
      firstPresence: AvatarPresence.online,
      peerPresence: AvatarPresence.within30Minutes,
    );

    expect(_avatarPresence(tester), AvatarPresence.within30Minutes);
    expect(
      find.byKey(const ValueKey('avatar-presence-within30Minutes')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('avatar-presence-online')),
      findsNothing,
      reason: 'the private album reads the peer presence, not senderPresence',
    );
  });

  testWidgets('with the setting off the album avatar draws no dot', (
    tester,
  ) async {
    for (final isGroup in [true, false]) {
      await _pump(
        tester,
        isGroup: isGroup,
        showAvatarOnlineStatus: false,
        firstPresence: AvatarPresence.online,
        peerPresence: AvatarPresence.online,
      );

      expect(_avatarPresence(tester), AvatarPresence.none);
      expect(
        find.byKey(const ValueKey('avatar-presence-online')),
        findsNothing,
      );
    }
  });

  testWidgets('an outgoing album never dots its own avatar', (tester) async {
    for (final isGroup in [true, false]) {
      await _pump(
        tester,
        isGroup: isGroup,
        showAvatarOnlineStatus: true,
        outgoing: true,
        firstPresence: AvatarPresence.online,
        peerPresence: AvatarPresence.online,
      );

      expect(_avatarPresence(tester), AvatarPresence.none);
      expect(
        find.byKey(const ValueKey('avatar-presence-online')),
        findsNothing,
      );
    }
  });
}
