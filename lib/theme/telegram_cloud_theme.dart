import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import '../chat/appearance/chat_wallpaper.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_image_loader.dart';
import 'app_theme.dart';
import 'telegram_theme_parsers.dart';

export 'telegram_theme_parsers.dart'
    show
        ParsedTelegramThemeFile,
        TelegramThemePlatform,
        parseTelegramAndroidTheme,
        parseTelegramDesktopTheme,
        parseTelegramIosTheme,
        parseTelegramMacosTheme,
        parseTelegramThemeFile,
        telegramThemePlatformFallbackOrder,
        telegramThemePlatformForDocument;

typedef TelegramThemeQuery =
    Future<Map<String, dynamic>> Function(Map<String, dynamic> request);
typedef TelegramThemeFilePath = Future<String?> Function(int fileId);
typedef TelegramThemeSupportDirectory = Future<Directory> Function();

// Deriving these three costs a few hundred palette probes plus HSL and
// alpha-blend work, and they are read once per message row and twice per
// ThemeData build. TelegramCloudTheme is const-constructible so the memo
// cannot be an instance field; a weak side table keyed on the (immutable)
// theme instance does the same job without retaining it.
final Expando<AppColors> _uiColorsCache = Expando<AppColors>('uiColors');
final Expando<TelegramMessageColors> _messageColorsCache =
    Expando<TelegramMessageColors>('messageColors');
final Expando<List<Color>> _senderNameColorsCache = Expando<List<Color>>(
  'senderNameColors',
);

Color _distinctPinnedRowColor({
  required Color background,
  required Color candidate,
  required Color accent,
  required bool isDark,
}) {
  // Several Telegram palettes expose `chats_pinnedOverlay` as a translucent
  // tint, not as a complete row surface. Chat rows sit above the always-painted
  // swipe actions, so passing that tint through unchanged lets every action
  // bleed through a closed pinned row. Resolve the overlay against the list
  // background before comparing or returning it.
  final resolvedCandidate = Color.alphaBlend(candidate, background);
  int channel(int value, int shift) => (value >> shift) & 0xFF;
  final backgroundValue = background.toARGB32();
  final candidateValue = resolvedCandidate.toARGB32();
  final difference = [16, 8, 0]
      .map(
        (shift) =>
            (channel(backgroundValue, shift) - channel(candidateValue, shift))
                .abs(),
      )
      .reduce((largest, value) => value > largest ? value : largest);
  if (difference >= 6) return resolvedCandidate;

  var tint = accent;
  final accentValue = accent.toARGB32();
  final accentDifference = [16, 8, 0]
      .map(
        (shift) =>
            (channel(backgroundValue, shift) - channel(accentValue, shift))
                .abs(),
      )
      .reduce((largest, value) => value > largest ? value : largest);
  if (accentDifference < 12) {
    tint = isDark ? const Color(0xFFFFFFFF) : const Color(0xFF000000);
  }
  return Color.alphaBlend(
    tint.withValues(alpha: isDark ? 0.07 : 0.045),
    background,
  );
}

Color _structuralDividerColor({
  required Color background,
  required Color surface,
  required Color candidate,
  required bool isDark,
}) {
  // Community themes occasionally use the Android `divider` token as a
  // saturated decorative accent. That works for a handful of Telegram-owned
  // surfaces, but Mithka's single structural token is also used for every
  // list separator and panel border, where a vivid line becomes visual noise.
  // Keep ordinary theme dividers intact and neutralize only a strongly
  // chromatic, off-surface candidate. Resolve translucent imported surfaces
  // first so the separator does not change with an unrelated ancestor.
  final canvas = isDark ? const Color(0xFF000000) : const Color(0xFFFFFFFF);
  final opaqueBackground = Color.alphaBlend(background, canvas);
  final resolvedSurface = Color.alphaBlend(surface, opaqueBackground);
  final resolved = Color.alphaBlend(candidate, resolvedSurface);
  final resolvedHsl = HSLColor.fromColor(resolved);

  int channel(Color color, int shift) => (color.toARGB32() >> shift) & 0xFF;
  final channelDifference = <int>[16, 8, 0].map(
    (shift) =>
        (channel(resolved, shift) - channel(resolvedSurface, shift)).abs(),
  );
  final largestDifference = channelDifference.reduce(
    (largest, value) => value > largest ? value : largest,
  );
  final isVividOffSurface =
      resolvedHsl.saturation >= 0.36 && largestDifference >= 32;
  if (!isVividOffSurface) return candidate;

  final neutral = readableForeground(
    resolvedSurface,
  ).withValues(alpha: isDark ? 0.12 : 0.10);
  return Color.alphaBlend(neutral, resolvedSurface);
}

Color _distinctGroupedBackgroundColor({
  required Color card,
  required Color candidate,
  required bool isDark,
}) {
  final canvas = isDark ? const Color(0xFF000000) : const Color(0xFFFFFFFF);
  final resolvedCard = Color.alphaBlend(card, canvas);
  final resolvedCandidate = Color.alphaBlend(candidate, canvas);

  int channel(Color color, int shift) => (color.toARGB32() >> shift) & 0xFF;
  int difference(Color first, Color second) => <int>[16, 8, 0]
      .map((shift) => (channel(first, shift) - channel(second, shift)).abs())
      .reduce((largest, value) => value > largest ? value : largest);
  if (difference(resolvedCard, resolvedCandidate) >= 6) return candidate;

  // Grouped pages need a canvas distinct from their rounded cards. Telegram
  // themes sometimes assign the same color to both Android tokens, erasing
  // the card silhouette. Prefer the conventional darker canvas, then lift it
  // only when the imported color is already too close to black to darken.
  final darkened = Color.alphaBlend(
    const Color(0xFF000000).withValues(alpha: isDark ? 0.12 : 0.045),
    resolvedCandidate,
  );
  if (difference(resolvedCard, darkened) >= 6) return darkened;
  return Color.alphaBlend(
    const Color(0xFFFFFFFF).withValues(alpha: 0.07),
    resolvedCandidate,
  );
}

enum TelegramThemeSemanticColor {
  background,
  basicAccent,
  text,
  grayText,
  redUi,
  greenUi,
  darkGrayText,
  card,
  navBar,
  groupedBackground,
  primaryText,
  secondaryText,
  tertiaryText,
  divider,
  accent,
  onAccent,
  dialogButton,
  dialogText,
  badgeBackground,
  badgeText,
  accentButton,
  accentButtonText,
  chatBackground,
  searchFill,
  inputBarBackground,
  panelBackground,
  pinnedRow,
  listHeaderTint,
  incomingBubble,
  incomingText,
  outgoingBubble,
  outgoingText,
  senderName,
}

@immutable
class TelegramMessageColors {
  const TelegramMessageColors({
    required this.incomingLink,
    required this.outgoingLink,
    required this.incomingQuote,
    required this.outgoingQuote,
    required this.incomingReplyLine,
    required this.outgoingReplyLine,
    required this.incomingReplyName,
    required this.outgoingReplyName,
    required this.incomingReplyText,
    required this.outgoingReplyText,
    required this.incomingReplyMediaText,
    required this.outgoingReplyMediaText,
    required this.incomingForwardedName,
    required this.outgoingForwardedName,
    required this.incomingPreviewLine,
    required this.outgoingPreviewLine,
    required this.incomingSiteName,
    required this.outgoingSiteName,
    required this.incomingTime,
    required this.outgoingTime,
  });

