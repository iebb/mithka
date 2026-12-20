import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show SelectedContent;
import 'package:provider/provider.dart';
import '../../components/app_icons.dart';
import '../../components/photo_avatar.dart';
import '../../l10n/app_localizations.dart';
import '../../platform/adaptive_platform.dart';
import '../../settings/ai_translation/translation_controller.dart';
import '../../tdlib/td_models.dart';
import '../../theme/app_theme.dart';
import '../../theme/content_size.dart';
import '../../theme/date_text.dart';
import '../../theme/message_name_colors.dart';
import '../../theme/telegram_cloud_theme.dart';
import '../../theme/theme_controller.dart';
import '../appearance/chat_appearance_preview.dart';
import 'bubble_band_layout.dart';
import 'desktop_message_quote_source.dart';
import 'desktop_message_text_selection.dart';
import 'media_album_layout.dart';
import 'media_preview_geometry.dart';
import 'media_spoiler.dart';
import 'message_action_menu.dart';
import 'message_band_flow.dart';
import 'message_channel_stats.dart';
import 'message_direction.dart';
import 'message_reaction_chips.dart';
import 'message_reply_count_badge.dart';
import 'message_reply_jump.dart';
import 'mobile_message_text_selection.dart';
import 'reply_quote_bar.dart';
import 'telegram_rich_text.dart';

typedef MediaAlbumImageBuilder =
    Widget Function(
      BuildContext context,
      ChatMessage message,
      double width,
      double height,
    );

/// The air between an album's card and the band hanging under it: a bare
/// artwork keeps its clock 2px away, not the 4dp a bubbled message's band uses.
const double _albumBandAir = 2;

/// The clock's inline reservation inside a caption: the ink's own height and
/// the air it keeps from the last word, the way a text bubble reserves the
/// space the clock lands in.
const double _albumClockHeight = 12;
const double _albumClockGap = 6;

/// One 4px gap between the band's neighbours.
const double _albumBandChipGap = 4;

/// The production visual-media album row shared by chats and appearance
/// previews. Keeping the preview on this renderer ensures album geometry,
/// sender titles, name treatments, timestamps, and bubble colors stay honest.
/// Arms the album's clock while the pointer is over it. The album is stateless
/// and its time used to be unconditional; hover is the only local state this
/// needs, so it lives in this one small box instead of the album's fields.
class _AlbumHover extends StatefulWidget {
  const _AlbumHover({required this.builder});

  final Widget Function(BuildContext context, bool hovering) builder;

  @override
  State<_AlbumHover> createState() => _AlbumHoverState();
}

class _AlbumHoverState extends State<_AlbumHover> {
  bool _hovering = false;

  void _setHovering(bool value) {
    if (_hovering == value) return;
    setState(() => _hovering = value);
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => _setHovering(true),
    onExit: (_) => _setHovering(false),
    child: widget.builder(context, _hovering),
  );
}

class ImageMediaAlbumBubble extends StatelessWidget {
  const ImageMediaAlbumBubble({
    super.key,
    required this.messages,
    required this.peerTitle,
    required this.isGroup,
    this.showSenderName = true,
    this.showAvatar = true,
    this.peerPhoto,
    this.meName = AppStringKeys.chatMeLabel,
    this.mePhoto,
    this.meId,
    this.hasCustomChatTheme = false,
    this.showCommentAttachment = false,
    this.channelHasLinkedDiscussion = false,
    this.showChannelPostStats = false,
    this.showAvatarOnlineStatus = false,
    this.peerPresence = AvatarPresence.none,
    this.peerIsDeleted = false,
    this.isChannelPost = false,
    this.channelShowsAuthors = false,
    this.selecting = false,
    this.selectedMessageIds = const <int>{},
    this.outgoingBubbleColor,
    this.outgoingBubbleTextColor,
    this.incomingBubbleColor,
    this.incomingBubbleTextColor,
    this.messageColors,
    this.translationDisplayStyle = TranslationDisplayStyle.quote,
    this.showOriginalTranslationMessageIds = const <int>{},
    this.onAvatarTap,
    this.onAvatarLongPress,
    this.onAvatarLongPressAt,
    this.onAvatarSecondaryTap,
    this.onOpenForwarded,
    this.onTapViaBot,
    this.onOpenImage,
    this.onPlayVideo,
    this.onEditCaption,
    this.onOpenReply,
    this.onOpenReplyInChat,
    this.onOpenComments,
    this.onLongPress,
    this.onToggleReaction,
    this.onShowReactionUsers,
    this.mobileTextSelectionAreaKey,
    this.onMobileTextSelectionChanged,
    this.onMobileTextSelectionDisposed,
    this.onDesktopQuoteChanged,
    this.onToggleSelection,
    this.onBotCommandTap,
    this.onHashtagTap,
    this.onMentionTap,
    this.imageBuilder,
    this.targetMessageId,
    this.targetKey,
  }) : assert(messages.length >= 2);

  final List<ChatMessage> messages;
  final String peerTitle;
  final TdFileRef? peerPhoto;
  final bool isGroup;

  /// False when this album continues a run from the same sender; the run's
  /// first bubble already carries the name.
  final bool showSenderName;

  /// False while the sender's run is open; only its first album keeps the
  /// avatar.
  final bool showAvatar;
  final String meName;
  final TdFileRef? mePhoto;
  final int? meId;
  final bool hasCustomChatTheme;
  final bool showCommentAttachment;
  final bool channelHasLinkedDiscussion;

  /// Whether this channel album carries its interaction owner's view and
  /// forward counts in the band under the card.
  final bool showChannelPostStats;
  final bool showAvatarOnlineStatus;
  final AvatarPresence peerPresence;

