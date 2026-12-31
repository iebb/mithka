import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:provider/provider.dart';
import '../../components/desktop_affordances.dart';
import '../../components/toast.dart';
import '../../l10n/app_localizations.dart';
import '../../tdlib/td_models.dart';
import '../../theme/app_theme.dart';
import '../../theme/platform_font_defaults.dart';
import '../../theme/theme_controller.dart';
import '../links_search/link_handler.dart';
import '../stickers/custom_emoji.dart';
import 'message_text_entity_runs.dart';
import 'pangu_spacing.dart';

class TelegramRichText extends StatefulWidget {
  const TelegramRichText({
    super.key,
    required this.text,
    this.entities = const [],
    this.style,
    this.linkColor,
    this.underlineLinks = false,
    this.maxLines,
    this.overflow = TextOverflow.clip,
    this.textAlign = TextAlign.start,
    this.onBotCommandTap,
    this.onHashtagTap,
    this.onMentionTap,
    this.onUsernameTap,
    this.quoteBackgroundColor,
    this.trailingSpan,
  });

  final String text;
  final List<MessageTextEntity> entities;
  final TextStyle? style;
  final Color? linkColor;
  final bool underlineLinks;
  final int? maxLines;
  final TextOverflow overflow;
  final TextAlign textAlign;
  final ValueChanged<String>? onBotCommandTap;
  final ValueChanged<String>? onHashtagTap;
  final void Function(int userId, String name)? onMentionTap;

  /// Handles a typed `@username` mention, which carries no user id. When null,
  /// the mention keeps its default behavior of opening the public link.
  final ValueChanged<String>? onUsernameTap;
  final Color? quoteBackgroundColor;

  /// Painted after the last character without becoming part of the text.
  ///
  /// A bubble's clock uses it as a reservation: the paragraph has to fit this
  /// box at the end of its last line, so the words stop where the clock's ink
  /// starts, and a line that cannot hold it wraps one under instead.
  final InlineSpan? trailingSpan;

  @override
  State<TelegramRichText> createState() => _TelegramRichTextState();
}

class _TelegramRichTextState extends State<TelegramRichText> {
  static final _linkRegExp = RegExp(
    r'((?:https?:\/\/|www\.|t\.me\/|telegram\.me\/|tg:\/\/)[^\s]+)|(?<![\w@])(@[A-Za-z0-9_]{4,32})|(?<![\w#])(#[A-Za-z0-9_\u3040-\u30ff\u3400-\u9fff\uac00-\ud7af]+)',
    caseSensitive: false,
    unicode: true,
  );

  /// The URL branch of [_linkRegExp] on its own, so a run the entities cut
  /// through is still one link (the reference client's Linkify pass).
  static final _detectedLinkRegExp = RegExp(
    r'(?:https?:\/\/|www\.|t\.me\/|telegram\.me\/|tg:\/\/)[^\s]+',
    caseSensitive: false,
    unicode: true,
  );

  /// Entity kinds that own a run: each carries its own tap target, hides its
  /// text from linking, or lays out as an inline widget. `Url` is left out —
  /// a `Url` entity covering part of the URL still lets the run own it all.
  static const _linkOwnedEntityTypes = {
    'textEntityTypeTextUrl',
    'textEntityTypeMention',
    'textEntityTypeMentionName',
    'textEntityTypeHashtag',
    'textEntityTypeCashtag',
    'textEntityTypeBotCommand',
    'textEntityTypeEmailAddress',
    'textEntityTypePhoneNumber',
    'textEntityTypeBankCardNumber',
    'textEntityTypeMediaTimestamp',
    'textEntityTypeDateTime',
    'textEntityTypeCustomEmoji',
    'textEntityTypeMathematicalExpression',
    'textEntityTypeCode',
    'textEntityTypePre',
    'textEntityTypePreCode',
  };

  final _recognizers = <GestureRecognizer>[];
  final Set<String> _revealedSpoilers = {};