  factory TelegramMessageColors.fromChatThemeStyle(ChatThemeStyle style) {
    final incomingText = style.incomingTextColor;
    final outgoingText = style.outgoingTextColor;
    final incomingAccent = style.nameColor;
    final outgoingAccent = style.outgoingMessageAccentColor == 0
        ? outgoingText
        : style.outgoingAccentColor;
    return TelegramMessageColors(
      incomingLink: incomingAccent,
      outgoingLink: outgoingAccent,
      incomingQuote: incomingAccent,
      outgoingQuote: outgoingAccent,
      incomingReplyLine: incomingAccent,
      outgoingReplyLine: outgoingAccent,
      incomingReplyName: incomingAccent,
      outgoingReplyName: outgoingAccent,
      incomingReplyText: incomingText.withValues(alpha: 0.72),
      outgoingReplyText: outgoingText.withValues(alpha: 0.72),
      incomingReplyMediaText: incomingText.withValues(alpha: 0.72),
      outgoingReplyMediaText: outgoingText.withValues(alpha: 0.72),
      incomingForwardedName: incomingAccent,
      outgoingForwardedName: outgoingAccent,
      incomingPreviewLine: incomingAccent,
      outgoingPreviewLine: outgoingAccent,
      incomingSiteName: incomingAccent,
      outgoingSiteName: outgoingAccent,
      incomingTime: incomingText.withValues(alpha: 0.65),
      outgoingTime: outgoingText.withValues(alpha: 0.65),
    );
  }

  final Color incomingLink;
  final Color outgoingLink;
  final Color incomingQuote;
  final Color outgoingQuote;
  final Color incomingReplyLine;
  final Color outgoingReplyLine;
  final Color incomingReplyName;
  final Color outgoingReplyName;
  final Color incomingReplyText;
  final Color outgoingReplyText;
  final Color incomingReplyMediaText;
  final Color outgoingReplyMediaText;
  final Color incomingForwardedName;
  final Color outgoingForwardedName;
  final Color incomingPreviewLine;
  final Color outgoingPreviewLine;
  final Color incomingSiteName;
  final Color outgoingSiteName;
  final Color incomingTime;
  final Color outgoingTime;
}

@immutable
class TelegramCloudTheme {
  const TelegramCloudTheme({
    required this.slug,
    required this.rawTitle,
    required this.baseTheme,
    required this.accentColorValue,
    required this.outgoingColors,
    required this.palette,
    this.wallpaper,
  });

  final String slug;
  final String rawTitle;
  final String baseTheme;
  final int accentColorValue;
  final List<int> outgoingColors;
  final Map<String, int> palette;
  final ChatWallpaper? wallpaper;

  bool get isBuiltIn => slug.startsWith('builtin:');

  /// Where others can get this theme. Only a cloud theme has one.
  String get shareAddress => 't.me/addtheme/$slug';

  /// UI title: built-in themes translate through l10n (the stored [rawTitle]
  /// is their English identifier); cloud themes keep their server-given name.
  String get displayTitle => switch (slug) {
    'builtin:classic' => AppStrings.t(AppStringKeys.themeClassicName),
    'builtin:day' => AppStrings.t(AppStringKeys.themeDayName),
    'builtin:dark' => AppStrings.t(AppStringKeys.themeDarkName),
    'builtin:night' => AppStrings.t(AppStringKeys.themeNightName),
    _ => rawTitle,
  };

  bool get isDark =>
      baseTheme == 'builtInThemeNight' || baseTheme == 'builtInThemeTinted';

  Color get accentColor => _themeColor(
    accentColorValue,
    fallback: isDark ? const Color(0xFF5EA0FF) : const Color(0xFF2A72D4),
  );

  /// Returns an official built-in theme with a user-selected Telegram tint.
  /// Imported `.attheme` palettes are intentionally immutable: changing a
  /// color there would no longer represent the installed theme document.
  TelegramCloudTheme withBuiltInAccent(Color color) {
    if (!isBuiltIn) return this;
    final rgb = color.toARGB32() & 0x00FFFFFF;
    final updatedPalette = Map<String, int>.of(palette);
    for (final key in const [
      'list.accent',
      'windowBackgroundWhiteBlueText',
      'windowActiveTextFg',
      'list_itemAccent',
      'chat_linkText',
    ]) {
      updatedPalette[key] = rgb;
    }
    final hsl = HSLColor.fromColor(color);
    final outgoing = isDark
        ? hsl
              .withSaturation((hsl.saturation * 0.72).clamp(0.18, 0.78))
              .withLightness((hsl.lightness * 0.58).clamp(0.20, 0.42))
              .toColor()
        : hsl
              .withSaturation((hsl.saturation * 0.34).clamp(0.10, 0.42))
              .withLightness((0.90 + hsl.lightness * 0.06).clamp(0.88, 0.96))
              .toColor();
    return TelegramCloudTheme(
      slug: slug,
      rawTitle: rawTitle,
      baseTheme: baseTheme,
      accentColorValue: rgb,
      outgoingColors: [outgoing.toARGB32() & 0x00FFFFFF],
      palette: Map.unmodifiable(updatedPalette),
      wallpaper: wallpaper,
    );
  }

  Color? get outgoingColor {
    if (outgoingColors.isEmpty) {
      return semanticColor(TelegramThemeSemanticColor.outgoingBubble);
    }
    if (outgoingColors.length == 1) {
      return _themeColor(outgoingColors.first);
    }
    return Color.lerp(
      _themeColor(outgoingColors.first),
      _themeColor(outgoingColors.last),
      0.5,
    );
  }

  Color? get outgoingTextColor => _paletteColor(const [
    'chat_messageTextOut',
    'chat.message.outgoing.primaryText',
    'textBubble_outgoing',
    'historyTextOutFg',
  ]);

  Color? get incomingColor => _paletteColor(const [
    'chat_inBubble',
    'chat.message.incoming.bubble.withWp.bg',
    'chat.message.incoming.bubble.withoutWp.bg',
    'bubbleBackground_incoming',
    'msgInBg',
  ]);

  Color? get incomingTextColor => _paletteColor(const [
    'chat_messageTextIn',
    'chat.message.incoming.primaryText',
    'textBubble_incoming',
    'historyTextInFg',
  ]);

  /// Bubble fill while the message is selected. Telegram ships this as its own
  /// key rather than tinting the base fill — the defaults are a wash over it
  /// (#ecf7fd over white incoming, #d9f7c5 over #efffde outgoing), so a theme
  /// is free to make the selected state anything it likes.
  Color? get incomingSelectedColor =>
      _paletteColor(const ['chat_inBubbleSelected', 'msgInBgSelected']);

  Color? get outgoingSelectedColor =>
      _paletteColor(const ['chat_outBubbleSelected', 'msgOutBgSelected']);

  TelegramMessageColors get messageColors {
    final cached = _messageColorsCache[this];
    if (cached != null) return cached;
    final computed = _computeMessageColors();
    _messageColorsCache[this] = computed;
    return computed;
  }

