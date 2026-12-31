part of 'message_bubble.dart';

extension _MessageBubbleTextEntities on _MessageBubbleState {
  /// The answer is nearly always "no" and never changes for a given message, so
  /// it is memoised; the scan itself walks the source lazily and quits on the
  /// first ordinary character instead of building a stripped copy first.
  bool _isEmojiOnlyText(String text) {
    if (_emojiOnlyKey == text) return _emojiOnlyValue;
    _emojiOnlyKey = text;
    _emojiOnlyValue = _computeIsEmojiOnlyText(text);
    return _emojiOnlyValue;
  }

  bool _computeIsEmojiOnlyText(String text) {
    var count = 0;
    for (final cluster in text.characters) {
      if (_isWhitespaceCluster(cluster)) continue;
      if (!_isEmojiCluster(cluster)) return false;
      count++;
    }
    return count > 1;
  }

  bool _isWhitespaceCluster(String cluster) {
    for (final rune in cluster.runes) {
      if (!_isWhitespaceRune(rune)) return false;
    }
    return true;
  }

  /// The set `RegExp(r'\s')` matches, which is what this check used to strip.
  bool _isWhitespaceRune(int rune) =>
      rune == 0x20 ||
      (rune >= 0x09 && rune <= 0x0D) ||
      rune == 0xA0 ||
      rune == 0x1680 ||
      (rune >= 0x2000 && rune <= 0x200A) ||
      rune == 0x2028 ||
      rune == 0x2029 ||
      rune == 0x202F ||
      rune == 0x205F ||
      rune == 0x3000 ||
      rune == 0xFEFF;

  bool _isEmojiCluster(String cluster) {
    final runes = cluster.runes.toList();
    final keycap = runes.contains(0x20E3);
    for (final rune in runes) {
      if (_isEmojiModifier(rune)) continue;
      if (keycap && _isKeycapBase(rune)) continue;
      if (!_isEmojiCodepoint(rune)) return false;
    }
    return true;
  }

  bool _isEmojiModifier(int rune) =>
      rune == 0x200D ||
      rune == 0xFE0E ||
      rune == 0xFE0F ||
      rune == 0x20E3 ||
      (rune >= 0x1F3FB && rune <= 0x1F3FF);

  bool _isKeycapBase(int rune) =>
      (rune >= 0x30 && rune <= 0x39) || rune == 0x23 || rune == 0x2A;

  bool _isEmojiCodepoint(int rune) =>
      rune == 0x00A9 ||
      rune == 0x00AE ||
      rune == 0x203C ||
      rune == 0x2049 ||
      rune == 0x2122 ||
      rune == 0x2139 ||
      rune == 0x3030 ||
      rune == 0x303D ||
      rune == 0x3297 ||
      rune == 0x3299 ||
      (rune >= 0x2194 && rune <= 0x21AA) ||
      (rune >= 0x2300 && rune <= 0x23FF) ||
      (rune >= 0x2600 && rune <= 0x27BF) ||
      (rune >= 0x2934 && rune <= 0x2935) ||
      (rune >= 0x1F000 && rune <= 0x1FAFF);

  bool _showsTranslationFor(ChatMessage source) =>
      source.isTranslating ||
      (source.translationText?.trim().isNotEmpty ?? false);

  bool _showsTranslationBlockFor(ChatMessage source) {
    if (source.isTranslating) return true;
    if (!(source.translationText?.trim().isNotEmpty ?? false)) return false;
    return widget.bubble.translationDisplayStyle !=
        TranslationDisplayStyle.translatedOnly;
  }

  bool _translationReplacesOriginalFor(ChatMessage source) =>
      widget.bubble.translationDisplayStyle ==
          TranslationDisplayStyle.translatedOnly &&
      !widget.bubble.showOriginalTranslationMessageIds.contains(source.id) &&
      !source.isTranslating &&
      (source.translationText?.trim().isNotEmpty ?? false);

  Color _translatedOnlyTextColor(bool outgoing) {
    final base = outgoing ? _outgoingTextColor : _incomingTextColor;
    return Color.lerp(base, AppTheme.brand, outgoing ? 0.36 : 0.52)!;
  }

