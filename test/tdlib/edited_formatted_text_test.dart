import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/settings/chat_folder_service.dart';
import 'package:mithka/tdlib/edited_formatted_text.dart';

Map<String, dynamic> _entity(
  int offset,
  int length,
  String type, [
  Map<String, dynamic> more = const {},
]) => {
  '@type': 'textEntity',
  'offset': offset,
  'length': length,
  'type': {'@type': 'textEntityType$type', ...more},
};

Map<String, dynamic> _text(String text, List<Map<String, dynamic>> entities) =>
    {'@type': 'formattedText', 'text': text, 'entities': entities};

/// The pieces of the edited text that still carry formatting, by type.
List<String> _pieces(Map<String, dynamic> original, String edited) {
  final result = editedFormattedText(original, edited);
  expect(result['text'], edited);
  return [
    for (final entity in result['entities'] as List)
      '${(entity['type']['@type'] as String).substring(14)}:'
          '${edited.substring(entity['offset'] as int, (entity['offset'] as int) + (entity['length'] as int))}',
  ];
}

void main() {
  final hello = _text('Hello bold world', [_entity(6, 4, 'Bold')]);

  test('formatting stays on its words after an edit elsewhere', () {
    expect(_pieces(hello, 'Hello bold world'), ['Bold:bold']);
    expect(_pieces(hello, 'Oh, hello bold world'), ['Bold:bold']);
    expect(_pieces(hello, 'Hello bold'), ['Bold:bold']);
    expect(_pieces(hello, 'Hello boulder world'), ['Bold:boulder']);
    expect(_pieces(hello, 'Hello cold world'), ['Bold:cold']);
    expect(_pieces(hello, 'Hello bold, world'), ['Bold:bold']);
    expect(_pieces(hello, 'Hello world'), isEmpty);
    expect(_pieces(hello, ''), isEmpty);
  });

  test('an edited name or custom emoji loses its link, others keep it', () {
    final text = _text('🙂 Anna 😀', [
      _entity(0, 2, 'CustomEmoji', {'custom_emoji_id': '7'}),
      _entity(3, 4, 'MentionName', {'user_id': 5}),
      _entity(8, 2, 'CustomEmoji', {'custom_emoji_id': '8'}),
    ]);
    expect(_pieces(text, '🙂 Anne 😀'), ['CustomEmoji:🙂', 'CustomEmoji:😀']);
    // 😀 and 😁 share their first half.
    expect(_pieces(text, '🙂 Anna 😁'), ['CustomEmoji:🙂', 'MentionName:Anna']);
  });

  test('what Telegram detects by itself is not sent back', () {
    final text = _text('see https://a.example', [_entity(4, 17, 'Url')]);
    expect(_pieces(text, 'see https://b.example'), isEmpty);
    expect(_pieces(_text('new', const []), 'text'), isEmpty);
    expect(editedFormattedText(null, 'text')['entities'], isEmpty);
  });

  test('saving a folder keeps the custom emoji in its name', () {
    final folder = {
      '@type': 'chatFolder',
      'name': {
        '@type': 'chatFolderName',
        'text': _text('🙂 Work', [
          _entity(0, 2, 'CustomEmoji', {'custom_emoji_id': '7'}),
        ]),
        'animate_custom_emoji': false,
      },
    };
    final draft = ChatFolderDraft.fromRaw(folder);
    expect(
      draft.copyWith(excludeMuted: true).toRequest()['name'],
      folder['name'],
    );
    final renamed = draft.copyWith(title: '🙂 Home').toRequest()['name'] as Map;
    expect((renamed['text'] as Map)['entities'], hasLength(1));
  });
}