  TelegramMessageColors _computeMessageColors() {
    final ui = uiColors;
    final incomingText = incomingTextColor ?? ui.bubbleIncomingText;
    final outgoingText =
        outgoingTextColor ??
        ((outgoingColor?.computeLuminance() ?? 1) > 0.58
            ? const Color(0xFF171717)
            : const Color(0xFFFFFFFF));
    final incomingLink =
        _paletteColor(const [
          'chat_messageLinkIn',
          'chat.message.incoming.linkText',
          'linkBubble_incoming',
          'historyLinkInFg',
        ]) ??
        accentColor;
    final outgoingLink =
        _paletteColor(const [
          'chat_messageLinkOut',
          'chat.message.outgoing.linkText',
          'linkBubble_outgoing',
          'historyLinkOutFg',
        ]) ??
        outgoingText;
    final incomingQuote =
        _paletteColor(const ['chat_inQuote', 'chat_inReplyLine']) ??
        incomingLink;
    final outgoingQuote =
        _paletteColor(const ['chat_outQuote', 'chat_outReplyLine']) ??
        outgoingLink;
    final incomingReplyLine =
        _paletteColor(const ['chat_inReplyLine']) ?? incomingQuote;
    final outgoingReplyLine =
        _paletteColor(const ['chat_outReplyLine']) ?? outgoingQuote;
    final incomingReplyName =
        _paletteColor(const ['chat_inReplyNameText']) ?? incomingReplyLine;
    final outgoingReplyName =
        _paletteColor(const ['chat_outReplyNameText']) ?? outgoingReplyLine;
    final incomingReplyText =
        _paletteColor(const ['chat_inReplyMessageText']) ??
        incomingText.withValues(alpha: 0.72);
    final outgoingReplyText =
        _paletteColor(const ['chat_outReplyMessageText']) ??
        outgoingText.withValues(alpha: 0.72);
    return TelegramMessageColors(
      incomingLink: incomingLink,
      outgoingLink: outgoingLink,
      incomingQuote: incomingQuote,
      outgoingQuote: outgoingQuote,
      incomingReplyLine: incomingReplyLine,
      outgoingReplyLine: outgoingReplyLine,
      incomingReplyName: incomingReplyName,
      outgoingReplyName: outgoingReplyName,
      incomingReplyText: incomingReplyText,
      outgoingReplyText: outgoingReplyText,
      incomingReplyMediaText:
          _paletteColor(const ['chat_inReplyMediaMessageText']) ??
          incomingReplyText,
      outgoingReplyMediaText:
          _paletteColor(const ['chat_outReplyMediaMessageText']) ??
          outgoingReplyText,
      incomingForwardedName:
          _paletteColor(const ['chat_inForwardedNameText']) ?? incomingLink,
      outgoingForwardedName:
          _paletteColor(const ['chat_outForwardedNameText']) ?? outgoingLink,
      incomingPreviewLine:
          _paletteColor(const ['chat_inPreviewLine']) ?? incomingLink,
      outgoingPreviewLine:
          _paletteColor(const ['chat_outPreviewLine']) ?? outgoingLink,
      incomingSiteName:
          _paletteColor(const ['chat_inSiteNameText']) ?? incomingLink,
      outgoingSiteName:
          _paletteColor(const ['chat_outSiteNameText']) ?? outgoingLink,
      incomingTime:
          _paletteColor(const ['chat_inTimeText']) ??
          incomingText.withValues(alpha: 0.65),
      outgoingTime:
          _paletteColor(const ['chat_outTimeText']) ??
          outgoingText.withValues(alpha: 0.65),
    );
  }