  Widget? _linkPreviewMedia(MessageLinkPreview preview, double maxWidth) {
    final media = preview.image;
    if (media == null) return null;
    final large =
        preview.showLargeMedia || preview.type == 'linkPreviewTypePhoto';
    final width = large ? maxWidth : math.min(maxWidth, 210.0);
    final size = _fitSize(
      width: preview.imageWidth,
      height: preview.imageHeight,
      maxWidth: width,
      maxHeight: large ? 180 : 120,
      fallback: Size(width, large ? 140 : 96),
    );
    return SizedBox(
      key: ValueKey('messageLinkPreviewMedia-${message.id}'),
      width: size.width,
      height: size.height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          TDImage(
            photo: media,
            cornerRadius: 0,
            cacheWidth: _cachePx(size.width),
            cacheHeight: _cachePx(size.height),
          ),
          if (preview.video != null)
            Center(
              child: Container(
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.45),
                  shape: BoxShape.circle,
                ),
                child: const AppIcon(
                  HeroAppIcons.play,
                  color: Colors.white,
                  size: 20,
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Trailing inline meta: delivery progress, replaced by edit status.
  ///
  /// With the always-on clock the trailing span is instead an invisible
  /// reservation exactly the clock's size, so the bubble grows just enough to
  /// hold `text + 12:34` on one line and the painted clock lands on it.
  InlineSpan _metaSpan(bool outgoing) {
    if (_showsClockInside) return _clockReservationSpan(outgoing);
    final faint = _messageTimeColor(outgoing);
    // At most one glyph, so it needs no flex row to hold it.
    final Widget glyph;
    if (widget.bubble.message.isEdited) {
      glyph = AppIcon(
        HeroAppIcons.penToSquare,
        key: const ValueKey('messageDeliveryEdited'),
        size: 10,
        color: faint,
      );
    } else if (outgoing) {
      glyph = _deliveryTick();
    } else {
      glyph = const SizedBox.shrink();
    }
    return WidgetSpan(
      child: Padding(
        padding: const EdgeInsets.only(left: 6, top: 2),
        child: glyph,
      ),
    );
  }

  /// Spaces one rendered text for display, when 盘古之白 is on.
  ///
  /// The stored message is never rewritten: copy, quote, edit, forward and
  /// search all keep reading [ChatMessage.text]. Only what the bubble paints
  /// changes, together with the entity ranges that style it.
  PanguDisplay _displaySpacing(String text, List<MessageTextEntity> entities) {
    if (!_theme.panguOnReceive) {
      return PanguDisplay(
        PanguSpacing.normalizeApostrophes(
          text,
          PanguSpacing.protectedRangesFor(entities),
        ),
        entities,
        const [],
      );
    }
    return _panguSpacing.resolve(text, entities);
  }

  List<Widget> _richTextWidgets(
    String text,
    Color base,
    Color link,
    bool outgoing,
    bool appendMeta, [
    List<MessageTextEntity>? entities,
    double fontSize = 15,
    bool bodyLeading = true,
    int? maxLines,
  ]) {
    final resolvedFontSize = fontSize == AppTextSize.body
        ? AppTextSize.messageBody()
        : fontSize;
    // 盘古之白 is a display pass: the spaced text and its shifted entities are
    // resolved once here so every slice below — inline run, quote block, code
    // block — works on the same pair. The stored message keeps its own text.
    final spaced = _displaySpacing(text, entities ?? message.textEntities);
    final sourceText = spaced.text;
    final sourceEntities = spaced.entities;
    final blocks =
        sourceEntities.where((e) => e.isBlockQuote || e.isPreBlock).toList()
          ..sort((a, b) => a.offset.compareTo(b.offset));
    if (blocks.isEmpty) {
      return [
        _richText(
          sourceText,
          base,
          link,
          0,
          sourceText.length,
          outgoing,
          appendMeta,
          entities: sourceEntities,
          fontSize: resolvedFontSize,
          bodyLeading: bodyLeading,
          maxLines: maxLines,
        ),
      ];
    }

    final widgets = <Widget>[];
    var cursor = 0;
    var metaAdded = false;
    for (final block in blocks) {
      final rawStart = block.offset.clamp(0, sourceText.length).toInt();
      final rawEnd = block.end.clamp(rawStart, sourceText.length).toInt();
      if (rawEnd <= cursor) continue;
      final (start, end) = trimmedMessageBlockRange(
        sourceText,
        rawStart,
        rawEnd,
      );
      if (start > cursor) {
        // The run between two blocks keeps only real content: a leftover
        // fence newline would otherwise paint the blank line that was just
        // trimmed from the block, this time above it.
        if (sourceText.substring(cursor, start).trim().isNotEmpty) {
          widgets.add(
            _richText(
              sourceText,
              base,
              link,
              cursor,
              start,
              outgoing,
              false,
              entities: sourceEntities,
              fontSize: resolvedFontSize,
              bodyLeading: bodyLeading,
              maxLines: maxLines,
            ),
          );
          widgets.add(const SizedBox(height: 5));
        }
      }
      if (widgets.isNotEmpty && widgets.last is! SizedBox) {
        widgets.add(const SizedBox(height: 5));
      }
      widgets.add(
        block.isPreBlock
            ? _preBlock(
                block,
                sourceText,
                start,
                end,
                base,
                link,
                sourceEntities,
                resolvedFontSize,
              )
            : _quoteBlock(
                block,
                sourceText,
                start,
                end,
                base,
                link,
                outgoing,
                sourceEntities,
                resolvedFontSize,
                bodyLeading,
              ),
      );
      cursor = rawEnd;
    }
    if (cursor < sourceText.length &&
        sourceText.substring(cursor).trim().isNotEmpty) {
      widgets.add(const SizedBox(height: 5));
      widgets.add(
        _richText(
          sourceText,
          base,
          link,
          cursor,
          sourceText.length,
          outgoing,
          appendMeta,
          entities: sourceEntities,
          fontSize: resolvedFontSize,
          bodyLeading: bodyLeading,
          maxLines: maxLines,
        ),
      );
      metaAdded = appendMeta;
    }
    if (appendMeta && !metaAdded) {
      widgets.add(
        _showsClockInside
            // A block ended the text: no line to share. The strip under the
            // content is where the corner clock goes.
            ? const SizedBox(height: _MessageBubbleState._insideClockHeight)
            : Align(
                alignment: Alignment.centerRight,
                child: RichText(
                  textScaler: MediaQuery.textScalerOf(context),
                  text: TextSpan(children: [_metaSpan(outgoing)]),
                ),
              ),
      );
    }
    return widgets;
  }

  void _copyMonospaceText(String text) {
    if (text.isEmpty) return;
    Clipboard.setData(ClipboardData(text: text)).then((_) {
      if (mounted) {
        showToast(context, AppStringKeys.topicPostContentCopied);
      }
    });
  }

  /// Entity kinds that keep a run from being re-styled as a plain URL: each
  /// carries its own tap target, hides its text from linking, or is laid out
  /// as an inline widget. `textEntityTypeUrl` is deliberately absent — a
  /// `Url` entity that covers only part of the URL still lets the detected
  /// run own the whole link.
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

  /// The URL runs in [text] wholly inside [start]..[end] that are not owned by
  /// a link entity, addressed the way the reference client's Linkify pass
  /// addresses them: the whole `https://…` run, scheme included, regardless of
  /// where an entity boundary falls inside it.
  List<({int start, int end, String url})> _detectedUrlRanges(
    String text,
    List<MessageTextEntity> sourceEntities,
    int start,
    int end,
  ) {
    final out = <({int start, int end, String url})>[];
    for (final match in _MessageBubbleState._detectedLinkRegExp.allMatches(
      text,
    )) {
      if (match.start < start || match.end > end) continue;
      var owned = false;
      var rangeEnd = match.end;
      for (final entity in sourceEntities) {
        if (entity.end <= match.start || entity.offset >= match.end) continue;
        if (_linkOwnedEntityTypes.contains(entity.type)) {
          owned = true;
          break;
        }
        // A `Url` entity that starts with the run bounds it: the pattern would
        // swallow trailing CJK the entity deliberately leaves out.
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

  List<InlineSpan> _entitySpans(
    String text,
    int start,
    int end,
    Color base,
    Color link,
    List<MessageTextEntity> sourceEntities,
    double fontSize,
    bool outgoing, {
    bool textOnly = false,
    bool batchEmojiRepaints = false,
  }) {
    final entities =
        sourceEntities
            .where((e) => !e.isBlockQuote && e.offset < end && e.end > start)
            .toList()
          ..sort((a, b) => a.offset.compareTo(b.offset));
    final detectedUrls = _detectedUrlRanges(text, sourceEntities, start, end);
    final spans = <InlineSpan>[];
    var cursor = start;
    while (cursor < end) {
      var next = end;
      for (final e in entities) {
        final eStart = e.offset.clamp(start, end).toInt();
        final eEnd = e.end.clamp(start, end).toInt();
        if (eStart > cursor) next = math.min(next, eStart);
        if (eStart <= cursor && eEnd > cursor) next = math.min(next, eEnd);
      }
      // A detected URL is one run even when an entity boundary falls inside
      // it, so its pieces can each carry the full link.
      for (final range in detectedUrls) {
        if (range.start > cursor) next = math.min(next, range.start);
        if (range.start <= cursor && range.end > cursor) {
          next = math.min(next, range.end);
        }
      }
      if (next <= cursor) next = cursor + 1;
      final active = entities
          .where((e) => e.offset <= cursor && e.end >= next)
          .toList();
      final segment = text.substring(cursor, next);
      if (segment == '\n') {
        spans.add(const TextSpan(text: '\n'));
        cursor = next;
        continue;
      }
      String? detectedUrl;
      for (final range in detectedUrls) {
        if (range.start <= cursor && range.end >= next) {
          detectedUrl = range.url;
          break;
        }
      }
      spans.addAll(
        _textSegmentSpans(
          segment,
          active,
          base,
          link,
          fontSize,
          outgoing,
          textOnly: textOnly,
          batchEmojiRepaints: batchEmojiRepaints,
          detectedUrl: detectedUrl,
        ),
      );
      cursor = next;
    }
    return spans;
  }

  /// [textOnly] builds plain text where a rendered run would be an inline
  /// widget — an inline-code pill, a formula, a custom emoji, an inline button.
  /// A TextPainter that only measures (the clock's fit check, for one) has no
  /// placeholder dimensions to give those widgets, and asking it to lay one out
  /// throws: an assertion in a debug build, a null check on the missing
  /// dimensions in a release one — which is how a message carrying monospace
  /// became a grey box.
  List<InlineSpan> _textSegmentSpans(
    String segment,
    List<MessageTextEntity> active,
    Color base,
    Color link,
    double fontSize,
    bool outgoing, {
    bool textOnly = false,
    bool batchEmojiRepaints = false,
    String? detectedUrl,
  }) {
    final spoilerKey = active.spoilerKey;
    final spoilerHidden =
        spoilerKey != null && !_revealedSpoilers.contains(spoilerKey);
    if (spoilerHidden) {
      final recognizer = TapGestureRecognizer()
        ..onTap = () {
          if (!mounted) return;
          _updateState(() => _revealedSpoilers.add(spoilerKey));
        };
      _linkRecognizers.add(recognizer);
      return [
        TextSpan(
          text: segment,
          style: _entityStyle(active, base, link),
          recognizer: recognizer,
        ),
      ];
    }

    final effectiveActive = spoilerKey == null
        ? active
        : active
              .where((e) => e.type != 'textEntityTypeSpoiler')
              .toList(growable: false);
    final style = _entityStyle(effectiveActive, base, link);
    final inlineButton = _inlineButton(effectiveActive);
    if (textOnly) return [TextSpan(text: segment, style: style)];
    if (inlineButton != null) {
      return [
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 88, maxWidth: 220),
            child: _buttonCell(inlineButton, outgoing),
          ),
        ),
      ];
    }
    final customEmojiId = effectiveActive.customEmojiId;
    if (customEmojiId != null) {
      return [
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: SelectableCustomEmojiView(
            id: customEmojiId,
            fallbackText: segment,
            size: math.max(20, (fontSize * 1.15).roundToDouble()),
            color: style.color ?? base,
            // A wall of emoji paints into one paragraph layer; a lone glyph
            // keeps its own small boundary so it cannot force a long text run
            // to repaint with it.
            isolateRepaints: !batchEmojiRepaints,
          ),
        ),
      ];
    }
    if (effectiveActive.hasMathematicalExpression) {
      return [_inlineMathSpan(segment, style, fontSize)];
    }
    if (_hasInlineCode(effectiveActive)) {
      return [_inlineCodeSpan(segment, style, fontSize)];
    }
    final userId = effectiveActive.mentionUserId;
    if (userId != null) {
      final recognizer = TapGestureRecognizer()
        ..onTap = () {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => ProfileDetailView(userId: userId, name: segment),
            ),
          );
        };
      _linkRecognizers.add(recognizer);
      return [TextSpan(text: segment, style: style, recognizer: recognizer)];
    }
    if (detectedUrl != null) {
      // A piece of a URL run the reference client's Linkify pass would have
      // covered as one link: every piece — the scheme included — points at
      // the whole URL.
      final recognizer = _MessageLinkRecognizer(
        kind: MessageLinkKind.url,
        copyValue: detectedUrl,
        qrValue: _linkQrValueFor(detectedUrl),
        onOpen: () => openLink(context, detectedUrl),
      )..onTap = () => openLink(context, detectedUrl);
      _linkRecognizers.add(recognizer);
      return [
        TextSpan(
          text: segment,
          style: _pressedLinkStyle(
            _autoLinkStyle(style, link),
            detectedUrl,
            link,
          ),
          recognizer: recognizer,
        ),
      ];
    }
    final target = _entityTapTarget(segment, effectiveActive);
    if (target == '__bot_command__') {
      final recognizer = TapGestureRecognizer()
        ..onTap = () => widget.bubble.onBotCommandTap?.call(segment.trim());
      _linkRecognizers.add(recognizer);
      return [TextSpan(text: segment, style: style, recognizer: recognizer)];
    }
    if (target == '__hashtag__') {
      if (widget.bubble.onHashtagTap == null) {
        return [TextSpan(text: segment, style: style)];
      }
      final recognizer =
          _MessageLinkRecognizer(
              kind: MessageLinkKind.hashtag,
              copyValue: segment,
              onOpen: () =>
                  widget.bubble.onHashtagTap?.call(normalizedHashtag(segment)),
            )
            ..onTap = () =>
                widget.bubble.onHashtagTap?.call(normalizedHashtag(segment));
      _linkRecognizers.add(recognizer);
      return [TextSpan(text: segment, style: style, recognizer: recognizer)];
    }
    if (target != null) {
      final copyValue = _linkCopyValueFor(target, segment);
      final recognizer = _MessageLinkRecognizer(
        kind: _linkKindFor(target),
        copyValue: copyValue,
        qrValue: _linkQrValueFor(target),
        onOpen: () => openLink(context, target),
      )..onTap = () => openLink(context, target);
      _linkRecognizers.add(recognizer);
      return [
        TextSpan(
          text: segment,
          style: _pressedLinkStyle(style, copyValue, link),
          recognizer: recognizer,
        ),
      ];
    }
    if (_hasPreCode(active)) return [TextSpan(text: segment, style: style)];
    return _linkSpansStyled(segment, style, link);
  }