  /// The private-chat peer is a deleted account (see MessageBubble).
  final bool peerIsDeleted;

  /// Whether this album is a channel post. A channel post's card bottom belongs
  /// to its band (views, forwards, comments), so the clock lives there too
  /// instead of sitting in the caption's corner — the same rule a channel text
  /// bubble follows.
  final bool isChannelPost;

  /// Whether the channel signs its posts with the author's profile; a signed
  /// channel keeps the ordinary band even with wide posts on.
  final bool channelShowsAuthors;
  final bool selecting;
  final Set<int> selectedMessageIds;
  final Color? outgoingBubbleColor;
  final Color? outgoingBubbleTextColor;
  final Color? incomingBubbleColor;
  final Color? incomingBubbleTextColor;
  final TelegramMessageColors? messageColors;
  final TranslationDisplayStyle translationDisplayStyle;
  final Set<int> showOriginalTranslationMessageIds;
  final ValueChanged<ChatMessage>? onAvatarTap;
  final ValueChanged<ChatMessage>? onAvatarLongPress;
  final void Function(ChatMessage message, Rect bounds)? onAvatarLongPressAt;
  final void Function(ChatMessage message, Rect bounds)? onAvatarSecondaryTap;
  final ValueChanged<ChatMessage>? onOpenForwarded;
  final ValueChanged<ChatMessage>? onTapViaBot;
  final ValueChanged<ChatMessage>? onOpenImage;
  final ValueChanged<ChatMessage>? onPlayVideo;
  final ValueChanged<ChatMessage>? onEditCaption;
  final MessageReplyJump? onOpenReply;

  /// Opens a quoted message that lives in another chat (see MessageBubble).
  final void Function(int chatId, int messageId, String? title)?
  onOpenReplyInChat;
  final ValueChanged<ChatMessage>? onOpenComments;
  final void Function(
    ChatMessage message,
    Rect? bounds,
    MessageActionSource source,
  )?
  onLongPress;

  /// Toggles a bucket on the album's interaction owner, which carries the
  /// album's reactions.
  final void Function(ChatMessage message, MessageReaction reaction)?
  onToggleReaction;
  final void Function(ChatMessage message, MessageReaction reaction)?
  onShowReactionUsers;
  final GlobalKey<SelectionAreaState>? mobileTextSelectionAreaKey;
  final ValueChanged<SelectedContent?>? onMobileTextSelectionChanged;
  final VoidCallback? onMobileTextSelectionDisposed;
  final DesktopQuoteChanged? onDesktopQuoteChanged;
  final ValueChanged<ChatMessage>? onToggleSelection;
  final ValueChanged<String>? onBotCommandTap;
  final ValueChanged<String>? onHashtagTap;
  final void Function(int userId, String name)? onMentionTap;
  final MediaAlbumImageBuilder? imageBuilder;
  final int? targetMessageId;
  final GlobalKey? targetKey;

  ChatMessage get _first => messages.first;

  @override
  Widget build(BuildContext context) => ContentSizeScope(
    child: _AlbumHover(
      builder: (context, hovering) => Builder(
        builder: (context) => _buildContent(context, hovering: hovering),
      ),
    ),
  );