  /// Resolves one reusable semantic variable using Telegram's fidelity order:
  /// Android, iOS, macOS, then TDesktop.
  Color? semanticColor(TelegramThemeSemanticColor semantic) =>
      _paletteColor(switch (semantic) {
        TelegramThemeSemanticColor.background => const [
          'windowBackgroundWhite',
          'list.plainBg',
          'background',
          'listBackground',
          'windowBg',
          'list_plainBackground',
          'root_background',
        ],
        TelegramThemeSemanticColor.basicAccent => const [
          'windowBackgroundWhiteBlueText',
          'windowBackgroundWhiteBlueHeader',
          'list.accent',
          'root.tabBar.selectedIcon',
          'basicAccent',
          'windowActiveTextFg',
          'activeButtonBg',
        ],
        TelegramThemeSemanticColor.text => const [
          'windowBackgroundWhiteBlackText',
          'chatList_title',
          'list.primaryText',
          'text',
          'windowFg',
        ],
        TelegramThemeSemanticColor.grayText => const [
          'windowBackgroundWhiteGrayText',
          'chatList_message',
          'list.secondaryText',
          'grayText',
          'windowSubTextFg',
        ],
        TelegramThemeSemanticColor.redUi => const [
          'windowBackgroundWhiteRedText',
          'list.itemDestructiveColor',
          'list.destructiveColor',
          'list.destructive',
          'redUI',
          'attentionButtonFg',
          'boxTextFgError',
        ],
        TelegramThemeSemanticColor.greenUi => const [
          'windowBackgroundWhiteGreenText',
          'list.freeTextSuccess',
          'list.freeTextSuccessColor',
          'greenUI',
          'paymentsCheckboxFg',
          'callIconFg',
        ],
        TelegramThemeSemanticColor.darkGrayText => const [
          'windowBackgroundWhiteGrayText2',
          'chatList_dateText',
          'list.secondaryText',
          'darkGrayText',
          'windowSubTextFg',
        ],
        TelegramThemeSemanticColor.card => const [
          'windowBackgroundWhite',
          'list.itemBlocksBg',
          'list.blocksBg',
          'background',
          'listBackground',
          'boxBg',
          'windowBg',
          'list_blocksBackground',
        ],
        TelegramThemeSemanticColor.navBar => const [
          'actionBarDefault',
          'root.navBar.opaqueBackground',
          'root.navBar.background',
          'background',
          'titleBgActive',
          'root_navigationBar',
          'root_tabBar_background',
        ],
        TelegramThemeSemanticColor.groupedBackground => const [
          'windowBackgroundGray',
          'list.blocksBg',
          'grayBackground',
          'windowBg',
          'list_blocksBackground',
          'root_background',
        ],
        TelegramThemeSemanticColor.primaryText => const [
          'windowBackgroundWhiteBlackText',
          'chatList_title',
          'list.primaryText',
          'text',
          'windowFg',
          'list_itemPrimaryText',
        ],
        TelegramThemeSemanticColor.secondaryText => const [
          'windowBackgroundWhiteGrayText',
          'chatList_message',
          'list.secondaryText',
          'grayText',
          'listGrayText',
          'windowSubTextFg',
          'list_itemSecondaryText',
        ],
        TelegramThemeSemanticColor.tertiaryText => const [
          'chatList_dateText',
          'list.secondaryText',
          'darkGrayText',
          'listGrayText',
          'windowSubTextFg',
          'list_itemSecondaryText',
        ],
        TelegramThemeSemanticColor.divider => const [
          'divider',
          'list_itemSeparator',
          'chatList_itemSeparator',
          'list.plainSeparator',
          'border',
          'menuSeparatorFg',
        ],
        TelegramThemeSemanticColor.accent => const [
          'windowBackgroundWhiteBlueText',
          'chat_linkText',
          'list_itemAccent',
          'list.accent',
          'accent',
          'basicAccent',
          'link',
          'windowActiveTextFg',
        ],
        // What Telegram draws *on top of* an accent fill — the glyph on the
        // floating action button, the label on the blue "Add" button, the tick
        // inside a filled checkbox. Every client stores this as its own key and
        // none of them derive it from the accent, so neither do we.
        TelegramThemeSemanticColor.onAccent => const [
          'chats_actionIcon',
          'featuredStickers_buttonText',
          'checkboxCheck',
          'list.itemCheckColors.foregroundColor',
          'list.itemCheckColors.foreground',
          'underSelectedColor',
          'activeButtonFg',
        ],
        // Dialog buttons are flat text in every client, so this is the label
        // colour rather than a fill.
        TelegramThemeSemanticColor.dialogButton => const [
          'dialogButton',
          'actionSheet.controlAccent',
          'accentColor',
          'windowActiveTextFg',
        ],
        TelegramThemeSemanticColor.dialogText => const [
          'dialogTextBlack',
          'actionSheet.primaryText',
          'textColor',
          'windowFg',
        ],
        TelegramThemeSemanticColor.badgeBackground => const [
          'chats_unreadCounter',
          'chatList.unreadBadgeActive',
          'badgeBackgroundColor',
          'dialogsUnreadBg',
        ],
        TelegramThemeSemanticColor.badgeText => const [
          'chats_unreadCounterText',
          'chatList.unreadBadgeActiveText',
          'badgeTextColor',
          'dialogsUnreadFg',
        ],
        // The filled accent button. Telegram keys the fill and the label as
        // two independent values, so a theme can restyle one without the
        // other and neither is inferred from the accent.
        TelegramThemeSemanticColor.accentButton => const [
          'featuredStickers_addButton',
          'list.itemCheckColors.fillColor',
          'accentColor',
          'activeButtonBg',
        ],
        TelegramThemeSemanticColor.accentButtonText => const [
          'featuredStickers_buttonText',
          'list.itemCheckColors.foregroundColor',
          'underSelectedColor',
          'activeButtonFg',
        ],
        TelegramThemeSemanticColor.chatBackground => const [
          'chat_wallpaper',
          'chat_background',
          'chat.background',
          'chatBackground',
          'historyBg',
        ],
        TelegramThemeSemanticColor.searchFill => const [
          'chatListSearch',
          'list_itemBlocksBackground',
          'root.searchBar.inputFill',
          'grayBackground',
          'filterInputInactiveBg',
          'chatList_searchBarBackground',
        ],
        TelegramThemeSemanticColor.inputBarBackground => const [
          'chat_messagePanelBackground',
          'chat_inputPanel',
          'chat_inputPanelBackground',
          'chat.inputPanel.panelBg',
          'background',
          'historyComposeAreaBg',
        ],
        TelegramThemeSemanticColor.panelBackground => const [
          'emojiPanBg',
          'chat_inputPanel',
          'chat.inputMediaPanel.panelContentVibrantOverlay',
          'grayBackground',
          'windowBg',
          'list_blocksBackground',
        ],
        TelegramThemeSemanticColor.pinnedRow => const [
          'chatList_pinnedItemBackground',
          'chatListPinnedItemBackground',
          'chatList.pinnedItemBackground',
          'chats_pinnedOverlay',
          'list.itemHighlightedBg',
          'grayHighlight',
          'dialogsBg',
          'list.itemHighlightedBackground',
          'list_itemHighlightedBackground',
        ],
        TelegramThemeSemanticColor.listHeaderTint => const [
          'chats_menuTopBackground',
          'chatList_sectionHeaderBackground',
          'chatList.sectionHeaderBg',
          'grayBackground',
          'dialogsBg',
        ],
        TelegramThemeSemanticColor.incomingBubble => const [
          'chat_inBubble',
          'chat.message.incoming.bubble.withWp.bg',
          'chat.message.incoming.bubble.withoutWp.bg',
          'bubbleBackground_incoming',
          'msgInBg',
        ],
        TelegramThemeSemanticColor.incomingText => const [
          'chat_messageTextIn',
          'chat.message.incoming.primaryText',
          'textBubble_incoming',
          'historyTextInFg',
        ],
        TelegramThemeSemanticColor.outgoingBubble => const [
          'chat_outBubble',
          'chat.message.outgoing.bubble.withWp.bg',
          'chat.message.outgoing.bubble.withoutWp.bg',
          'bubbleBackground_outgoing',
          'msgOutBg',
        ],
        TelegramThemeSemanticColor.outgoingText => const [
          'chat_messageTextOut',
          'chat.message.outgoing.primaryText',
          'textBubble_outgoing',
          'historyTextOutFg',
        ],
        TelegramThemeSemanticColor.senderName => const [
          'avatar_nameInMessageBlue',
          'chat_inReplyNameText',
          'chat_inForwardedNameText',
          'chat.message.incoming.accentText',
          'groupPeerNameBlue',
          'linkBubble_incoming',
          'historyPeer1NameFg',
        ],
      });

  /// The compact semantic palette displayed by the global theme picker.
  /// Values follow the imported Telegram document on every supported platform;
  /// app defaults are used only when that semantic is absent everywhere.
  List<Color> get semanticUiPreviewColors {
    final base = isDark ? AppColors.dark : AppColors.light;
    Color value(TelegramThemeSemanticColor semantic, Color fallback) =>
        semanticColor(semantic) ?? fallback;
    return <Color>[
      value(TelegramThemeSemanticColor.background, base.background),
      value(TelegramThemeSemanticColor.basicAccent, accentColor),
      value(TelegramThemeSemanticColor.text, base.textPrimary),
      value(TelegramThemeSemanticColor.grayText, base.textSecondary),
      value(TelegramThemeSemanticColor.accent, accentColor),
      value(TelegramThemeSemanticColor.redUi, const Color(0xFFFF3B30)),
      value(TelegramThemeSemanticColor.greenUi, const Color(0xFF34C759)),
      value(TelegramThemeSemanticColor.darkGrayText, base.textTertiary),
    ];
  }

  Color get senderNameColor =>
      semanticColor(TelegramThemeSemanticColor.senderName) ?? accentColor;

  /// Telegram's assigned sender-name colors in `accent_color_id` order:
  /// red, orange, violet, green, cyan, blue, and pink.
  ///
  /// Android names win over iOS, macOS, and TDesktop aliases. The semantic
  /// fallback samples are reached only when an imported theme has no variable
  /// for that slot.
  List<Color> get senderNameColors {
    final cached = _senderNameColorsCache[this];
    if (cached != null) return cached;
    final computed = List<Color>.unmodifiable(<Color>[
      for (var index = 0; index < _senderNameKeys.length; index++)
        _paletteColor(_senderNameKeys[index]) ?? _senderNameFallback[index],
    ]);
    _senderNameColorsCache[this] = computed;
    return computed;
  }

