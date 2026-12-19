// The emoji pickers show a whole viewport of glyphs at once, so they must
// animate with the sticker-picker decoder budget (24), not the inline-emoji
// budget (6) that freezes most of a grid on its thumbnail.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('emoji status picker animates every option with the picker pool', () {
    final src = File('lib/profile/emoji_status_picker.dart').readAsStringSync();
    expect(src, contains('pool: stickerPlayerPool'));
    expect(src, contains('animate: true'));
  });

  test('profile icon picker previews with the picker pool', () {
    final src = File(
      'lib/profile/profile_icon_picker_view.dart',
    ).readAsStringSync();
    expect(src, contains('pool: stickerPlayerPool'));
  });

  test('custom emoji view honours a caller-supplied pool', () {
    final src = File('lib/chat/stickers/custom_emoji.dart').readAsStringSync();
    expect(src, contains('pool: widget.pool ?? inlineEmojiPlayerPool'));
  });
}