  Widget _buildContent(BuildContext context, {required bool hovering}) {
    final first = _first;
    final outgoing = isOutgoingTranscriptMessage(first, meId);
    final avatarTitle = outgoing
        ? (first.senderIsChat ? (first.senderName ?? meName) : meName)
        : (isGroup && (first.senderName?.isNotEmpty ?? false))
        ? first.senderName!
        : peerTitle;
    final avatarPhoto = outgoing
        ? (first.senderIsChat ? first.senderPhoto : mePhoto)
        : (isGroup ? first.senderPhoto : peerPhoto);
    final captionMessage = messages
        .where((message) => message.text.trim().isNotEmpty)
        .firstOrNull;

    Widget avatar() => Builder(
      builder: (avatarContext) {
        Rect boundsOf() {
          final box = avatarContext.findRenderObject();
          if (box is RenderBox && box.hasSize) {
            return box.localToGlobal(Offset.zero) & box.size;
          }
          return Rect.zero;
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onAvatarTap?.call(first),
          onLongPress: outgoing
              ? null
              : onAvatarLongPressAt != null
              ? () => onAvatarLongPressAt?.call(first, boundsOf())
              : () => onAvatarLongPress?.call(first),
          onSecondaryTap: outgoing || onAvatarSecondaryTap == null
              ? null
              : () => onAvatarSecondaryTap?.call(first, boundsOf()),
          child: PhotoAvatar(
            title: avatarTitle,
            photo: avatarPhoto,
            size: 38 * ContentSizeScope.of(context).appScale,
            isDeleted:
                !outgoing && (isGroup ? first.senderIsDeleted : peerIsDeleted),
            onlinePresence: showAvatarOnlineStatus && !outgoing
                ? (isGroup ? first.senderPresence : peerPresence)
                : AvatarPresence.none,
          ),
        );
      },
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final chatWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        // The clock joins the outside band (with the reply/forward/views
        // chips) instead of hanging on a line of its own.
        final albumTheme = context.watch<ThemeController>();
        final showsAlbumTime = albumTheme.alwaysShowMessageTime || hovering;
        final gallery = _gallery(
          context,
          showsTime: showsAlbumTime,
          outgoing: outgoing,
          captionMessage: captionMessage,
          isChannelPost: isChannelPost,
          // An album is chat media like any other: a wide transcript must not
          // stretch it past the box a single photo would get. A channel's post
          // is the exception the reader can opt into, same as a text bubble.
          maxWidth: math.max(
            1.0,
            isChannelPost && !channelShowsAuthors && albumTheme.wideChannelPosts
                ? chatWidth
                : math.min(
                    chatWidth * 0.75,
                    telegramDesktopMediaPreviewMaxSide,
                  ),
          ),
        );
        // The reactions ride the band below the card, where the clock and the
        // counters are: one mechanism for every message (see
        // `RenderMessageBandFlow`), so a reaction set that fits shares the
        // clock's row and one that does not takes the row under it.
        final media = gallery;
        // The album follows the bubble's rules: the clock shares the sender's
        // line when there is one, and otherwise hangs under the card at its
        // own edge. It is armed by the always-show setting or by hover —
        // exactly what arms a bubble's floating label.
        final hasSenderRow =
            showSenderName && !outgoing && isGroup && first.senderName != null;
        final body = outgoing
            ? media
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [if (hasSenderRow) _senderHeader(context), media],
              );

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            // The avatar hangs beside the FIRST line of the post — the sender
            // name, or the artwork when there is none — exactly as it does next
            // to a text bubble. Bottom-aligning it parked the face beside the
            // caption's last line on a long captioned album.
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: outgoing
                ? MainAxisAlignment.end
                : MainAxisAlignment.start,
            children: outgoing
                ? [
                    Flexible(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: body,
                      ),
                    ),
                    if (showAvatar) ...[const SizedBox(width: 8), avatar()],
                    if (!showAvatar)
                      // Keep the avatar lane so a run without a face still
                      // lines up with the album above/below it.
                      SizedBox(
                        width: 38 * ContentSizeScope.of(context).appScale + 8,
                      ),
                  ]
                : [
                    if (showAvatar) ...[avatar(), const SizedBox(width: 8)],
                    if (!showAvatar)
                      SizedBox(
                        width: 38 * ContentSizeScope.of(context).appScale + 8,
                      ),
                    Flexible(child: body),
                  ],
          ),
        );
      },
    );
  }

  Widget _senderHeader(BuildContext context) {
    final first = _first;
    final colors = context.colors;
    final theme = context.watch<ThemeController>();
    final showMemberTags = theme.showMemberTags;
    final showSenderRole = switch (first.senderRole) {
      null => false,
      MemberRole.member =>
        theme.showPlainMemberRoleTags ||
            (showMemberTags && (first.senderTitle?.trim().isNotEmpty ?? false)),
      _ => true,
    };
    final cloudTheme = theme.cloudThemeFor(Theme.of(context).brightness);
    final nameColor = messageNameColorForSender(
      theme: cloudTheme,
      accentColorId: first.senderAccentColorId,
      showNameColors: theme.chatNameColorAudience.shows(
        isPremium: first.senderIsPremium,
      ),
      nameColorsDisabledFallback:
          cloudTheme?.senderNameColor ?? colors.linkBlue,
      brightness: Theme.of(context).brightness,
    );
    final bubbleBackground = theme.effectiveMessageBubbleBackgroundSpecFor(
      outgoing: false,
    );
    final incomingColor =
        bubbleBackground.backgroundColor ??
        incomingBubbleColor ??
        cloudTheme?.incomingColor ??
        colors.bubbleIncoming;
    final incomingTextColor =
        bubbleBackground.foregroundColor ??
        incomingBubbleTextColor ??
        colors.bubbleIncomingText;
    final senderTitle = first.senderTitle?.trim();

    return Padding(
      key: ValueKey('messageSenderHeader-${first.id}'),
      padding: const EdgeInsets.only(left: 2, bottom: 4),
      child: Row(
        children: [
          Flexible(
            child: SenderIdentityPills(
              readabilityMode: theme.senderNameReadabilityMode,
              bubbleColor: incomingColor,
              textColor: incomingTextColor,
              name: first.senderName!,
              nameStyle: TextStyle(
                fontSize: 12,
                color: nameColor,
                fontWeight: FontWeight.w500,
              ),
              role: showSenderRole ? first.senderRole : null,
              roleTitle: showSenderRole && showMemberTags ? senderTitle : null,
              roleAfterName: isDesktopTargetPlatform(),
            ),
          ),
        ],
      ),
    );
  }

  Color _albumReplyLine(
    BuildContext context, {
    required bool outgoing,
    required Color fallback,
  }) {
    final accent = _first.replyToSenderAccentColorId;
    if (accent < 0) return fallback;
    final theme = context.watch<ThemeController>();
    final cloud = theme.cloudThemeFor(Theme.of(context).brightness);
    return messageNameColorForSender(
      theme: cloud,
      accentColorId: accent,
      showNameColors: theme.chatNameColorAudience.shows(
        isPremium: _first.replyToSenderIsPremium,
      ),
      nameColorsDisabledFallback: cloud?.senderNameColor ?? fallback,
      brightness: Theme.of(context).brightness,
    );
  }

  Widget _gallery(
    BuildContext context, {
    required bool outgoing,
    required bool showsTime,
    required ChatMessage? captionMessage,
    required bool isChannelPost,
    required double maxWidth,
  }) {
    final colors = context.colors;
    final theme = context.watch<ThemeController>();
    final bubbleBackground = theme.effectiveMessageBubbleBackgroundSpecFor(
      outgoing: outgoing,
    );
    final showsSurface = theme.shouldRenderMessageBubbleSurface(
      outgoing: outgoing,
      brightness: Theme.of(context).brightness,
      hasCustomChatTheme: hasCustomChatTheme,
    );
    final outgoingColor =
        bubbleBackground.backgroundColor ??
        outgoingBubbleColor ??
        AppTheme.bubbleOutgoing;
    final incomingColor =
        bubbleBackground.backgroundColor ??
        incomingBubbleColor ??
        colors.bubbleIncoming;
    final outgoingText = !showsSurface
        ? colors.textPrimary
        : bubbleBackground.foregroundColor ??
              outgoingBubbleTextColor ??
              readableForeground(outgoingColor);
    final incomingText = !showsSurface
        ? colors.textPrimary
        : bubbleBackground.foregroundColor ??
              incomingBubbleTextColor ??
              colors.bubbleIncomingText;
    final themedMessageColors = showsSurface && !bubbleBackground.isDecorative
        ? messageColors
        : null;
    final visible = messages.take(9).toList(growable: false);
    const padding = 4.0;
    final layout = _albumLayout(visible, math.max(1, maxWidth - padding * 2));
    final width = layout.width + padding * 2;
    final interactionOwner = selectMediaAlbumInteractionOwner(messages);
    final showComments =
        showCommentAttachment &&
        !interactionOwner.isContentRestricted &&
        (interactionOwner.hasCommentThread ||
            interactionOwner.commentCount > 0 ||
            (channelHasLinkedDiscussion && !interactionOwner.isService));
    // A caption is a surface the clock can sit in, so it takes the clock the
    // way a text bubble does: pinned to the card's bottom-right corner. Without
    // a caption the card is pure artwork and the clock hangs in the band.
    //
    // A channel post is the exception, exactly like a text bubble: its card
    // bottom belongs to the band (views, forwards) and, when the post has one,
    // to the comment row — a clock tucked into the caption reads as a second,
    // competing footer. The reference client keeps one footer per post, so the clock
    // moves into that band.
    final showsInsideClock =
        theme.alwaysShowMessageTime &&
        showsSurface &&
        captionMessage != null &&
        !isChannelPost &&
        !showComments;
    final showsBandTime = showsTime && !showsInsideClock;
    final insideClockColor = outgoing
        ? outgoingText.withValues(alpha: 0.65)
        : themedMessageColors?.incomingTime ?? colors.textTertiary;
    final showCompactReplies =
        isGroup &&
        !showCommentAttachment &&
        !interactionOwner.isContentRestricted &&
        interactionOwner.commentCount > 0;
    final baseTextColor = outgoing ? outgoingText : incomingText;
    final baseLinkColor = outgoing
        ? themedMessageColors?.outgoingLink ?? outgoingText
        : themedMessageColors?.incomingLink ?? colors.linkBlue;
    final replacesOriginal =
        captionMessage != null &&
        translationDisplayStyle == TranslationDisplayStyle.translatedOnly &&
        !showOriginalTranslationMessageIds.contains(captionMessage.id) &&
        !captionMessage.isTranslating &&
        (captionMessage.translationText?.trim().isNotEmpty ?? false);
    final captionText = replacesOriginal
        ? captionMessage.translationText ?? ''
        : captionMessage?.text ?? '';
    final captionEntities = replacesOriginal
        ? captionMessage.translationEntities
        : captionMessage?.textEntities ?? const <MessageTextEntity>[];
    final displayedTextColor = replacesOriginal
        ? Color.lerp(baseTextColor, AppTheme.brand, outgoing ? 0.36 : 0.52)!
        : baseTextColor;
    final displayedLinkColor = replacesOriginal
        ? Color.lerp(baseLinkColor, AppTheme.brand, 0.30)!
        : baseLinkColor;
    final showsTranslationBlock =
        captionMessage != null &&
        (captionMessage.isTranslating ||
            ((captionMessage.translationText?.trim().isNotEmpty ?? false) &&
                translationDisplayStyle !=
                    TranslationDisplayStyle.translatedOnly));

    // A captioned card keeps the clock on its caption's last line whenever the
    // line can hold it, exactly like a text bubble: the caption's paragraph
    // reserves the clock's box at its end, so the words never run under it and
    // the card grows by nothing. A line that cannot hold the box wraps one
    // under it instead — the strip a long caption has always had. A translation
    // block below the caption, an RTL paragraph (the box would land at the
    // wrong end of the line) and an empty caption keep the plain strip.
    final captionInlineClock =
        showsInsideClock &&
        captionText.trim().isNotEmpty &&
        Directionality.of(context) == TextDirection.ltr &&
        !showsTranslationBlock;

    final card = Container(
      key: ValueKey('messageImageAlbumCard-${messages.first.id}'),
      constraints: BoxConstraints(maxWidth: width),
      decoration: showsSurface
          ? BoxDecoration(
              color: outgoing ? outgoingColor : incomingColor,
              borderRadius: BorderRadius.circular(AppRadius.card),
              border: outgoing || themedMessageColors != null
                  ? null
                  : Border.all(color: colors.divider, width: 0.5),
            )
          : null,
      clipBehavior: showsSurface ? Clip.antiAlias : Clip.none,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_first.hasForwardAttribution)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 7, 10, 2),
              child: _forwardHeader(context, _first),
            ),
          if (_first.hasViaBotAttribution)
            Padding(
              padding: EdgeInsets.fromLTRB(
                10,
                _first.hasForwardAttribution ? 0 : 7,
                10,
                2,
              ),
              child: _viaBotHeader(context, _first),
            ),
          if (_first.replyPreviewText != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(padding, padding, padding, 0),
              child: ReplyQuoteBar(
                key: ValueKey('messageAlbumReplyQuote-${_first.id}'),
                message: _first,
                line: _albumReplyLine(
                  context,
                  outgoing: outgoing,
                  fallback: outgoing ? outgoingText : incomingText,
                ),
                faded: baseTextColor.withValues(alpha: 0.72),
                width: layout.width,
                onTap:
                    _first.replyToMessageId == null ||
                        (onOpenReply == null && onOpenReplyInChat == null)
                    ? null
                    : () {
                        final originChatId = _first.replyToChatId;
                        final currentChatId = _first.chatId;
                        if (originChatId != null &&
                            currentChatId != null &&
                            originChatId != currentChatId &&
                            onOpenReplyInChat != null) {
                          onOpenReplyInChat!(
                            originChatId,
                            _first.replyToMessageId!,
                            _first.replyToSender,
                          );
                          return;
                        }
                        onOpenReply?.call(_first.replyToMessageId!, _first.id);
                      },
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(padding),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: layout.width,
                  height: layout.height,
                  child: Stack(
                    children: [
                      for (var i = 0; i < visible.length; i++)
                        Positioned.fromRect(
                          rect: layout.tiles[i],
                          child: _tile(
                            context,
                            visible[i],
                            width: layout.tiles[i].width,
                            height: layout.tiles[i].height,
                            extraCount: i == visible.length - 1
                                ? math.max(0, messages.length - visible.length)
                                : 0,
                          ),
                        ),
                    ],
                  ),
                ),
                if (captionMessage != null)
                  Builder(
                    builder: (captionContext) => GestureDetector(
                      key: ValueKey(
                        'messageImageAlbumCaption-${captionMessage.id}',
                      ),
                      behavior: HitTestBehavior.opaque,
                      onTap: outgoing
                          ? () => onEditCaption?.call(captionMessage)
                          : null,
                      onLongPress:
                          selecting || mobileTextSelectionAreaKey != null
                          ? null
                          : () {
                              final box =
                                  captionContext.findRenderObject()
                                      as RenderBox?;
                              final bounds = box != null && box.hasSize
                                  ? box.localToGlobal(Offset.zero) & box.size
                                  : null;
                              onLongPress?.call(
                                captionMessage,
                                bounds,
                                MessageActionSource.normal,
                              );
                            },
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(6, 7, 6, 3),
                        // A captioned album keeps the clock in the card's
                        // bottom-right corner, exactly where a text bubble's
                        // sits — the band below never carries it.
                        child: _withCaptionClock(
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Builder(
                                builder: (context) {
                                  final selectionContent = Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      DesktopMessageQuoteSource(
                                        key: ValueKey((
                                          captionMessage.id,
                                          captionText,
                                        )),
                                        message: captionMessage,
                                        displayedText: replacesOriginal
                                            ? ''
                                            : captionText,
                                        onChanged: onDesktopQuoteChanged,
                                        child: _captionText(
                                          captionContext,
                                          captionText,
                                          captionEntities,
                                          displayedTextColor,
                                          displayedLinkColor,
                                          replacesOriginal: replacesOriginal,
                                          reserveClock: captionInlineClock,
                                          clockOwner: captionMessage,
                                        ),
                                      ),
                                      if (showsTranslationBlock) ...[
                                        const SizedBox(height: 7),
                                        _translationBlock(
                                          context,
                                          captionMessage,
                                          outgoing: outgoing,
                                          baseTextColor: baseTextColor,
                                          linkColor: baseLinkColor,
                                        ),
                                      ],
                                    ],
                                  );
                                  if (!selecting &&
                                      isDesktopTargetPlatform(
                                        Theme.of(context).platform,
                                      )) {
                                    return Listener(
                                      onPointerDown: (event) {
                                        if (event.buttons ==
                                            kSecondaryMouseButton) {
                                          onLongPress?.call(
                                            captionMessage,
                                            Rect.fromLTWH(
                                              event.position.dx,
                                              event.position.dy,
                                              0,
                                              0,
                                            ),
                                            MessageActionSource.normal,
                                          );
                                        }
                                      },
                                      child: DesktopMessageTextSelectionArea(
                                        child: selectionContent,
                                      ),
                                    );
                                  }
                                  final selectionKey =
                                      mobileTextSelectionAreaKey;
                                  if (selectionKey == null) {
                                    return selectionContent;
                                  }
                                  return MobileMessageTextSelectionArea(
                                    selectionAreaKey: selectionKey,
                                    onSelectionChanged:
                                        onMobileTextSelectionChanged,
                                    onDisposed:
                                        onMobileTextSelectionDisposed ?? () {},
                                    child: selectionContent,
                                  );
                                },
                              ),
                            ],
                          ),
                          show: showsInsideClock,
                          color: insideClockColor,
                          owner: captionMessage,
                          reserved: captionInlineClock,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (showComments)
            _commentsAttachment(
              context,
              interactionOwner,
              outgoing: outgoing,
              width: width,
              outgoingTextColor: outgoingText,
            ),
        ],
      ),
    );
    // The band's chip language, shared with MessageBubble's corner row: the
    // counters hug the card's own right edge.
    final bandForeground = outgoing
        ? outgoingText.withValues(alpha: 0.78)
        : colors.textSecondary;
    final bandBackground = outgoing
        ? outgoingColor.withValues(alpha: 0.82)
        : colors.card.withValues(alpha: 0.82);
    final stats =
        showChannelPostStats &&
        !interactionOwner.isService &&
        !interactionOwner.isContentRestricted;
    final bandChips = <Widget>[
      // A captioned album keeps its clock inside the caption, the way a text
      // bubble does; the band only carries it when there is no caption to
      // hold it.
      if (showsBandTime) _albumMetaRow(context, interactionOwner),
      if (stats && interactionOwner.viewCount > 0)
        MessageChannelStatChip(
          key: ValueKey('messageViews-${interactionOwner.id}'),
          icon: HeroAppIcons.eye,
          count: interactionOwner.viewCount,
          foreground: bandForeground,
          background: bandBackground,
          semanticLabel: AppStrings.t(AppStringKeys.channelPostViews, {
            'value1': formatChannelStatCount(interactionOwner.viewCount),
          }),
        ),
      if (stats && interactionOwner.forwardCount > 0)
        MessageChannelStatChip(
          key: ValueKey('messageForwards-${interactionOwner.id}'),
          icon: HeroAppIcons.forward,
          count: interactionOwner.forwardCount,
          foreground: bandForeground,
          background: bandBackground,
          semanticLabel: AppStrings.t(AppStringKeys.channelPostForwards, {
            'value1': formatChannelStatCount(interactionOwner.forwardCount),
          }),
        ),
      if (showCompactReplies)
        MessageReplyCountBadge(
          key: ValueKey('messageCompactReplies-${interactionOwner.id}'),
          count: interactionOwner.commentCount,
          foreground: bandForeground,
          background: bandBackground,
          onTap: onOpenComments == null
              ? null
              : () => onOpenComments?.call(interactionOwner),
        ),
    ];
    final hasReactions = interactionOwner.reactions.isNotEmpty;
    if (bandChips.isEmpty && !hasReactions) return card;
    Widget buildReactions({
      Widget Function(BuildContext context, List<Widget> chips)? chipsBuilder,
    }) => MessageReactionChips(
      message: interactionOwner,
      outgoing: outgoing,
      onToggle: onToggleReaction == null
          ? null
          : (reaction) => onToggleReaction!(interactionOwner, reaction),
      onShowUsers: onShowReactionUsers,
      canSeeReactorList: interactionOwner.reactionsCanSeeList,
      meId: meId,
      meName: meName.l10n(context),
      mePhoto: mePhoto,
      peerTitle: peerTitle,
      peerPhoto: peerPhoto,
      chipsBuilder: chipsBuilder,
    );
    final marksRow = bandChips.isEmpty
        ? null
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < bandChips.length; i++) ...[
                if (i > 0) const SizedBox(width: _albumBandChipGap),
                bandChips[i],
              ],
            ],
          );
    final Widget band;
    if (marksRow == null) {
      band = buildReactions();
    } else if (!hasReactions) {
      band = MessageBandFlow(marks: marksRow);
    } else {
      band = buildReactions(
        chipsBuilder: (context, chips) =>
            MessageBandFlow(marks: marksRow, chips: chips),
      );
    }
    // The band hangs 2px under the card — the air a bare artwork's clock gets —
    // and lays its marks out itself: natural size, closing on the picture's
    // right edge, or starting at its left edge when the card is narrower than
    // them. Nothing is scaled down to fit.
    return BubbleBandLayout(
      air: _albumBandAir,
      alignEnd: outgoing,
      children: [card, band],
    );
  }

  /// The album's send time, clock only, floating under the card.
  Widget _albumMetaRow(BuildContext context, ChatMessage owner) => KeyedSubtree(
    key: const ValueKey('messageAlbumBandClock'),
    child: _albumClockText(owner, context.colors.textTertiary),
  );

  /// The clock label. One widget so the band's copy and the in-caption copy
  /// are the same 10pt ink with the same key.
  Widget _albumClockText(ChatMessage owner, Color color) => Text(
    DateText.clockLabel(owner.date),
    key: const ValueKey('messageTappedTimestamp'),
    maxLines: 1,
    textScaler: TextScaler.noScaling,
    style: TextStyle(fontSize: 10, height: 1.2, color: color),
  );

  /// Pins the album's clock to the card's bottom-right corner.
  ///
  /// [reserved] says the caption already keeps a slot for the clock at the end
  /// of its last line ([_albumClockReservation]), so the card does not grow:
  /// this is a text bubble's `clockReserved`. Without it the caption keeps its
  /// own 12dp line above the clock's, and the two can never overlap. The insets
  /// match a text bubble's clock (7.5dp from the edge, 5.5dp from the bottom).
  Widget _withCaptionClock(
    Widget child, {
    required bool show,
    required Color color,
    required ChatMessage owner,
    required bool reserved,
  }) {
    if (!show) return child;
    // `double.infinity`: the caption sits in a start-aligned column, so without
    // it the stack would hug the text and the clock would land beside the last
    // word instead of on the card's corner.
    return SizedBox(
      width: double.infinity,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (reserved)
            child
          else
            Padding(padding: const EdgeInsets.only(bottom: 16), child: child),
          // The album's card keeps its own 4dp padding around the caption,
          // so the corner insets subtract it: the clock lands 7dp in from the
          // CARD's edge and 5dp up from its bottom, where a text bubble's sits.
          Positioned(
            right: -3,
            bottom: -2,
            child: IgnorePointer(
              child: KeyedSubtree(
                key: const ValueKey('messageAlbumCaptionClock'),
                child: _albumClockText(owner, color),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _captionText(
    BuildContext context,
    String text,
    List<MessageTextEntity> entities,
    Color textColor,
    Color linkColor, {
    required bool replacesOriginal,
    required bool reserveClock,
    required ChatMessage? clockOwner,
  }) => TelegramRichText(
    key: replacesOriginal ? const ValueKey('messageTranslatedOnlyText') : null,
    text: text,
    entities: entities,
    style: TextStyle(fontSize: 15, height: 1.25, color: textColor),
    linkColor: linkColor,
    underlineLinks: linkNeedsUnderline(body: textColor, link: linkColor),
    onBotCommandTap: onBotCommandTap,
    onHashtagTap: onHashtagTap,
    onMentionTap: onMentionTap,
    trailingSpan: reserveClock && clockOwner != null
        ? _albumClockReservation(context, clockOwner)
        : null,
  );

  /// The clock's ink width, measured the way its `Text` is drawn: the ambient
  /// default style merged under the clock's own, the label at no scaling.
  double _albumClockWidth(BuildContext context, ChatMessage owner) {
    final style = DefaultTextStyle.of(
      context,
    ).style.merge(const TextStyle(fontSize: 10, height: 1.2));
    final painter = TextPainter(
      text: TextSpan(text: DateText.clockLabel(owner.date), style: style),
      textScaler: TextScaler.noScaling,
      textDirection: Directionality.of(context),
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  /// Leaves room for the clock at the end of the caption's last line.
  ///
  /// This is a text bubble's `_clockReservationSpan`: an inline box the
  /// paragraph has to fit, so the last line stops where the clock's ink starts.
  /// When the line is already full the box wraps onto a line of its own, which
  /// is the strip a caption with no room has always had.
  InlineSpan _albumClockReservation(BuildContext context, ChatMessage owner) =>
      WidgetSpan(
        child: SizedBox(
          width: _albumClockWidth(context, owner) + _albumClockGap,
          height: _albumClockHeight,
        ),
      );

  Widget _forwardHeader(BuildContext context, ChatMessage message) {
    final colors = context.colors;
    final canOpenOriginal =
        onOpenForwarded != null &&
        message.forwardFromChatId != null &&
        message.forwardFromMessageId != null &&
        message.forwardFromMessageId! > 0;
    return GestureDetector(
      key: ValueKey('messageForwardHeader-${message.id}'),
      behavior: HitTestBehavior.opaque,
      onTap: canOpenOriginal ? () => onOpenForwarded!.call(message) : null,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppIcon(
            HeroAppIcons.forward,
            size: 11,
            color: colors.linkBlue.withValues(alpha: 0.9),
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              AppStrings.t(AppStringKeys.messageBubbleForwardedFrom, {
                'value1': message.forwardDisplayName,
              }),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: AppTextSize.chatSecondary(AppTextSize.messageBody()),
                fontWeight: FontWeight.w500,
                color: colors.linkBlue,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _viaBotHeader(BuildContext context, ChatMessage message) {
    final colors = context.colors;
    return GestureDetector(
      key: ValueKey('messageViaBotHeader-${message.id}'),
      behavior: HitTestBehavior.opaque,
      onTap: onTapViaBot != null ? () => onTapViaBot!.call(message) : null,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              AppStrings.t(AppStringKeys.messageBubbleViaBot, {
                'value1': message.viaBotDisplayName,
              }),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: AppTextSize.chatSecondary(AppTextSize.messageBody()),
                fontWeight: FontWeight.w500,
                color: colors.linkBlue,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _translationBlock(
    BuildContext context,
    ChatMessage source, {
    required bool outgoing,
    required Color baseTextColor,
    required Color linkColor,
  }) {
    final colors = context.colors;
    final secondary = outgoing
        ? baseTextColor.withValues(alpha: 0.70)
        : colors.textSecondary;
    if (source.isTranslating) {
      return SelectionContainer.disabled(
        child: Container(
          key: const ValueKey('messageTranslationBlock'),
          width: double.infinity,
          decoration: BoxDecoration(
            color: outgoing
                ? baseTextColor.withValues(alpha: 0.10)
                : colors.searchFill.withValues(alpha: 0.80),
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border(left: BorderSide(color: secondary, width: 2.5)),
          ),
          padding: const EdgeInsets.fromLTRB(10, 7, 10, 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 13,
                height: 13,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  valueColor: AlwaysStoppedAnimation(secondary),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                AppStringKeys.messageBubbleTranslating.l10n(context),
                style: TextStyle(fontSize: 13, color: secondary),
              ),
            ],
          ),
        ),
      );
    }

    final translatedText = TelegramRichText(
      text: source.translationText ?? '',
      entities: source.translationEntities,
      style: TextStyle(fontSize: 15, height: 1.25, color: baseTextColor),
      linkColor: linkColor,
      onBotCommandTap: onBotCommandTap,
      onHashtagTap: onHashtagTap,
      onMentionTap: onMentionTap,
    );
    if (translationDisplayStyle == TranslationDisplayStyle.both) {
      final divider = outgoing
          ? baseTextColor.withValues(alpha: 0.22)
          : colors.divider;
      return Container(
        key: const ValueKey('messageTranslationBlock'),
        width: double.infinity,
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: divider, width: 0.5)),
        ),
        padding: const EdgeInsets.only(top: 7),
        child: translatedText,
      );
    }
    return Container(
      key: const ValueKey('messageTranslationBlock'),
      width: double.infinity,
      decoration: BoxDecoration(
        color: outgoing
            ? baseTextColor.withValues(alpha: 0.10)
            : colors.searchFill.withValues(alpha: 0.80),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border(left: BorderSide(color: secondary, width: 2.5)),
      ),
      padding: const EdgeInsets.fromLTRB(10, 7, 10, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          SelectionContainer.disabled(
            child: Text(
              AppStringKeys.messageActionTranslate.l10n(context),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: secondary,
              ),
            ),
          ),
          const SizedBox(height: 4),
          translatedText,
        ],
      ),
    );
  }

  Widget _tile(
    BuildContext context,
    ChatMessage message, {
    required double width,
    required double height,
    required int extraCount,
  }) {
    // A GlobalKey minted here would change identity every build, so Flutter
    // could not match the old element: the whole tile — TDImage state and its
    // in-flight file lookup included — was deactivated and re-inflated on every
    // album rebuild. The key only ever resolved a RenderBox, which the tile's
    // own context gives for free.
    return Builder(
      builder: (tileContext) {
        void showActions({Offset? pointerPosition}) {
          final box = tileContext.findRenderObject() as RenderBox?;
          final bounds = pointerPosition != null
              ? Rect.fromLTWH(pointerPosition.dx, pointerPosition.dy, 0, 0)
              : box != null && box.hasSize
              ? box.localToGlobal(Offset.zero) & box.size
              : null;
          onLongPress?.call(
            message,
            bounds,
            message.video != null
                ? MessageActionSource.video
                : MessageActionSource.normal,
          );
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            if (selecting) {
              onToggleSelection?.call(message);
            } else if (message.video != null) {
              onPlayVideo?.call(message);
            } else {
              onOpenImage?.call(message);
            }
          },
          onLongPress: selecting ? null : showActions,
          onSecondaryTapUp: selecting
              ? null
              : (details) =>
                    showActions(pointerPosition: details.globalPosition),
          child: SizedBox(
            key: message.id == targetMessageId && targetKey != null
                ? targetKey
                : ValueKey('messageImageAlbumTile-${message.id}'),
            width: width,
            height: height,
            child: Stack(
              fit: StackFit.expand,
              children: [
                IgnorePointer(
                  ignoring: selecting,
                  child: MessageMediaSpoiler(
                    message: message,
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        imageBuilder?.call(context, message, width, height) ??
                            TDImage(
                              photo: message.image,
                              cornerRadius: AppRadius.sm,
                              cacheWidth: _cachePx(context, width),
                              cacheHeight: _cachePx(context, height),
                              showProgress: true,
                            ),
                        if (message.video != null)
                          Center(
                            child: Container(
                              width: 42,
                              height: 42,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.45),
                                shape: BoxShape.circle,
                              ),
                              child: const AppIcon(
                                HeroAppIcons.play,
                                color: Colors.white,
                                size: 21,
                              ),
                            ),
                          ),
                        if (extraCount > 0)
                          Container(
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.45),
                              borderRadius: BorderRadius.circular(AppRadius.sm),
                            ),
                            child: Text(
                              '+$extraCount',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 22,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (selecting)
                  Positioned(
                    top: 6,
                    right: 6,
                    child: IgnorePointer(
                      child: _selectionIndicator(context, message),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _selectionIndicator(BuildContext context, ChatMessage message) {
    final selected = selectedMessageIds.contains(message.id);
    return Container(
      key: ValueKey('media-selection-${message.id}'),
      width: 24,
      height: 24,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected ? AppTheme.brand : Colors.black.withValues(alpha: 0.28),
        border: Border.all(
          color: selected ? AppTheme.brand : Colors.white,
          width: selected ? 0 : 1.4,
        ),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.18), blurRadius: 4),
        ],
      ),
      child: selected
          ? const AppIcon(HeroAppIcons.check, size: 17, color: Colors.white)
          : null,
    );
  }

  Widget _commentsAttachment(
    BuildContext context,
    ChatMessage message, {
    required bool outgoing,
    required double width,
    required Color outgoingTextColor,
  }) {
    final colors = context.colors;
    final count = message.commentCount;
    final label = count == 0
        ? AppStrings.t(AppStringKeys.messageLeaveAComment)
        : AppStrings.plural(AppStringKeys.momentsCommentCount, count);
    final foreground = outgoing ? outgoingTextColor : colors.textPrimary;
    final accent = outgoing
        ? outgoingTextColor.withValues(alpha: 0.72)
        : colors.linkBlue;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onOpenComments?.call(message),
      child: Container(
        key: ValueKey('messageCommentsAttachment-${message.id}'),
        width: width,
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              color: outgoing
                  ? outgoingTextColor.withValues(alpha: 0.16)
                  : colors.divider.withValues(alpha: 0.7),
              width: 0.5,
            ),
          ),
        ),
        child: Row(
          children: [
            AppIcon(HeroAppIcons.comments, size: 18, color: accent),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: foreground,
                ),
              ),
            ),
            AppIcon(HeroAppIcons.chevronRight, size: 17, color: accent),
          ],
        ),
      ),
    );
  }

  int _cachePx(BuildContext context, double logical) =>
      (logical * MediaQuery.devicePixelRatioOf(context)).ceil();
}

/// Album geometry is a search over every row plan, each allocating a list and a
/// Rect per tile. The inputs only move when TDLib replaces a message, so memoize
/// it rather than re-running the search on every transcript rebuild.
final Map<String, MediaAlbumLayout> _albumLayouts = {};
const _maxMemoizedAlbumLayouts = 32;

MediaAlbumLayout _albumLayout(List<ChatMessage> visible, double maxWidth) {
  final signature = StringBuffer()..write(maxWidth.toStringAsFixed(2));
  for (final message in visible) {
    signature
      ..write('|')
      ..write(message.id)
      ..write(':')
      ..write(message.imageWidth)
      ..write('x')
      ..write(message.imageHeight);
  }
  final key = signature.toString();
  final cached = _albumLayouts[key];
  if (cached != null) return cached;
  final layout = buildTelegramMediaAlbumLayout(
    items: [
      for (final message in visible)
        MediaAlbumItem(width: message.imageWidth, height: message.imageHeight),
    ],
    maxWidth: maxWidth,
    gap: 4,
    maxSingleHeight: 300,
    minRowHeight: 82,
    maxRowHeight: 230,
    maxHeight: telegramChatMediaPreviewMaxHeight,
  );
  if (_albumLayouts.length >= _maxMemoizedAlbumLayouts) {
    _albumLayouts.remove(_albumLayouts.keys.first);
  }
  _albumLayouts[key] = layout;
  return layout;
}

ChatMessage selectMediaAlbumInteractionOwner(List<ChatMessage> group) {
  for (final message in group) {
    if (message.hasCommentThread || message.hasActualReplies) return message;
  }
  for (final message in group) {
    if (message.reactions.isNotEmpty) return message;
  }
  return group.first;
}