  /// Per-slot lookup keys, spelled out rather than interpolated: this runs for
  /// every incoming group message and the interpolated form allocated ~70
  /// throwaway Strings per call.
  static const List<List<String>> _senderNameKeys = [
    [
      'avatar_nameInMessageRed',
      'chat.message.incoming.authorName.red',
      'chat.message.incoming.authorNameRed',
      'chat.peerName.red',
      'chat_messageNameRed',
      'chat_messageAuthorRed',
      'groupPeerNameRed',
      'historyPeer1NameFg',
      'avatar_backgroundRed',
      'avatar_backgroundInProfileRed',
    ],
    [
      'avatar_nameInMessageOrange',
      'chat.message.incoming.authorName.orange',
      'chat.message.incoming.authorNameOrange',
      'chat.peerName.orange',
      'chat_messageNameOrange',
      'chat_messageAuthorOrange',
      'groupPeerNameOrange',
      'historyPeer2NameFg',
      'avatar_backgroundOrange',
      'avatar_backgroundInProfileOrange',
    ],
    [
      'avatar_nameInMessageViolet',
      'chat.message.incoming.authorName.violet',
      'chat.message.incoming.authorNameViolet',
      'chat.peerName.violet',
      'chat_messageNameViolet',
      'chat_messageAuthorViolet',
      'groupPeerNameViolet',
      'historyPeer3NameFg',
      'avatar_backgroundViolet',
      'avatar_backgroundInProfileViolet',
    ],
    [
      'avatar_nameInMessageGreen',
      'chat.message.incoming.authorName.green',
      'chat.message.incoming.authorNameGreen',
      'chat.peerName.green',
      'chat_messageNameGreen',
      'chat_messageAuthorGreen',
      'groupPeerNameGreen',
      'historyPeer4NameFg',
      'avatar_backgroundGreen',
      'avatar_backgroundInProfileGreen',
    ],
    [
      'avatar_nameInMessageCyan',
      'chat.message.incoming.authorName.cyan',
      'chat.message.incoming.authorNameCyan',
      'chat.peerName.cyan',
      'chat_messageNameCyan',
      'chat_messageAuthorCyan',
      'groupPeerNameCyan',
      'historyPeer5NameFg',
      'avatar_backgroundCyan',
      'avatar_backgroundInProfileCyan',
    ],
    [
      'avatar_nameInMessageBlue',
      'chat.message.incoming.authorName.blue',
      'chat.message.incoming.authorNameBlue',
      'chat.peerName.blue',
      'chat_messageNameBlue',
      'chat_messageAuthorBlue',
      'groupPeerNameBlue',
      'groupPeerNameLightBlue',
      'historyPeer6NameFg',
      'avatar_backgroundBlue',
      'avatar_backgroundInProfileBlue',
    ],
    [
      'avatar_nameInMessagePink',
      'chat.message.incoming.authorName.pink',
      'chat.message.incoming.authorNamePink',
      'chat.peerName.pink',
      'chat_messageNamePink',
      'chat_messageAuthorPink',
      'groupPeerNamePink',
      'historyPeer7NameFg',
      'avatar_backgroundPink',
      'avatar_backgroundInProfilePink',
    ],
  ];

  static const List<Color> _senderNameFallback = [
    Color(0xFFE2B4B4),
    Color(0xFFE5EAA8),
    Color(0xFFB39DC8),
    Color(0xFFBAE2B4),
    Color(0xFFA5E1DE),
    Color(0xFFB4C4E2),
    Color(0xFFD59EBB),
  ];

  Color senderNameColorForAccentId(int accentColorId) {
    final colors = senderNameColors;
    final paletteIndex = accentColorId < 0 ? 0 : accentColorId % colors.length;
    return colors[paletteIndex];
  }

  /// Semantic UI variables derived from Telegram's platform-specific keys.
  /// Consumers should use these tokens instead of reading raw palette keys.
  AppColors get uiColors {
    final cached = _uiColorsCache[this];
    if (cached != null) return cached;
    final computed = _computeUiColors();
    _uiColorsCache[this] = computed;
    return computed;
  }

  AppColors _computeUiColors() {
    final base = isDark ? AppColors.dark : AppColors.light;
    Color value(TelegramThemeSemanticColor semantic, Color fallback) =>
        semanticColor(semantic) ?? fallback;
    final background = Color.alphaBlend(
      value(TelegramThemeSemanticColor.background, base.background),
      base.background,
    );
    final card = value(TelegramThemeSemanticColor.card, base.card);
    final primary = value(
      TelegramThemeSemanticColor.primaryText,
      base.textPrimary,
    );
    final secondary = value(
      TelegramThemeSemanticColor.secondaryText,
      base.textSecondary,
    );
    final chatBackground =
        _wallpaperColor() ??
        value(TelegramThemeSemanticColor.chatBackground, base.chatBackground);
    final accent = value(TelegramThemeSemanticColor.accent, accentColor);
    final groupedBackground = _distinctGroupedBackgroundColor(
      card: card,
      candidate: value(
        TelegramThemeSemanticColor.groupedBackground,
        base.groupedBackground,
      ),
      isDark: isDark,
    );
    final divider = _structuralDividerColor(
      background: background,
      surface: card,
      candidate: value(TelegramThemeSemanticColor.divider, base.divider),
      isDark: isDark,
    );
    final pinnedRow = _distinctPinnedRowColor(
      background: background,
      candidate: value(TelegramThemeSemanticColor.pinnedRow, background),
      accent: accent,
      isDark: isDark,
    );
    return base.copyWith(
      background: background,
      pinnedRow: pinnedRow,
      listHeaderTint: value(
        TelegramThemeSemanticColor.listHeaderTint,
        background,
      ),
      card: card,
      navBar: value(TelegramThemeSemanticColor.navBar, card),
      groupedBackground: groupedBackground,
      chatBackground: chatBackground,
      searchFill: value(TelegramThemeSemanticColor.searchFill, base.searchFill),
      inputBarBackground: value(
        TelegramThemeSemanticColor.inputBarBackground,
        base.inputBarBackground,
      ),
      panelBackground: value(
        TelegramThemeSemanticColor.panelBackground,
        base.panelBackground,
      ),
      bubbleIncoming: value(
        TelegramThemeSemanticColor.incomingBubble,
        base.bubbleIncoming,
      ),
      bubbleIncomingText: value(
        TelegramThemeSemanticColor.incomingText,
        base.bubbleIncomingText,
      ),
      textPrimary: primary,
      textSecondary: secondary,
      textTertiary: value(
        TelegramThemeSemanticColor.tertiaryText,
        base.textTertiary,
      ),
      divider: divider,
      linkBlue: accent,
      onAccent: value(TelegramThemeSemanticColor.onAccent, base.onAccent),
      dialogButton: value(TelegramThemeSemanticColor.dialogButton, accent),
      dialogText: value(TelegramThemeSemanticColor.dialogText, primary),
      badgeBackground: value(
        TelegramThemeSemanticColor.badgeBackground,
        accent,
      ),
      badgeText: value(
        TelegramThemeSemanticColor.badgeText,
        value(TelegramThemeSemanticColor.onAccent, base.onAccent),
      ),
      accentButton: value(TelegramThemeSemanticColor.accentButton, accent),
      accentButtonText: value(
        TelegramThemeSemanticColor.accentButtonText,
        value(TelegramThemeSemanticColor.onAccent, base.onAccent),
      ),
    );
  }

  AppColors get appColors => uiColors;

  Color? _paletteColor(List<String> keys) {
    for (final key in keys) {
      final value = palette[key];
      if (value != null) return _themeColor(value);
    }
    return null;
  }

  Color? _wallpaperColor() {
    final colors = wallpaper?.colors ?? const [];
    if (colors.isEmpty) return null;
    return _themeColor(colors.first);
  }

  Map<String, Object?> toJson() => {
    'slug': slug,
    'title': rawTitle,
    'base_theme': baseTheme,
    'accent_color': accentColorValue,
    'outgoing_colors': outgoingColors,
    'palette': palette,
    if (wallpaper != null) 'wallpaper': wallpaper?.toJson(),
  };

