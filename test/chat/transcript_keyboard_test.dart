import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/message_parts.dart';
import 'package:mithka/chat/transcript_entry_boundary.dart';
import 'package:mithka/chat/transcript_keyboard.dart';
import 'package:mithka/chat/transcript_pivot_partition.dart';
import 'package:mithka/components/app_interactive_surface.dart';
import 'package:mithka/theme/app_theme.dart';

void main() {
  testWidgets('messages are walked, opened and left by keyboard', (
    tester,
  ) async {
    final rows = <int, RenderBox>{};
    final viewport = GlobalKey();
    final scroll = ScrollController(initialScrollOffset: 600);
    final box = FocusNode();
    addTearDown(scroll.dispose);
    addTearDown(box.dispose);
    final opened = <int>[];
    final used = <String>[];
    final keys = [for (var id = 0; id < 10; id++) GlobalKey()];
    final link = TapGestureRecognizer()..onTap = () => used.add('link');
    addTearDown(link.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          platform: TargetPlatform.macOS,
          extensions: [AppColors.light],
        ),
        home: Column(
          children: [
            SizedBox(
              height: 400,
              child: TranscriptKeyboard(
                rows: rows,
                viewportKey: viewport,
                scroll: scroll,
                onScroll: (delta) => scroll.jumpTo(scroll.offset + delta),
                // Message 8 is a "joined the group" line.
                canPick: (id) => id != 8,
                onActivate: (id, _) => opened.add(id),
                onLeave: box.requestFocus,
                contextOf: (id) => keys[id].currentContext,
                child: ListView(
                  key: viewport,
                  controller: scroll,
                  children: [
                    for (var id = 0; id < 10; id++)
                      TranscriptEntryBoundary(
                        key: keys[id],
                        messageId: id,
                        mountedEntries: rows,
                        child: SizedBox(
                          height: 100,
                          child: Row(
                            children: [
                              MessagePartHint.last(
                                child: GestureDetector(
                                  onTap: () => used.add('avatar $id'),
                                  child: const SizedBox.square(dimension: 30),
                                ),
                              ),
                              Expanded(
                                child: MessagePartHint.none(
                                  child: GestureDetector(
                                    onTap: () => used.add('bubble $id'),
                                    child: Row(
                                      children: [
                                        Text.rich(
                                          TextSpan(
                                            children: [
                                              TextSpan(text: 'm $id '),
                                              TextSpan(
                                                text: 'link',
                                                recognizer: link,
                                              ),
                                            ],
                                          ),
                                        ),
                                        AppInteractiveSurface(
                                          onTap: () => used.add('photo $id'),
                                          child: const SizedBox.square(
                                            dimension: 40,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Focus(focusNode: box, child: const SizedBox(height: 40)),
          ],
        ),
      ),
    );
    Future<void> key(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pump();
    }

    // The list is one stop, and starts at the newest message in view.
    await key(LogicalKeyboardKey.tab);
    await key(LogicalKeyboardKey.enter);
    expect(opened, [9]);

    await key(LogicalKeyboardKey.arrowUp);
    await key(LogicalKeyboardKey.enter);
    expect(opened, [9, 7], reason: 'a service line is passed by');

    // Upwards the list follows.
    for (var i = 0; i < 3; i++) {
      await key(LogicalKeyboardKey.arrowUp);
    }
    await key(LogicalKeyboardKey.enter);
    expect(opened.last, 4);
    expect(scroll.offset, lessThan(400));

    // Tab goes through what the marked message holds, the avatar last, and
    // never to the bubble itself.
    for (var i = 0; i < 3; i++) {
      await key(LogicalKeyboardKey.tab);
      await key(LogicalKeyboardKey.enter);
    }
    expect(used, ['link', 'photo 4', 'avatar 4']);
    expect(opened, hasLength(3), reason: 'no menu while a part is marked');

    // Escape steps out of the message, an arrow goes on to the next one.
    await key(LogicalKeyboardKey.escape);
    await key(LogicalKeyboardKey.arrowDown);
    await key(LogicalKeyboardKey.enter);
    expect(opened.last, 5);

    // Past the last part Tab leaves the list.
    for (var i = 0; i < 4; i++) {
      expect(box.hasPrimaryFocus, isFalse);
      await key(LogicalKeyboardKey.tab);
    }
    expect(box.hasPrimaryFocus, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  test('the repair of a short list takes an older pivot each time', () {
    // The heights are estimated ten times too tall, so the usual choice is the
    // same four messages again, which rebuilt the list on every frame.
    final entries = [for (var id = 1; id <= 40; id++) id];
    TranscriptPivot? wider(TranscriptPivot current) => widerTranscriptPivot(
      currentPivot: current,
      entries: entries,
      firstOrderIdOf: (id) => id,
      estimatedExtentOf: (_) => 1000,
      viewportExtent: 400,
    );
    var pivot = resolveTranscriptPivot(
      currentPivot: null,
      initialWindowLoaded: true,
      entries: entries,
      firstOrderIdOf: (id) => id,
      estimatedExtentOf: (_) => 1000,
      viewportExtent: 400,
    );
    final cutoffs = <int>[];
    while (pivot != null) {
      cutoffs.add(pivot.cutoffMessageId);
      pivot = wider(pivot);
    }
    expect(cutoffs, [37, 33, 25, 9, 1]);
  });
}
