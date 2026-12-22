import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/messages/expanded_reaction_picker.dart';
import 'package:mithka/chat/messages/message_reaction_availability.dart';
import 'package:mithka/chat/messages/quick_reaction_choice.dart';
import 'package:mithka/chat/stickers/custom_emoji.dart';
import 'package:mithka/chat/stickers/emoji_store.dart';
import 'package:mithka/chat/stickers/sticker_item.dart';
import 'package:mithka/tdlib/td_client.dart';

void main() {
  final pack = CustomEmojiPack(
    id: 42,
    title: 'Large pack',
    emoji: [
      for (int id = 1; id <= 210; id++)
        StickerItem(
          id: id,
          width: 64,
          height: 64,
          emoji: '🐈',
          customEmojiId: id,
        ),
    ],
  );
  Finder keyed(String value) => find.byKey(ValueKey(value));
  final tab = keyed('reaction-tab-42');
  final settings = keyed('quick-reaction-settings');
  QuickReactionChoice? picked;

  Widget host(Size size, {bool desktop = false, bool allowCustom = true}) =>
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: MediaQueryData(size: size),
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox.fromSize(
              size: size,
              child: ExpandedReactionPicker(
                availability: MessageReactionAvailability.fallback(
                  choices: const [
                    QuickReactionChoice.emoji('👍'),
                    QuickReactionChoice.emoji('🔥'),
                  ],
                  allowArbitraryCustom: allowCustom,
                ),
                packs: [pack],
                anchor: Offset(size.width - 1, size.height - 1),
                desktop: desktop,
                outgoing: false,
                onReaction: (reaction) => picked = reaction,
                onSettings: () {},
              ),
            ),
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
        query: (_) async => {'@type': 'stickers', 'stickers': []},
      ),
    );
  });

  testWidgets('large packs scroll to the last reaction with tabs pinned', (
    tester,
  ) async {
    await tester.pumpWidget(host(const Size(360, 560)));
    await tester.tap(tab);
    await tester.pump();
    final grid = find.byType(GridView);
    final footer = tester.getRect(settings);
    expect(footer.bottom, lessThanOrEqualTo(560));
    expect(tester.getSize(grid).height, 260);
    final last = keyed('expanded-reaction-custom:210');
    expect(last, findsNothing);
    await tester.dragUntilVisible(last, grid, const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(tester.getRect(settings), footer);
    await tester.tap(last);
    expect(picked, const QuickReactionChoice.custom(210));
    await tester.tap(keyed('reaction-tab-standard'));
    await tester.pump();
    await tester.tap(keyed('expanded-reaction-emoji:👍'));
    expect(picked, const QuickReactionChoice.emoji('👍'));
    await tester.tap(tab);
    await tester.pump();
    expect(keyed('expanded-reaction-custom:1').hitTestable(), findsOneWidget);
    await tester.pumpWidget(host(const Size(240, 170)));
    expect(tester.getRect(grid).topLeft, Offset.zero);
    expect(tester.getRect(settings).bottom, lessThanOrEqualTo(170));
    expect(tab.hitTestable(), findsOneWidget);
    await tester.pumpWidget(host(const Size(240, 170), desktop: true));
    expect(tester.getRect(grid).topLeft, const Offset(20, 0));
    expect(tester.getRect(settings).bottom, lessThanOrEqualTo(170));
    expect(tab.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    CustomEmojiCenter.shared.reset();
  });

  testWidgets('restricted reactions stay compact and omit custom packs', (
    tester,
  ) async {
    await tester.pumpWidget(host(const Size(360, 560), allowCustom: false));
    expect(tester.getSize(find.byType(GridView)), const Size(100, 60));
    expect(tab, findsNothing);
    expect(find.byType(CustomEmojiView), findsNothing);
  });
}