  static TelegramCloudTheme? fromJson(Object? value) {
    if (value is! Map) return null;
    final slug = value['slug'];
    final title = value['title'];
    final paletteValue = value['palette'];
    if (slug is! String || slug.isEmpty || title is! String) return null;
    final palette = <String, int>{};
    if (paletteValue is Map) {
      for (final entry in paletteValue.entries) {
        if (entry.key is String) {
          palette[entry.key as String] = _jsonThemeInt(entry.value);
        }
      }
    }
    final outgoing = value['outgoing_colors'];
    return TelegramCloudTheme(
      slug: slug,
      rawTitle: title,
      baseTheme: value['base_theme'] as String? ?? 'builtInThemeDay',
      accentColorValue: _jsonThemeInt(value['accent_color']),
      outgoingColors: outgoing is List
          ? outgoing.map(_jsonThemeInt).toList(growable: false)
          : const [],
      palette: palette,
      wallpaper: ChatWallpaper.fromJson(value['wallpaper']),
    );
  }
}

/// Telegram iOS exposes these four built-in global themes alongside installed
/// cloud themes. Emoji-labelled chat themes are a separate carousel.
const builtInTelegramCloudThemes = <TelegramCloudTheme>[
  TelegramCloudTheme(
    slug: 'builtin:classic',
    rawTitle: 'Classic',
    baseTheme: 'builtInThemeClassic',
    accentColorValue: 0x168ACD,
    outgoingColors: [0xE1FFC7],
    palette: {
      'list.plainBg': 0xFFFFFF,
      'list.itemBlocksBg': 0xFFFFFF,
      'list.blocksBg': 0xF2F2F7,
      'list.primaryText': 0x000000,
      'list.secondaryText': 0x8E8E93,
      'list.accent': 0x168ACD,
      'root.navBar.opaqueBackground': 0xF7F7F7,
      'chat.message.incoming.bubble.withWp.bg': 0xFFFFFF,
      'chat.message.incoming.primaryText': 0x171717,
      'chat.message.outgoing.primaryText': 0x171717,
      'chats_pinnedOverlay': 0xFFFFFF,
    },
  ),
  TelegramCloudTheme(
    slug: 'builtin:day',
    rawTitle: 'Day',
    baseTheme: 'builtInThemeDay',
    accentColorValue: 0x2481CC,
    outgoingColors: [0xD8F3FF],
    palette: {
      'list.plainBg': 0xFFFFFF,
      'list.itemBlocksBg': 0xFFFFFF,
      'list.blocksBg': 0xF2F2F7,
      'list.primaryText': 0x000000,
      'list.secondaryText': 0x8E8E93,
      'list.accent': 0x2481CC,
      'root.navBar.opaqueBackground': 0xFFFFFF,
      'chat.message.incoming.bubble.withWp.bg': 0xFFFFFF,
      'chat.message.incoming.primaryText': 0x171717,
      'chat.message.outgoing.primaryText': 0x171717,
      'chats_pinnedOverlay': 0xFFFFFF,
    },
  ),
  TelegramCloudTheme(
    slug: 'builtin:dark',
    rawTitle: 'Dark',
    baseTheme: 'builtInThemeTinted',
    accentColorValue: 0x6AB3F3,
    outgoingColors: [0x2B5278],
    palette: {
      'list.plainBg': 0x17212B,
      'list.itemBlocksBg': 0x17212B,
      'list.blocksBg': 0x0E1621,
      'list.primaryText': 0xF5F5F5,
      'list.secondaryText': 0x708499,
      'list.accent': 0x6AB3F3,
      'root.navBar.opaqueBackground': 0x17212B,
      'chat.message.incoming.bubble.withWp.bg': 0x182533,
      'chat.message.incoming.primaryText': 0xF5F5F5,
      'chat.message.outgoing.primaryText': 0xFFFFFF,
      'chats_pinnedOverlay': 0x17212B,
    },
  ),
  TelegramCloudTheme(
    slug: 'builtin:night',
    rawTitle: 'Night',
    baseTheme: 'builtInThemeNight',
    accentColorValue: 0x6AB3F3,
    outgoingColors: [0x3D5A80],
    palette: {
      'list.plainBg': 0x0E1621,
      'list.itemBlocksBg': 0x0E1621,
      'list.blocksBg': 0x090F17,
      'list.primaryText': 0xF5F5F5,
      'list.secondaryText': 0x708499,
      'list.accent': 0x6AB3F3,
      'root.navBar.opaqueBackground': 0x0E1621,
      'chat.message.incoming.bubble.withWp.bg': 0x182533,
      'chat.message.incoming.primaryText': 0xF5F5F5,
      'chat.message.outgoing.primaryText': 0xFFFFFF,
      'chats_pinnedOverlay': 0x0E1621,
    },
  ),
];

class TelegramCloudThemeService {
  TelegramCloudThemeService({
    TelegramThemeQuery? query,
    TelegramThemeFilePath? filePath,
    TelegramThemeSupportDirectory? supportDirectory,
  }) : _query = query ?? TdClient.shared.query,
       _filePath = filePath ?? TdFileCenter.shared.path,
       _supportDirectory = supportDirectory ?? getApplicationSupportDirectory;

  final TelegramThemeQuery _query;
  final TelegramThemeFilePath _filePath;
  final TelegramThemeSupportDirectory _supportDirectory;

  /// Loads every account-level cloud theme saved in Telegram, then appends
  /// locally imported themes that aren't present in Telegram's response.
  ///
  /// `getInstalledCloudThemes` is a small Mithka TDLib extension backed by
  /// `account.getThemes`. Released builds with an older stock TDLib don't know
  /// that request, so failure deliberately falls back to [fallback] instead of
  /// making the user's locally imported theme library disappear.
  Future<List<TelegramCloudTheme>> loadInstalled({
    Iterable<TelegramCloudTheme> fallback = const [],
  }) async {
    final localBySlug = <String, TelegramCloudTheme>{};
    for (final theme in fallback) {
      if (theme.slug.isNotEmpty && !theme.slug.startsWith('builtin:')) {
        localBySlug[theme.slug] = theme;
      }
    }

    late final Map<String, dynamic> response;
    try {
      response = await _query({
        '@type': 'getInstalledCloudThemes',
        // Telegram iOS requests this exact platform format. Theme documents
        // themselves still use the iOS -> Android -> Desktop fallback below.
        'theme_format': 'ios',
      });
    } catch (_) {
      return _rehydrateLocalThemes(localBySlug);
    }
    if (response.type != 'installedCloudThemes') {
      return _rehydrateLocalThemes(localBySlug);
    }

    final installed = <TelegramCloudTheme>[];
    final seen = <String>{};
    for (final Map<String, dynamic> metadata
        in response.objects('themes') ?? const <Map<String, dynamic>>[]) {
      final slug = metadata.str('slug')?.trim() ?? '';
      if (slug.isEmpty || !seen.add(slug)) continue;
      final local = localBySlug.remove(slug);
      try {
        final loaded = await load('https://t.me/addtheme/$slug');
        final title = metadata.str('title')?.trim();
        installed.add(
          title == null || title.isEmpty
              ? loaded
              : _cloudThemeWithTitle(loaded, title),
        );
      } catch (_) {
        // A deleted platform document or one temporarily unavailable theme
        // must not hide the rest. Retain the local copy when one exists.
        if (local != null) installed.add(local);
      }
    }
    installed.addAll(localBySlug.values);
    return List.unmodifiable(installed);
  }

  Future<List<TelegramCloudTheme>> _rehydrateLocalThemes(
    Map<String, TelegramCloudTheme> localBySlug,
  ) async {
    final refreshed = <TelegramCloudTheme>[];
    for (final entry in localBySlug.entries) {
      try {
        refreshed.add(await load('https://t.me/addtheme/${entry.key}'));
      } catch (_) {
        refreshed.add(entry.value);
      }
    }
    return List.unmodifiable(refreshed);
  }

