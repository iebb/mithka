//
//  message_text_clipboard.dart
//
//  Copying a message remembers its formatting entities so that pasting the
//  same text back into the composer restores them. The plain text goes to the
//  system clipboard; the entities ride along in memory, scoped to the account
//  slot and matched by the exact clipboard text. Hidden targets (link URLs and
//  mention user IDs) are never restored from a plain-text match: the paste
//  falls back to plain text for those, since the source of the clipboard text
//  cannot be verified.
//

/// The formatting entity types worth restoring on paste. Auto-detected types
/// (plain URLs, @mentions, hashtags, bot commands, …) are re-detected when the
/// message is sent, and media-bound types (media timestamps) do not survive a
/// copy into a new message.
const Set<String> _preservedEntityTypes = {
  'textEntityTypeBold',
  'textEntityTypeItalic',
  'textEntityTypeUnderline',
  'textEntityTypeStrikethrough',
  'textEntityTypeSpoiler',
  'textEntityTypeCode',
  'textEntityTypePre',
  'textEntityTypePreCode',
  'textEntityTypeCustomEmoji',
  'textEntityTypeBlockQuote',
  'textEntityTypeExpandableBlockQuote',
};

class MessageTextClipboard {
  MessageTextClipboard._();

  static int? _accountSlot;
  static String? _text;
  static List<Map<String, dynamic>> _entities = const [];

  /// The TDLib `TextEntityType` name of a `textEntity` JSON payload.
  static String? entityType(Map<String, dynamic> entity) {
    final type = entity['type'];
    return type is Map ? type['@type'] as String? : null;
  }

  /// Remember the formatting of a copied message. [entities] are TDLib
  /// `textEntity` JSON over [text]'s UTF-16 offsets; only the formatting types
  /// that survive a copy without a hidden target are kept, and the entry is
  /// bound to [accountSlot] so another account can never inherit it.
  static void remember(
    int accountSlot,
    String text,
    List<Map<String, dynamic>> entities,
  ) {
    _accountSlot = accountSlot;
    _text = text;
    _entities = [
      for (final entity in entities)
        if (_preservedEntityTypes.contains(entityType(entity))) entity,
    ];
  }

  /// The entities to re-apply when [clipboardText] is pasted on
  /// [accountSlot], or null when it is not the text of the message that was
  /// copied on that account (or carries no formatting).
  static List<Map<String, dynamic>>? entitiesFor(
    int accountSlot,
    String clipboardText,
  ) {
    if (_accountSlot != accountSlot ||
        _text == null ||
        clipboardText != _text ||
        _entities.isEmpty) {
      return null;
    }
    return _entities;
  }

  static void clear() {
    _accountSlot = null;
    _text = null;
    _entities = const [];
  }
}