  // 盘古之白 for display. The memo keeps one result per text so a rebuild hands
  // the span cache below the same entity list instead of a fresh one.
  final PanguDisplayMemo _spacing = PanguDisplayMemo();
  PanguDisplay _display = const PanguDisplay('', [], []);

  List<InlineSpan>? _spanCache;
  String? _spanCacheText;
  List<MessageTextEntity>? _spanCacheEntities;
  TextStyle? _spanCacheBaseStyle;
  TextScaler? _spanCacheTextScaler;
  Color? _spanCacheLinkColor;
  bool _spanCacheUnderlineLinks = false;
  bool _spanCacheHashtagTap = false;
  bool _spanCacheMentionTap = false;
  bool _spanCacheUsernameTap = false;

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    // The cached spans hold these, so they die together.
    _spanCache = null;
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  @override
  Widget build(BuildContext context) {
    // A nullable read: this renderer is also mounted where no theme controller
    // is in scope, and 盘古之白 is simply off there.
    final theme = context.watch<ThemeController?>();
    _display = (theme?.panguOnReceive ?? false)
        ? _spacing.resolve(widget.text, widget.entities)
        : PanguDisplay(
            PanguSpacing.normalizeApostrophes(
              widget.text,
              PanguSpacing.protectedRangesFor(widget.entities),
            ),
            widget.entities,
            const [],
          );
    var baseStyle =
        widget.style ??
        DefaultTextStyle.of(
          context,
        ).style.copyWith(color: context.colors.textPrimary);
    final resolvedLocale =
        baseStyle.locale ??
        theme?.effectiveTypographyLocale ??
        PlatformFontDefaults.normalizeTypographyLocale(
          Localizations.maybeLocaleOf(context),
        );
    // RichText does not merge DefaultTextStyle like Text does. Give ordinary
    // message text the same platform face/fallbacks and typography locale without
    // replacing custom chains, code faces, or explicit caller tracking.
    if (theme != null &&
        baseStyle.fontFamily == null &&
        baseStyle.fontFamilyFallback == null) {
      baseStyle = theme.applyAppTextStyle(
        baseStyle,
        boldText: MediaQuery.boldTextOf(context),
      );
    }
    if (resolvedLocale != null && baseStyle.locale == null) {
      baseStyle = baseStyle.copyWith(locale: resolvedLocale);
    }
    final linkColor = widget.linkColor ?? context.colors.linkBlue;
    if (widget.quoteBackgroundColor != null && _hasBlockQuote()) {
      _disposeRecognizers();
      return _richTextWithQuoteBlocks(context, baseStyle, linkColor);
    }
    final hasCustomEmoji = _hasCustomEmoji();
    final effectiveStyle = hasCustomEmoji
        ? baseStyle.copyWith(height: 1.0)
        : baseStyle;
    return SelectableTextCursor(
      child: RichText(
        locale: effectiveStyle.locale ?? resolvedLocale,
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: widget.maxLines,
        overflow: widget.overflow,
        textAlign: widget.textAlign,
        textHeightBehavior: hasCustomEmoji
            ? const TextHeightBehavior(
                applyHeightToFirstAscent: false,
                applyHeightToLastDescent: false,
                leadingDistribution: TextLeadingDistribution.even,
              )
            : null,
        text: TextSpan(
          style: effectiveStyle,
          children: [
            ..._memoizedSpans(context, effectiveStyle, linkColor),
            if (widget.trailingSpan != null) widget.trailingSpan!,
          ],
        ),
        selectionRegistrar: SelectionContainer.maybeOf(context),
        selectionColor:
            Theme.of(context).textSelectionTheme.selectionColor ??
            AppTheme.brand.withValues(alpha: 0.28),
      ),
    );
  }