  Future<TelegramCloudTheme> load(String link) async {
    final normalized = _normalizedThemeLink(link);
    final preview = await _query({
      '@type': 'getLinkPreview',
      'text': {
        '@type': 'formattedText',
        'text': normalized,
        'entities': <Object>[],
      },
      'link_preview_options': null,
    });
    final type = preview.obj('type');
    if (type?.type != 'linkPreviewTypeTheme') {
      throw const FormatException('The link is not a Telegram cloud theme');
    }

    final slug = Uri.tryParse(normalized)?.pathSegments.lastOrNull ?? 'theme';
    final platformTheme = await _loadPlatformTheme(
      type?.objects('documents') ?? const [],
      slug: slug,
    );
    final palette = platformTheme?.palette ?? const <String, int>{};
    final settings = type?.obj('settings');
    final baseTheme =
        _baseThemeFromPalette(palette) ??
        settings?.obj('base_theme')?.type ??
        'builtInThemeDay';
    final accent =
        _accentFromPalette(palette) ?? settings?.integer('accent_color') ?? 0;
    var wallpaper =
        platformTheme?.wallpaper ??
        _parseBackground(settings?.obj('background'));
    wallpaper = await _resolveWallpaper(wallpaper);
    final paletteOutgoing = _outgoingFromPalette(palette);
    final outgoing = paletteOutgoing.isEmpty
        ? _fillColors(settings?.obj('outgoing_message_fill'))
        : paletteOutgoing;
    final title = preview.str('title')?.trim();
    return TelegramCloudTheme(
      slug: slug,
      rawTitle: title == null || title.isEmpty ? slug : title,
      baseTheme: baseTheme,
      accentColorValue: accent,
      outgoingColors: outgoing,
      palette: palette,
      wallpaper: wallpaper,
    );
  }

  Future<_LoadedPlatformTheme?> _loadPlatformTheme(
    List<Map<String, dynamic>> documents, {
    required String slug,
  }) async {
    final mergedPalette = <String, int>{};
    ChatWallpaper? wallpaper;
    for (final platform in telegramThemePlatformFallbackOrder) {
      for (final document in documents) {
        final fileName = _documentName(document);
        final mimeType = document.str('mime_type') ?? '';
        if (telegramThemePlatformForDocument(
              fileName: fileName,
              mimeType: mimeType,
            ) !=
            platform) {
          continue;
        }
        final fileId = document.obj('document')?.integer('id') ?? 0;
        if (fileId == 0) continue;
        try {
          final path = await _filePath(fileId);
          if (path == null || path.isEmpty) continue;
          final parsed = parseTelegramThemeFile(
            platform,
            await File(path).readAsBytes(),
          );
          if (parsed == null || !parsed.isUseful) continue;
          for (final entry in parsed.palette.entries) {
            mergedPalette.putIfAbsent(entry.key, () => entry.value);
          }
          wallpaper ??= await _wallpaperFromThemeFile(parsed, slug: slug);
          break;
        } catch (_) {
          // Older cloud themes often omit one or more platform documents.
          // Continue to the next matching file instead of failing the link.
        }
      }
    }
    return mergedPalette.isEmpty && wallpaper == null
        ? null
        : _LoadedPlatformTheme(
            palette: Map.unmodifiable(mergedPalette),
            wallpaper: wallpaper,
          );
  }

  Future<ChatWallpaper?> _wallpaperFromThemeFile(
    ParsedTelegramThemeFile parsed, {
    required String slug,
  }) async {
    final bytes = parsed.wallpaperBytes;
    if (bytes != null && bytes.isNotEmpty) {
      final folder = Directory(
        '${(await _supportDirectory()).path}/telegram_themes',
      );
      await folder.create(recursive: true);
      final safeSlug = slug.replaceAll(RegExp(r'[^a-zA-Z0-9_.-]'), '_');
      final extension = parsed.wallpaperExtension ?? '.jpg';
      final output = File(
        '${folder.path}/${safeSlug}_${parsed.platform.name}$extension',
      );
      if (!await output.exists() || await output.length() != bytes.length) {
        await output.writeAsBytes(bytes, flush: true);
      }
      return ChatWallpaper.telegram(
        backgroundId: 0,
        remoteType: 'wallpaper',
        imagePath: output.path,
        backgroundName: slug,
        mimeType: extension == '.png' ? 'image/png' : 'image/jpeg',
        isTiled: parsed.wallpaperIsTiled,
      );
    }
    final descriptor = parsed.wallpaperDescriptor;
    return descriptor == null || descriptor.isEmpty
        ? null
        : _resolveIosWallpaperDescriptor(descriptor);
  }

  Future<ChatWallpaper?> _resolveIosWallpaperDescriptor(
    String descriptor,
  ) async {
    final rawParts = descriptor
        .trim()
        .split(RegExp(r'\s+'))
        .where((item) => item.isNotEmpty)
        .toList();
    if (rawParts.isEmpty || rawParts.first.toLowerCase() == 'builtin') {
      return null;
    }
    String? backgroundName;
    final colors = <int>[];
    int? intensity;
    var rotation = 0;
    var blur = false;
    var motion = false;
    final firstUri = Uri.tryParse(rawParts.first);
    if (firstUri != null &&
        (firstUri.host == 't.me' || firstUri.host == 'telegram.me') &&
        firstUri.pathSegments.length >= 2 &&
        firstUri.pathSegments.first.toLowerCase() == 'bg') {
      backgroundName = firstUri.pathSegments.last;
      final linkedColors = firstUri.queryParameters['bg_color'];
      if (linkedColors != null) {
        for (final value in linkedColors.split(RegExp(r'[~-]'))) {
          final color = _parseWallpaperColor(value);
          if (color != null) colors.add(color);
        }
      }
      intensity = int.tryParse(firstUri.queryParameters['intensity'] ?? '');
      rotation =
          int.tryParse(firstUri.queryParameters['rotation'] ?? '') ?? rotation;
      final modes = (firstUri.queryParameters['mode'] ?? '')
          .split(RegExp(r'[+\s]'))
          .map((value) => value.toLowerCase())
          .toSet();
      blur = modes.contains('blur');
      motion = modes.contains('motion');
      rawParts.removeAt(0);
    }
    final parts = rawParts;
    for (var index = 0; index < parts.length; index++) {
      final part = parts[index];
      final color = _parseWallpaperColor(part);
      if (backgroundName == null && index == 0 && color == null) {
        backgroundName = part;
      } else if (color != null) {
        colors.add(color);
      } else if (part == 'blur') {
        blur = true;
      } else if (part == 'motion') {
        motion = true;
      } else {
        final number = int.tryParse(part);
        if (number != null && intensity == null && number.abs() <= 100) {
          intensity = number;
        } else if (number != null && number >= 0 && number < 360) {
          rotation = number;
        }
      }
    }

    if (backgroundName == null) {
      if (colors.isEmpty) return null;
      return ChatWallpaper.telegram(
        backgroundId: 0,
        remoteType: 'fill',
        colors: colors,
        rotationAngle: rotation,
      );
    }

    ChatWallpaper? remote;
    try {
      remote = _parseBackground(
        await _query({'@type': 'searchBackground', 'name': backgroundName}),
      );
    } catch (_) {}
    if (remote == null) return null;
    if (colors.isEmpty) {
      return ChatWallpaper.telegram(
        backgroundId: remote.backgroundId,
        remoteType: remote.remoteType ?? 'wallpaper',
        fileId: remote.fileId,
        imagePath: remote.imagePath,
        backgroundName: remote.backgroundName,
        mimeType: remote.mimeType,
        colors: remote.colors,
        rotationAngle: remote.rotationAngle,
        intensity: remote.intensity,
        isInverted: remote.isInverted,
        isBlurred: blur || remote.isBlurred,
        isMoving: motion || remote.isMoving,
        isTiled: remote.isTiled,
      );
    }
    return ChatWallpaper.telegram(
      backgroundId: remote.backgroundId,
      remoteType: 'pattern',
      fileId: remote.fileId,
      imagePath: remote.imagePath,
      backgroundName: remote.backgroundName,
      mimeType: remote.mimeType,
      colors: colors,
      rotationAngle: rotation,
      intensity: intensity?.abs() ?? remote.intensity,
      isInverted: (intensity ?? 0) < 0,
      isBlurred: blur,
      isMoving: motion || remote.isMoving,
      isTiled: remote.isTiled,
    );
  }

