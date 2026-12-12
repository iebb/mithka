import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/messages/bubble_band_layout.dart';
import 'package:mithka/chat/messages/image_media_album_bubble.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

ChatMessage _photo(int id) => ChatMessage(
  id: id,
  isOutgoing: false,
  senderId: 7,
  text: '',
  date: id,
  contentType: 'messagePhoto',
  mediaAlbumId: 91,
  image: TdFileRef(id: id),
  imageWidth: 320,
  imageHeight: 240,
);

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  Map<String, Object> prefs = const {},
}) async {
  SharedPreferences.setMockInitialValues(prefs);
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
        home: Scaffold(body: child),
      ),
    ),
  );
}

void main() {
  testWidgets('a photo album shows and toggles its owner reactions', (
    tester,
  ) async {
    const reaction = MessageReaction(emoji: '👍', count: 1, chosen: true);
    final first = _photo(1);
    final second = _photo(2)..reactions = const [reaction];
    final toggled = <(int, MessageReaction)>[];

    await _pump(
      tester,
      ImageMediaAlbumBubble(
        messages: [first, second],
        peerTitle: 'Chat',
        isGroup: false,
        meId: 42,
        imageBuilder: (_, message, _, _) =>
            const ColoredBox(color: Colors.blue),
        onToggleReaction: (message, r) => toggled.add((message.id, r)),
      ),
    );

    expect(selectMediaAlbumInteractionOwner([first, second]).id, 2);
    final chip = find.byKey(const ValueKey('reactionChip-2-emoji:👍'));
    expect(chip, findsOneWidget);

    await tester.tap(chip);
    expect(toggled, [(2, reaction)]);
  });

  testWidgets('an incoming album closes its clock on the right corner', (
    tester,
  ) async {
    await _pump(
      tester,
      ImageMediaAlbumBubble(
        messages: [_photo(1), _photo(2)],
        peerTitle: 'Chat',
        isGroup: false,
        meId: 42,
        imageBuilder: (_, message, _, _) =>
            const ColoredBox(color: Colors.blue),
      ),
      prefs: const {'alwaysShowMessageTime': true},
    );

    final clock = tester.getRect(
      find.byKey(const ValueKey('messageTappedTimestamp')),
    );
    // The album's outer row spans the chat; the band is as wide as the card.
    final card = tester.getRect(find.byType(BubbleBandLayout));
    // The band is as wide as the album, so the clock closes on the picture's
    // right edge.
    expect(
      (card.right - clock.right).abs(),
      lessThan(2),
      reason: 'the clock closes the band, at the right corner',
    );
  });

  testWidgets('a caption-less album hangs its clock 2px under the card', (
    tester,
  ) async {
    await _pump(
      tester,
      ImageMediaAlbumBubble(
        messages: [_photo(1), _photo(2)],
        peerTitle: 'Chat',
        isGroup: false,
        meId: 42,
        imageBuilder: (_, message, _, _) =>
            const ColoredBox(color: Colors.blue),
      ),
      prefs: const {'alwaysShowMessageTime': true},
    );

    final clock = tester.getRect(
      find.byKey(const ValueKey('messageTappedTimestamp')),
    );
    final card = tester.getRect(
      find.byKey(const ValueKey('messageImageAlbumCard-1')),
    );
    // The bare album keeps its time in the band, 2px below the artwork — not
    // the 4dp a bubbled message's band keeps.
    expect(clock.top - card.bottom, closeTo(2, 1));
    expect((card.right - clock.right).abs(), lessThan(2));
  });

  testWidgets('a captioned album keeps its clock inside the card corner', (
    tester,
  ) async {
    final captioned = _photo(1)..text = 'a caption';
    await _pump(
      tester,
      ImageMediaAlbumBubble(
        messages: [captioned, _photo(2)],
        peerTitle: 'Chat',
        isGroup: false,
        meId: 42,
        imageBuilder: (_, message, _, _) =>
            const ColoredBox(color: Colors.blue),
      ),
      prefs: const {'alwaysShowMessageTime': true},
    );

    final clock = tester.getRect(
      find.byKey(const ValueKey('messageTappedTimestamp')),
    );
    final card = tester.getRect(
      find.byKey(const ValueKey('messageImageAlbumCard-1')),
    );
    // A caption is a surface, so the clock sits where a text bubble keeps it:
    // INSIDE the card, in its bottom-right corner.
    expect(clock.top, greaterThan(card.center.dy));
    expect(clock.bottom, lessThanOrEqualTo(card.bottom + 0.5));
    expect(clock.left, greaterThan(card.center.dx));
    expect((card.right - clock.right).abs(), lessThan(9));
  });

  testWidgets('a short caption keeps the album clock on the caption line', (
    tester,
  ) async {
    Widget album() => ImageMediaAlbumBubble(
      messages: [_photo(1)..text = 'a caption', _photo(2)],
      peerTitle: 'Chat',
      isGroup: false,
      meId: 42,
      imageBuilder: (_, message, _, _) => const ColoredBox(color: Colors.blue),
    );
    const cardKey = ValueKey('messageImageAlbumCard-1');

    await _pump(tester, album());
    final plain = tester.getRect(find.byKey(cardKey));

    await _pump(tester, album(), prefs: const {'alwaysShowMessageTime': true});
    final card = tester.getRect(find.byKey(cardKey));
    final clock = tester.getRect(
      find.byKey(const ValueKey('messageTappedTimestamp')),
    );
    final text = tester.getRect(
      find
          .descendant(
            of: find.byKey(const ValueKey('messageImageAlbumCaption-1')),
            matching: find.byType(RichText),
          )
          .first,
    );

    // A text bubble's clock rides the last line; a caption whose line has room
    // does the same, so the card grows by nothing.
    expect(
      card.height - plain.height,
      lessThan(1.5),
      reason: 'the clock shares the caption line instead of taking a strip',
    );
    expect(
      clock.center.dy,
      moreOrLessEquals(text.center.dy, epsilon: 9),
      reason: 'the clock sits on the caption line',
    );
    expect((card.right - clock.right).abs(), lessThan(9));
    expect(clock.bottom, lessThanOrEqualTo(card.bottom + 0.5));
  });

  testWidgets('a caption with a full last line costs at most one strip', (
    tester,
  ) async {
    const long =
        'This caption is long enough to wrap over several lines so its last '
        'line runs out of room at the end, which is exactly when the clock '
        'cannot share that line and has to break onto one of its own instead.';
    Widget album() => ImageMediaAlbumBubble(
      messages: [_photo(1)..text = long, _photo(2)],
      peerTitle: 'Chat',
      isGroup: false,
      meId: 42,
      imageBuilder: (_, message, _, _) => const ColoredBox(color: Colors.blue),
    );
    const cardKey = ValueKey('messageImageAlbumCard-1');

    await _pump(tester, album());
    final plain = tester.getRect(find.byKey(cardKey));

    await _pump(tester, album(), prefs: const {'alwaysShowMessageTime': true});
    final card = tester.getRect(find.byKey(cardKey));
    final clock = tester.getRect(
      find.byKey(const ValueKey('messageTappedTimestamp')),
    );
    expect(
      card.height - plain.height,
      inInclusiveRange(0, 20),
      reason: 'the clock never costs a caption more than one line',
    );
    expect(clock.bottom, lessThanOrEqualTo(card.bottom + 0.5));
    expect((card.right - clock.right).abs(), lessThan(9));
  });

  testWidgets('a photo album without reactions shows no chips', (tester) async {
    await _pump(
      tester,
      ImageMediaAlbumBubble(
        messages: [_photo(1), _photo(2)],
        peerTitle: 'Chat',
        isGroup: false,
        meId: 42,
        imageBuilder: (_, message, _, _) =>
            const ColoredBox(color: Colors.blue),
      ),
    );

    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>).value.startsWith('reactionChip-'),
      ),
      findsNothing,
    );
  });
}