  /// Every rebuild otherwise mints fresh `TapGestureRecognizer`s, and
  /// `TextSpan.==` folds in the recognizer — so the paragraph never compares
  /// equal and `RenderParagraph` lays the whole thing out again.
  List<InlineSpan> _memoizedSpans(
    BuildContext context,
    TextStyle baseStyle,
    Color linkColor,
  ) {
    final hashtagTap = widget.onHashtagTap != null;
    final mentionTap = widget.onMentionTap != null;
    final usernameTap = widget.onUsernameTap != null;
    final textScaler = MediaQuery.textScalerOf(context);
    // A code span resolves the monospace family and the inline-code fill from
    // the ambient theme, which no key below can see — leave those uncached.
    final cacheable = !_display.entities.any(_isCodeEntity);
    if (cacheable &&
        _spanCache != null &&
        _spanCacheText == _display.text &&
        identical(_spanCacheEntities, _display.entities) &&
        _spanCacheBaseStyle == baseStyle &&
        _spanCacheTextScaler == textScaler &&
        _spanCacheLinkColor == linkColor &&
        _spanCacheUnderlineLinks == widget.underlineLinks &&
        _spanCacheHashtagTap == hashtagTap &&
        _spanCacheMentionTap == mentionTap &&
        _spanCacheUsernameTap == usernameTap) {
      return _spanCache!;
    }
    _disposeRecognizers();
    final spans = _spans(context, baseStyle, linkColor);
    if (!cacheable) return spans;
    _spanCache = spans;
    _spanCacheText = _display.text;
    _spanCacheEntities = _display.entities;
    _spanCacheBaseStyle = baseStyle;
    _spanCacheTextScaler = textScaler;
    _spanCacheLinkColor = linkColor;
    _spanCacheUnderlineLinks = widget.underlineLinks;
    _spanCacheHashtagTap = hashtagTap;
    _spanCacheMentionTap = mentionTap;
    _spanCacheUsernameTap = usernameTap;
    return spans;
  }

  static bool _isCodeEntity(MessageTextEntity entity) =>
      entity.type == 'textEntityTypeCode' ||
      entity.type == 'textEntityTypePre' ||
      entity.type == 'textEntityTypePreCode';

  static bool _isEntityInRange(MessageTextEntity entity, int textLength) =>
      entity.length > 0 &&
      entity.offset >= 0 &&
      entity.offset < textLength &&
      entity.end <= textLength;

  bool _hasBlockQuote() {
    final textLength = _display.text.length;
    return _display.entities.any(
      (entity) => entity.isBlockQuote && _isEntityInRange(entity, textLength),
    );
  }

  bool _hasCustomEmoji() {
    final textLength = _display.text.length;
    return _display.entities.any(
      (entity) =>
          entity.isCustomEmoji &&
          entity.customEmojiId != null &&
          _isEntityInRange(entity, textLength),
    );
  }