  Future<ChatWallpaper?> _resolveWallpaper(ChatWallpaper? wallpaper) async {
    if (wallpaper == null || wallpaper.fileId == 0) return wallpaper;
    final path = await _filePath(wallpaper.fileId);
    return path == null || path.isEmpty
        ? wallpaper
        : wallpaper.withImagePath(path);
  }
}

ChatWallpaper? _parseBackground(Map<String, dynamic>? background) {
  if (background == null) return null;
  final type = background.obj('type');
  final remoteType = switch (type?.type) {
    'backgroundTypeWallpaper' => 'wallpaper',
    'backgroundTypePattern' => 'pattern',
    'backgroundTypeFill' => 'fill',
    'backgroundTypeChatTheme' => 'chatTheme',
    _ => null,
  };
  if (remoteType == null) return null;
  final document = background.obj('document');
  final file = document?.obj('document');
  final fill = type?.obj('fill');
  return ChatWallpaper.telegram(
    backgroundId: background.int64('id') ?? 0,
    remoteType: remoteType,
    fileId: file?.integer('id') ?? 0,
    imagePath: file?.obj('local')?.str('path'),
    backgroundName: background.str('name'),
    mimeType: document?.str('mime_type'),
    themeName: type?.str('theme_name'),
    colors: _fillColors(fill),
    rotationAngle: fill?.integer('rotation_angle') ?? 0,
    intensity: type?.integer('intensity') ?? 0,
    isInverted: type?.boolean('is_inverted') ?? false,
    isBlurred: type?.boolean('is_blurred') ?? false,
  );
}

TelegramCloudTheme _cloudThemeWithTitle(
  TelegramCloudTheme theme,
  String title,
) => TelegramCloudTheme(
  slug: theme.slug,
  rawTitle: title,
  baseTheme: theme.baseTheme,
  accentColorValue: theme.accentColorValue,
  outgoingColors: theme.outgoingColors,
  palette: theme.palette,
  wallpaper: theme.wallpaper,
);

List<int> _fillColors(Map<String, dynamic>? fill) => switch (fill?.type) {
  'backgroundFillSolid' => [fill?.integer('color') ?? 0],
  'backgroundFillGradient' => [
    fill?.integer('top_color') ?? 0,
    fill?.integer('bottom_color') ?? 0,
  ],
  'backgroundFillFreeformGradient' => fill?.int64Array('colors') ?? const [],
  _ => const [],
};

String _documentName(Map<String, dynamic> document) {
  final direct = document.str('file_name');
  if (direct != null && direct.isNotEmpty) return direct;
  for (final attribute in document.objects('attributes') ?? const []) {
    if (attribute['@type'] == 'documentAttributeFilename') {
      return attribute['file_name'] as String? ?? '';
    }
  }
  return '';
}

String _normalizedThemeLink(String raw) {
  final trimmed = raw.trim();
  final uri = Uri.tryParse(trimmed);
  const appSchemes = {'tg', 'mk', 'mithka'};
  if (appSchemes.contains(uri?.scheme.toLowerCase()) &&
      uri?.host == 'addtheme') {
    final slug = uri?.queryParameters['slug'] ?? '';
    if (slug.isEmpty) throw const FormatException('Theme slug is missing');
    return 'https://t.me/addtheme/$slug';
  }
  if (uri == null || uri.pathSegments.length < 2) {
    throw const FormatException('Theme link is invalid');
  }
  return uri.replace(scheme: 'https', host: 't.me').toString();
}

String? _baseThemeFromPalette(Map<String, int> palette) {
  final dark = palette['dark'];
  if (dark == 1) return 'builtInThemeNight';
  if (dark == 0) return 'builtInThemeDay';
  final background = _firstPaletteValue(palette, const [
    'windowBackgroundWhite',
    'list.plainBg',
    'background',
    'listBackground',
    'windowBg',
    'list_plainBackground',
  ]);
  if (background == null) return null;
  if (_themeColor(background).computeLuminance() < 0.3) {
    return 'builtInThemeNight';
  }
  return 'builtInThemeDay';
}

int? _accentFromPalette(Map<String, int> palette) =>
    _firstPaletteValue(palette, const [
      'windowBackgroundWhiteBlueText',
      'list_itemAccent',
      'chat_linkText',
      'list.accent',
      'accent',
      'basicAccent',
      'windowActiveTextFg',
    ]);

List<int> _outgoingFromPalette(Map<String, int> palette) {
  final first = _firstPaletteValue(palette, const [
    'chat_outBubble',
    'chat.message.outgoing.bubble.withWp.bg',
    'chat.message.outgoing.bubble.withoutWp.bg',
    'bubbleBackground_outgoing',
    'msgOutBg',
  ]);
  if (first == null) return const [];
  final second = _firstPaletteValue(palette, const [
    'chat_outBubbleGradient',
    'chat_outBubbleGradient1',
    'chat.message.outgoing.bubble.withWp.gradientBg',
    'chat.message.outgoing.bubble.withoutWp.gradientBg',
    'bubbleBackgroundGradient_outgoing',
  ]);
  return second == null || second == 0 || second == first
      ? [first]
      : [first, second];
}

int? _firstPaletteValue(Map<String, int> palette, List<String> keys) {
  for (final key in keys) {
    final value = palette[key];
    if (value != null) return value;
  }
  return null;
}

int? _parseWallpaperColor(String raw) {
  final value = raw.startsWith('#') ? raw.substring(1) : raw;
  if (value.length != 6 && value.length != 8) return null;
  return int.tryParse(value, radix: 16);
}

int _jsonThemeInt(Object? value) => switch (value) {
  final int number => number,
  final num number => number.toInt(),
  final String text => int.tryParse(text) ?? 0,
  _ => 0,
};

Color _themeColor(int value, {Color fallback = const Color(0xFF000000)}) {
  if (value == 0) return fallback;
  final unsigned = value & 0xFFFFFFFF;
  return Color(unsigned <= 0xFFFFFF ? 0xFF000000 | unsigned : unsigned);
}

extension<T> on List<T> {
  T? get lastOrNull => isEmpty ? null : last;
}

class _LoadedPlatformTheme {
  const _LoadedPlatformTheme({required this.palette, this.wallpaper});

  final Map<String, int> palette;
  final ChatWallpaper? wallpaper;
}