  InlineSpan _inlineCodeSpan(String segment, TextStyle style, double fontSize) {
    return WidgetSpan(
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      child: GestureDetector(
        key: const ValueKey('message-inline-code'),
        behavior: HitTestBehavior.opaque,
        onTap: () => _copyMonospaceText(segment),
        child: TapCursor(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
            decoration: BoxDecoration(
              color: _codeBackgroundColor,
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            child: Text(
              segment,
              // `CodeHighlighting.Span(smallerSize: true)`: inline code sits
              // below the body by its own length's decrement.
              style: style.copyWith(
                fontSize: AppTextSize.messageInlineCode(
                  fontSize,
                  segment.length,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  InlineSpan _inlineMathSpan(String segment, TextStyle style, double fontSize) {
    return WidgetSpan(
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      child: _LatexView(
        expression: segment,
        style: style.copyWith(fontSize: fontSize),
      ),
    );
  }

  bool _hasInlineCode(List<MessageTextEntity> active) {
    return active.any((e) => e.type == 'textEntityTypeCode');
  }

  MessageButton? _inlineButton(List<MessageTextEntity> active) {
    for (final entity in active.reversed) {
      if (entity.type == 'textEntityTypeButton' && entity.button != null) {
        return entity.button;
      }
    }
    return null;
  }

  bool _hasPreCode(List<MessageTextEntity> active) {
    return active.any(
      (e) => e.type == 'textEntityTypePre' || e.type == 'textEntityTypePreCode',
    );
  }

  TextStyle _entityStyle(
    List<MessageTextEntity> active,
    Color base,
    Color link,
  ) {
    var color = base;
    var weight = FontWeight.w400;
    FontStyle? fontStyle;
    Color? backgroundColor;
    var useCodeFont = false;
    var fontFeatures = const <FontFeature>[];
    final decorations = <TextDecoration>[];
    var isLink = false;
    for (final e in active) {
      switch (e.type) {
        case 'textEntityTypeBold':
          weight = FontWeight.w600;
        case 'textEntityTypeItalic':
          fontStyle = FontStyle.italic;
        case 'textEntityTypeUnderline':
          decorations.add(TextDecoration.underline);
        case 'textEntityTypeStrikethrough':
          decorations.add(TextDecoration.lineThrough);
        case 'textEntityTypeCode':
          useCodeFont = true;
        case 'textEntityTypePre':
        case 'textEntityTypePreCode':
          useCodeFont = true;
        case 'textEntityTypeSpoiler':
          color = base.withValues(alpha: 0.06);
          backgroundColor = base.withValues(alpha: 0.34);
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
          color = link;
          isLink = true;
        case 'textEntityTypeMediaTimestamp':
          color = link;
          weight = FontWeight.w600;
          isLink = true;
        case 'textEntityTypeMarked':
          backgroundColor = Colors.amber.withValues(alpha: 0.32);
        case 'textEntityTypeSubscript':
          fontFeatures = const [FontFeature.subscripts()];
        case 'textEntityTypeSuperscript':
          fontFeatures = const [FontFeature.superscripts()];
        case 'textEntityTypeDateTime':
          color = link;
          isLink = true;
      }
    }
    final fallbackUnderline =
        isLink &&
        !active.any((entity) => entity.type == 'textEntityTypeSpoiler') &&
        _underlinesLinks(base, link);
    if (fallbackUnderline && !decorations.contains(TextDecoration.underline)) {
      decorations.add(TextDecoration.underline);
    }
    final style = TextStyle(
      color: color,
      fontWeight: weight,
      fontStyle: fontStyle,
      backgroundColor: backgroundColor,
      decoration: decorations.isEmpty
          ? null
          : TextDecoration.combine(decorations),
      decorationColor: color,
      decorationStyle: fallbackUnderline ? TextDecorationStyle.solid : null,
      decorationThickness: fallbackUnderline ? 1.0 : null,
      fontFeatures: fontFeatures.isEmpty ? null : fontFeatures,
    );
    return useCodeFont ? _theme.codeTextStyle(style) : style;
  }

  String? _entityTapTarget(String segment, List<MessageTextEntity> active) {
    for (final e in active.reversed) {
      switch (e.type) {
        case 'textEntityTypeTextUrl':
          return e.url;
        case 'textEntityTypeUrl':
          return segment;
        case 'textEntityTypeMention':
          // A mention resolves in-app through TDLib like any tg:// link. The
          // tg:// spelling also keeps a FAILED resolution out of the web
          // browser: _openUnhandledLink offers tg:// to other Telegram apps
          // (or reports it), while an https://t.me fallback opens a browser
          // tab — the reported "tap @name, land in the browser".
          return segment.startsWith('@')
              ? 'tg://resolve?domain=${segment.substring(1)}'
              : null;
        case 'textEntityTypeHashtag':
          return '__hashtag__';
        case 'textEntityTypeCashtag':
        case 'textEntityTypeBotCommand':
          return e.type == 'textEntityTypeBotCommand'
              ? '__bot_command__'
              : null;
        case 'textEntityTypeEmailAddress':
          return 'mailto:$segment';
        case 'textEntityTypePhoneNumber':
          return telephoneUri(segment);
        case 'textEntityTypeBankCardNumber':
          return null;
        case 'textEntityTypeMentionName':
          return null;
      }
    }
    return null;
  }

  List<InlineSpan> _linkSpansStyled(
    String text,
    TextStyle baseStyle,
    Color link,
  ) {
    final spans = <InlineSpan>[];
    var last = 0;
    for (final m in _MessageBubbleState._linkRegExp.allMatches(text)) {
      if (m.start > last) {
        spans.add(
          TextSpan(text: text.substring(last, m.start), style: baseStyle),
        );
      }
      final matched = text.substring(m.start, m.end);
      final isMention = m.group(2) != null;
      final isHashtag = m.group(3) != null;
      final target = isMention
          ? 'tg://resolve?domain=${matched.substring(1)}'
          : matched;
      if (isHashtag && widget.bubble.onHashtagTap == null) {
        spans.add(
          TextSpan(text: matched, style: _autoLinkStyle(baseStyle, link)),
        );
        last = m.end;
        continue;
      }
      final copyValue = isHashtag || isMention ? matched : target;
      final recognizer =
          _MessageLinkRecognizer(
              kind: isHashtag
                  ? MessageLinkKind.hashtag
                  : isMention
                  ? MessageLinkKind.mention
                  : MessageLinkKind.url,
              copyValue: copyValue,
              qrValue: isHashtag ? null : _linkQrValueFor(target),
              onOpen: () {
                if (isHashtag) {
                  widget.bubble.onHashtagTap?.call(normalizedHashtag(matched));
                } else {
                  openLink(context, target);
                }
              },
            )
            ..onTap = () {
              if (isHashtag) {
                widget.bubble.onHashtagTap?.call(normalizedHashtag(matched));
              } else {
                openLink(context, target);
              }
            };
      _linkRecognizers.add(recognizer);
      spans.add(
        TextSpan(
          text: matched,
          style: _pressedLinkStyle(
            _autoLinkStyle(baseStyle, link),
            copyValue,
            link,
          ),
          recognizer: recognizer,
        ),
      );
      last = m.end;
    }
    if (last < text.length) {
      spans.add(TextSpan(text: text.substring(last), style: baseStyle));
    }
    return spans;
  }

  /// A mail or phone target is not a URL; the copy item names what it is.
  MessageLinkKind _linkKindFor(String target) {
    final lower = target.toLowerCase();
    if (lower.startsWith('mailto:')) return MessageLinkKind.email;
    if (lower.startsWith('tel:')) return MessageLinkKind.phone;
    return MessageLinkKind.url;
  }

  /// A URL copies as itself; a mail or phone run copies the readable value,
  /// the way the reference client's CopyLink/CopyMail items do. A mention
  /// copies the visible @name, not its tg:// resolve target.
  String _linkCopyValueFor(String target, String visible) {
    final lower = target.toLowerCase();
    if (lower.startsWith('mailto:')) return target.substring(7);
    if (lower.startsWith('tel:')) return visible;
    if (lower.startsWith('tg://resolve?domain=')) return visible;
    return target;
  }

  /// Only a real web address can be shared as a QR code. A mention's QR is
  /// its t.me spelling — the scannable form of the same destination.
  String? _linkQrValueFor(String target) {
    final lower = target.toLowerCase();
    if (lower.startsWith('http://') || lower.startsWith('https://')) {
      return target;
    }
    if (lower.startsWith('www.')) return 'https://$target';
    if (lower.startsWith('t.me/')) return 'https://$target';
    const resolvePrefix = 'tg://resolve?domain=';
    if (lower.startsWith(resolvePrefix)) {
      return 'https://t.me/${target.substring(resolvePrefix.length)}';
    }
    return null;
  }

  TextStyle _autoLinkStyle(TextStyle baseStyle, Color link) {
    if (!_underlinesLinks(baseStyle.color ?? _colors.textPrimary, link)) {
      return baseStyle.copyWith(color: link);
    }
    final existing = baseStyle.decoration;
    final decoration = existing == null || existing == TextDecoration.none
        ? TextDecoration.underline
        : existing == TextDecoration.underline
        ? existing
        : TextDecoration.combine([existing, TextDecoration.underline]);
    return baseStyle.copyWith(
      color: link,
      decoration: decoration,
      decorationColor: link,
      decorationStyle: TextDecorationStyle.solid,
      decorationThickness: 1.0,
    );
  }
}

/// [start]..[end] without the line breaks that framed a fence or opened and
/// closed a quote.
///
/// A block entity keeps the newline that ended the fence's opening line and
/// the one before its closing line; laid out as-is, each paints a full empty
/// line — the blank strip under a quote or code plate. Telegram draws none of
/// that space, so the range is trimmed before layout.
@visibleForTesting
(int, int) trimmedMessageBlockRange(String text, int start, int end) {
  final limit = text.length;
  var from = start.clamp(0, limit).toInt();
  var to = end.clamp(from, limit).toInt();
  while (from < to &&
      (text.codeUnitAt(from) == 0x0A || text.codeUnitAt(from) == 0x0D)) {
    from++;
  }
  while (to > from &&
      (text.codeUnitAt(to - 1) == 0x0A || text.codeUnitAt(to - 1) == 0x0D)) {
    to--;
  }
  return (from, to);
}
