// Copying a message and pasting it back into the composer keeps its formatting
// (the reference client carries the entities through the clipboard). The plain
// text goes to the system clipboard; the formatting entities ride along in
// memory, matched by the exact clipboard text, and are re-applied at the
// insertion point.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/message_text_clipboard.dart';
import 'package:mithka/chat/stickers/emoji_text_controller.dart';

Map<String, dynamic> _entity(
  int offset,
  int length,
  String type, {
  Map<String, dynamic> extra = const {},
}) => {
  '@type': 'textEntity',
  'offset': offset,
  'length': length,
  'type': {'@type': type, ...extra},
};

bool _hasEntity(
  List<Map<String, dynamic>> entities,
  String type,
  int offset,
  int length,
) => entities.any(
  (e) =>
      e['type']['@type'] == type &&
      e['offset'] == offset &&
      e['length'] == length,
);

void main() {
  group('insertTextWithEntities', () {
    test('re-applies entities at the insertion point', () {
      final controller = EmojiTextEditingController();
      addTearDown(controller.dispose);
      controller.value = const TextEditingValue(
        text: 'hello ',
        selection: TextSelection.collapsed(offset: 6),
      );
      controller.insertTextWithEntities('bold italic', [
        _entity(0, 4, 'textEntityTypeBold'),
        _entity(5, 6, 'textEntityTypeItalic'),
      ]);
      final (text, entities) = controller.toFormatted();
      expect(text, 'hello bold italic');
      expect(_hasEntity(entities, 'textEntityTypeBold', 6, 4), isTrue);
      expect(_hasEntity(entities, 'textEntityTypeItalic', 11, 6), isTrue);
    });

    test('replaces a selection and keeps surrounding entities', () {
      final controller = EmojiTextEditingController();
      addTearDown(controller.dispose);
      controller.value = const TextEditingValue(text: 'keep drop tail');
      // Bold over "keep" (0..4); select "drop" (5..9) and paste formatted text.
      controller.formatRange(0, 4, 'textEntityTypeBold');
      controller.selection = const TextSelection(
        baseOffset: 5,
        extentOffset: 9,
      );
      controller.insertTextWithEntities('new', [
        _entity(0, 3, 'textEntityTypeUnderline'),
      ]);
      final (text, entities) = controller.toFormatted();
      expect(text, 'keep new tail');
      expect(_hasEntity(entities, 'textEntityTypeBold', 0, 4), isTrue);
      expect(_hasEntity(entities, 'textEntityTypeUnderline', 5, 3), isTrue);
    });

    test('a pasted custom emoji becomes an inline placeholder', () {
      final controller = EmojiTextEditingController();
      addTearDown(controller.dispose);
      controller.insertTextWithEntities('hi 🙂', [
        _entity(
          3,
          2,
          'textEntityTypeCustomEmoji',
          extra: {'custom_emoji_id': '123'},
        ),
      ]);
      final (text, entities) = controller.toFormatted();
      expect(text, 'hi 🙂');
      expect(
        entities.any(
          (e) =>
              e['type']['@type'] == 'textEntityTypeCustomEmoji' &&
              e['type']['custom_emoji_id'] == '123',
        ),
        isTrue,
      );
    });
  });

  group('MessageTextClipboard', () {
    tearDown(MessageTextClipboard.clear);

    test('matches the exact copied text only and keeps formatting types', () {
      MessageTextClipboard.remember('bold text', [
        _entity(0, 4, 'textEntityTypeBold'),
        // Auto-detected URL: re-detected on send, not carried through a copy.
        _entity(0, 4, 'textEntityTypeUrl'),
      ]);
      final matched = MessageTextClipboard.entitiesFor('bold text');
      expect(matched, isNotNull);
      expect(matched!.length, 1);
      expect(matched.first['type']['@type'], 'textEntityTypeBold');
      expect(MessageTextClipboard.entitiesFor('other text'), isNull);
    });

    test('a plain copied message offers no entities', () {
      MessageTextClipboard.remember('plain', const []);
      expect(MessageTextClipboard.entitiesFor('plain'), isNull);
    });

    test('copy then paste round-trips the formatting', () {
      const copiedText = 'a bold link';
      MessageTextClipboard.remember(copiedText, [
        _entity(2, 4, 'textEntityTypeBold'),
        _entity(7, 4, 'textEntityTypeTextUrl', extra: {'url': 'https://x.com'}),
      ]);
      final controller = EmojiTextEditingController();
      addTearDown(controller.dispose);
      final entities = MessageTextClipboard.entitiesFor(copiedText);
      expect(entities, isNotNull);
      controller.insertTextWithEntities(copiedText, entities!);
      final (text, out) = controller.toFormatted();
      expect(text, copiedText);
      expect(_hasEntity(out, 'textEntityTypeBold', 2, 4), isTrue);
      expect(
        out.any(
          (e) =>
              e['type']['@type'] == 'textEntityTypeTextUrl' &&
              e['offset'] == 7 &&
              e['length'] == 4 &&
              e['type']['url'] == 'https://x.com',
        ),
        isTrue,
      );
    });
  });
}
