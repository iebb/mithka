//
//  edited_formatted_text.dart
//
//  Some texts are edited in a plain field although Telegram stores them with
//  formatting: folder names, contact notes, quick replies, chat links,
//  scheduled and direct messages. Sending the plain text back would remove the
//  bold parts, links and custom emoji that were there before.
//

import 'dart:math' as math;

import 'json_helpers.dart';

/// Telegram finds these in the text by itself, so they are never carried over.
const _detectedEntityTypes = {
  'textEntityTypeMention',
  'textEntityTypeHashtag',
  'textEntityTypeCashtag',
  'textEntityTypeBotCommand',
  'textEntityTypeUrl',
  'textEntityTypeEmailAddress',
  'textEntityTypePhoneNumber',
  'textEntityTypeBankCardNumber',
  'textEntityTypeTonAddress',
  'textEntityTypeMediaTimestamp',
};

/// These stand for one exact piece of text and are dropped once it is edited.
const _wholeEntityTypes = {
  'textEntityTypeMentionName',
  'textEntityTypeCustomEmoji',
  'textEntityTypeDateTime',
};

/// The `formattedText` to send after [original] was edited to [text]. The
/// formatting outside the edited part stays where it was.
Map<String, dynamic> editedFormattedText(
  Map<String, dynamic>? original,
  String text,
) {
  final before = original?.str('text') ?? '';
  final (start, oldEnd, newEnd) = _editedRange(before, text);
  return {
    '@type': 'formattedText',
    'text': text,
    'entities': [
      for (final entity
          in original?.objects('entities') ?? const <Map<String, dynamic>>[])
        ?_moved(entity, start, oldEnd, newEnd),
    ],
  };
}

/// Where the edit starts, and where it ends in the old and in the new text.
(int, int, int) _editedRange(String before, String after) {
  final shorter = math.min(before.length, after.length);
  var start = 0;
  while (start < shorter && before[start] == after[start]) {
    start++;
  }
  // Two emoji can share their first half; an edit never starts inside one.
  if (start > 0 && _isHighSurrogate(before.codeUnitAt(start - 1))) start--;

  var oldEnd = before.length;
  var newEnd = after.length;
  while (oldEnd > start &&
      newEnd > start &&
      before[oldEnd - 1] == after[newEnd - 1]) {
    oldEnd--;
    newEnd--;
  }
  if (oldEnd < before.length && _isLowSurrogate(before.codeUnitAt(oldEnd))) {
    oldEnd++;
    newEnd++;
  }
  return (start, oldEnd, newEnd);
}

Map<String, dynamic>? _moved(
  Map<String, dynamic> entity,
  int start,
  int oldEnd,
  int newEnd,
) {
  final type = entity.obj('type')?.type;
  if (type == null || _detectedEntityTypes.contains(type)) return null;
  final from = entity.integer('offset') ?? 0;
  final to = from + (entity.integer('length') ?? 0);
  final delta = newEnd - oldEnd;
  final int movedFrom;
  final int movedTo;
  if (to <= start) {
    (movedFrom, movedTo) = (from, to);
  } else if (from >= oldEnd) {
    (movedFrom, movedTo) = (from + delta, to + delta);
  } else if (_wholeEntityTypes.contains(type)) {
    return null;
  } else {
    // An edit inside a bold word leaves the whole word bold.
    movedFrom = from <= start ? from : newEnd;
    movedTo = to >= oldEnd ? to + delta : start;
  }
  if (movedTo <= movedFrom) return null;
  return {...entity, 'offset': movedFrom, 'length': movedTo - movedFrom};
}

bool _isHighSurrogate(int unit) => unit & 0xFC00 == 0xD800;

bool _isLowSurrogate(int unit) => unit & 0xFC00 == 0xDC00;