  Widget _richTextWithQuoteBlocks(
    BuildContext context,
    TextStyle baseStyle,
    Color linkColor,
  ) {
    final text = _display.text;
    final entities = _validEntities(text.length);
    final blocks = entities.where((entity) => entity.isBlockQuote).toList()
      ..sort((a, b) => a.offset.compareTo(b.offset));
    final children = <Widget>[];
    var cursor = 0;
    for (final block in blocks) {
      final start = block.offset.clamp(0, text.length).toInt();
      final end = block.end.clamp(start, text.length).toInt();
      if (end <= cursor) continue;
      if (start > cursor) {
        children.add(
          _richTextSegment(text, cursor, start, entities, baseStyle, linkColor),
        );
      }
      children.add(
        Padding(
          padding: EdgeInsets.only(
            top: children.isEmpty ? 0 : 6,
            bottom: end < text.length ? 6 : 0,
          ),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
            decoration: BoxDecoration(
              color: widget.quoteBackgroundColor,
              borderRadius: BorderRadius.circular(AppRadius.control),
            ),
            child: _richTextSegment(
              text,
              start,
              end,
              entities.where((entity) => !entity.isBlockQuote).toList(),
              baseStyle,
              linkColor,
            ),
          ),
        ),
      );
      cursor = end;
    }
    if (cursor < text.length) {
      children.add(
        _richTextSegment(
          text,
          cursor,
          text.length,
          entities,
          baseStyle,
          linkColor,
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }

  Widget _richTextSegment(
    String source,
    int start,
    int end,
    List<MessageTextEntity> sourceEntities,
    TextStyle baseStyle,
    Color linkColor,
  ) {
    final text = source.substring(start, end);
    return TelegramRichText(
      text: text,
      entities: _sliceEntities(sourceEntities, start, end),
      style: baseStyle,
      linkColor: linkColor,
      underlineLinks: widget.underlineLinks,
      maxLines: widget.maxLines,
      overflow: widget.overflow,
      textAlign: widget.textAlign,
      onBotCommandTap: widget.onBotCommandTap,
      onHashtagTap: widget.onHashtagTap,
      onMentionTap: widget.onMentionTap,
      onUsernameTap: widget.onUsernameTap,
    );
  }

  List<MessageTextEntity> _sliceEntities(
    List<MessageTextEntity> source,
    int start,
    int end,
  ) {
    final sliced = <MessageTextEntity>[];
    for (final entity in source) {
      if (entity.end <= start || entity.offset >= end || entity.isBlockQuote) {
        continue;
      }
      final nextStart = entity.offset.clamp(start, end).toInt();
      final nextEnd = entity.end.clamp(nextStart, end).toInt();
      if (nextEnd <= nextStart) continue;
      sliced.add(
        MessageTextEntity(
          offset: nextStart - start,
          length: nextEnd - nextStart,
          type: entity.type,
          url: entity.url,
          userId: entity.userId,
          customEmojiId: entity.customEmojiId,
          language: entity.language,
          typeData: entity.typeData,
        ),
      );
    }
    return sliced;
  }

  List<InlineSpan> _spans(
    BuildContext context,
    TextStyle baseStyle,
    Color linkColor,
  ) {
    final text = _display.text;
    if (text.isEmpty) return const [];
    final entities = _validEntities(text.length);
    if (entities.isEmpty) {
      return _autoLinkSpans(context, text, baseStyle, linkColor);
    }

    final detectedUrls = _detectedUrlRanges(text, entities);
    final cuts = <int>{0, text.length};
    for (final entity in entities) {
      cuts.add(entity.offset);
      cuts.add(entity.end);
    }
    for (final range in detectedUrls) {
      cuts.add(range.start);
      cuts.add(range.end);
    }
    final orderedCuts = cuts.toList()..sort();
    final spans = <InlineSpan>[];
    for (var i = 0; i < orderedCuts.length - 1; i++) {
      final start = orderedCuts[i];
      final end = orderedCuts[i + 1];
      if (start >= end) continue;
      final segment = text.substring(start, end);
      final active = entities
          .where((entity) => entity.offset < end && entity.end > start)
          .toList(growable: false);
      String? detectedUrl;
      for (final range in detectedUrls) {
        if (range.start <= start && range.end >= end) {
          detectedUrl = range.url;
          break;
        }
      }
      spans.addAll(
        _entitySpans(
          context,
          segment,
          active,
          baseStyle,
          linkColor,
          detectedUrl: detectedUrl,
        ),
      );
    }
    return spans;
  }

  List<({int start, int end, String url})> _detectedUrlRanges(
    String text,
    List<MessageTextEntity> entities,
  ) {
    final out = <({int start, int end, String url})>[];
    for (final match in _detectedLinkRegExp.allMatches(text)) {
      var owned = false;
      var rangeEnd = match.end;
      for (final entity in entities) {
        if (entity.end <= match.start || entity.offset >= match.end) continue;
        if (_linkOwnedEntityTypes.contains(entity.type)) {
          owned = true;
          break;
        }
        if (entity.type == 'textEntityTypeUrl' &&
            entity.offset <= match.start &&
            entity.end < rangeEnd) {
          rangeEnd = entity.end;
        }
      }
      if (owned) continue;
      out.add((
        start: match.start,
        end: rangeEnd,
        url: text.substring(match.start, rangeEnd),
      ));
    }
    return out;
  }

  List<MessageTextEntity> _validEntities(int textLength) {
    return _display.entities
        .where((entity) => _isEntityInRange(entity, textLength))
        .toList()
      ..sort((a, b) {
        final start = a.offset.compareTo(b.offset);
        return start != 0 ? start : b.length.compareTo(a.length);
      });
  }

  List<InlineSpan> _entitySpans(
    BuildContext context,
    String segment,
    List<MessageTextEntity> active,
    TextStyle baseStyle,
    Color linkColor, {
    String? detectedUrl,
  }) {
    final spoilerKey = active.spoilerKey;
    if (spoilerKey != null && !_revealedSpoilers.contains(spoilerKey)) {
      final recognizer = TapGestureRecognizer()
        ..onTap = () {
          if (!mounted) return;
          setState(() {
            _revealedSpoilers.add(spoilerKey);
            _spanCache = null;
          });
        };
      _recognizers.add(recognizer);
      return [
        TextSpan(
          text: segment,
          style: _entityStyle(context, active, baseStyle, linkColor),
          recognizer: recognizer,
        ),
      ];
    }
    final effectiveActive = spoilerKey == null
        ? active
        : active
              .where((entity) => entity.type != 'textEntityTypeSpoiler')
              .toList(growable: false);
    final style = _entityStyle(context, effectiveActive, baseStyle, linkColor);
    final customEmojiId = effectiveActive.customEmojiId;
    if (customEmojiId != null) {
      final ambientScaler = MediaQuery.textScalerOf(context);
      final rawFontSize = style.fontSize ?? baseStyle.fontSize ?? 16;
      return [
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: SelectableCustomEmojiView(
            id: customEmojiId,
            fallbackText: segment,
            size: math.max(
              20,
              (ambientScaler.scale(rawFontSize) * 1.15).roundToDouble(),
            ),
            color: style.color,
          ),
        ),
      ];
    }
    if (effectiveActive.hasMathematicalExpression) {
      return [_mathSpan(segment, style)];
    }
    if (_hasCode(effectiveActive)) return [_codeSpan(segment, style)];

    final mentionUserId = effectiveActive.mentionUserId;
    if (mentionUserId != null) {
      if (widget.onMentionTap == null) {
        return [TextSpan(text: segment, style: style)];
      }
      // Read through `widget` at tap time, so a memoized span still reaches the
      // current callback.
      final recognizer = TapGestureRecognizer()
        ..onTap = () => widget.onMentionTap?.call(mentionUserId, segment);
      _recognizers.add(recognizer);
      return [TextSpan(text: segment, style: style, recognizer: recognizer)];
    }

    if (detectedUrl != null) {
      // A piece of a URL run the entities cut through: still one link, the
      // scheme included, pointing at the whole URL.
      final recognizer = TapGestureRecognizer()
        ..onTap = () => openLink(context, detectedUrl);
      _recognizers.add(recognizer);
      return [
        TextSpan(
          text: segment,
          style: _autoLinkStyle(style, linkColor),
          recognizer: recognizer,
        ),
      ];
    }
    final target = _entityTapTarget(segment, effectiveActive);
    if (target == '__bot_command__') {
      final recognizer = TapGestureRecognizer()
        ..onTap = () => widget.onBotCommandTap?.call(segment.trim());
      _recognizers.add(recognizer);
      return [TextSpan(text: segment, style: style, recognizer: recognizer)];
    }
    if (target == '__hashtag__') {
      if (widget.onHashtagTap == null) {
        return [TextSpan(text: segment, style: style)];
      }
      final recognizer = TapGestureRecognizer()
        ..onTap = () => widget.onHashtagTap?.call(normalizedHashtag(segment));
      _recognizers.add(recognizer);
      return [TextSpan(text: segment, style: style, recognizer: recognizer)];
    }
    if (target == '__username__') {
      final username = segment.startsWith('@') ? segment.substring(1) : segment;
      final recognizer = TapGestureRecognizer()
        ..onTap = () => widget.onUsernameTap?.call(username);
      _recognizers.add(recognizer);
      return [TextSpan(text: segment, style: style, recognizer: recognizer)];
    }
    if (target != null) {
      final recognizer = TapGestureRecognizer()
        ..onTap = () => openLink(context, target);
      _recognizers.add(recognizer);
      return [TextSpan(text: segment, style: style, recognizer: recognizer)];
    }

    return _autoLinkSpans(context, segment, style, linkColor);
  }

  InlineSpan _codeSpan(String segment, TextStyle style) {
    return WidgetSpan(
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      child: GestureDetector(
        key: const ValueKey('telegram-rich-inline-code'),
        behavior: HitTestBehavior.opaque,
        onTap: () => _copyMonospaceText(segment),
        child: TapCursor(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
            decoration: BoxDecoration(
              color: _codeBackgroundColor,
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            child: Text(segment, style: style),
          ),
        ),
      ),
    );
  }

  InlineSpan _mathSpan(String segment, TextStyle style) {
    return WidgetSpan(
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      child: _LatexInline(expression: segment, style: style),
    );
  }

  Color get _codeBackgroundColor {
    return (Theme.of(context).brightness == Brightness.dark
            ? Colors.white
            : Colors.black)
        .withValues(alpha: 0.10);
  }

  void _copyMonospaceText(String text) {
    if (text.isEmpty) return;
    Clipboard.setData(ClipboardData(text: text)).then((_) {
      if (mounted) {
        showToast(context, AppStringKeys.topicPostContentCopied);
      }
    });
  }

  TextStyle _entityStyle(
    BuildContext context,
    List<MessageTextEntity> active,
    TextStyle baseStyle,
    Color linkColor,
  ) {
    var style = baseStyle;
    final decorations = <TextDecoration>[];
    var fontFeatures = const <FontFeature>[];
    var useCodeFont = false;
    var isLink = false;
    for (final entity in active) {
      switch (entity.type) {
        case 'textEntityTypeBold':
          style = style.copyWith(fontWeight: FontWeight.w600);
        case 'textEntityTypeItalic':
          style = style.copyWith(fontStyle: FontStyle.italic);
        case 'textEntityTypeUnderline':
          decorations.add(TextDecoration.underline);
        case 'textEntityTypeStrikethrough':
          decorations.add(TextDecoration.lineThrough);
        case 'textEntityTypeCode':
        case 'textEntityTypePre':
        case 'textEntityTypePreCode':
          useCodeFont = true;
        case 'textEntityTypeSpoiler':
          final color = style.color ?? Colors.black;
          style = style.copyWith(
            color: color.withValues(alpha: 0.08),
            backgroundColor: color.withValues(alpha: 0.28),
          );
        case 'textEntityTypeMarked':
          style = style.copyWith(
            backgroundColor: Colors.amber.withValues(alpha: 0.32),
          );
        case 'textEntityTypeSubscript':
          fontFeatures = const [FontFeature.subscripts()];
        case 'textEntityTypeSuperscript':
          fontFeatures = const [FontFeature.superscripts()];
        case 'textEntityTypeTextUrl':
        case 'textEntityTypeUrl':
        case 'textEntityTypeMention':
        case 'textEntityTypeMentionName':
        case 'textEntityTypeHashtag':
        case 'textEntityTypeCashtag':
        case 'textEntityTypeBotCommand':
        case 'textEntityTypeEmailAddress':
        case 'textEntityTypePhoneNumber':
        case 'textEntityTypeBankCardNumber':
        case 'textEntityTypeMediaTimestamp':
        case 'textEntityTypeDateTime':
          style = style.copyWith(color: linkColor);
          isLink = true;
      }
    }
    if (isLink &&
        widget.underlineLinks &&
        !active.any((entity) => entity.type == 'textEntityTypeSpoiler')) {
      decorations.add(TextDecoration.underline);
    }
    if (decorations.isNotEmpty) {
      style = style.copyWith(
        decoration: TextDecoration.combine(decorations),
        decorationColor: style.color,
        decorationThickness: isLink && widget.underlineLinks ? 1.0 : null,
      );
    }
    if (fontFeatures.isNotEmpty) {
      style = style.copyWith(fontFeatures: fontFeatures);
    }
    if (!useCodeFont) return style;
    final theme = context.read<ThemeController?>();
    if (theme != null) return theme.codeTextStyle(style);
    return style.copyWith(
      fontFamily: PlatformFontDefaults.monospaceFontFamily(),
      fontFamilyFallback: PlatformFontDefaults.monospaceFontFallback(),
    );
  }

  bool _hasCode(List<MessageTextEntity> active) {
    return active.any(
      (entity) =>
          entity.type == 'textEntityTypeCode' ||
          entity.type == 'textEntityTypePre' ||
          entity.type == 'textEntityTypePreCode',
    );
  }

  String? _entityTapTarget(String segment, List<MessageTextEntity> active) {
    for (final entity in active.reversed) {
      switch (entity.type) {
        case 'textEntityTypeTextUrl':
          return entity.url;
        case 'textEntityTypeUrl':
          return segment;
        case 'textEntityTypeMention':
          if (!segment.startsWith('@')) return null;
          // A typed mention has no user id; the host may resolve the username
          // itself instead of falling through to the public-link handler.
          return widget.onUsernameTap != null
              ? '__username__'
              : 'https://t.me/${segment.substring(1)}';
        case 'textEntityTypeHashtag':
          return '__hashtag__';
        case 'textEntityTypeBotCommand':
          return '__bot_command__';
        case 'textEntityTypeEmailAddress':
          return 'mailto:$segment';
        case 'textEntityTypePhoneNumber':
          return telephoneUri(segment);
      }
    }
    return null;
  }

  List<InlineSpan> _autoLinkSpans(
    BuildContext context,
    String text,
    TextStyle baseStyle,
    Color linkColor,
  ) {
    final spans = <InlineSpan>[];
    var last = 0;
    for (final match in _linkRegExp.allMatches(text)) {
      if (match.start > last) {
        spans.add(
          TextSpan(text: text.substring(last, match.start), style: baseStyle),
        );
      }
      final matched = text.substring(match.start, match.end);
      final isMention = match.group(2) != null;
      final isHashtag = match.group(3) != null;
      final target = isMention
          ? 'https://t.me/${matched.substring(1)}'
          : matched;
      if (isHashtag && widget.onHashtagTap == null) {
        spans.add(
          TextSpan(text: matched, style: _autoLinkStyle(baseStyle, linkColor)),
        );
        last = match.end;
        continue;
      }
      final recognizer = TapGestureRecognizer()
        ..onTap = () {
          if (isHashtag) {
            widget.onHashtagTap?.call(normalizedHashtag(matched));
          } else {
            openLink(context, target);
          }
        };
      _recognizers.add(recognizer);
      spans.add(
        TextSpan(
          text: matched,
          style: _autoLinkStyle(baseStyle, linkColor),
          recognizer: recognizer,
        ),
      );
      last = match.end;
    }
    if (last < text.length) {
      spans.add(TextSpan(text: text.substring(last), style: baseStyle));
    }
    return spans;
  }

  TextStyle _autoLinkStyle(TextStyle base, Color link) => base.copyWith(
    color: link,
    decoration: widget.underlineLinks
        ? TextDecoration.combine([
            if (base.decoration != null) base.decoration!,
            TextDecoration.underline,
          ])
        : base.decoration,
    decorationColor: widget.underlineLinks ? link : base.decorationColor,
    decorationThickness: widget.underlineLinks ? 1.0 : base.decorationThickness,
  );
}

class _LatexInline extends StatelessWidget {
  const _LatexInline({required this.expression, required this.style});

  final String expression;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    try {
      return Math.tex(
        expression,
        textStyle: style,
        mathStyle: MathStyle.text,
        onErrorFallback: (error) => Text(expression, style: style),
      );
    } catch (_) {
      return Text(expression, style: style);
    }
  }
}
