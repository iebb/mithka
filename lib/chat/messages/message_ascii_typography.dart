import 'package:flutter/widgets.dart';

import '../../theme/emoji_font_catalog.dart';
import '../../theme/platform_font_defaults.dart';

final _ascii = RegExp(r'[\x00-\x7F]');
final _nonAscii = RegExp(r'[^\x00-\x7F]');

/// Removes explicit emoji faces from the font chain for ordinary ASCII in a
/// message leaf. Flutter tries named fallbacks before the system's per-glyph
/// fallback, so even an emoji face at the end can capture digits and spaces
/// when an Android device does not resolve the named text faces as expected.
///
/// Keep whole graphemes in one run so marks and keycap ligatures still shape.
/// Text and recognizers are preserved for selection, links and bot commands.
Iterable<InlineSpan> messageSpansWithAsciiTextFonts(
  Iterable<InlineSpan> spans,
  TextStyle inheritedStyle,
) sync* {
  for (final span in spans) {
    if (span is TextSpan) {
      yield* _asciiSafeLeaf(span, inheritedStyle);
    } else {
      yield span;
    }
  }
}

Iterable<TextSpan> _asciiSafeLeaf(
  TextSpan span,
  TextStyle inheritedStyle,
) sync* {
  final text = span.text;
  if (text == null || !_ascii.hasMatch(text)) {
    yield span;
    return;
  }
  final style = inheritedStyle.merge(span.style);
  final family = style.fontFamily;
  final fallback = style.fontFamilyFallback ?? const <String>[];
  final emojiPrimary = family != null && EmojiFontChoice.isEmojiFamily(family);
  if (!emojiPrimary && !fallback.any(EmojiFontChoice.isEmojiFamily)) {
    yield span;
    return;
  }
  final asciiStyle = (span.style ?? const TextStyle()).copyWith(
    fontFamily: emojiPrimary
        ? PlatformFontDefaults.primaryFontFamily()
        : family,
    fontFamilyFallback: [
      for (final candidate in fallback)
        if (!EmojiFontChoice.isEmojiFamily(candidate)) candidate,
    ],
  );
  TextSpan run(String value, bool ascii) => TextSpan(
    text: value,
    style: ascii ? asciiStyle : span.style,
    recognizer: span.recognizer,
  );

  if (!_nonAscii.hasMatch(text)) {
    yield run(text, true);
    return;
  }

  var offset = 0;
  var start = 0;
  bool? asciiRun;
  for (final cluster in text.characters) {
    final ascii = cluster.codeUnitAt(0) <= 0x7f && !cluster.contains('\u20e3');
    if (asciiRun != null && asciiRun != ascii) {
      yield run(text.substring(start, offset), asciiRun);
      start = offset;
    }
    asciiRun = ascii;
    offset += cluster.length;
  }
  if (asciiRun != null) yield run(text.substring(start), asciiRun);
}
