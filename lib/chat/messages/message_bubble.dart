//
//  message_bubble.dart
//
//  One conversation message, reference-styled. Plain rounded bubbles (no tail).
//  Renders text (with highlighted links), inline images (tap → full-screen
//  viewer), stickers (.tgs Lottie), voice notes, location cards, and document
//  cards. Shows a "+1" quick-repeat badge for a duplicate tail. Swipe the row
//  left to reply. Port of the Swift `MessageBubble`.
//

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show precisionErrorTolerance;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show RenderParagraph, RenderProxyBox, SelectedContent, ShaderMaskLayer;
import 'package:flutter/services.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:mithka/chat/messages/bubble_band_layout.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../../call/call_elapsed_text.dart';
import '../../components/app_icons.dart';
import '../../components/desktop_affordances.dart';
import '../../components/document_file_icon.dart';
import '../../components/full_page_back_swipe.dart';
import '../../components/media_pager.dart';
import '../../components/natural_layout_builder.dart';
import '../../components/photo_avatar.dart';
import '../../components/toast.dart';
import '../../components/ui_components.dart';
import '../../config/build_flags.dart';
import '../../history/message_history_labels.dart';
import '../../history/message_history_models.dart';
import '../../history/message_history_settings.dart';
import '../../history/message_media_snapshot_view.dart';
import '../../l10n/byte_text.dart';
import '../../media/media_metadata.dart';
import '../../platform/adaptive_platform.dart';
import '../../platform/ohos_support.dart';
import '../../profile/profile_detail_view.dart';
import '../../settings/ai_translation/translation_controller.dart';
import '../../settings/privacy_security/message_filter_settings.dart';
import '../../settings/privacy_security/sensitive_content_controller.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_models.dart';
import '../../theme/app_theme.dart';
import '../../theme/content_size.dart';
import '../../theme/date_text.dart';
import '../../theme/message_bubble_background.dart';
import '../../theme/message_name_colors.dart';
import '../../theme/telegram_cloud_theme.dart';
import '../../theme/theme_controller.dart';
import '../appearance/chat_appearance_preview.dart';
import '../links_search/link_handler.dart';
import '../links_search/link_preview_fixer.dart';
import '../media/file_detail_view.dart';
import '../media/file_opener.dart';
import '../media/inline_video_autoplay.dart';
import '../media/looping_video_view.dart';
import '../media/music_player_controller.dart';
import '../media/video_poster_fallback.dart';
import '../media/voice_audio.dart';
import '../message_parts.dart';
import '../stickers/animated_sticker_view.dart';
import '../stickers/custom_emoji.dart';
import '../stickers/video_sticker_view.dart';
import '../widgets/message_widget_view.dart';
import 'bot_button_pending.dart';
import 'bot_button_presentation.dart';
import 'desktop_message_quote_source.dart';
import 'desktop_message_text_selection.dart';
import 'gift_details_sheet.dart';
import 'gram_transfer_sheet.dart';
import 'location_detail_view.dart';
import 'media_preview_geometry.dart';
import 'media_spoiler.dart';
import 'message_action_menu.dart';
import 'message_band_flow.dart';
import 'message_channel_stats.dart';
import 'message_direction.dart';
import 'message_gift_card.dart';
import 'message_gram_envelope.dart';
import 'message_link_menu.dart';
import 'message_reaction_chips.dart';
import 'message_reply_count_badge.dart';
import 'message_reply_jump.dart';
import 'message_special_content.dart';
import 'message_swipe_reply.dart';
import 'message_text_entity_runs.dart';
import 'mobile_message_text_selection.dart';
import 'pangu_spacing.dart';
import 'reply_quote_rule.dart';
import 'self_destruct_cover.dart';
import 'sensitive_content_reveal_prompt.dart';
import 'stretchable_message_bubble_background.dart';

part 'message_bubble_media_cards.dart';
part 'message_bubble_rich_blocks.dart';
part 'message_bubble_text_entities.dart';
part 'message_bubble_widgets.dart';

typedef ImageGalleryOpenCallback =
    void Function({required List<TdFileRef> items, required int startIndex});

/// Inner padding of an ordinary text message bubble.
/// The reference client lays text out at 11dp from the bubble's edge and 8dp from its
/// top (`ChatMessageCell.layoutTextXY`); the old 12/9 read slightly larger.
const EdgeInsets messageTextBubblePadding = EdgeInsets.symmetric(
  horizontal: 11,
  vertical: 8,
);

/// Corner radius of an ordinary text message bubble.
const double messageTextBubbleRadius = 6;

/// The strip reserved inside a surface bubble for the send time (and tick).
///
/// The reference client draws the time at `layoutHeight − 6.5dp −
/// timeLayout.height` and its text bubbles keep the same room at the bottom;
/// 15dp is one 12sp line plus the corner inset.
const double messageBubbleMetaStrip = 15;

/// Line cap for a link preview's description.
///
/// The reference client lays the description out with `maxLines = 6` (3 in its compact
/// layout). Its Twitter escape hatch compares the site name to the literal
/// "twitter", which a fixupx/fxtwitter mirror card is not — so a mirrored
/// tweet is capped like everything else. Without the cap a Telegraph article
/// or a long tweet stretched the preview card over half the transcript.
const int messageLinkPreviewDescriptionMaxLines = 6;

/// The widest a message bubble may grow in a conversation lane [layoutWidth]
/// wide: three quarters of the lane, capped on desktop windows.
double messageBubbleMaxWidth(double layoutWidth, [TargetPlatform? platform]) {
  final proportional = math.max(1.0, layoutWidth * 0.75);
  return isDesktopTargetPlatform(platform)
      ? math.min(proportional, 720)
      : proportional;
}

/// A link run's tap recogniser, carrying what the long-press menu needs.
///
/// Flutter gives a [TextSpan] exactly one recogniser, so tap and long press
/// cannot each own the run. The tap stays here — it wins the gesture arena the
/// way it always has — and the bubble resolves the link under the finger at
/// `onLongPressStart` through `RenderParagraph.getSpanForPosition`, the same
/// order the reference client uses (`pressedLink` before `didLongPressLink`).
class _MessageLinkRecognizer extends TapGestureRecognizer {
  _MessageLinkRecognizer({
    required this.kind,
    required this.copyValue,
    required this.onOpen,
    this.qrValue,
  });

  final MessageLinkKind kind;

  /// What 复制 writes: the target URL for a link, the visible run otherwise.
  final String copyValue;

  /// The route a tap already takes.
  final VoidCallback onOpen;

  /// Non-null only for links a QR code can carry.
  final String? qrValue;
}

class MessageBubble extends StatelessWidget {
  const MessageBubble({
    super.key,
    required this.message,
    this.accountSlot,
    this.groupedMedia = const <ChatMessage>[],
    this.targetMediaMessageId,
    this.targetMediaKey,
    this.translationDisplayStyle = TranslationDisplayStyle.quote,
    this.showOriginalTranslationMessageIds = const <int>{},
    required this.peerTitle,
    this.peerPhoto,
    required this.isGroup,
    this.isChannel = false,
    this.channelShowsAuthors = false,
    this.showSenderName = true,
    this.showAvatar = true,
    this.meName = AppStringKeys.chatMeLabel,
    this.mePhoto,
    this.meId,
    this.showRepeat = false,
    this.forceShowTimestamp = false,
    this.onRepeat,
    this.onResend,
    this.onLongPress,
    this.onDoubleTap,
    this.mobileTextSelectionAreaKey,
    this.onMobileTextSelectionChanged,
    this.onMobileTextSelectionDisposed,
    this.onDesktopQuoteChanged,
    this.onReply,
    this.onAvatarTap,
    this.onAvatarLongPress,
    this.onAvatarLongPressAt,
    this.onAvatarSecondaryTap,
    this.onOpenReply,
    this.onOpenReplyInChat,
    this.onOpenForwarded,
    this.onTapViaBot,
    this.onOpenImage,
    this.onOpenImageGallery,
    this.onApplyMessageBubble,
    this.onOpenSticker,
    this.onOpenAnimation,
    this.onPlayVideo,
    this.onPlayMusic,
    this.onOpenSelfDestruct,
    this.onContentOpened,
    this.onButtonTap,
    this.onBotCommandTap,
    this.onHashtagTap,
    this.onOpenComments,
    this.showCommentAttachment = false,
    this.channelHasLinkedDiscussion = false,
    this.showChannelPostStats = false,
    this.showAvatarOnlineStatus = false,
    this.peerPresence = AvatarPresence.none,
    this.peerIsDeleted = false,
    this.onToggleReaction,
    this.onShowReactionUsers,
    this.onRedial,
    this.onOpenContact,
    this.onVotePoll,
    this.onStopPoll,
    this.onAddPollOption,
    this.onShowPollResults,
    this.onToggleChecklistTask,
    this.onAddChecklistTask,
    this.onOpenStory,
    this.messageWidgetHost,
    this.onTranscribeVoice,
    this.onSummarizeMessage,
    this.isRead = false,
    this.outgoingBubbleColor,
    this.outgoingBubbleTextColor,
    this.incomingBubbleColor,
    this.incomingBubbleTextColor,
    this.messageColors,
    this.hasCustomChatTheme = false,
    this.selected = false,
    this.filteredRevealed = false,
    this.onRevealFiltered,
    this.sensitiveContentController,
  });

  final ChatMessage message;

  /// The account whose transcript shows this bubble. Reads the bubble starts
  /// (the contact card's avatar lookup) go to that account's client, never to
  /// whichever account happens to be active.
  final int? accountSlot;

  final TranslationDisplayStyle translationDisplayStyle;
  final Set<int> showOriginalTranslationMessageIds;

  /// Selected messages take their own bubble fill. Telegram keys this
  /// separately (chat_inBubbleSelected / chat_outBubbleSelected) rather than
  /// tinting the base fill, so a theme can define the state outright.
  final bool selected;

  /// Whether the reader already long-pressed this filtered placeholder open
  /// this session. A revealed filtered message renders its real content at
  /// the ghost family's 0.55 opacity with every interaction intact.
  final bool filteredRevealed;

  /// Reveals a filtered placeholder for the session (the state lives in the
  /// view model). The long-press calls this before opening the action menu.
  final ValueChanged<ChatMessage>? onRevealFiltered;

  final List<ChatMessage> groupedMedia;
  final int? targetMediaMessageId;
  final GlobalKey? targetMediaKey;
  final String peerTitle;
  final TdFileRef? peerPhoto;
  final bool isGroup;

  /// Whether this chat is a broadcast channel. Only a channel's posts take the
  /// full width when the reader turns that on; groups and private chats keep
  /// the usual bubble band.
  final bool isChannel;

  /// Whether the channel signs its posts with the author's profile. A signed
  /// channel keeps the band even with wide posts on.
  final bool channelShowsAuthors;

  /// False for the second and later messages of a run from one sender: the
  /// name is already on the run's first bubble, so repeating it only adds noise.
  final bool showSenderName;

  /// False while a sender's run is still open: the run's first bubble carries
  /// the avatar, the rest align without repeating it.
  final bool showAvatar;
  final String meName;
  final TdFileRef? mePhoto;
  final int? meId;
  final bool showRepeat;
  final bool forceShowTimestamp;
  final VoidCallback? onRepeat;

  /// Sends a message again that failed to send.
  final VoidCallback? onResend;

  /// Runs the user's configured double-tap action. Null when the action is
  /// off or this message cannot run it, which also keeps the single tap
  /// immediate: a double-tap recognizer delays the first tap until the
  /// double-tap timeout expires.
  final VoidCallback? onDoubleTap;
  final void Function(
    ChatMessage message,
    Rect? bounds,
    MessageActionSource source,
  )?
  onLongPress;
  final GlobalKey<SelectionAreaState>? mobileTextSelectionAreaKey;
  final ValueChanged<SelectedContent?>? onMobileTextSelectionChanged;
  final VoidCallback? onMobileTextSelectionDisposed;
  final DesktopQuoteChanged? onDesktopQuoteChanged;
  final ValueChanged<ChatMessage>? onReply;
  final ValueChanged<ChatMessage>? onAvatarTap;
  final ValueChanged<ChatMessage>? onAvatarLongPress;

  /// Long-press on the avatar with the avatar's screen rect, so a menu can be
  /// anchored to the pressed face.
  final void Function(ChatMessage message, Rect bounds)? onAvatarLongPressAt;

  /// Desktop right-click on the avatar; the action menu opens without a
  /// preview.
  final void Function(ChatMessage message, Rect bounds)? onAvatarSecondaryTap;
  final MessageReplyJump? onOpenReply;

  /// Opens a quoted message that lives in ANOTHER chat. TDLib's reply header
  /// carries `chat_id`; a channel post can quote a post elsewhere (or a
  /// private chat), and the same message number exists in the current chat —
  /// scrolling to it locally landed on that unrelated row.
  final void Function(int chatId, int messageId, String? title)?
  onOpenReplyInChat;
  final ValueChanged<ChatMessage>? onOpenForwarded;
  final ValueChanged<ChatMessage>? onTapViaBot;
  final ValueChanged<ChatMessage>? onOpenImage;
  final ImageGalleryOpenCallback? onOpenImageGallery;
  final ValueChanged<ChatMessage>? onApplyMessageBubble;
  final ValueChanged<ChatMessage>? onOpenSticker;

  /// Opens a GIF/motion message. A motion MP4 opens in the player, because a
  /// looping picture page has no transport to pause, scrub or mute it with.
  /// Falls back to [onPlayVideo] when unset.
  final ValueChanged<ChatMessage>? onOpenAnimation;
  final ValueChanged<ChatMessage>? onPlayVideo;
  final ValueChanged<ChatMessage>? onPlayMusic;

  /// Shows media that goes once it was seen. Without it the cover stays shut.
  final ValueChanged<ChatMessage>? onOpenSelfDestruct;

  /// A recording in the bubble itself started to play.
  final ValueChanged<ChatMessage>? onContentOpened;

  /// Runs the button's action. A callback button resolves only once the
  /// bot's answer arrives, which is what the pending rail waits on.
  final Future<void> Function(ChatMessage message, MessageButton button)?
  onButtonTap;
  final ValueChanged<String>? onBotCommandTap;
  final ValueChanged<String>? onHashtagTap;
  final ValueChanged<ChatMessage>? onOpenComments;
  final bool showCommentAttachment;
  final bool channelHasLinkedDiscussion;

  /// Whether a channel post carries its view / forward counts in the band
  /// under the bubble. Passed by the transcript: a broadcast channel sets it
  /// for every non-service post, other chats never do.
  final bool showChannelPostStats;

  /// Whether the avatar's bottom-right corner carries the sender's presence
  /// dot (off by default; 外观 → 聊天视图).
  final bool showAvatarOnlineStatus;

  /// Private-chat peer's presence; group messages read the sender's own.
  final AvatarPresence peerPresence;

  /// The private-chat peer is a deleted account: its avatar carries the
  /// deleted-account silhouette instead of a monogram (group messages read
  /// the sender's own flag).
  final bool peerIsDeleted;
  final ValueChanged<MessageReaction>? onToggleReaction;
  final void Function(ChatMessage message, MessageReaction reaction)?
  onShowReactionUsers;
  final ValueChanged<bool>?
  onRedial; // tap a call log to redial (bool = isVideo)
  final ValueChanged<ChatMessage>? onOpenContact;
  final void Function(ChatMessage message, int optionIndex)? onVotePoll;
  final ValueChanged<ChatMessage>? onStopPoll;
  final ValueChanged<ChatMessage>? onAddPollOption;
  final ValueChanged<ChatMessage>? onShowPollResults;
  final void Function(ChatMessage message, MessageChecklistTask task)?
  onToggleChecklistTask;
  final ValueChanged<ChatMessage>? onAddChecklistTask;
  final ValueChanged<ChatMessage>? onOpenStory;

  /// Runs bot widgets; without it a widget shows as a static card.
  final MessageWidgetHost? messageWidgetHost;
  final ValueChanged<ChatMessage>? onTranscribeVoice;
  final ValueChanged<ChatMessage>? onSummarizeMessage;
  final bool isRead;
  final Color? outgoingBubbleColor;
  final Color? outgoingBubbleTextColor;
  final Color? incomingBubbleColor;
  final Color? incomingBubbleTextColor;
  final TelegramMessageColors? messageColors;
  final bool hasCustomChatTheme;
  final SensitiveContentController? sensitiveContentController;

  @override
  Widget build(BuildContext context) =>
      ContentSizeScope(child: _ScopedMessageBubble(bubble: this));
}

class _ScopedMessageBubble extends StatefulWidget {
  const _ScopedMessageBubble({required this.bubble});
  final MessageBubble bubble;

  @override
  State<_ScopedMessageBubble> createState() => _MessageBubbleState();
}

/// The reference client `DoubleTap`: a second press within the double-tap window and
/// close to the first one runs the configured action. Kept pure so the window
/// and slop can be asserted without a widget.
@visibleForTesting
bool isMessageDoubleTap({
  required Duration firstUp,
  required Duration secondDown,
  required double travel,
}) {
  final gap = secondDown - firstUp;
  return !gap.isNegative &&
      gap <= kDoubleTapTimeout &&
      travel <= kTouchSlop * 2;
}

/// Strength of times, sizes and other secondary text on a coloured bubble. The
/// bubble's own colour leaves little contrast to give away.
const double _onBubbleSecondary = 0.85;

class _MessageBubbleState extends State<_ScopedMessageBubble>
    with TickerProviderStateMixin {
  /// The previous tap, as seen by the raw [Listener]: the bubble's own tap
  /// recognizer stays instant, and a second press inside the window runs the
  /// configured double-tap action.
  Duration? _lastTapUpStamp;
  Offset? _lastTapUpPosition;
  Duration? _tapDownStamp;
  Offset? _tapDownPosition;

  void _updateState(VoidCallback fn) => setState(fn);

  /// One stable key per file in a document album. A key created during build
  /// fails `canUpdate` on every rebuild, which tears down each file row and
  /// its [TDImage] (reloading the file and restarting a GIF).
  final Map<int, GlobalKey> _fileItemKeys = {};

  final VoicePlayer _voice = VoicePlayer();

  /// The edit blink: when a bot (or another device) rewrites a message in
  /// place, the bubble's body fades back in once, the way the reference client
  /// cross-fades the changed text. Renders that change no content never run
  /// it — [ChatMessage.contentFlashToken] only moves on a real body change.
  late final AnimationController _contentFlash = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
    value: 1,
  );

  late final Animation<double> _contentFlashOpacity = Tween<double>(
    begin: 0.45,
    end: 1,
  ).animate(CurvedAnimation(parent: _contentFlash, curve: Curves.easeOut));

  int _paintedContentFlashToken = 0;

  final GlobalKey _bubbleKey = GlobalKey();

  final GlobalKey<SelectionAreaState> _desktopSelectionAreaKey = GlobalKey();

  final List<TapGestureRecognizer> _linkRecognizers = [];

  late final MessageSwipeReplyController _swipe;

  bool _musicPressed = false;

  bool _showTappedTimestamp = false;

  /// The detail timestamp an outgoing bubble with a chip band draws as the
  /// band's leading item. Set per build of [_row]; [_withFloatingBand]
  /// consumes it and reports back through [_bandTimestampShown] so the
  /// floating overlay never draws the same timestamp twice.
  Widget? _pendingBandTimestamp;
  bool _bandTimestampShown = false;

  // Hover feeds nothing but the 10px timestamp. It is painted through an
  // overlay portal anchored to the row's bottom edge so the next transcript
  // row can never paint over it; a setState here would instead rebuild the
  // entire bubble on every pointer crossing, and on desktop the cursor
  // crosses a bubble boundary on most scroll frames.
  final LayerLink _hoverTimestampLink = LayerLink();
  final OverlayPortalController _hoverTimestampPortal =
      OverlayPortalController();
  bool _hoverTimestampAllowed = false;

  double? _layoutWidth;

  final Set<String> _expandedQuotes = {};

  // Rich block quotes that measured taller than the fold cap. The measurement
  // is exact — the body is laid out at the incoming width — because a block
  // quote carries no expandable flag on the wire.
  final Set<String> _foldableRichQuotes = {};

  // A block quote folds at three lines of its body text. The quote frame's
  // padding sits outside that cap, so a folded rich quote shows the same three
  // lines plus frame as an entity quote does.
  static const int _richQuoteFoldLines = 3;

  static const EdgeInsets _richQuotePadding = EdgeInsets.fromLTRB(10, 7, 8, 7);

  final Set<String> _revealedSpoilers = {};

  // 盘古之白 results for this bubble's texts. A rebuild reuses the spaced text
  // and the very same entity list, so the paragraphs below keep their spans.
  final PanguDisplayMemo _panguSpacing = PanguDisplayMemo();

  bool _showRestrictedContent = false;

  int? _desktopSecondaryPointer;

  Offset? _desktopSecondaryPosition;

  bool _desktopSecondaryHandled = false;

  int _desktopSecondarySequence = 0;

  int? _desktopTouchPointer;

  Offset? _desktopTouchOrigin;

  VelocityTracker? _desktopTouchVelocity;

  Timer? _desktopTouchLongPressTimer;

  bool _desktopTouchHorizontal = false;

  bool _desktopTouchLongPressTriggered = false;

  SensitiveContentController get _sensitiveContentController =>
      widget.bubble.sensitiveContentController ??
      SensitiveContentController.shared;

  bool get _revealsRestrictedContent =>
      _showRestrictedContent ||
      _sensitiveContentController.enabled ||
      (_theme.autoRevealRestrictedMedia && message.hasRestrictedRevealContent);

  /// A long press flips the per-message reveal, so content uncovered by hand can
  /// be masked again. Reveals that come from the account option or from the
  /// auto-reveal preference are not per-message state: there the press belongs
  /// to the ordinary action menu.
  bool get _togglesRestrictedContentOnLongPress =>
      message.hasRestrictedRevealContent &&
      (_showRestrictedContent || !_revealsRestrictedContent);

  Rect? _bubbleBounds() {
    final box = _bubbleKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  Widget _mobileSelectableText(Widget child) {
    final key = widget.bubble.mobileTextSelectionAreaKey;
    if (key == null) return child;
    return MobileMessageTextSelectionArea(
      selectionAreaKey: key,
      onSelectionChanged: widget.bubble.onMobileTextSelectionChanged,
      onDisposed: widget.bubble.onMobileTextSelectionDisposed ?? () {},
      child: child,
    );
  }

  Widget _desktopQuoteSource(
    ChatMessage source,
    String text,
    Widget child, {
    List<MessageTextEntity> entities = const [],
  }) {
    // The paragraphs paint the spaced text while a quote range still has to
    // address the stored message, so the selection is mapped back through the
    // very insertions the renderer made.
    final spaced = _displaySpacing(text, entities);
    final selectable = DesktopMessageQuoteSource(
      key: ValueKey((source.id, text)),
      message: source,
      displayedText: text,
      renderedText: spaced.text,
      renderedSpacing: spaced.insertedOffsets,
      onChanged: widget.bubble.onDesktopQuoteChanged,
      child: child,
    );
    if (source.id == message.id ||
        !isDesktopTargetPlatform(Theme.of(context).platform)) {
      return selectable;
    }
    // A grouped-file caption can belong to a message other than the row's
    // first item. Its context menu must address that same quote source.
    return Listener(
      onPointerUp: (event) {
        if (_desktopSecondaryPointer == event.pointer) {
          _handleGroupedFileSecondaryTap(source, event.position);
        }
      },
      child: selectable,
    );
  }

  void _handleLongPressStart(LongPressStartDetails details) {
    final hit = _linkHitAt(details.globalPosition);
    if (hit != null) {
      unawaited(_showLinkMenu(hit));
      return;
    }
    _handleLongPress();
  }

  /// The link under the open link menu, painted with a select tint for as long
  /// as the menu is up (the reference client's `chat_linkSelectBackground` behind a
  /// pressed link). Null when no link menu is showing.
  String? _pressedLinkValue;

  void _setPressedLink(String? value) {
    if (!mounted || _pressedLinkValue == value) return;
    setState(() => _pressedLinkValue = value);
  }

  /// The pressed-link tint for a run whose copy target is [copyValue].
  TextStyle _pressedLinkStyle(TextStyle style, String copyValue, Color link) {
    if (_pressedLinkValue == null || _pressedLinkValue != copyValue) {
      return style;
    }
    return style.copyWith(backgroundColor: link.withValues(alpha: 0.22));
  }

  /// Resolves the link under [globalPosition], if the press landed on one.
  ///
  /// Every message run is painted by some [RenderParagraph]; the pressed point
  /// names one character, and that character's span tells whether the reader
  /// held a link. The paragraph's own box for that character anchors the menu.
  ({_MessageLinkRecognizer link, Rect rect})? _linkHitAt(
    Offset globalPosition,
  ) {
    final root = context.findRenderObject();
    if (root is! RenderObject || !root.attached) return null;
    ({_MessageLinkRecognizer link, Rect rect})? found;
    void visit(RenderObject node) {
      if (found != null) return;
      if (node is RenderParagraph && node.attached) {
        final local = node.globalToLocal(globalPosition);
        if (local.dx >= 0 &&
            local.dy >= 0 &&
            local.dx <= node.size.width &&
            local.dy <= node.size.height) {
          final position = node.getPositionForOffset(local);
          final span = node.text.getSpanForPosition(position);
          final recognizer = span is TextSpan ? span.recognizer : null;
          if (recognizer is _MessageLinkRecognizer) {
            final length = node.text.toPlainText().length;
            final start = position.offset
                .clamp(0, math.max(0, length - 1))
                .toInt();
            final boxes = node.getBoxesForSelection(
              TextSelection(baseOffset: start, extentOffset: start + 1),
              boxHeightStyle: ui.BoxHeightStyle.max,
            );
            final origin = node.localToGlobal(Offset.zero);
            final rect = boxes.isEmpty
                ? origin & node.size
                : Rect.fromLTRB(
                    origin.dx + boxes.first.left,
                    origin.dy + boxes.first.top,
                    origin.dx + boxes.first.right,
                    origin.dy + boxes.first.bottom,
                  );
            found = (link: recognizer, rect: rect);
          }
        }
      }
      node.visitChildren(visit);
    }

    visit(root);
    return found;
  }

  Future<void> _showLinkMenu(
    ({_MessageLinkRecognizer link, Rect rect}) hit,
  ) async {
    final link = hit.link;
    // The pressed link keeps a select tint while its menu is open, so the
    // reader can see which run the menu belongs to.
    _setPressedLink(link.copyValue);
    final MessageLinkMenuAction? action;
    try {
      action = await showMessageLinkMenu(
        context,
        MessageLinkHit(
          kind: link.kind,
          anchor: hit.rect,
          qrValue: link.qrValue,
        ),
      );
    } finally {
      _setPressedLink(null);
    }
    if (!mounted || action == null) return;
    switch (action) {
      case MessageLinkMenuAction.open:
        link.onOpen();
      case MessageLinkMenuAction.copy:
        await Clipboard.setData(ClipboardData(text: link.copyValue));
        if (mounted) {
          showToast(context, AppStrings.t(AppStringKeys.messageLinkCopied));
        }
      case MessageLinkMenuAction.showQr:
        final value = link.qrValue;
        if (value != null) await showMessageLinkQr(context, value);
    }
  }

  void _handleLongPress([
    MessageActionSource source = MessageActionSource.normal,
  ]) {
    if (_claimDesktopTouchLongPress(message, source)) return;
    if (_revealFilteredOnHold()) return;
    if (_shouldOfferSensitiveContentUnblock) {
      unawaited(_showSensitiveContentUnblockPrompt(anchor: _bubbleBounds()));
      return;
    }
    if (_togglesRestrictedContentOnLongPress) {
      setState(() => _showRestrictedContent = !_showRestrictedContent);
      return;
    }
    widget.bubble.onLongPress?.call(message, _bubbleBounds(), source);
  }

  void _handleSecondaryTapUp(
    TapUpDetails details, [
    MessageActionSource source = MessageActionSource.normal,
  ]) {
    _markDesktopSecondaryHandled();
    _handleSecondaryPress(details.globalPosition, source);
  }

  void _handleDesktopPointerDown(
    PointerDownEvent event, {
    required bool touchGesturesEnabled,
  }) {
    if ((event.buttons & kSecondaryMouseButton) != 0) {
      _desktopSecondarySequence += 1;
      _desktopSecondaryPointer = event.pointer;
      _desktopSecondaryPosition = event.position;
      _desktopSecondaryHandled = false;
    }
    if (!touchGesturesEnabled || event.kind != PointerDeviceKind.touch) return;
    if (_desktopTouchPointer != null) {
      _cancelDesktopTouchGesture();
      return;
    }
    _desktopTouchPointer = event.pointer;
    _desktopTouchOrigin = event.position;
    _desktopTouchVelocity = VelocityTracker.withKind(event.kind)
      ..addPosition(event.timeStamp, event.position);
    _desktopTouchHorizontal = false;
    _desktopTouchLongPressTriggered = false;
    // Let media and file child recognizers reach the normal deadline first so
    // their more specific action source wins. Selectable text has no message
    // callback on desktop, so this fallback then opens the pointer menu.
    _desktopTouchLongPressTimer = Timer(
      kLongPressTimeout + const Duration(milliseconds: 30),
      () => _claimDesktopTouchLongPress(message, MessageActionSource.normal),
    );
  }

  void _handleDesktopPointerMove(PointerMoveEvent event) {
    if (_desktopTouchPointer != event.pointer) return;
    _desktopTouchVelocity?.addPosition(event.timeStamp, event.position);
    final origin = _desktopTouchOrigin;
    if (origin == null || _desktopTouchLongPressTriggered) return;
    final travel = event.position - origin;
    if (!_desktopTouchHorizontal) {
      if (travel.dx.abs() < kTouchSlop && travel.dy.abs() < kTouchSlop) {
        return;
      }
      _desktopTouchLongPressTimer?.cancel();
      _desktopTouchLongPressTimer = null;
      if (travel.dy.abs() >= travel.dx.abs()) {
        _cancelDesktopTouchGesture();
        return;
      }
      _desktopTouchHorizontal = true;
      _swipe.beginDrag();
    }
    _swipe.dragTo(math.min(0, travel.dx));
    _clearDesktopTouchSelection();
  }

  void _handleDesktopPointerUp(PointerUpEvent event) {
    if (_desktopSecondaryPointer == event.pointer) {
      final sequence = _desktopSecondarySequence;
      final position = _desktopSecondaryPosition ?? event.position;
      scheduleMicrotask(() {
        if (!mounted ||
            sequence != _desktopSecondarySequence ||
            _desktopSecondaryPointer != event.pointer) {
          return;
        }
        final handled = _desktopSecondaryHandled;
        _desktopSecondaryPointer = null;
        _desktopSecondaryPosition = null;
        _desktopSecondaryHandled = false;
        if (!handled) _handleSecondaryPress(position);
      });
    }
    if (_desktopTouchPointer != event.pointer) return;
    _desktopTouchLongPressTimer?.cancel();
    _desktopTouchVelocity?.addPosition(event.timeStamp, event.position);
    if (_desktopTouchHorizontal) {
      final velocity = _desktopTouchVelocity?.getVelocity().pixelsPerSecond.dx;
      _swipe.finish(onReply: _replyToThisMessage, primaryVelocity: velocity);
    }
    if (_desktopTouchHorizontal || _desktopTouchLongPressTriggered) {
      _clearDesktopTouchSelection();
    }
    _resetDesktopTouchGesture();
  }

  void _handleDesktopPointerCancel(PointerCancelEvent event) {
    if (_desktopSecondaryPointer == event.pointer) {
      _desktopSecondarySequence += 1;
      _desktopSecondaryPointer = null;
      _desktopSecondaryPosition = null;
      _desktopSecondaryHandled = false;
    }
    if (_desktopTouchPointer == event.pointer) {
      _cancelDesktopTouchGesture();
    }
  }

  // The first hold only reveals. Later holds use the usual menu.
  bool _revealFilteredOnHold() {
    if (!_showsFilteredPlaceholder) {
      return false;
    }
    widget.bubble.onRevealFiltered?.call(message);
    return true;
  }

  bool _claimDesktopTouchLongPress(
    ChatMessage target,
    MessageActionSource source,
  ) {
    final position = _desktopTouchOrigin;
    if (_desktopTouchPointer == null || position == null) return false;
    if (_desktopTouchLongPressTriggered) return true;
    _desktopTouchLongPressTimer?.cancel();
    _desktopTouchLongPressTimer = null;
    _desktopTouchLongPressTriggered = true;
    _clearDesktopTouchSelection();
    if (identical(target, message)) {
      if (_revealFilteredOnHold()) return true;
      _handleSecondaryPress(position, source);
    } else {
      widget.bubble.onLongPress?.call(
        target,
        Rect.fromLTWH(position.dx, position.dy, 0, 0),
        source,
      );
    }
    return true;
  }

  void _clearDesktopTouchSelection() {
    _desktopSelectionAreaKey.currentState?.selectableRegion.clearSelection();
  }

  void _resetDesktopTouchGesture() {
    _desktopTouchLongPressTimer?.cancel();
    _desktopTouchLongPressTimer = null;
    _desktopTouchPointer = null;
    _desktopTouchOrigin = null;
    _desktopTouchVelocity = null;
    _desktopTouchHorizontal = false;
    _desktopTouchLongPressTriggered = false;
  }

  void _cancelDesktopTouchGesture() {
    if (_desktopTouchHorizontal) _swipe.cancel();
    _resetDesktopTouchGesture();
  }

  void _markDesktopSecondaryHandled() {
    if (_desktopSecondaryPointer != null) {
      _desktopSecondaryHandled = true;
    }
  }

  void _handleSecondaryPress(
    Offset position, [
    MessageActionSource source = MessageActionSource.normal,
  ]) {
    if (_shouldOfferSensitiveContentUnblock) {
      unawaited(
        _showSensitiveContentUnblockPrompt(
          anchor: Rect.fromLTWH(position.dx, position.dy, 0, 0),
        ),
      );
      return;
    }
    widget.bubble.onLongPress?.call(
      message,
      Rect.fromLTWH(position.dx, position.dy, 0, 0),
      source,
    );
  }

  bool get _shouldOfferSensitiveContentUnblock {
    if (!message.isContentRestricted || _revealsRestrictedContent) return false;
    return TDParse.isPornographicRestrictionText(
          message.restrictionReasonCode,
        ) ||
        TDParse.isPornographicRestrictionText(message.restrictionReason) ||
        TDParse.isPornographicRestrictionText(message.text);
  }

  Future<void> _showSensitiveContentUnblockPrompt({Rect? anchor}) async {
    final choice = await showSensitiveContentRevealPrompt(
      context,
      anchor: anchor,
    );
    if (!mounted || choice == SensitiveContentRevealChoice.keepOff) return;
    if (choice == SensitiveContentRevealChoice.revealOnce) {
      if (message.hasRestrictedRevealContent) {
        setState(() => _showRestrictedContent = true);
      }
      return;
    }
    try {
      await _sensitiveContentController.setEnabled(true);
      if (!mounted) return;
      showToast(
        context,
        AppStringKeys.sensitiveContentUnblockDone.l10n(context),
      );
      if (message.hasRestrictedRevealContent) {
        setState(() => _showRestrictedContent = true);
      }
    } catch (error) {
      if (!mounted) return;
      showToast(
        context,
        AppStrings.t(AppStringKeys.sensitiveContentUnblockFailed, {
          'value1': error,
        }),
      );
    }
  }

  void _trackDoubleTapDown(PointerDownEvent event) {
    _tapDownStamp = event.timeStamp;
    _tapDownPosition = event.position;
    final action = widget.bubble.onDoubleTap;
    final firstUp = _lastTapUpStamp;
    final firstPosition = _lastTapUpPosition;
    if (action == null || firstUp == null || firstPosition == null) return;
    if (!isMessageDoubleTap(
      firstUp: firstUp,
      secondDown: event.timeStamp,
      travel: (event.position - firstPosition).distance,
    )) {
      return;
    }
    _lastTapUpStamp = null;
    _lastTapUpPosition = null;
    action();
  }

  void _trackDoubleTapUp(PointerUpEvent event) {
    final downStamp = _tapDownStamp;
    final downPosition = _tapDownPosition;
    _tapDownStamp = null;
    _tapDownPosition = null;
    if (downStamp == null || downPosition == null) return;
    final isTap =
        event.timeStamp - downStamp <= kDoubleTapTimeout &&
        (event.position - downPosition).distance <= kTouchSlop;
    _lastTapUpStamp = isTap ? event.timeStamp : null;
    _lastTapUpPosition = isTap ? event.position : null;
  }

  void _setTimestampHover(bool hovering) {
    if (hovering && _hoverTimestampAllowed) {
      _hoverTimestampPortal.show();
    } else if (_hoverTimestampPortal.isShowing) {
      _hoverTimestampPortal.hide();
    }
  }

  void _handleTap(bool alwaysShowTime) {
    if (!alwaysShowTime) {
      setState(() => _showTappedTimestamp = !_showTappedTimestamp);
    }
  }

  ChatMessage get message => widget.bubble.message;

  // Theme state resolved once per build by [_resolveTheme]. The colour helpers
  // below are read dozens of times while one bubble builds, and each read used
  // to run its own context.watch + Theme.of chain for the same answer.
  late ThemeController _theme;

  late AppColors _colors;

  late Brightness _brightness;

  late MessageBubbleBackgroundSpec _bubbleBackgroundStyle;

  late bool _showsMessageBubbleSurface;

  /// Whether this message paints its content straight on the chat page, with
  /// no bubble under it: a sticker, a round video, or media with no caption.
  ///
  /// Those surfaces sit on the wallpaper or the page colour, so they must take
  /// the PAGE's ink. The theme's bubble ink is white for outgoing messages, and
  /// a white reply marker or send time on a light page is invisible.
  late bool _drawsOnCanvas;

  late TelegramCloudTheme? _activeCloudTheme;

  late TelegramMessageColors? _messageColors;

  void _resolveTheme() {
    _theme = context.watch<ThemeController>();
    _colors = context.colors;
    _brightness = Theme.of(context).brightness;
    _bubbleBackgroundStyle = _theme.effectiveMessageBubbleBackgroundSpecFor(
      outgoing: message.isOutgoing,
    );
    _showsMessageBubbleSurface = _theme.shouldRenderMessageBubbleSurface(
      outgoing: message.isOutgoing,
      brightness: _brightness,
      hasCustomChatTheme: widget.bubble.hasCustomChatTheme,
    );
    _activeCloudTheme = _theme.themingEnabled
        ? _theme.cloudThemeFor(_brightness)
        : null;
    _drawsOnCanvas = _computeDrawsOnCanvas();
    _messageColors =
        !_showsMessageBubbleSurface ||
            _drawsOnCanvas ||
            !_theme.themingEnabled ||
            _usesDecorativeBubbleBackground
        ? null
        : widget.bubble.messageColors ?? _activeCloudTheme?.messageColors;
  }

  bool _computeDrawsOnCanvas() {
    if (message.isService) return true;
    // These kinds are drawn without a bubble whatever their text says. Their
    // text is a generated label, not a caption: TDLib sends no caption field
    // for a sticker, so `message.text` carries `[Sticker 🌟]` / `[Video
    // message]` / the dice emoji. Treating that label as a caption put the
    // white outgoing-bubble ink back on the reply marker and send time, which
    // is exactly the white-on-white report for a sticker reply.
    if (switch (message.contentType) {
      'messageSticker' ||
      'messageAnimatedEmoji' ||
      'messageVideoNote' ||
      'messageDice' => true,
      _ => false,
    }) {
      return true;
    }
    if (message.text.trim().isNotEmpty) return false;
    return switch (message.contentType) {
      'messageAnimation' || 'messagePhoto' || 'messageVideo' => true,
      _ => false,
    };
  }

  bool get _usesDecorativeBubbleBackground =>
      _showsMessageBubbleSurface && _bubbleBackgroundStyle.isDecorative;

  Color get _outgoingBubbleColor {
    if (!_showsMessageBubbleSurface) return _colors.card;
    final base =
        _bubbleBackgroundStyle.backgroundColor ??
        widget.bubble.outgoingBubbleColor ??
        _activeCloudTheme?.outgoingColor ??
        AppTheme.bubbleOutgoing;
    if (!widget.bubble.selected) return base;
    return _activeCloudTheme?.outgoingSelectedColor ?? _selectionWash(base);
  }

  /// Fallback for a theme that names no selected key. Telegram's own defaults
  /// are a wash over the base fill, and the base here can be a gradient or a
  /// user-picked colour, so there is nothing fixed to store instead.
  Color _selectionWash(Color base) =>
      Color.alphaBlend(_colors.linkBlue.withValues(alpha: 0.22), base);

  Color get _outgoingTextColor {
    if (!_showsMessageBubbleSurface || _drawsOnCanvas) {
      return _colors.textPrimary;
    }
    if (!_theme.themingEnabled) {
      return AppTheme.bubbleOutgoingText;
    }
    // Last resort is the palette's own outgoing ink, not a measurement of the
    // fill — the fill can be a gradient or a picked colour, and guessing from
    // it is what produced ink that matched no theme.
    return _bubbleBackgroundStyle.foregroundColor ??
        widget.bubble.outgoingBubbleTextColor ??
        _activeCloudTheme?.outgoingTextColor ??
        _colors.bubbleOutgoingText;
  }

  Color get _incomingThemeBubbleColor {
    if (!_showsMessageBubbleSurface) {
      return widget.bubble.selected
          ? _selectionWash(_colors.card)
          : _colors.card;
    }
    final base =
        widget.bubble.incomingBubbleColor ??
        _activeCloudTheme?.incomingColor ??
        _colors.bubbleIncoming;
    if (!widget.bubble.selected) return base;
    return _activeCloudTheme?.incomingSelectedColor ?? _selectionWash(base);
  }

  Color get _incomingBubbleColor {
    if (!_showsMessageBubbleSurface) return _colors.card;
    return _bubbleBackgroundStyle.backgroundColor ?? _incomingThemeBubbleColor;
  }

  Color get _incomingTextColor {
    if (!_showsMessageBubbleSurface || _drawsOnCanvas) {
      return _colors.textPrimary;
    }
    return _bubbleBackgroundStyle.foregroundColor ??
        widget.bubble.incomingBubbleTextColor ??
        _activeCloudTheme?.incomingTextColor ??
        _colors.bubbleIncomingText;
  }

  double get _messageAccentFillOpacity =>
      _brightness == Brightness.dark ? 0.12 : 0.10;

  Color _messageAccentFill(Color color) =>
      color.withValues(alpha: color.a * _messageAccentFillOpacity);

  Color _messageLinkColor(bool outgoing) {
    if (!_theme.themingEnabled) {
      return _disabledThemeLinkStyle(outgoing).color;
    }
    if (!_showsMessageBubbleSurface) return _colors.linkBlue;
    final base = outgoing ? _outgoingTextColor : _incomingTextColor;
    if (_usesDecorativeBubbleBackground) return base;
    final colors = _messageColors;
    if (colors == null) {
      return outgoing ? _outgoingTextColor : _colors.linkBlue;
    }
    return outgoing ? colors.outgoingLink : colors.incomingLink;
  }

  ReadableLinkStyle _disabledThemeLinkStyle(bool outgoing) => readableLinkStyle(
    background: outgoing ? _outgoingBubbleColor : _incomingBubbleColor,
    body: outgoing ? _outgoingTextColor : _incomingTextColor,
    preferred: _colors.linkBlue,
  );

  bool _underlinesLinks(Color body, Color link) => _theme.themingEnabled
      ? linkNeedsUnderline(body: body, link: link)
      : _disabledThemeLinkStyle(message.isOutgoing).underline;

  Color _messageQuoteColor(bool outgoing) {
    if (_usesDecorativeBubbleBackground) {
      return outgoing ? _outgoingTextColor : _incomingTextColor;
    }
    final colors = _messageColors;
    if (colors == null) return AppTheme.brand;
    return outgoing ? colors.outgoingQuote : colors.incomingQuote;
  }

  Color _messageReplyLineColor(bool outgoing) {
    if (_usesDecorativeBubbleBackground) {
      return outgoing ? _outgoingTextColor : _incomingTextColor;
    }
    final colors = _messageColors;
    if (colors == null) {
      return outgoing ? _outgoingTextColor : AppTheme.brand;
    }
    return outgoing ? colors.outgoingReplyLine : colors.incomingReplyLine;
  }

  /// The reply line/name colour: the quoted author's accent colour when the
  /// setting is on and the quote resolved one, else the theme's reply line.
  ///
  /// Applies in BOTH directions, like the reference client: our own replies
  /// show the quoted author's colour too, and a peer's reply to us shows ours
  /// (own messages now carry our accent from getMe). Only the accent id
  /// decides the colour — the emoji status plays no part; a quote with no
  /// resolved accent keeps the theme line, and the switch off leaves the
  /// plain theme marker exactly as before.
  /// A collectible accent can carry two colours; the first is the bar/ink,
  /// the pair is the split name. Built-in accents return one.
  List<Color> _replyAccentColors(bool outgoing) {
    final fallback = _messageReplyLineColor(outgoing);
    if (!_theme.replyQuoteSenderStyle) return [fallback];
    // On OUR OWN bubble the marker takes the bubble's own reply ink, the same
    // call a sticker's marker makes: a quoted peer's accent (an arbitrary
    // orange/green/red) can sink into the outgoing fill, and the reply has to
    // stay readable before it has to stay colourful.
    if (outgoing) return [fallback];
    // The reference client uses UserObject.getColorId: a peer without a custom accent
    // still gets its id-derived theme colour (id % 7), not the plain reply
    // line. That default is what keeps a reply-to-me marker coloured.
    final accentColorId = message.replyToSenderAccentColorId >= 0
        ? message.replyToSenderAccentColorId
        : (message.replyToSenderId > 0 ? message.replyToSenderId % 7 : -1);
    if (accentColorId < 0) return [fallback];
    final cloudTheme = _theme.cloudThemeFor(_brightness);
    return messageNameColorsForSender(
      theme: cloudTheme,
      accentColorId: accentColorId,
      showNameColors: _theme.chatNameColorAudience.shows(
        isPremium: message.replyToSenderIsPremium,
      ),
      nameColorsDisabledFallback: cloudTheme?.senderNameColor ?? fallback,
      brightness: _brightness,
    );
  }

  /// The quoted author's peer-colour background emoji, drawn as the reply
  /// marker's glyph scatter. TDLib's `background_custom_emoji_id` — the
  /// reply-header emoji of the name colour — NOT the account's emoji status,
  /// which the reference client never puts here. 0 when the setting is off
  /// or the peer colour carries no emoji.
  int get _replySenderBackgroundEmojiId =>
      _theme.replyQuoteSenderStyle ? message.replyToSenderBackgroundEmojiId : 0;

  Color _messageReplyTextColor(bool outgoing) {
    if (_usesDecorativeBubbleBackground) {
      final foreground = outgoing ? _outgoingTextColor : _incomingTextColor;
      return foreground.withValues(alpha: _onBubbleSecondary);
    }
    final colors = _messageColors;
    if (colors == null) {
      // White at 72% on the accent was 2.2:1; the smaller size already says
      // that this line is secondary.
      return outgoing ? _outgoingTextColor : _colors.textSecondary;
    }
    if (message.replyToImage != null &&
        (message.replyPreviewText?.trim().isEmpty ?? true)) {
      return outgoing
          ? colors.outgoingReplyMediaText
          : colors.incomingReplyMediaText;
    }
    return outgoing ? colors.outgoingReplyText : colors.incomingReplyText;
  }

  Color _messageForwardedNameColor(bool outgoing) {
    if (_usesDecorativeBubbleBackground) {
      return outgoing ? _outgoingTextColor : _incomingTextColor;
    }
    final colors = _messageColors;
    if (colors == null) {
      return outgoing ? _outgoingTextColor : _colors.textSecondary;
    }
    return outgoing
        ? colors.outgoingForwardedName
        : colors.incomingForwardedName;
  }

  Color _messagePreviewLineColor(bool outgoing) {
    if (_usesDecorativeBubbleBackground) {
      return outgoing ? _outgoingTextColor : _incomingTextColor;
    }
    final colors = _messageColors;
    if (colors == null) return _messageLinkColor(outgoing);
    return outgoing ? colors.outgoingPreviewLine : colors.incomingPreviewLine;
  }

  Color _messageSiteNameColor(bool outgoing) {
    if (_usesDecorativeBubbleBackground) {
      return outgoing ? _outgoingTextColor : _incomingTextColor;
    }
    final colors = _messageColors;
    if (colors == null) return _messageLinkColor(outgoing);
    return outgoing ? colors.outgoingSiteName : colors.incomingSiteName;
  }

  Color _messageTimeColor(bool outgoing) {
    if (_usesDecorativeBubbleBackground) {
      final foreground = outgoing ? _outgoingTextColor : _incomingTextColor;
      return foreground.withValues(alpha: _onBubbleSecondary);
    }
    final colors = _messageColors;
    if (colors == null) {
      return outgoing
          ? _outgoingTextColor.withValues(alpha: _onBubbleSecondary)
          : _colors.textTertiary;
    }
    return outgoing ? colors.outgoingTime : colors.incomingTime;
  }

  /// The in-bubble clock's height: one 10pt line plus its leading.
  static const double _insideClockHeight = 12;

  /// Air between the last text line and the clock.
  static const double _insideClockGap = 6;

  /// Whether the send time belongs INSIDE this message's bubble.
  ///
  /// The "always show message time" setting draws the clock where Telegram
  /// does — the bubble's bottom-right corner — instead of a label floating
  /// under the row. Only a real surface can hold it: a sticker, a round video
  /// or caption-less media paints on the page and keeps the floating label.
  /// A channel post with a comment footer keeps the band's timestamp too: the
  /// comment row owns the card's bottom.
  bool get _showsClockInside =>
      _theme.alwaysShowMessageTime &&
      _showsMessageBubbleSurface &&
      !_drawsOnCanvas &&
      !message.isService &&
      !_showsAttachedComments;

  TextStyle _insideClockStyle(bool outgoing) =>
      TextStyle(fontSize: 10, height: 1.2, color: _messageTimeColor(outgoing));

  /// The clock row's width, including the edited pen or the delivery tick.
  double _insideClockWidth(bool outgoing) {
    // The drawn Text merges the ambient DefaultTextStyle (font family,
    // fallbacks) under the clock style, so the measured span must merge it too
    // — a bare TextSpan measures the fallback face and the reservation comes
    // out a few pixels short, letting the clock slide over the text's end.
    final style = DefaultTextStyle.of(
      context,
    ).style.merge(_insideClockStyle(outgoing));
    final painter = TextPainter(
      text: TextSpan(text: DateText.clockLabel(message.date), style: style),
      textScaler: TextScaler.noScaling,
      textDirection: Directionality.of(context),
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width + (outgoing ? 3 + AppDeliveryChecks.width : 0);
  }

  /// Whether the clock's inline reservation still fits on the last line.
  ///
  /// The reservation is an inline box, so when it does not fit it wraps onto a
  /// line of its own — and a wrapped line is a FULL text line tall, which is
  /// the hole that opened between a short message and its time. Measuring the
  /// last line lets the bubble fall back to the compact corner strip instead.
  bool _clockFitsLastLine(
    String text,
    List<MessageTextEntity> entities,
    Color base,
    Color link,
    double fontSize,
    double maxWidth,
    double reserveWidth,
    bool outgoing,
  ) {
    if (maxWidth <= 0 || reserveWidth <= 0) return false;
    final painter = TextPainter(
      text: TextSpan(
        style: DefaultTextStyle.of(
          context,
        ).style.merge(TextStyle(fontSize: _chatFontSize(fontSize))),
        children: _entitySpans(
          text,
          0,
          text.length,
          base,
          link,
          entities,
          _chatFontSize(fontSize),
          outgoing,
          textOnly: true,
        ),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: maxWidth);
    final metrics = painter.computeLineMetrics();
    final fits =
        metrics.isNotEmpty && metrics.last.width + reserveWidth <= maxWidth;
    painter.dispose();
    return fits;
  }

  /// The time (and its delivery/edited mark) drawn in the bubble's corner.
  ///
  /// Order is Telegram's: `12:34` then the mark. The mark is the edited pen
  /// once the message was edited, the delivery tick for an own message
  /// otherwise, and nothing for an incoming message that was never edited.
  Widget _insideClockRow(bool outgoing) {
    final color = _messageTimeColor(outgoing);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          DateText.clockLabel(message.date),
          key: const ValueKey('messageTappedTimestamp'),
          maxLines: 1,
          textScaler: TextScaler.noScaling,
          style: _insideClockStyle(outgoing),
        ),
        if (outgoing) ...[
          const SizedBox(width: 3),
          _deliveryTick(color: color),
        ],
      ],
    );
  }

  /// An invisible placeholder at the very end of the text run.
  ///
  /// It is what makes a one-character message look like Telegram's: the
  /// paragraph asks for `text + clock` on one line, the text stays flush left
  /// and the clock lands in the space the placeholder reserved. When the last
  /// line is already full the placeholder wraps onto a line of its own, which
  /// is exactly the strip a long message needs under its last line.
  InlineSpan _clockReservationSpan(bool outgoing) => WidgetSpan(
    child: SizedBox(
      width: _insideClockWidth(outgoing) + _insideClockGap,
      height: _insideClockHeight,
    ),
  );

  bool get _showsAttachedComments =>
      !message.isContentRestricted &&
      widget.bubble.showCommentAttachment &&
      (message.hasCommentThread ||
          message.commentCount > 0 ||
          (widget.bubble.channelHasLinkedDiscussion && !message.isService));

  bool get _showsCompactReplyCount =>
      !message.isContentRestricted &&
      widget.bubble.isGroup &&
      !widget.bubble.showCommentAttachment &&
      message.commentCount > 0;

  BorderRadius _messageBorderRadius(double radius) =>
      BorderRadius.circular(radius);

  Widget _bubbleBackground({
    Key? key,
    required bool outgoing,
    required Widget child,
    required EdgeInsetsGeometry padding,
    required BorderRadius borderRadius,
    BoxConstraints constraints = const BoxConstraints(),
    bool containsAttachedComments = false,
    bool reserveMeta = true,
    bool showClock = true,
    bool clockReserved = false,
  }) {
    final innerPadding = padding;
    if (!_showsMessageBubbleSurface) {
      return Container(
        key: key,
        constraints: constraints,
        padding: innerPadding,
        child: child,
      );
    }
    // When a comment action is present, the outer wrapper owns the only
    // rounded/background surface. Inner message content keeps its normal
    // padding but does not paint a second sliced image or rounded rectangle.
    if (_showsAttachedComments && !containsAttachedComments) {
      return Container(
        key: key,
        constraints: constraints,
        padding: _usesDecorativeBubbleBackground
            ? _bubbleBackgroundStyle.contentPadding
            : innerPadding,
        child: child,
      );
    }
    // The comment footer owns the card's bottom edge; the clock belongs to
    // the body bubble that is wrapped here, not to the outer card.
    final withClock = containsAttachedComments
        ? child
        : _withInsideClock(
            child,
            outgoing,
            showClock: showClock,
            reserved: clockReserved,
          );
    return StretchableMessageBubbleBackground(
      key: key,
      background: _bubbleBackgroundStyle,
      fallbackColor: outgoing ? _outgoingBubbleColor : _incomingBubbleColor,
      fallbackBorderRadius: borderRadius,
      fallbackPadding: innerPadding,
      fallbackBorder: outgoing || _messageColors != null
          ? null
          : Border.all(color: _colors.divider, width: 0.5),
      constraints: constraints,
      child: withClock,
    );
  }

  /// Paints the send time in the bubble's bottom-right corner.
  ///
  /// [reserved] says the content already keeps a slot for it at the very end
  /// of its last line (see [_clockReservationSpan]); otherwise the bubble adds
  /// a one-line strip under the content, the reference client's
  /// `hasNewLineForTime`. [showClock] lets a card that is followed by a caption
  /// bubble stand down: the caption bubble owns the message's clock.
  Widget _withInsideClock(
    Widget child,
    bool outgoing, {
    bool showClock = true,
    bool reserved = false,
  }) {
    if (!showClock || !_showsClockInside) return child;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        if (reserved)
          child
        else
          Padding(
            padding: const EdgeInsets.only(bottom: _insideClockHeight),
            child: child,
          ),
        // The clock and its mark hug the corner: the reference client inks
        // them ~5dp in from the bubble's edge, while our content box stops at
        // the 11dp text padding. Negative offsets move paint only — the
        // reserved span keeps the text from ever running under them.
        Positioned(
          right: -4,
          bottom: -3,
          child: IgnorePointer(
            child: SelectionContainer.disabled(
              child: _insideClockRow(outgoing),
            ),
          ),
        ),
      ],
    );
  }

  /// The clock of a captioned media card, in the card's bottom-right corner.
  ///
  /// A picture bubble is as wide as its media, so a clock that follows the
  /// last caption word sat at the card's bottom-LEFT and read as a different
  /// position from every text message's. This pins it where a text bubble's
  /// clock lands — 7dp in from the card's edge, 5dp up from its bottom — and,
  /// when the caption could not reserve room for it ([reserved] false), keeps
  /// its own 12dp line under the words.
  Widget _withMediaInsideClock(
    Widget child,
    bool outgoing, {
    bool reserved = false,
  }) {
    if (!_showsClockInside) return child;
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
            Padding(
              padding: const EdgeInsets.only(bottom: _insideClockHeight + 4),
              child: child,
            ),
          Positioned(
            right: 1.5,
            bottom: 2.5,
            child: IgnorePointer(
              child: SelectionContainer.disabled(
                child: _insideClockRow(outgoing),
              ),
            ),
          ),
        ],
      ),
    );
  }

  double _bubbleMaxWidth() {
    final layoutWidth = _layoutWidth ?? MediaQuery.sizeOf(context).width;
    // Wide channel posts: a channel's post uses the whole content width instead
    // of the 75% band (and the desktop 720 cap). Opt-in, off by default, and
    // only for channels.
    if (widget.bubble.isChannel &&
        !widget.bubble.channelShowsAuthors &&
        _theme.wideChannelPosts) {
      return layoutWidth;
    }
    return messageBubbleMaxWidth(layoutWidth);
  }

  /// The bubble's floor width. A message with an inline keyboard stretches to
  /// the keyboard's width — a narrow bubble above a full-width button row read
  /// as two unrelated surfaces (Telegram widens it the same way).
  double get _bubbleMinWidth =>
      message.buttonRows.isNotEmpty ? _bubbleMaxWidth() : 0;

  /// A bill or a game is a card of its own size, and its buttons are as wide.
  double _keyboardWidth() => message.summaryCard == null
      ? _bubbleMaxWidth()
      : math.min(_bubbleMaxWidth(), MessageSummaryCardContent.maxWidth);

  double _mediaMaxWidth() =>
      math.min(_bubbleMaxWidth(), telegramDesktopMediaPreviewMaxSide);

  double _chatFontSize(double base) => _theme.chatTextSize(base);

  @override
  void initState() {
    super.initState();
    _sensitiveContentController.addListener(_handleSensitiveContentChange);
    _swipe = MessageSwipeReplyController(vsync: this);
    _voice.onFailed = (fileId, _) {
      if (mounted && message.voice?.file?.id == fileId) {
        showToast(context, AppStrings.t(AppStringKeys.musicPlayerStartFailed));
      }
    };
    _paintedContentFlashToken = message.contentFlashToken;
  }

  @override
  void didUpdateWidget(covariant _ScopedMessageBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A bubble is stateful per list slot, not per message: a list rebinds the
    // same State object to another message as rows move. The manual reveal is
    // the reader's confirmation for ONE message, so it must not follow the
    // slot onto a message that was never confirmed.
    if (oldWidget.bubble.message.id != widget.bubble.message.id ||
        oldWidget.bubble.message.chatId != widget.bubble.message.chatId) {
      _showRestrictedContent = false;
      // The slot was rebound to another message: the token of the message
      // that used to live here says nothing about this one, so adopting it
      // silently also disarms a queued flash from the old occupancy.
      _paintedContentFlashToken = message.contentFlashToken;
      _contentFlash.value = 1;
    }
    final oldController =
        oldWidget.bubble.sensitiveContentController ??
        SensitiveContentController.shared;
    if (identical(oldController, _sensitiveContentController)) return;
    oldController.removeListener(_handleSensitiveContentChange);
    _sensitiveContentController.addListener(_handleSensitiveContentChange);
  }

  void _handleSensitiveContentChange() {
    if (mounted && message.isContentRestricted) setState(() {});
  }

  @override
  void dispose() {
    _desktopTouchLongPressTimer?.cancel();
    _sensitiveContentController.removeListener(_handleSensitiveContentChange);
    _swipe.dispose();
    _contentFlash.dispose();
    _voice.dispose();
    for (final r in _linkRecognizers) {
      r.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (message.isService) return const SizedBox.shrink();
    _resolveTheme();
    _noteContentUpdate();
    final outgoing = isOutgoingTranscriptMessage(message, widget.bubble.meId);
    final mobileSelectionArmed =
        widget.bubble.mobileTextSelectionAreaKey != null;
    return LayoutBuilder(
      builder: (context, constraints) {
        _layoutWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        // The swipe claims the whole row rather than the bubble, so the drag
        // can start on the empty space beside a short bubble or on the avatar.
        // A desktop mouse drag selects text instead, and the desktop touch path
        // drives the same controller from raw pointers.
        return buildMessageSwipeReply(
          context: context,
          controller: _swipe,
          swipeEnabled: !mobileSelectionArmed,
          onReply: widget.bubble.onReply == null ? null : _replyToThisMessage,
          child: _row(outgoing),
        );
      },
    );
  }

  void _replyToThisMessage() => widget.bubble.onReply?.call(message);

  /// Plays the update blink when the body changed since the last paint.
  /// Deferred to a post-frame callback: starting an AnimationController
  /// inside build notifies its listeners while the tree is still building.
  void _noteContentUpdate() {
    final token = message.contentFlashToken;
    if (token == _paintedContentFlashToken) return;
    _paintedContentFlashToken = token;
    final age =
        DateTime.now().millisecondsSinceEpoch - message.contentFlashAtMillis;
    // A message edited while it was off-screen is mounted without a blink:
    // the reader never watched that text change, and a flash on scroll-in
    // would claim fresh news.
    if (message.contentFlashAtMillis <= 0 || age > 2000) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _contentFlash.forward(from: 0);
    });
  }

  bool _supportsDesktopTouchGestures(TargetPlatform platform) =>
      platform == TargetPlatform.windows || platform == TargetPlatform.linux;

  /// Whether any chip will hang on the outside band. The row owns the gap to
  /// the next message; a band already fills that gap, so the row gives up its
  /// own bottom padding when one is present. Without this the chips stacked
  /// 18dp of reserved band on top of the two 7dp row paddings and read as a
  /// hole in the transcript. Set while the body is built, which happens before
  /// the row padding is created.
  bool _bandChipsShown = false;

  /// True while a bare sticker's row reserves a strip for the outside clock so
  /// the label sits halfway between the artwork and the next message.

  Widget _row(bool outgoing) {
    final detailForced =
        widget.bubble.forceShowTimestamp || _theme.alwaysShowMessageTime;
    // The armed timestamp lives in the bubble's corner when the setting is on;
    // the outside label and the band's leading slot then stand down. With the
    // setting off, an explicit forceShowTimestamp (pinned previews, the replies
    // sheet) still arms the old outside label.
    final clockInside = _showsClockInside;
    final showDetailTime =
        (detailForced || _showTappedTimestamp) && !clockInside;
    _bandTimestampShown = false;
    _bandChipsShown = false;
    _pendingBandTimestamp = showDetailTime
        ? IgnorePointer(child: _messageDetailTimestamp())
        : null;
    final platform = Theme.of(context).platform;
    final desktopInteraction = isDesktopTargetPlatform(platform);
    final desktopTouchInteraction = _supportsDesktopTouchGestures(platform);
    // The time itself is never drawn inside the surface: it floats under the
    // row or leads the chip band, in BOTH directions. A group sender header
    // used to hold the clock beside the name; that made incoming meta read
    // differently from outgoing meta.
    final contentBody = _contentBody(outgoing);
    // The update blink wraps only the bubble's body: reaction chips, buttons
    // and the avatar keep their ink while a bot-edited body flashes.
    final body = FadeTransition(
      key: ValueKey('messageUpdateFlash-${message.id}'),
      opacity: _contentFlashOpacity,
      // The double tap is detected here, outside the gesture arena: a
      // `GestureDetector.onDoubleTap` holds the arena for the double-tap
      // window, which starves every tap target nested in the bubble (a link
      // preview, a document card, a vote button) even after the window.
      child: Listener(
        onPointerDown: _trackDoubleTapDown,
        onPointerUp: _trackDoubleTapUp,
        child: Semantics(
          // Where a card inside takes the tap for itself, this element stayed
          // behind without a name; and nothing said who wrote a message.
          label: _speaker(outgoing),
          child: MessagePartHint.none(
            child: GestureDetector(
              key: _bubbleKey,
              behavior: HitTestBehavior.opaque,
              onTap: () => _handleTap(detailForced),
              // A long press on a link opens the link's own menu; everywhere else it
              // is the message's menu (the reference client checks the pressed span first).
              onLongPressStart:
                  !desktopTouchInteraction &&
                      widget.bubble.mobileTextSelectionAreaKey == null
                  ? _handleLongPressStart
                  : null,
              onSecondaryTapUp: desktopInteraction
                  ? null
                  : _handleSecondaryTapUp,
              child: KeyedSubtree(
                key: ValueKey('messageTapTarget-${message.id}'),
                child: desktopInteraction
                    ? Listener(
                        onPointerDown: (event) => _handleDesktopPointerDown(
                          event,
                          touchGesturesEnabled: desktopTouchInteraction,
                        ),
                        onPointerMove: _handleDesktopPointerMove,
                        onPointerUp: _handleDesktopPointerUp,
                        onPointerCancel: _handleDesktopPointerCancel,
                        child: KeyedSubtree(
                          key: ValueKey(
                            'messageTextSelectionArea-${message.id}',
                          ),
                          child: DesktopMessageTextSelectionArea(
                            selectionAreaKey: _desktopSelectionAreaKey,
                            child: contentBody,
                          ),
                        ),
                      )
                    : contentBody,
              ),
            ),
          ),
        ),
      ),
    );
    // Buttons and reactions are already part of the bubble's own column (see
    // [_withFloatingMeta]): the counter band — views, forwards, the edited
    // pen — must be the LAST thing under a post, never wedged between the
    // bubble and its keyboard.
    // A keyboard hangs under the bubble at the bubble column's full width.
    // A narrower bubble above it read as two unrelated surfaces, so a message
    // that carries buttons stretches its own surface to that same width —
    // Telegram does the same: the keyboard defines the message's width.
    final keyboardWidth = message.buttonRows.isNotEmpty
        ? _keyboardWidth()
        : null;
    final contentWidget = ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: _bubbleMaxWidth(),
        minWidth: keyboardWidth ?? 0,
      ),
      child: body,
    );
    // The label is laid out in flow when it is shown for good, so the row keeps
    // no bottom padding for it: the label owns its own air.
    final detailTimeInFlow =
        showDetailTime && !_bandTimestampShown && !clockInside;
    // The outside clock is part of the message, not of the row: it hangs under
    // the bubble and ALWAYS closes on the bubble's own right edge — for an
    // incoming sticker too, where the old label sat at the artwork's left.
    // When the bubble is narrower than the label, the label starts at the
    // bubble's left edge instead of shrinking (BubbleBandLayout's own rule).
    final content = detailTimeInFlow
        ? BubbleBandLayout(
            air: _outsideBandAir,
            alignEnd: outgoing,
            bandWidth: _canvasBandWidth,
            children: [
              contentWidget,
              // The flow keeps the label at its own 10pt size and closes it on
              // the bubble's right edge instead of stretching it to that width.
              MessageBandFlow(
                marks: IgnorePointer(child: _messageDetailTimestamp()),
              ),
            ],
          )
        : contentWidget;
    final messageRow = Padding(
      padding: EdgeInsets.fromLTRB(
        12,
        5,
        12,
        (_bandChipsShown || detailTimeInFlow) ? 0 : 5,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: outgoing
            ? [
                Expanded(
                  child: widget.bubble.showRepeat
                      ? Align(
                          alignment: Alignment.centerRight,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _repeatBadge(),
                              const SizedBox(width: 6),
                              Flexible(child: content),
                            ],
                          ),
                        )
                      // Without a badge the Row and Flexible are pure overhead:
                      // the Align already fills the Expanded and puts the
                      // bubble on the right.
                      : Align(alignment: Alignment.centerRight, child: content),
                ),
                if (widget.bubble.showAvatar) ...[
                  const SizedBox(width: 8),
                  _avatarTapTarget(
                    PhotoAvatar(
                      // A chat sender (a channel post, an anonymous admin)
                      // avatars as the CHAT, not as me — even on a post this
                      // account published into its own channel.
                      title: message.senderIsChat
                          ? (message.senderName ?? widget.bubble.peerTitle)
                          : widget.bubble.meName.l10n(context),
                      photo: message.senderIsChat
                          ? (message.senderPhoto ?? widget.bubble.peerPhoto)
                          : widget.bubble.mePhoto,
                      size: 38 * ContentSizeScope.of(context).appScale,
                    ),
                    withLongPress: false,
                  ),
                ] else
                  // The trailing avatar lane is reserved too, so a hidden face
                  // never lets an outgoing bubble drift past the run's right
                  // edge.
                  SizedBox(
                    width: 38 * ContentSizeScope.of(context).appScale + 8,
                  ),
              ]
            : [
                if (widget.bubble.showAvatar) ...[
                  _avatarTapTarget(
                    PhotoAvatar(
                      title: widget.bubble.isGroup
                          ? (message.senderName ?? widget.bubble.peerTitle)
                          : widget.bubble.peerTitle,
                      // A group member without a portrait shows their
                      // initials, never the GROUP's photo — the fallback used
                      // to leak the chat photo onto every member once each
                      // message carried a face.
                      photo: widget.bubble.isGroup
                          ? message.senderPhoto
                          : widget.bubble.peerPhoto,
                      size: 38 * ContentSizeScope.of(context).appScale,
                      isDeleted: widget.bubble.isGroup
                          ? message.senderIsDeleted
                          : widget.bubble.peerIsDeleted,
                      onlinePresence: widget.bubble.showAvatarOnlineStatus
                          ? widget.bubble.isGroup
                                ? message.senderPresence
                                : widget.bubble.peerPresence
                          : AvatarPresence.none,
                    ),
                    withLongPress: true,
                  ),
                  const SizedBox(width: 8),
                ] else
                  // Keep the leading gutter: a run without an avatar must not
                  // slide its bubble to the screen edge. Only the face is
                  // omitted; the lane every other message uses stays.
                  SizedBox(
                    width: 38 * ContentSizeScope.of(context).appScale + 8,
                  ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (widget.bubble.isGroup &&
                          widget.bubble.showSenderName &&
                          _senderHeaderName != null)
                        _senderHeader(),
                      // The badge Row is a no-op wrapper without a badge, and
                      // the Column already left-aligns the bubble.
                      if (widget.bubble.showRepeat)
                        Row(
                          children: [
                            Flexible(child: content),
                            const SizedBox(width: 6),
                            _repeatBadge(),
                          ],
                        )
                      else
                        content,
                    ],
                  ),
                ),
              ],
      ),
    );
    // The send time floats under the message where it sat before 1.14: 58dp
    // in from the avatar side, hanging 5dp past the bubble's bottom edge, 10pt
    // tertiary ink — on hover, after a tap, or always when the theme asks.
    //
    // The Stack and the portal stay put whatever the timestamp does: a tap
    // toggles `_showTappedTimestamp` and a late sender name flips
    // `timeInSenderHeader`, and dropping either wrapper would re-parent the
    // whole bubble and re-inflate every child element (spoilers, inline video,
    // map thumbnails). Hover therefore only shows or hides the portal's
    // overlay child. The hover label lives in the overlay rather than the
    // row's Stack: a Stack child paints before the following transcript row,
    // so hanging the label past the row's box let the next bubble cover it.
    // The portal keeps the label above every row while staying anchored to
    // this row's bottom edge, so it follows the list while scrolling.
    _hoverTimestampAllowed =
        !_bandTimestampShown && !clockInside && !showDetailTime;
    // Surface bubbles seat the label in the gap between this row and the
    // next: it touches the bubble above and ends at the next bubble's top
    // edge. A bare artwork keeps its 2dp air under the picture, and a chip
    // band already fills this row's own gap.
    final hoverTimestampDy = _bandChipsShown
        ? -1.0
        : _drawsOnCanvas
        ? -3.0
        : -7.0;
    final row = MouseRegion(
      onEnter: (_) => _setTimestampHover(true),
      onExit: (_) => _setTimestampHover(false),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          CompositedTransformTarget(
            link: _hoverTimestampLink,
            child: messageRow,
          ),
          OverlayPortal(
            controller: _hoverTimestampPortal,
            overlayChildBuilder: (context) {
              if (!_hoverTimestampAllowed) return const SizedBox.shrink();
              // The overlay forces its child to fill the window. Align lets
              // the follower take the label's own size, which its background
              // and the outgoing anchor both need.
              return Align(
                alignment: Alignment.topLeft,
                child: CompositedTransformFollower(
                  link: _hoverTimestampLink,
                  showWhenUnlinked: false,
                  targetAnchor: outgoing
                      ? Alignment.bottomRight
                      : Alignment.bottomLeft,
                  followerAnchor: outgoing
                      ? Alignment.topRight
                      : Alignment.topLeft,
                  offset: Offset(outgoing ? -58 : 58, hoverTimestampDy),
                  child: IgnorePointer(child: _messageDetailTimestamp()),
                ),
              );
            },
          ),
        ],
      ),
    );
    return _maybeGhost(row, outgoing);
  }

  /// Ghost styling for a deleted message's kept copy (Telegram §1.4
  /// self-build feature): the bubble stays where the message used to be,
  /// translucent with media from the mirror's snapshot. The deleted chip
  /// floats at the bubble's bottom-right corner, in the same meta row as
  /// the edited mark and the reply count.
  Widget _maybeGhost(Widget child, bool outgoing) {
    if (allowTelegramTosViolations && message.mirrorEntry != null) {
      return Opacity(opacity: 0.55, child: child);
    }
    // Filtered messages (placeholder or revealed) share the ghost family's
    // translucency. Gated on showFilteredMessages, which is itself disabled
    // unless the compile-time flag is on. A deleted kept copy above already
    // took the ghost wrap — never double-wrap (0.55 * 0.55).
    if (allowTelegramTosViolations &&
        message.isTextFiltered &&
        MessageFilterSettings.shared.showFilteredMessages) {
      return Opacity(opacity: 0.55, child: child);
    }
    return child;
  }

  /// Whether this bubble renders the filtered hint instead of its content:
  /// a live text-filtered message, the display switch ON, not yet revealed.
  bool get _showsFilteredPlaceholder =>
      allowTelegramTosViolations &&
      message.mirrorEntry == null &&
      message.isTextFiltered &&
      MessageFilterSettings.shared.showFilteredMessages &&
      !widget.bubble.filteredRevealed;

  /// The filtered placeholder: normal text-bubble chrome sized to the hint,
  /// carrying none of the filtered text, media, entities, reply quote or
  /// forward header — and no floating meta strip (reply/edited/deleted chips,
  /// reactions, buttons): only the muted italic hint line.
  Widget _filteredPlaceholderBubble(bool outgoing) {
    final hintColor = outgoing
        ? _outgoingTextColor.withValues(alpha: 0.72)
        : _colors.textSecondary;
    return _bubbleBackground(
      key: ValueKey('messageFilteredPlaceholder-${message.id}'),
      outgoing: outgoing,
      constraints: BoxConstraints(
        maxWidth: _bubbleMaxWidth(),
        minWidth: _bubbleMinWidth,
      ),
      padding: messageTextBubblePadding,
      borderRadius: _messageBorderRadius(messageTextBubbleRadius),
      child: Text(
        AppStrings.t(AppStringKeys.filteredMessageHint),
        style: TextStyle(
          fontSize: AppTextSize.messageBody(),
          fontStyle: FontStyle.italic,
          color: hintColor,
        ),
      ),
    );
  }

  /// The name the sender header paints.
  ///
  /// A chat sender (a channel post, an anonymous admin) has no user record;
  /// its display name is the peer itself, so the header falls back to the
  /// chat's title exactly like the avatar falls back to its photo.
  String? get _senderHeaderName {
    final name = message.senderName?.trim();
    if (name != null && name.isNotEmpty) return name;
    if (message.senderIsChat && widget.bubble.isGroup) {
      final peer = widget.bubble.peerTitle.trim();
      if (peer.isNotEmpty) return peer;
    }
    return null;
  }

  /// Only an incoming group message reads any of this — a 1:1 chat used to pay
  /// for the name-colour resolution and the role switch on every message.
  /// The sender line of an incoming group message. The send time is not part
  /// of it: it rides the band under the message.
  Widget _senderHeader() {
    final theme = _theme;
    final showMemberTags = theme.showMemberTags;
    final showSenderRole = switch (message.senderRole) {
      null => false,
      MemberRole.member =>
        theme.showPlainMemberRoleTags ||
            (showMemberTags &&
                (message.senderTitle?.trim().isNotEmpty ?? false)),
      _ => true,
    };
    final cloudTheme = theme.cloudThemeFor(_brightness);
    final senderNameColor = messageNameColorForSender(
      theme: cloudTheme,
      accentColorId: message.senderAccentColorId,
      showNameColors: theme.chatNameColorAudience.shows(
        isPremium: message.senderIsPremium,
      ),
      nameColorsDisabledFallback:
          cloudTheme?.senderNameColor ?? _colors.linkBlue,
      brightness: _brightness,
    );
    final showStatus =
        theme.chatStatusEmojiMode.visible && message.senderEmojiStatusId != 0;
    final senderTitle = message.senderTitle?.trim();
    return Padding(
      key: ValueKey('messageSenderHeader-${message.id}'),
      padding: const EdgeInsets.only(left: 4, bottom: 3),
      child: Row(
        children: [
          Flexible(
            child: SenderIdentityPills(
              readabilityMode: theme.senderNameReadabilityMode,
              bubbleColor: _incomingBubbleColor,
              textColor: _incomingTextColor,
              name: _senderHeaderName!,
              nameStyle: TextStyle(
                fontSize: AppTextSize.chatSecondary(AppTextSize.messageBody()),
                color: senderNameColor,
                fontWeight: FontWeight.w500,
              ),
              role: showSenderRole ? message.senderRole : null,
              roleTitle: showSenderRole && showMemberTags ? senderTitle : null,
              roleAfterName: isDesktopTargetPlatform(),
              trailing: showStatus
                  ? StatusEmojiView(
                      id: message.senderEmojiStatusId,
                      // The name beside it scales with the content text size
                      // (the app setting and the OS text size); the status
                      // emoji should grow with it instead of staying at a
                      // fixed pixel size.
                      size: MediaQuery.textScalerOf(context).scale(14),
                      color: senderNameColor,
                      animate: theme.chatStatusEmojiMode.animate,
                    )
                  : null,
            ),
          ),
        ],
      ),
    );
  }

  /// The avatar only needs a recognizer when a caller actually wants the taps;
  /// previews and tests pass neither.
  /// The author's name for screen readers, unless the bubble already shows it.
  String? _speaker(bool outgoing) {
    if (outgoing && !message.senderIsChat) {
      return widget.bubble.meName.l10n(context);
    }
    if (!widget.bubble.isGroup) return widget.bubble.peerTitle;
    return widget.bubble.showSenderName ? null : message.senderName;
  }

  Widget _avatarTapTarget(PhotoAvatar avatar, {required bool withLongPress}) {
    final onTap = widget.bubble.onAvatarTap;
    final onLongPress = withLongPress ? widget.bubble.onAvatarLongPress : null;
    final onLongPressAt = withLongPress
        ? widget.bubble.onAvatarLongPressAt
        : null;
    final onSecondaryTap = withLongPress
        ? widget.bubble.onAvatarSecondaryTap
        : null;
    if (onTap == null &&
        onLongPress == null &&
        onLongPressAt == null &&
        onSecondaryTap == null) {
      return avatar;
    }
    return Builder(
      builder: (avatarContext) {
        Rect boundsOf() {
          final box = avatarContext.findRenderObject();
          if (box is RenderBox && box.hasSize) {
            return box.localToGlobal(Offset.zero) & box.size;
          }
          return Rect.zero;
        }

        return MessagePartHint.last(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap == null ? null : () => onTap(message),
            onLongPress: onLongPressAt != null
                ? () => onLongPressAt(message, boundsOf())
                : onLongPress == null
                ? null
                : () => onLongPress(message),
            onSecondaryTap: onSecondaryTap == null
                ? null
                : () => onSecondaryTap(message, boundsOf()),
            child: TapCursor(
              enabled: onTap != null,
              child: Semantics(
                label: avatar.title,
                excludeSemantics: true,
                child: avatar,
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _repeatBadge() => GestureDetector(
    key: const ValueKey('messageRepeatBadge'),
    onTap: widget.bubble.onRepeat,
    child: TapCursor(
      enabled: widget.bubble.onRepeat != null,
      child: Container(
        width: 28,
        height: 28,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: AppTheme.brand, width: 1.2),
        ),
        child: Text(
          '+1',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: AppTheme.brand,
          ),
        ),
      ),
    ),
  );

  // MARK: - Content router

  Widget _contentBody(bool outgoing) {
    // Every build allocates a fresh recognizer per link span. Drain them here,
    // once per build, instead of inside _textBubble: the grouped-caption and
    // file-album paths never reach it and used to grow the list until dispose.
    for (final r in _linkRecognizers) {
      r.dispose();
    }
    _linkRecognizers.clear();
    // A filtered placeholder carries NONE of the filtered content — only the
    // hint. It stands in for the whole content router until the reader
    // long-presses it open; a deleted kept copy (ghost) keeps its own styling.
    if (_showsFilteredPlaceholder) {
      // No _withFloatingMeta: nothing attached to the hidden content (reply
      // count, edited/deleted chips, reactions, buttons, comments) may ride
      // the placeholder — it carries only the hint.
      return _filteredPlaceholderBubble(outgoing);
    }
    late final Widget body;
    if (message.isContentRestricted && !_revealsRestrictedContent) {
      body = _textBubble(message.text, outgoing);
      return _withFloatingMeta(body, outgoing);
    }
    if (message.isCall) {
      body = _callBubble(outgoing);
      return _withFloatingMeta(body, outgoing);
    }
    // A deleted message's kept copy renders its mirrored media (the snapshot
    // taken when the file landed) instead of a bare kind label. This branch
    // must come before the live-media paths: a ghost has no TDLib file ids.
    final kept = message.mirrorEntry;
    if (kept != null && kept.mediaPath.isNotEmpty) {
      return _withFloatingMeta(_keptMediaBubble(kept, outgoing), outgoing);
    }
    // Only the card-shaped contents below read these; text, media, sticker and
    // voice messages would otherwise resolve three colour chains and drop them.
    late final specialBackground = outgoing
        ? _outgoingBubbleColor
        : _incomingBubbleColor;
    late final specialForeground = outgoing
        ? _outgoingTextColor
        : _incomingTextColor;
    late final specialSecondary = specialForeground.withValues(
      alpha: _onBubbleSecondary,
    );
    if (message.contact != null) {
      body = MessageContactCardContent(
        contact: message.contact!,
        accountSlot: widget.bubble.accountSlot,
        background: specialBackground,
        foreground: specialForeground,
        secondary: specialSecondary,
        borderRadius: _messageBorderRadius(9),
        onOpen: () => widget.bubble.onOpenContact?.call(message),
      );
      return _withFloatingMeta(body, outgoing);
    }
    if (message.poll != null) {
      body = MessagePollContent(
        poll: message.poll!,
        background: specialBackground,
        foreground: specialForeground,
        secondary: specialSecondary,
        borderRadius: _messageBorderRadius(9),
        onVote:
            message.poll!.isClosed ||
                (isOhos && message.poll!.allowsMultipleAnswers)
            ? null
            : (index) => widget.bubble.onVotePoll?.call(message, index),
        onStop: message.isOutgoing && !message.poll!.isClosed
            ? () => widget.bubble.onStopPoll?.call(message)
            : null,
        onAddOption: message.poll!.canAddOption
            ? () => widget.bubble.onAddPollOption?.call(message)
            : null,
        onShowResults: message.poll!.canGetVoters
            ? () => widget.bubble.onShowPollResults?.call(message)
            : null,
      );
      return _withFloatingMeta(body, outgoing);
    }
    if (message.checklist != null) {
      body = MessageChecklistContent(
        checklist: message.checklist!,
        background: specialBackground,
        foreground: specialForeground,
        secondary: specialSecondary,
        borderRadius: _messageBorderRadius(9),
        onToggleTask: message.checklist!.canMarkTasksAsDone
            ? (task) => widget.bubble.onToggleChecklistTask?.call(message, task)
            : null,
        onAddTask: message.checklist!.canAddTasks
            ? () => widget.bubble.onAddChecklistTask?.call(message)
            : null,
      );
      return _withFloatingMeta(body, outgoing);
    }
    if (message.widget case final content?) {
      final caption = _caption();
      final captionAbove = content.showCaptionAboveMedia;
      final view = MessageWidgetView(
        key: ValueKey('messageWidget-${message.id}'),
        message: message,
        widgetContent: content,
        host: widget.bubble.messageWidgetHost,
        maxWidth: _bubbleMaxWidth(),
        background: specialBackground,
        foreground: specialForeground,
        secondary: specialSecondary,
        link: _messageLinkColor(outgoing),
        accent: messageCardAccent(specialBackground, specialForeground),
        fontSize: _chatFontSize(AppTextSize.messageBody()),
        captionBelow: caption != null && !captionAbove,
        borderRadius: _messageBorderRadius(9),
      );
      body = caption == null
          ? view
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: outgoing
                  ? CrossAxisAlignment.end
                  : CrossAxisAlignment.start,
              children: [
                if (captionAbove) ...[
                  _textBubble(caption, outgoing),
                  const SizedBox(height: 4),
                ],
                view,
                if (!captionAbove) ...[
                  const SizedBox(height: 4),
                  _textBubble(caption, outgoing),
                ],
              ],
            );
      return _withFloatingMeta(body, outgoing);
    }
    if (message.story != null) {
      body = MessageStoryContent(
        story: message.story!,
        background: specialBackground,
        foreground: specialForeground,
        secondary: specialSecondary,
        borderRadius: _messageBorderRadius(9),
        onOpen: () => widget.bubble.onOpenStory?.call(message),
      );
      return _withFloatingMeta(body, outgoing);
    }
    if (message.gift case final gift?) {
      final incomingToMe = gift.isIncomingToMe(
        outgoing: outgoing,
        meId: widget.bubble.meId,
      );
      body = MessageGiftCard(
        key: ValueKey('messageGiftCard-${message.id}'),
        gift: gift,
        incomingToMe: incomingToMe,
        maxWidth: _bubbleMaxWidth(),
        borderRadius: _messageBorderRadius(9),
        meta: _giftFooterMeta(outgoing),
        onTap: () => _openGift(gift, incomingToMe),
      );
      return _withFloatingMeta(body, outgoing, meta: false);
    }
    if (message.gramTransfer case final transfer?) {
      final state = transfer.state(
        messageOutgoing: outgoing,
        isSending: message.isSending,
      );
      final sender = _gramTransferSender(transfer, outgoing);
      body = MessageGramEnvelope(
        key: ValueKey('messageGramEnvelope-${message.id}'),
        transfer: transfer,
        state: state,
        sender: sender,
        maxWidth: _bubbleMaxWidth(),
        borderRadius: _messageBorderRadius(9),
        meta: _gramFooterMeta(outgoing, state),
        onTap: () => _openGramTransfer(transfer, state, outgoing, sender),
      );
      return _withFloatingMeta(body, outgoing, meta: false);
    }
    if (message.summaryCard != null) {
      body = MessageSummaryCardContent(
        card: message.summaryCard!,
        background: specialBackground,
        foreground: specialForeground,
        secondary: specialSecondary,
        borderRadius: _messageBorderRadius(9),
        width: message.buttonRows.isEmpty ? null : _keyboardWidth(),
      );
      return _withFloatingMeta(body, outgoing);
    }
    if (message.animatedSticker != null) {
      final s = _stickerSize();
      body = SizedBox(
        width: s.width,
        height: s.height,
        child: AnimatedStickerView(
          file: message.animatedSticker!,
          fallback: message.image,
        ),
      );
      return _withFloatingMeta(
        _withReplyAboveContent(_stickerTap(body), outgoing, s.width),
        outgoing,
      );
    }
    if (message.videoSticker != null) {
      final s = _stickerSize();
      body = SizedBox(
        width: s.width,
        height: s.height,
        child: VideoStickerView(
          file: message.videoSticker!,
          fallback: message.image,
        ),
      );
      return _withFloatingMeta(
        _withReplyAboveContent(_stickerTap(body), outgoing, s.width),
        outgoing,
      );
    }
    if (message.selfDestruct case final media?) {
      body = _attachmentWithCaption(
        SelfDestructCover(
          key: ValueKey('selfDestruct-${message.id}'),
          media: media,
          borderRadius: _messageBorderRadius(9),
          onOpen: switch (widget.bubble.onOpenSelfDestruct) {
            final open? => () => open(message),
            null => null,
          },
        ),
        outgoing,
      );
    } else if (message.isDice) {
      body = _diceBubble(outgoing);
    } else if (message.video != null) {
      body = switch (message.contentType) {
        'messageVideoNote' => _videoNoteContent(),
        'messageAnimation' => _animationContent(outgoing),
        _ => _videoContent(outgoing),
      };
    } else if (message.stickerFileId != null && message.image != null) {
      body = _withReplyAboveContent(
        _staticStickerContent(message.image!),
        outgoing,
        _stickerSize().width,
      );
    } else if (message.image != null) {
      body = _imageContent(message.image!, outgoing);
    } else if (message.music != null) {
      body = _musicCard(message.music!, outgoing);
    } else if (message.location != null) {
      body = _locationBubble(message.location!);
    } else if (message.voice != null) {
      body = _attachmentWithCaption(
        _voiceBubble(message.voice!, outgoing, showClock: _caption() == null),
        outgoing,
      );
    } else if (_groupedDocumentMessages case final documents?) {
      body = _fileAlbumCard(documents, outgoing);
    } else if (message.document != null) {
      body = _fileCard(message.document!, outgoing);
    } else {
      body = _textBubble(_activeMessageText, outgoing);
    }
    return _withFloatingMeta(body, outgoing);
  }

  List<ChatMessage>? get _groupedDocumentMessages {
    final grouped = widget.bubble.groupedMedia;
    if (grouped.length < 2 ||
        grouped.any(
          (member) =>
              member.contentType != 'messageDocument' ||
              member.document == null,
        )) {
      return null;
    }
    return grouped;
  }

  Widget _videoNoteContent() {
    const size = 220.0;
    final duration = message.videoDuration ?? 0;
    final transcription = message.videoNoteTranscription;
    final showsTranscription =
        transcription.isNotEmpty ||
        message.videoNoteTranscriptionPending ||
        message.videoNoteTranscriptionError != null ||
        widget.bubble.onTranscribeVoice != null;
    final transcriptionColor = message.isOutgoing
        ? _outgoingTextColor.withValues(alpha: 0.88)
        : _colors.textSecondary;
    final inline = _autoplaysVideoInline && message.video != null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // A round video has no bubble either; its reply quote rides above the
        // circle, the way the reference client draws the reply panel for TYPE_ROUND_VIDEO.
        if (message.replyPreviewText != null) ...[
          SizedBox(width: size, child: _replyQuote(message.isOutgoing)),
          const SizedBox(height: 4),
        ],
        GestureDetector(
          key: const ValueKey('messageVideoNote'),
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.bubble.onPlayVideo?.call(message),
          child: TapCursor(
            child: SizedBox(
              width: size,
              height: size,
              child: ClipOval(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (inline)
                      LoopingVideoView(
                        key: ValueKey(
                          'message-inline-video-note-${message.id}',
                        ),
                        file: message.video!,
                        fallback: message.image,
                        fit: BoxFit.cover,
                        showDownloadProgress: true,
                      )
                    else if (message.image != null)
                      TDImage(
                        photo: message.image,
                        cornerRadius: 0,
                        cacheWidth: _cachePx(size),
                        cacheHeight: _cachePx(size),
                      )
                    else
                      ColoredBox(color: AppTheme.brand.withValues(alpha: 0.16)),
                    if (!inline)
                      Center(
                        child: Container(
                          width: 48,
                          height: 48,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.42),
                            shape: BoxShape.circle,
                          ),
                          child: const AppIcon(
                            HeroAppIcons.play,
                            size: 23,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    if (!message.isVideoNoteViewed)
                      const Positioned(
                        right: 62,
                        bottom: 18,
                        child: UnplayedDot(color: Colors.white),
                      ),
                    if (duration > 0)
                      Positioned(
                        left: 76,
                        right: 76,
                        bottom: 12,
                        child: Container(
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.42),
                            borderRadius: BorderRadius.circular(
                              AppRadius.control,
                            ),
                          ),
                          child: Text(
                            formatCallDuration(duration),
                            style: const TextStyle(
                              fontSize: 11,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (showsTranscription) ...[
          const SizedBox(height: 7),
          GestureDetector(
            key: const ValueKey('videoNoteTranscription'),
            behavior: HitTestBehavior.opaque,
            onTap: message.videoNoteTranscriptionPending
                ? null
                : () => widget.bubble.onTranscribeVoice?.call(message),
            child: TapCursor(
              enabled: !message.videoNoteTranscriptionPending,
              child: SizedBox(
                width: size,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppIcon(
                      HeroAppIcons.microphone,
                      size: 15,
                      color: transcriptionColor,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        transcription.isNotEmpty
                            ? transcription
                            : message.videoNoteTranscriptionPending
                            ? AppStrings.t(AppStringKeys.messageTranscribing)
                            : message.videoNoteTranscriptionError ??
                                  AppStrings.t(
                                    AppStringKeys.messageTranscribeVideo,
                                  ),
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.25,
                          color: transcriptionColor,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  String get _activeMessageText {
    if (message.isContentRestricted && _revealsRestrictedContent) {
      return message.restrictedContentText ?? '';
    }
    return message.text;
  }

  List<MessageTextEntity> get _activeTextEntities {
    if (message.isContentRestricted && _revealsRestrictedContent) {
      return message.restrictedContentTextEntities;
    }
    if (message.isContentRestricted) return const [];
    return message.textEntities;
  }

  List<RichMessageBlock> get _activeRichBlocks {
    if (message.isContentRestricted && !_revealsRestrictedContent) {
      return const [];
    }
    return message.richBlocks;
  }

  MessageLinkPreview? get _activeLinkPreview {
    if (message.isContentRestricted && !_revealsRestrictedContent) return null;
    return message.linkPreview;
  }

  /// [meta] false leaves the edited mark out, for content that draws it
  /// itself; the compact reply count still floats over it. The band under
  /// the bubble carries only the three outside marks - the reply count, the
  /// edited chip and the ghost's deleted chip - right-aligned to the
  /// bubble's own right edge. The delivery tick and the forward attribution
  /// never ride it: the tick stays ink on the bubble's inside corner, the
  /// forward header stays in the bubble where it always was.
  ///
  /// A channel post's comment row is part of the bubble, so the band wraps
  /// the composed bubble - comment row included - and therefore always hangs
  /// BELOW that row, never between the post body and it.
  ///
  /// The inline keyboard is NOT part of the bubble: it hangs under it (and
  /// outside the combined comment card) with the highest priority — it keeps
  /// its own full width, so nothing below it squeezes it — and the reaction
  /// band hangs under it.
  Widget _withFloatingMeta(Widget body, bool outgoing, {bool meta = true}) {
    final withTick = _withDeliveryTick(body, outgoing, meta: meta);
    // Order under the bubble: the comment row (attached to the bubble), the
    // inline keyboard, then reactions and the counter band.
    var composed = _withCommentsOnly(withTick, outgoing);
    if (message.factCheck case final check?) {
      composed = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: outgoing
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [composed, const SizedBox(height: 5), _factCheckCard(check)],
      );
    }
    if (message.buttonRows.isNotEmpty) {
      composed = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: outgoing
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [composed, const SizedBox(height: 6), _buttonRows(outgoing)],
      );
    }
    // Reactions ride the outside band, with the counters and the edited
    // pen: the bubble carries content, the band carries state.
    return _withFloatingBand(composed, outgoing, meta: meta);
  }

  /// The delivery tick of an own message, in the bubble's corner. The edited
  /// pen is NOT part of this ink: it hangs below the bubble as an outside
  /// chip with the counters (see [_withFloatingBand]), the pre-1.14 look.
  /// With the always-on clock the corner carries time + tick together (see
  /// [_insideClockRow]) and this overlay stands down.
  Widget _withDeliveryTick(Widget child, bool outgoing, {bool meta = true}) {
    if (message.isSendFailed) return _withFailedMark(child);
    if (!meta || _showsClockInside) return child;
    if (!outgoing || message.isEdited) return child;
    final usesMediaOverlayColor =
        message.animatedSticker != null ||
        message.videoSticker != null ||
        message.isDice ||
        (message.stickerFileId != null && message.image != null) ||
        ((message.video != null || message.image != null) &&
            (_caption()?.trim().isEmpty ?? true));
    final tickColor = _messageColors != null && !usesMediaOverlayColor
        ? _messageTimeColor(outgoing)
        : outgoing
        ? _outgoingTextColor.withValues(alpha: _onBubbleSecondary)
        : _colors.textTertiary;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        Positioned(
          right: 5,
          bottom: 3,
          child: IgnorePointer(child: _deliveryTick(color: tickColor)),
        ),
      ],
    );
  }

  /// A failed message is easy to miss inside the bubble, so the mark stands
  /// beside it. Clicking it sends the message again.
  Widget _withFailedMark(Widget child) {
    final canRetry = message.canRetrySend && widget.bubble.onResend != null;
    final label = AppStrings.t(
      canRetry
          ? AppStringKeys.messageActionResend
          : AppStringKeys.messageSendFailedLabel,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        DesktopTooltip(
          message: label,
          child: Semantics(
            button: canRetry,
            label:
                '${AppStrings.t(AppStringKeys.messageSendFailedLabel)}. $label',
            excludeSemantics: true,
            child: GestureDetector(
              key: const ValueKey('messageSendFailed'),
              behavior: HitTestBehavior.opaque,
              onTap: canRetry ? widget.bubble.onResend : null,
              child: TapCursor(
                enabled: canRetry,
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.sm),
                  child: AppIcon(
                    HeroAppIcons.circleExclamation,
                    size: 20,
                    color: AppTheme.tagRed,
                  ),
                ),
              ),
            ),
          ),
        ),
        Flexible(child: child),
      ],
    );
  }

  /// The floating send time under the bubble: `09:59:00`, never a date.
  ///
  /// It is painted in the app overlay above every transcript row, so the next
  /// message of a tight group can never cover it; it carries its own backing
  /// instead of relying on the ink alone over the wallpaper or the bubble
  /// below. The backing is painted outside the label's own box, so the digits
  /// still line up with the edge of the bubble or artwork above them.
  Widget _messageDetailTimestamp() => Stack(
    clipBehavior: Clip.none,
    children: [
      Positioned(
        left: -4,
        right: -4,
        top: 0,
        bottom: 0,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: _colors.card.withValues(alpha: 0.9),
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      ),
      Text(
        DateText.clockLabel(message.date),
        key: const ValueKey('messageTappedTimestamp'),
        maxLines: 1,
        textScaler: TextScaler.noScaling,
        style: TextStyle(
          fontSize: 10,
          height: 1.2,
          color: _colors.textSecondary,
        ),
      ),
    ],
  );

  /// The air between a surface bubble and its outside band, and between band
  /// chips.
  static const double _bandAir = 4;

  /// The air between a bare artwork and the time hanging under it.
  ///
  /// A sticker, an album or a caption-less picture is the message: its clock
  /// is the only thing under the artwork, so it hangs 2px below it instead of
  /// the band's 4dp.
  static const double _artworkBandAir = 2;

  static const double _bandChipGap = 4;

  /// The air this message's outside band keeps from the message itself: a
  /// surface bubble gets [_bandAir], a bare artwork [_artworkBandAir].
  double get _outsideBandAir => _drawsOnCanvas ? _artworkBandAir : _bandAir;

  /// A background-less message's band closes on the ARTWORK, not on the reply
  /// marker stacked above it: the marker keeps a readable floor width, so for a
  /// narrow sticker the block is wider than the picture and the outside clock
  /// would otherwise hang under the marker's edge.
  double? get _canvasBandWidth {
    if (message.replyPreviewText == null) return null;
    final isSticker =
        message.animatedSticker != null ||
        message.videoSticker != null ||
        (message.stickerFileId != null && message.image != null);
    return isSticker ? _stickerSize().width : null;
  }

  Widget _withFloatingBand(Widget child, bool outgoing, {bool meta = true}) {
    final showReplies = _showsCompactReplyCount;
    // One chip language for the whole band: reply count, edited mark and
    // the ghost's deleted chip share colors, so they read as one family
    // whichever of them a bubble carries.
    final chipForeground = outgoing
        ? _outgoingTextColor.withValues(alpha: _onBubbleSecondary)
        : _colors.textSecondary;
    final chipBackground = outgoing
        ? _outgoingBubbleColor.withValues(alpha: 0.82)
        : _colors.card.withValues(alpha: 0.82);
    final ghostMarker = message.mirrorEntry == null
        ? null
        : _GhostBandChip(
            key: ValueKey('messageGhostChip-${message.id}'),
            onLongPress: _handleLongPress,
            foreground: chipForeground,
            background: chipBackground,
          );
    // The edited pen rides this band as a chip of its own, never inside the
    // bubble: state marks live outside, the bubble carries content.
    final showEditedChip = meta && message.isEdited;
    // Channel posts carry their views and forwards in this same band; a
    // post that was never read or forwarded reserves nothing.
    final stats =
        meta &&
        widget.bubble.showChannelPostStats &&
        !message.isService &&
        !message.isContentRestricted;
    final viewsChip = stats && message.viewCount > 0
        ? MessageChannelStatChip(
            key: ValueKey('messageViews-${message.id}'),
            icon: HeroAppIcons.eye,
            count: message.viewCount,
            foreground: chipForeground,
            background: chipBackground,
            semanticLabel: AppStrings.t(AppStringKeys.channelPostViews, {
              'value1': formatChannelStatCount(message.viewCount),
            }),
          )
        : null;
    final forwardsChip = stats && message.forwardCount > 0
        ? MessageChannelStatChip(
            key: ValueKey('messageForwards-${message.id}'),
            icon: HeroAppIcons.forward,
            count: message.forwardCount,
            foreground: chipForeground,
            background: chipBackground,
            semanticLabel: AppStrings.t(AppStringKeys.channelPostForwards, {
              'value1': formatChannelStatCount(message.forwardCount),
            }),
          )
        : null;
    final editedChip = showEditedChip
        ? IgnorePointer(
            child: Container(
              key: const ValueKey('messageDeliveryEdited'),
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
              decoration: BoxDecoration(
                color: chipBackground,
                borderRadius: BorderRadius.circular(AppRadius.control),
              ),
              child: AppIcon(
                HeroAppIcons.penToSquare,
                size: 12,
                color: chipForeground,
              ),
            ),
          )
        : null;
    final hasReactions = message.reactions.isNotEmpty;
    Widget buildReactions({
      Widget Function(BuildContext context, List<Widget> chips)? chipsBuilder,
    }) => MessageReactionChips(
      message: message,
      outgoing: outgoing,
      onToggle: widget.bubble.onToggleReaction,
      onShowUsers: widget.bubble.onShowReactionUsers,
      canSeeReactorList: message.reactionsCanSeeList,
      meId: widget.bubble.meId,
      meName: widget.bubble.meName.l10n(context),
      mePhoto: widget.bubble.mePhoto,
      peerTitle: widget.bubble.peerTitle,
      peerPhoto: widget.bubble.peerPhoto,
      chipsBuilder: chipsBuilder,
    );
    final hasChips =
        hasReactions ||
        showReplies ||
        ghostMarker != null ||
        editedChip != null ||
        viewsChip != null ||
        forwardsChip != null;
    _bandChipsShown = hasChips;
    if (!hasChips) {
      // No band to carry anything. A bare artwork's outside clock is laid out
      // by [_row] under the bubble itself, so nothing is reserved here.
      return child;
    }
    // The armed timestamp leads the band, the pre-1.14 order: `09:59:00` and
    // then the counters. The overlay stands down while it does.
    final bandTimestamp = _pendingBandTimestamp;
    _bandTimestampShown = bandTimestamp != null;
    // One 4px gap between neighbours, whichever marks a bubble carries.
    final bandChips = <Widget>[
      ?bandTimestamp,
      ?viewsChip,
      ?forwardsChip,
      if (showReplies)
        MessageReplyCountBadge(
          key: ValueKey('messageCompactReplies-${message.id}'),
          count: message.commentCount,
          foreground: chipForeground,
          background: chipBackground,
          onTap: widget.bubble.onOpenComments == null
              ? null
              : () => widget.bubble.onOpenComments?.call(message),
        ),
      ?editedChip,
      ?ghostMarker,
    ];
    // The band is exactly as wide as the bubble and lays its two families out
    // itself (MessageBandFlow): the marks keep their natural size and close on
    // the message's right edge, while the reactions flow from its left edge,
    // taking the next line — and the one after that — whenever they run out of
    // room. Nothing is ever scaled down to fit: a squeezed clock is unreadable,
    // and a bubble narrower than the marks starts them at its LEFT edge instead
    // of hanging them off its trailing side.
    final marksRow = bandChips.isEmpty
        ? null
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < bandChips.length; i++) ...[
                if (i > 0) const SizedBox(width: _bandChipGap),
                bandChips[i],
              ],
            ],
          );
    final Widget band;
    if (marksRow == null) {
      // Reactions alone keep the direction's own alignment: nothing shares
      // their line, so there is no marks edge to flow around.
      band = buildReactions();
    } else if (!hasReactions) {
      band = MessageBandFlow(marks: marksRow);
    } else {
      band = buildReactions(
        chipsBuilder: (context, chips) =>
            MessageBandFlow(marks: marksRow, chips: chips),
      );
    }
    return BubbleBandLayout(
      air: _outsideBandAir,
      alignEnd: outgoing,
      bandWidth: _canvasBandWidth,
      children: [child, band],
    );
  }

  Widget _deliveryTick({Color? color, Color? background, Color? foreground}) {
    if (message.isSending && !message.isSendAcknowledged) {
      return _MessageDeliveryIndicator(
        pendingColor: color ?? _outgoingTextColor,
        size: 10,
      );
    }
    return _deliveryChecks(
      background ?? (_drawsOnCanvas ? _colors.card : _outgoingBubbleColor),
      foreground ?? _outgoingTextColor,
    );
  }

  Widget _deliveryChecks(Color background, Color foreground) {
    final read = widget.bubble.isRead;
    return Semantics(
      label: AppStrings.t(
        read
            ? AppStringKeys.messageStatusRead
            : AppStringKeys.messageStatusSent,
      ),
      child: AppDeliveryChecks(
        key: ValueKey(read ? 'messageDeliveryRead' : 'messageDeliverySent'),
        isRead: read,
        color: Color.lerp(background, foreground, 0.5)!,
      ),
    );
  }

  Widget? _giftFooterMeta(bool outgoing) {
    if (!message.isEdited && !outgoing) return null;
    final ink = _colors.textSecondary;
    return IgnorePointer(
      child: message.isEdited
          ? AppIcon(
              HeroAppIcons.penToSquare,
              key: const ValueKey('messageDeliveryEdited'),
              size: 10,
              color: ink,
            )
          : _deliveryTick(
              color: ink,
              background: _colors.card,
              foreground: _colors.textPrimary,
            ),
    );
  }

  /// Transfers show only their outgoing delivery checks, using the coordinated
  /// footer palette. A pending transfer keeps its spinner until it is sent.
  Widget? _gramFooterMeta(bool outgoing, GramTransferState state) {
    if (!outgoing || state == GramTransferState.failed) return null;
    final palette = GramTransferCardColors.of(context);
    return IgnorePointer(
      child: state == GramTransferState.sending
          ? _MessageDeliveryIndicator(pendingColor: palette.footerInk, size: 10)
          : _deliveryChecks(palette.footer, _colors.textPrimary),
    );
  }

  /// An upgraded gift opens its existing page; every other gift opens the
  /// read-only gift sheet.
  void _openGift(MessageGift gift, bool incomingToMe) {
    if (gift.opensUpgradedGiftPage) {
      unawaited(
        openInternalLinkType(context, {
          '@type': 'internalLinkTypeUpgradedGift',
          'name': gift.upgradedName,
        }),
      );
      return;
    }
    final bubble = widget.bubble;
    unawaited(
      showGiftDetailsSheet(
        context,
        gift: gift,
        incomingToMe: incomingToMe,
        meId: bubble.meId,
        mePhoto: bubble.mePhoto,
        meName: bubble.meName.l10n(context),
      ),
    );
  }

  /// The current user, as the transfer sheet names them.
  GramTransferParty _gramTransferMe() => GramTransferParty(
    name: AppStringKeys.chatMeLabel.l10n(context),
    photo: widget.bubble.mePhoto,
    avatarTitle: widget.bubble.meName.l10n(context),
  );

  /// The transfer's sender from what the bubble already shows (the current
  /// user for an outgoing transfer, else this message's own sender), else
  /// from the user cache. Null when they still have to be looked up, or are
  /// not a Telegram user.
  GramTransferParty? _gramTransferSender(
    MessageGramTransfer transfer,
    bool outgoing,
  ) {
    if (transfer.isOutgoing(messageOutgoing: outgoing)) {
      return _gramTransferMe();
    }
    final userId = transfer.senderUserId;
    if (userId == 0) return null;
    final bubble = widget.bubble;
    // An incoming transfer that names the current user as its sender came
    // from this message's sender.
    if (userId == bubble.meId ||
        (!message.senderIsChat && message.senderId == userId)) {
      return bubble.isGroup
          ? GramTransferParty(
              name: message.senderName ?? bubble.peerTitle,
              photo: message.senderPhoto,
            )
          : GramTransferParty(name: bubble.peerTitle, photo: bubble.peerPhoto);
    }
    return GramTransferParty.cached(userId);
  }

  void _openGramTransfer(
    MessageGramTransfer transfer,
    GramTransferState state,
    bool outgoing,
    GramTransferParty? sender,
  ) {
    final bubble = widget.bubble;
    unawaited(
      showGramTransferSheet(
        context,
        transfer: transfer,
        state: state,
        outgoing: transfer.isOutgoing(messageOutgoing: outgoing),
        date: message.date,
        me: _gramTransferMe(),
        meId: bubble.meId,
        sender: sender,
        // In a private chat the other side is the chat's peer.
        chatPeer: bubble.isGroup
            ? null
            : GramTransferParty(
                name: bubble.peerTitle,
                photo: bubble.peerPhoto,
              ),
      ),
    );
  }

  Widget _stickerTap(Widget child) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: () => widget.bubble.onOpenSticker?.call(message),
    child: TapCursor(child: child),
  );

  Widget _withCommentsOnly(Widget body, bool outgoing) {
    if (message.isContentRestricted) return body;
    final showComments = _showsAttachedComments;
    final showSuggestedPost = message.suggestedPostInfo != null;
    if (!showComments && !showSuggestedPost) {
      return body;
    }
    final foreground = outgoing ? _outgoingTextColor : _incomingTextColor;
    final suggestedPost = showSuggestedPost
        ? MessageSuggestedPostStatusContent(
            info: message.suggestedPostInfo!,
            background: outgoing ? _outgoingBubbleColor : _incomingBubbleColor,
            foreground: foreground,
            secondary: foreground.withValues(alpha: _onBubbleSecondary),
            borderRadius: _messageBorderRadius(9),
          )
        : null;
    if (!showComments) {
      return IntrinsicWidth(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            body,
            if (suggestedPost != null) ...[
              const SizedBox(height: 6),
              suggestedPost,
            ],
          ],
        ),
      );
    }
    return IntrinsicWidth(
      child: _bubbleBackground(
        key: ValueKey('messageCombinedBubble-${message.id}'),
        outgoing: outgoing,
        constraints: BoxConstraints(maxWidth: _bubbleMaxWidth()),
        padding: EdgeInsets.zero,
        borderRadius: BorderRadius.circular(AppRadius.card),
        containsAttachedComments: true,
        // The comment row owns the bottom of this card; the meta line sits
        // above it, inside the body's own bubble, so no strip is reserved here.
        reserveMeta: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            body,
            if (suggestedPost != null) ...[
              const SizedBox(height: 6),
              suggestedPost,
            ],
            _commentThreadRow(outgoing),
          ],
        ),
      ),
    );
  }

  Widget _commentThreadRow(bool outgoing) {
    final c = _colors;
    final count = message.commentCount;
    final label = count == 0
        ? AppStrings.t(AppStringKeys.messageLeaveAComment)
        : AppStrings.plural(AppStringKeys.momentsCommentCount, count);
    final fg = outgoing ? _outgoingTextColor : _incomingTextColor;
    final sub = outgoing
        ? _outgoingTextColor.withValues(alpha: _onBubbleSecondary)
        : c.linkBlue;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => widget.bubble.onOpenComments?.call(message),
      child: TapCursor(
        child: Container(
          constraints: BoxConstraints(maxWidth: _bubbleMaxWidth()),
          key: ValueKey('messageCommentsAttachment-${message.id}'),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(
                color: outgoing
                    ? _outgoingTextColor.withValues(alpha: 0.16)
                    : c.divider.withValues(alpha: 0.7),
                width: 0.5,
              ),
            ),
          ),
          child: Row(
            children: [
              AppIcon(HeroAppIcons.comments, size: 18, color: sub),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: fg,
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
              AppIcon(HeroAppIcons.chevronRight, size: 17, color: sub),
            ],
          ),
        ),
      ),
    );
  }

  /// Not the author's words, so it stands on a surface of its own.
  Widget _factCheckCard(MessageFactCheck check) {
    final secondary = _colors.textSecondary;
    return Container(
      key: ValueKey('messageFactCheck-${message.id}'),
      constraints: BoxConstraints(maxWidth: _bubbleMaxWidth()),
      padding: const EdgeInsets.fromLTRB(11, 8, 11, 9),
      decoration: BoxDecoration(
        color: _showsMessageBubbleSurface ? _incomingBubbleColor : _colors.card,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(HeroAppIcons.shieldHalved, size: 14, color: secondary),
              const SizedBox(width: 5),
              Text(
                AppStrings.t(AppStringKeys.messageFactCheck),
                style: TextStyle(fontSize: 12, color: secondary),
              ),
            ],
          ),
          const SizedBox(height: 4),
          ..._richTextWidgets(
            check.text,
            _incomingTextColor,
            _messageLinkColor(false),
            false,
            false,
            check.entities,
            14,
          ),
        ],
      ),
    );
  }

  Widget _buttonRows(bool outgoing) {
    final maxWidth = _keyboardWidth();
    return SizedBox(
      width: maxWidth,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < message.buttonRows.length; i++) ...[
            if (i > 0) const SizedBox(height: 5),
            Row(
              children: [
                for (var j = 0; j < message.buttonRows[i].length; j++) ...[
                  if (j > 0) const SizedBox(width: 5),
                  Expanded(
                    child: _buttonCell(message.buttonRows[i][j], outgoing),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buttonCell(MessageButton button, bool outgoing) {
    final c = _colors;
    final colors = botButtonPalette(
      button.style,
      primary: AppTheme.brand,
      standard: (
        background: !_showsMessageBubbleSurface
            ? c.card
            : outgoing
            ? Colors.white.withValues(alpha: 0.92)
            : _incomingBubbleColor,
        foreground: !_showsMessageBubbleSurface
            ? c.linkBlue
            : outgoing
            ? AppTheme.brand
            : c.linkBlue,
        border: !_showsMessageBubbleSurface
            ? c.divider
            : outgoing
            ? Colors.white.withValues(alpha: 0.65)
            : c.divider,
      ),
    );
    final badgeIcon = botButtonBadgeIcon(button);
    return BotAnswerPendingButton(
      key: ValueKey('message-button-${button.text}'),
      editToken: message.contentFlashToken,
      keyboardToken: message.keyboardRevision,
      background: colors.background,
      foreground: colors.foreground,
      border: colors.border,
      borderRadius: AppRadius.md,
      height: 36,
      awaitsAnswer: button.isCallback,
      onTap: widget.bubble.onButtonTap == null
          ? null
          : () => widget.bubble.onButtonTap!(message, button),
      child: SizedBox.expand(
        child: Stack(
          alignment: Alignment.center,
          children: [
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: badgeIcon != null ? 18 : 8,
              ),
              child: BotButtonLabel(
                button: button,
                color: colors.foreground,
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
            if (badgeIcon != null)
              Positioned(
                top: 4,
                right: 5,
                child: AppIcon(
                  badgeIcon,
                  key: ValueKey('message-button-badge-${button.text}'),
                  size: 11,
                  color: colors.foreground.withValues(alpha: 0.72),
                ),
              ),
          ],
        ),
      ),
    );
  }

  // MARK: - Text bubble

  Widget _diceBubble(bool outgoing) {
    final c = _colors;
    final value = message.diceValue;
    return _bubbleBackground(
      outgoing: outgoing,
      constraints: BoxConstraints(maxWidth: _bubbleMaxWidth()),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 11),
      borderRadius: _messageBorderRadius(10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.88, end: 1),
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutBack,
            builder: (context, scale, child) =>
                Transform.scale(scale: scale, child: child),
            child: Text(
              message.diceEmoji ?? message.text,
              style: const TextStyle(fontSize: 64, height: 1),
            ),
          ),
          if (value != null) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
              decoration: BoxDecoration(
                color: outgoing
                    ? _outgoingTextColor.withValues(alpha: 0.16)
                    : c.searchFill,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '$value',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: outgoing ? _outgoingTextColor : c.textSecondary,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _textBubble(
    String text,
    bool outgoing, {
    bool includeForwardHeader = true,
    bool includeViaBotHeader = true,
    bool includeReplyQuote = true,
    ChatMessage? source,
    double? width,
  }) {
    source ??= message;
    final replacesOriginal = _translationReplacesOriginalFor(source);
    final displayText = replacesOriginal ? source.translationText ?? '' : text;
    final baseColor = replacesOriginal
        ? _translatedOnlyTextColor(outgoing)
        : outgoing
        ? _outgoingTextColor
        : _incomingTextColor;
    final linkColor = replacesOriginal
        ? Color.lerp(_messageLinkColor(outgoing), AppTheme.brand, 0.30)!
        : _messageLinkColor(outgoing);
    final displayEntities = replacesOriginal
        ? source.translationEntities
        : _activeTextEntities;
    final displayRichBlocks = replacesOriginal
        ? const <RichMessageBlock>[]
        : _activeRichBlocks;
    final emojiOnly = _isEmojiOnlyText(displayText);
    final textFontSize = emojiOnly ? 34.0 : AppTextSize.messageBody();
    final bubblePadding = emojiOnly
        ? const EdgeInsets.symmetric(horizontal: 10, vertical: 7)
        : messageTextBubblePadding;
    final effectivePadding = _usesDecorativeBubbleBackground
        ? _bubbleBackgroundStyle.contentPadding
        : bubblePadding;
    // Preview geometry must use the bubble's content box, not its outer
    // maximum. Otherwise the parent padding clamps only the width while the
    // preview keeps a height calculated for the wider outer box.
    final previewMaxWidth = math.max(
      1.0,
      _bubbleMaxWidth() - effectivePadding.horizontal,
    );
    // The clock can ride the last text line only while the text IS the last
    // thing in the bubble. Anything appended under it (a link card, rich
    // blocks, a translation or summary block) gets its own strip instead, and
    // a right-to-left paragraph keeps the corner clock on a line of its own —
    // its reservation would land at the wrong end of the line.
    final inlineClock =
        _showsClockInside &&
        displayText.trim().isNotEmpty &&
        Directionality.of(context) == TextDirection.ltr &&
        !(_activeLinkPreview != null && !_activeLinkPreview!.showAboveText) &&
        displayRichBlocks.isEmpty &&
        !_showsTranslationBlockFor(source) &&
        !_showsAiSummary &&
        !(message.summaryLanguageCode.isNotEmpty &&
            widget.bubble.onSummarizeMessage != null) &&
        // A reservation that cannot fit wraps a whole extra line under the
        // words; the compact strip is tighter than that hole.
        _clockFitsLastLine(
          displayText,
          displayEntities,
          baseColor,
          linkColor,
          textFontSize,
          previewMaxWidth,
          _insideClockWidth(outgoing) + _insideClockGap,
          outgoing,
        );
    // When the clock cannot share the last line it takes a strip of its own.
    // The bubble then gives up most of its bottom padding: Telegram grows a
    // text bubble by 14dp for that line, and the old 12dp strip on top of
    // both paddings read as a hole under the words.
    final clockStrip = _showsClockInside && !inlineClock;
    // The strip is 12dp of reserved space plus the clock's own 3dp overhang;
    // 7dp under the surface keeps the time about 4dp off the bubble's edge,
    // the same breathing room it gets on the last text line.
    final resolvedBubblePadding = clockStrip
        ? bubblePadding.copyWith(bottom: 7)
        : bubblePadding;
    final selectableParts = <Widget>[
      if (replacesOriginal)
        KeyedSubtree(
          key: const ValueKey('messageTranslatedOnlyText'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: _richTextWidgets(
              displayText,
              baseColor,
              linkColor,
              outgoing,
              inlineClock,
              displayEntities,
              textFontSize,
            ),
          ),
        )
      else
        _desktopQuoteSource(
          source,
          displayText,
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: _richTextWidgets(
              displayText,
              baseColor,
              linkColor,
              outgoing,
              inlineClock,
              displayEntities,
              textFontSize,
            ),
          ),
          entities: displayEntities,
        ),
      if (displayRichBlocks.isNotEmpty) ...[
        if (displayText.isNotEmpty) const SizedBox(height: 8),
        ..._richBlockWidgets(displayRichBlocks, outgoing),
      ],
      if (_showsTranslationBlockFor(source)) ...[
        const SizedBox(height: 7),
        _translationBlock(outgoing, source: source),
      ],
    ];
    final selectableContent = selectableParts.length == 1
        ? selectableParts.first
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: selectableParts,
          );
    final messageSelectableParts = <Widget>[
      if (_activeLinkPreview?.showAboveText ?? false) ...[
        _linkPreviewCard(
          _activeLinkPreview!,
          outgoing,
          maxWidth: previewMaxWidth,
        ),
        if (displayText.isNotEmpty) const SizedBox(height: 6),
      ],
      selectableContent,
      if (_activeLinkPreview != null && !_activeLinkPreview!.showAboveText) ...[
        if (displayText.isNotEmpty || displayRichBlocks.isNotEmpty)
          const SizedBox(height: 7),
        _linkPreviewCard(
          _activeLinkPreview!,
          outgoing,
          maxWidth: previewMaxWidth,
        ),
      ],
    ];
    final messageSelectableContent = messageSelectableParts.length == 1
        ? messageSelectableParts.first
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: messageSelectableParts,
          );
    final replyPanel = includeReplyQuote && message.replyPreviewText != null
        ? _replyQuote(outgoing)
        : null;
    final body = _mobileSelectableText(messageSelectableContent);
    // ONE width for the marker and the body, the way the reference draws a
    // reply: the line spans the bubble and the text sits under it. Both go in a
    // stretched column inside an intrinsic-width box, so the bubble is as wide
    // as the wider of the two (clamped to the lane) and a two-word marker over a
    // paragraph lines up instead of sitting in a box of its own. Rich blocks
    // carry a LayoutBuilder, which cannot answer an intrinsic query, so those
    // bubbles keep the marker at its own width.
    final shareReplyWidth = replyPanel != null && displayRichBlocks.isEmpty;
    final parts = <Widget>[
      // The forward attribution rides INSIDE the bubble, above the text,
      // where it has always lived; only via-bot differs below.
      if (includeForwardHeader && message.hasForwardAttribution) ...[
        _forwardHeader(outgoing),
        const SizedBox(height: 3),
      ],
      if (includeViaBotHeader && message.hasViaBotAttribution) ...[
        _viaBotHeader(outgoing),
        const SizedBox(height: 3),
      ],
      if (shareReplyWidth)
        IntrinsicWidth(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [replyPanel, const SizedBox(height: 5), body],
          ),
        )
      else ...[
        if (replyPanel != null) ...[replyPanel, const SizedBox(height: 5)],
        body,
      ],
      if (_showsAiSummary) ...[
        const SizedBox(height: 7),
        _aiSummaryBlock(outgoing),
      ] else if (message.summaryLanguageCode.isNotEmpty &&
          widget.bubble.onSummarizeMessage != null) ...[
        const SizedBox(height: 7),
        GestureDetector(
          key: const ValueKey('messageSummarizeAction'),
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.bubble.onSummarizeMessage?.call(message),
          child: TapCursor(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: AppTheme.brand.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(AppRadius.control),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppIcon(
                    HeroAppIcons.wandMagicSparkles,
                    size: 15,
                    color: AppTheme.brand,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    AppStrings.t(AppStringKeys.messageBubbleSummarize),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: AppTheme.brand,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    ];
    return _bubbleBackground(
      key: ValueKey('messageTextBubble-${message.id}'),
      outgoing: outgoing,
      constraints: width == null
          ? BoxConstraints(
              maxWidth: _bubbleMaxWidth(),
              minWidth: _bubbleMinWidth,
            )
          : BoxConstraints.tightFor(width: width),
      padding: resolvedBubblePadding,
      borderRadius: _messageBorderRadius(messageTextBubbleRadius),
      clockReserved: inlineClock,
      // A plain text message is one span block; the column around it would
      // only re-derive the size the child already has.
      child: parts.length == 1
          ? parts.first
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: parts,
            ),
    );
  }

  String? _emojiOnlyKey;

  bool _emojiOnlyValue = false;

  /// Rich-message page buttons, drawn the way the reference client lays out
  /// `RichButtonRowBlock`: pill-shaped buttons on one line, 7pt apart, the
  /// label's natural width plus 20pt each side, and a missing alignment (the
  /// page block's FILL default) stretching them across the post. The old Wrap
  /// of bordered chips wrapped three buttons into ragged rows and read as
  /// separate cards instead of one Telegram button row.
  Widget _richButtonRowBlock(RichMessageBlock block, bool outgoing) {
    final buttons = block.buttons;
    if (buttons.isEmpty) return const SizedBox.shrink();
    final fontSize = _chatFontSize(AppTextSize.messageBody());
    final height = 18 + fontSize;
    const gap = 7.0;
    final alignment = block.horizontalAlignment;
    final fill =
        alignment != 'left' && alignment != 'center' && alignment != 'right';
    return SizedBox(
      width: double.infinity,
      child: NaturalLayoutBuilder(
        height: height,
        builder: (context, constraints) {
          final maxWidth = constraints.maxWidth.isFinite
              ? constraints.maxWidth
              : _bubbleMaxWidth();
          final metrics = [
            for (final button in buttons)
              _richButtonMetrics(
                button,
                fontSize: fontSize,
                height: height,
                maxWidth: maxWidth,
              ),
          ];
          final widths = _richButtonWidths(
            metrics,
            maxWidth: maxWidth,
            gap: gap,
            fill: fill,
          );
          final row = Row(
            key: const ValueKey('rich-message-button-row'),
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < buttons.length; i++) ...[
                if (i > 0) const SizedBox(width: gap),
                _richButtonPill(
                  buttons[i],
                  outgoing,
                  width: widths[i],
                  height: height,
                  fontSize: fontSize,
                ),
              ],
            ],
          );
          if (fill) return SizedBox(width: maxWidth, child: row);
          return Align(
            alignment: switch (alignment) {
              'center' => Alignment.center,
              'right' => Alignment.centerRight,
              _ => Alignment.centerLeft,
            },
            child: row,
          );
        },
      ),
    );
  }

  /// Width a rich button wants (label + the reference client's 20pt side padding) and
  /// the lower bound it can be squeezed to (the pill's own height, so it never
  /// loses its rounded ends). The badge sits inside the right padding.
  ({double preferred, double min}) _richButtonMetrics(
    MessageButton button, {
    required double fontSize,
    required double height,
    required double maxWidth,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: button.text,
        // Measure with the same inherited family the pill's Text uses, so a
        // long label is not given a width that then clips it.
        style: DefaultTextStyle.of(context).style.merge(
          TextStyle(fontSize: fontSize, fontWeight: FontWeight.w500),
        ),
      ),
      maxLines: 1,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final textWidth = painter.width;
    painter.dispose();
    final iconReserve = button.iconCustomEmojiId != 0 ? fontSize + 5 : 0.0;
    final badgeReserve = botButtonBadgeIcon(button) != null ? 17.0 : 0.0;
    final preferred = math.min(
      maxWidth,
      textWidth + 40 + iconReserve + badgeReserve,
    );
    return (
      preferred: preferred,
      min: math.min(preferred, height + badgeReserve),
    );
  }

  /// The reference client's row arithmetic: grow the flexible pills to fill the row
  /// (over-wide pills keep their natural width), or, when the labels do not
  /// fit, take the overflow from every pill in proportion to what it can give
  /// up. The last resort scales the whole row so it can never paint past the
  /// post's edge.
  List<double> _richButtonWidths(
    List<({double preferred, double min})> metrics, {
    required double maxWidth,
    required double gap,
    required bool fill,
  }) {
    final count = metrics.length;
    final available = math.max(0.0, maxWidth - gap * (count - 1));
    final widths = [for (final metric in metrics) metric.preferred];
    final total = widths.fold(0.0, (sum, width) => sum + width);
    if (total > available) {
      final shrinkable = [
        for (var i = 0; i < count; i++)
          math.max(0.0, widths[i] - metrics[i].min),
      ].fold(0.0, (sum, room) => sum + room);
      if (shrinkable > 0) {
        final target = math.min(total - available, shrinkable);
        var taken = 0.0;
        for (var i = 0; i < count; i++) {
          final room = widths[i] - metrics[i].min;
          final cut = i == count - 1
              ? target - taken
              : target * room / shrinkable;
          final applied = math.min(math.max(0.0, cut), room);
          widths[i] -= applied;
          taken += applied;
        }
      }
      final squeezed = widths.fold(0.0, (sum, width) => sum + width);
      if (squeezed > available && squeezed > 0) {
        final scale = available / squeezed;
        for (var i = 0; i < count; i++) {
          widths[i] *= scale;
        }
      }
      return widths;
    }
    if (!fill) return widths;
    final fixed = List<bool>.filled(count, false);
    var flexible = count;
    var rest = available;
    var share = flexible > 0 ? rest / flexible : 0.0;
    var changed = true;
    while (changed && flexible > 0) {
      changed = false;
      for (var i = 0; i < count; i++) {
        if (!fixed[i] && widths[i] > share) {
          fixed[i] = true;
          rest -= widths[i];
          flexible--;
          changed = true;
        }
      }
      share = flexible > 0 ? rest / flexible : 0;
    }
    for (var i = 0; i < count; i++) {
      if (!fixed[i]) widths[i] = share;
    }
    return widths;
  }

  Widget _richButtonPill(
    MessageButton button,
    bool outgoing, {
    required double width,
    required double height,
    required double fontSize,
  }) {
    final textColor = outgoing ? _outgoingTextColor : _incomingTextColor;
    final palette = botButtonPalette(
      button.style,
      primary: AppTheme.brand,
      standard: (
        background: textColor.withValues(alpha: 0.08),
        foreground: textColor,
        border: Colors.transparent,
      ),
    );
    return BotAnswerPendingButton(
      key: ValueKey('rich-message-button-${button.text}'),
      editToken: message.contentFlashToken,
      keyboardToken: message.keyboardRevision,
      width: width,
      height: height,
      stadium: true,
      background: palette.background,
      foreground: palette.foreground,
      border: palette.border,
      borderRadius: height / 2,
      awaitsAnswer: button.isCallback,
      onTap: widget.bubble.onButtonTap == null
          ? null
          : () => widget.bubble.onButtonTap!(message, button),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: button.iconCustomEmojiId != 0 ? 10 : 8,
        ),
        child: Center(
          child: BotButtonLabel(
            button: button,
            color: palette.foreground,
            fontSize: fontSize,
            fontWeight: FontWeight.w500,
            iconSize: fontSize + 2,
            badgeIcon: botButtonBadgeIcon(button),
          ),
        ),
      ),
    );
  }

  Widget _richTextBlock(
    RichMessageBlock block,
    bool outgoing, {
    Color? linkColor,
  }) {
    final c = _colors;
    final base = block.kind == RichMessageBlockKind.footer
        ? c.textSecondary
        : (outgoing ? _outgoingTextColor : _incomingTextColor);
    final link = linkColor ?? _messageLinkColor(outgoing);
    final entities = <MessageTextEntity>[...block.textEntities];
    final fontSize = switch (block.kind) {
      RichMessageBlockKind.heading => switch (block.size.clamp(1, 6)) {
        1 => 24.0,
        2 => 22.0,
        3 => 20.0,
        4 => 18.0,
        5 => 16.0,
        _ => 15.0,
      },
      RichMessageBlockKind.footer => 13.0,
      // A rich paragraph is a message body: same size as any other body run.
      _ => AppTextSize.messageBody(),
    };
    if (block.text.isNotEmpty && block.kind == RichMessageBlockKind.heading) {
      entities.add(
        MessageTextEntity(
          offset: 0,
          length: block.text.length,
          type: 'textEntityTypeBold',
        ),
      );
    }
    if (block.text.isNotEmpty && block.kind == RichMessageBlockKind.thinking) {
      entities.add(
        MessageTextEntity(
          offset: 0,
          length: block.text.length,
          type: 'textEntityTypeItalic',
        ),
      );
    }
    if (block.text.isNotEmpty &&
        block.kind == RichMessageBlockKind.preformatted) {
      entities.add(
        MessageTextEntity(
          offset: 0,
          length: block.text.length,
          type: 'textEntityTypePreCode',
          language: block.language,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: _richTextWidgets(
        block.text,
        base,
        link,
        outgoing,
        false,
        entities,
        fontSize,
      ),
    );
  }

  Widget _richListBlock(
    RichMessageBlock block,
    bool outgoing, {
    required String blockPath,
  }) {
    final c = _colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var index = 0; index < block.listItems.length; index++)
          Padding(
            padding: EdgeInsets.only(top: index == 0 ? 0 : 5),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 26,
                  child: block.listItems[index].hasCheckbox
                      ? AppIcon(
                          block.listItems[index].isChecked
                              ? HeroAppIcons.check
                              : HeroAppIcons.square,
                          size: 16,
                          color: outgoing
                              ? _outgoingTextColor
                              : c.textSecondary,
                        )
                      : Text(
                          _richListLabel(block.listItems[index], index),
                          style: TextStyle(
                            fontSize: 15,
                            color: outgoing
                                ? _outgoingTextColor
                                : c.textSecondary,
                          ),
                        ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: _richBlockWidgets(
                      block.listItems[index].blocks,
                      outgoing,
                      blockPath: '$blockPath.item$index',
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _richQuoteContainer(
    RichMessageBlock block,
    bool outgoing, {
    String blockKey = '',
  }) {
    final base = outgoing ? _outgoingTextColor : _incomingTextColor;
    final link = _messageLinkColor(outgoing);
    final quote = _messageColors == null ? base : _messageQuoteColor(outgoing);
    final quoteLink = !outgoing && _messageColors != null ? quote : link;
    final isPullQuote = block.kind == RichMessageBlockKind.pullQuote;
    final body = isPullQuote
        ? _richTextWidgets(block.text, base, quoteLink, outgoing, false, [
            ...block.textEntities,
            if (block.text.isNotEmpty)
              MessageTextEntity(
                offset: 0,
                length: block.text.length,
                type: 'textEntityTypeItalic',
              ),
          ])
        : _richBlockWidgets(
            block.children,
            outgoing,
            textLinkColor: quoteLink,
            blockPath: blockKey,
          );
    final key = 'rich:${message.chatId}:${message.id}:$blockKey';
    // A quote that carries media, a table or a map has no meaningful "three
    // lines": the cap would slice a photo into a sliver. Only a body made of
    // text blocks folds, which is also the only case where the entity quote's
    // behaviour applies.
    bool isTextOnly(RichMessageBlock child) => switch (child.kind) {
      RichMessageBlockKind.paragraph ||
      RichMessageBlockKind.heading ||
      RichMessageBlockKind.preformatted ||
      RichMessageBlockKind.footer ||
      RichMessageBlockKind.thinking ||
      RichMessageBlockKind.math ||
      RichMessageBlockKind.divider ||
      RichMessageBlockKind.anchor => true,
      RichMessageBlockKind.list => child.listItems.every(
        (item) => item.blocks.every(isTextOnly),
      ),
      _ => false,
    };
    final foldable = !isPullQuote && block.children.every(isTextOnly);
    final overflows = foldable && _foldableRichQuotes.contains(key);
    final expanded = !foldable || _expandedQuotes.contains(key);
    final lineHeight = foldable ? _richQuoteLineHeight() : 0.0;
    final content = Container(
      width: double.infinity,
      padding: _richQuotePadding,
      decoration: BoxDecoration(
        color: _messageColors == null
            ? base.withValues(alpha: 0.07)
            : _messageAccentFill(quote),
        border: Border(left: BorderSide(color: quote, width: 3)),
      ),
      child: Column(
        crossAxisAlignment: isPullQuote
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (foldable)
            _QuoteFold(
              maxHeight: _richQuoteFoldLines * lineHeight,
              collapsed: !expanded,
              fadeExtent: lineHeight,
              onOverflowChanged: (overflows) =>
                  _handleRichQuoteOverflow(key, overflows),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: body,
              ),
            )
          else
            ...body,
          if (overflows) ...[
            const SizedBox(height: 4),
            SelectionContainer.disabled(
              child: Text(
                AppStrings.t(
                  expanded
                      ? AppStringKeys.messageBubbleCollapse
                      : AppStringKeys.messageBubbleExpandQuote,
                ),
                style: TextStyle(
                  fontSize: 12,
                  color: quote,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
          if (block.caption.isNotEmpty) ...[
            const SizedBox(height: 5),
            ..._richTextWidgets(
              block.caption,
              base.withValues(alpha: 0.78),
              quoteLink,
              outgoing,
              false,
              block.captionEntities,
              13,
            ),
          ],
        ],
      ),
    );
    if (!foldable) return content;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: overflows ? () => _toggleRichQuoteExpanded(key) : null,
      child: TapCursor(enabled: overflows, child: content),
    );
  }

  Widget _richDetailsBlock(
    RichMessageBlock block,
    bool outgoing, {
    required String blockPath,
  }) {
    final base = outgoing ? _outgoingTextColor : _incomingTextColor;
    final link = _messageLinkColor(outgoing);
    return _RichDetailsBlock(
      initiallyOpen: block.isOpen,
      color: base,
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: _richTextWidgets(
          block.text,
          base,
          link,
          outgoing,
          false,
          block.textEntities,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: _richBlockWidgets(
          block.children,
          outgoing,
          blockPath: '$blockPath.details',
        ),
      ),
    );
  }

  Widget _richMediaBlock(RichMessageBlock block, bool outgoing) {
    return switch (block.kind) {
      RichMessageBlockKind.photo => _richPhotoBlock(block, outgoing),
      RichMessageBlockKind.video ||
      RichMessageBlockKind.animation => _richVideoBlock(block, outgoing),
      RichMessageBlockKind.audio => _richAudioBlock(block, outgoing),
      RichMessageBlockKind.voiceNote => _richVoiceBlock(block, outgoing),
      _ => const SizedBox.shrink(),
    };
  }

  /// A `pageBlockDocument` attachment of a rich message. Rich messages carry
  /// their files inside the block tree instead of as a `messageDocument`
  /// content, so the block renders through the same file card as a standalone
  /// document — same glyph, download ring and [FileDetailView] tap target.
  Widget _richDocumentBlock(RichMessageBlock block, bool outgoing) {
    if (block.document == null) {
      return _richMissingMedia(HeroAppIcons.file, outgoing);
    }
    // The selection layer would otherwise claim the tap; every interactive
    // rich block (media, buttons) opts out of selection the same way.
    return SelectionContainer.disabled(
      child: _fileAlbumCard(<ChatMessage>[_richMediaMessage(block)], outgoing),
    );
  }

  Widget _richPhotoBlock(RichMessageBlock block, bool outgoing) {
    final image = block.image;
    if (image == null) return _richMissingMedia(HeroAppIcons.image, outgoing);
    final maxWidth = _mediaMaxWidth();
    final size = _fitSize(
      width: block.imageWidth,
      height: block.imageHeight,
      maxWidth: maxWidth,
      maxHeight: _richMediaMaxHeight(maxWidth),
      fallback: Size(maxWidth, maxWidth * 0.72),
    );
    Widget media = GestureDetector(
      onTap: () => widget.bubble.onOpenImage?.call(_richMediaMessage(block)),
      child: TapCursor(
        child: SizedBox(
          width: size.width,
          height: size.height,
          child: TDImage(
            photo: image,
            cacheWidth: _cachePx(size.width),
            cacheHeight: _cachePx(size.height),
            showProgress: true,
          ),
        ),
      ),
    );
    if (block.hasSpoiler) {
      media = MediaSpoiler(
        identity: (
          TdClient.shared.activeSlot,
          message.chatId,
          message.id,
          image.id,
        ),
        enabled: true,
        miniThumbnail: image.miniThumb,
        width: size.width,
        height: size.height,
        borderRadius: BorderRadius.circular(AppRadius.control),
        child: media,
      );
    }
    return _richMediaWithCaption(media, block, outgoing);
  }

  Widget _richVideoBlock(RichMessageBlock block, bool outgoing) {
    final maxWidth = _mediaMaxWidth();
    final size = _fitSize(
      width: block.imageWidth,
      height: block.imageHeight,
      maxWidth: maxWidth,
      maxHeight: _richMediaMaxHeight(maxWidth),
      fallback: Size(maxWidth, maxWidth * 0.62),
    );
    Widget media = GestureDetector(
      onTap: block.video == null
          ? null
          : () => widget.bubble.onPlayVideo?.call(_richMediaMessage(block)),
      child: TapCursor(
        enabled: block.video != null,
        child: SizedBox(
          width: size.width,
          height: size.height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.control),
                child: block.image == null
                    ? ColoredBox(color: _colors.insetFill)
                    : TDImage(
                        photo: block.image,
                        cacheWidth: _cachePx(size.width),
                        cacheHeight: _cachePx(size.height),
                        showProgress: true,
                      ),
              ),
              const Center(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Color(0x99000000),
                    shape: BoxShape.circle,
                  ),
                  child: Padding(
                    padding: EdgeInsets.all(11),
                    child: AppIcon(
                      HeroAppIcons.play,
                      size: 22,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (block.hasSpoiler) {
      media = MediaSpoiler(
        identity: (
          TdClient.shared.activeSlot,
          message.chatId,
          message.id,
          block.video?.id,
        ),
        enabled: true,
        miniThumbnail: block.image?.miniThumb,
        width: size.width,
        height: size.height,
        borderRadius: BorderRadius.circular(AppRadius.control),
        child: media,
      );
    }
    return _richMediaWithCaption(media, block, outgoing);
  }

  Widget _richAudioBlock(RichMessageBlock block, bool outgoing) {
    final music = block.music;
    if (music == null) return _richMissingMedia(HeroAppIcons.music, outgoing);
    final synthetic = _richMediaMessage(block);
    final player = MusicPlayerController.shared;
    final canPlay = music.file != null && widget.bubble.onPlayMusic != null;
    return _richMediaWithCaption(
      GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: canPlay ? () => widget.bubble.onPlayMusic!(synthetic) : null,
        child: TapCursor(
          enabled: canPlay,
          child: Container(
            width: math.min(_mediaMaxWidth(), 300),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: _colors.card,
              borderRadius: BorderRadius.circular(AppRadius.control),
              border: Border.all(color: _colors.divider, width: 0.5),
            ),
            child: Row(
              children: [
                // Only the glyph depends on the player, and the player is a
                // global that notifies ~17 times a second while anything plays.
                AnimatedBuilder(
                  animation: player,
                  builder: (context, _) => AppIcon(
                    player.isActive(music.file) && player.isPlaying
                        ? HeroAppIcons.pause
                        : HeroAppIcons.play,
                    size: 22,
                    color: outgoing ? _outgoingTextColor : AppTheme.brand,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        music.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w500,
                          color: _colors.textPrimary,
                        ),
                      ),
                      if ((music.performer ?? '').trim().isNotEmpty)
                        Text(
                          music.performer!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: _colors.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      block,
      outgoing,
    );
  }

  Widget _richVoiceBlock(RichMessageBlock block, bool outgoing) {
    final voice = block.voice;
    if (voice == null) {
      return _richMissingMedia(HeroAppIcons.microphone, outgoing);
    }
    return _richMediaWithCaption(
      AnimatedBuilder(
        animation: _voice,
        builder: (context, _) {
          final active = _voice.isActive(voice.file);
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _voice.toggleVoice(voice.file),
            child: TapCursor(
              child: Container(
                width: math.min(_mediaMaxWidth(), 250),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: _colors.card,
                  borderRadius: BorderRadius.circular(AppRadius.control),
                  border: Border.all(color: _colors.divider, width: 0.5),
                ),
                child: Row(
                  children: [
                    AppIcon(
                      active && _voice.isPlaying
                          ? HeroAppIcons.pause
                          : HeroAppIcons.play,
                      size: 22,
                      color: outgoing ? _outgoingTextColor : AppTheme.brand,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: AppProgressBar(
                        value: active && _voice.total.inMilliseconds > 0
                            ? (_voice.position.inMilliseconds /
                                      _voice.total.inMilliseconds)
                                  .clamp(0, 1)
                                  .toDouble()
                            : 0,
                        color: outgoing ? _outgoingTextColor : AppTheme.brand,
                        trackColor: _colors.divider,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      formatMediaDuration(voice.duration),
                      style: TextStyle(
                        fontSize: 12,
                        color: _colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
      block,
      outgoing,
    );
  }

  Widget _richCollageBlock(RichMessageBlock block, bool outgoing) {
    final media = block.children
        .where((child) => _isRichMediaKind(child.kind))
        .toList();
    if (media.isEmpty) return _richMissingMedia(HeroAppIcons.images, outgoing);
    final photoGallery = _richPhotoGallery(media);
    final width = _mediaMaxWidth();
    final cellWidth = media.length == 1 ? width : (width - 4) / 2;
    final collage = Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final (index, child) in media.indexed)
          SizedBox(
            width: cellWidth,
            height: media.length == 1 ? width * 0.7 : cellWidth,
            child: _richMediaThumbnail(
              child,
              outgoing,
              photoGalleryItems: photoGallery.items,
              photoGalleryIndex: photoGallery.indexes[index],
            ),
          ),
      ],
    );
    return _richMediaWithCaption(collage, block, outgoing);
  }

  Widget _richSlideshowBlock(RichMessageBlock block, bool outgoing) {
    final media = block.children
        .where((child) => _isRichMediaKind(child.kind))
        .toList();
    if (media.isEmpty) {
      return _richMissingMedia(HeroAppIcons.tableColumns, outgoing);
    }
    final photoGallery = _richPhotoGallery(media);
    final width = _mediaMaxWidth();
    final slideshow = SizedBox(
      width: width,
      child: MediaPager(
        height: width * 0.68,
        activeDot: outgoing ? _outgoingTextColor : null,
        idleDot: outgoing ? _outgoingTextColor.withValues(alpha: 0.5) : null,
        itemCount: media.length,
        itemBuilder: (_, index) => Padding(
          padding: EdgeInsets.only(right: index == media.length - 1 ? 0 : 4),
          child: _richMediaThumbnail(
            media[index],
            outgoing,
            photoGalleryItems: photoGallery.items,
            photoGalleryIndex: photoGallery.indexes[index],
          ),
        ),
      ),
    );
    return _richMediaWithCaption(slideshow, block, outgoing);
  }

  Widget _richMediaThumbnail(
    RichMessageBlock block,
    bool outgoing, {
    List<TdFileRef> photoGalleryItems = const [],
    int? photoGalleryIndex,
  }) {
    final child = _richMediaThumbnailContent(
      block,
      outgoing,
      photoGalleryItems: photoGalleryItems,
      photoGalleryIndex: photoGalleryIndex,
    );
    if (!block.hasSpoiler) return child;
    return MediaSpoiler(
      identity: (
        TdClient.shared.activeSlot,
        message.chatId,
        message.id,
        block.image?.id,
        block.video?.id,
      ),
      enabled: true,
      miniThumbnail: block.image?.miniThumb,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: child,
    );
  }

  Widget _richMediaThumbnailContent(
    RichMessageBlock block,
    bool outgoing, {
    List<TdFileRef> photoGalleryItems = const [],
    int? photoGalleryIndex,
  }) {
    if (block.kind == RichMessageBlockKind.photo && block.image != null) {
      return Semantics(
        label: AppStrings.t(AppStringKeys.historyKindPhoto),
        image: true,
        child: GestureDetector(
          onTap: () {
            final openGallery = widget.bubble.onOpenImageGallery;
            if (block.hasSpoiler && openGallery != null) {
              openGallery(items: [block.image!], startIndex: 0);
              return;
            }
            if (openGallery != null &&
                photoGalleryIndex != null &&
                photoGalleryItems.isNotEmpty) {
              openGallery(
                items: photoGalleryItems,
                startIndex: photoGalleryIndex,
              );
              return;
            }
            widget.bubble.onOpenImage?.call(_richMediaMessage(block));
          },
          child: TapCursor(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.md),
              child: TDImage(photo: block.image),
            ),
          ),
        ),
      );
    }
    if ((block.kind == RichMessageBlockKind.video ||
            block.kind == RichMessageBlockKind.animation) &&
        block.image != null) {
      return GestureDetector(
        onTap: () => widget.bubble.onPlayVideo?.call(_richMediaMessage(block)),
        child: TapCursor(
          child: Stack(
            fit: StackFit.expand,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.md),
                child: TDImage(photo: block.image),
              ),
              const Center(
                child: AppIcon(
                  HeroAppIcons.play,
                  size: 25,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
      );
    }
    return Center(child: _richMediaBlock(block, outgoing));
  }

  Widget _richMediaWithCaption(
    Widget media,
    RichMessageBlock block,
    bool outgoing,
  ) {
    if (block.caption.trim().isEmpty) {
      return SelectionContainer.disabled(child: media);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        SelectionContainer.disabled(child: media),
        const SizedBox(height: 5),
        ..._richTextWidgets(
          block.caption,
          outgoing ? _outgoingTextColor : _incomingTextColor,
          _messageLinkColor(outgoing),
          outgoing,
          false,
          block.captionEntities,
          13,
        ),
      ],
    );
  }

  Widget _richMissingMedia(AppIconData icon, bool outgoing) {
    return Container(
      width: math.min(_mediaMaxWidth(), 250),
      height: 72,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: _colors.insetFill,
        borderRadius: BorderRadius.circular(AppRadius.control),
      ),
      child: AppIcon(
        icon,
        size: 24,
        color: outgoing ? _outgoingTextColor : _colors.textSecondary,
      ),
    );
  }

  Widget _richMathBlock(String expression, bool outgoing) {
    final c = _colors;
    final base = outgoing ? _outgoingTextColor : _incomingTextColor;
    final fill = outgoing
        ? _outgoingTextColor.withValues(alpha: 0.14)
        : c.insetFill.withValues(alpha: 0.72);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(
          color: outgoing
              ? _outgoingTextColor.withValues(alpha: 0.14)
              : c.divider.withValues(alpha: 0.8),
        ),
      ),
      child: ExcludeFromBackSwipe(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: _LatexView(
            expression: expression,
            style: TextStyle(fontSize: 15, color: base),
            display: true,
          ),
        ),
      ),
    );
  }

  Widget _richMapBlock(RichMessageBlock block, bool outgoing) {
    final location = block.mapLocation!;
    final c = _colors;
    final base = outgoing ? _outgoingTextColor : _incomingTextColor;
    final link = _messageLinkColor(outgoing);
    final sourceWidth = math.max(block.mapWidth, 1);
    final sourceHeight = math.max(block.mapHeight, 1);
    final previewHeight = (220 * sourceHeight / sourceWidth).clamp(100, 220);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => LocationDetailView(location: location),
        ),
      ),
      child: TapCursor(
        child: Container(
          key: const ValueKey('rich-message-map'),
          width: double.infinity,
          decoration: BoxDecoration(
            color: outgoing
                ? _outgoingTextColor.withValues(alpha: 0.08)
                : c.card.withValues(alpha: 0.9),
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(
              color: outgoing
                  ? _outgoingTextColor.withValues(alpha: 0.18)
                  : c.divider,
              width: 0.5,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              SelectionContainer.disabled(
                child: _MapThumbnail(
                  latitude: location.latitude,
                  longitude: location.longitude,
                  zoom: block.mapZoom,
                  height: previewHeight.toDouble(),
                ),
              ),
              if (block.caption.isNotEmpty)
                Padding(
                  key: const ValueKey('rich-message-map-caption'),
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 9),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: _richTextWidgets(
                      block.caption,
                      base,
                      link,
                      outgoing,
                      false,
                      block.captionEntities,
                      13.5,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _richTableBlock(RichMessageBlock block, bool outgoing) {
    final c = _colors;
    final base = outgoing ? _outgoingTextColor : _incomingTextColor;
    final secondary = outgoing
        ? _outgoingTextColor.withValues(alpha: _onBubbleSecondary)
        : c.textSecondary;
    final link = _messageLinkColor(outgoing);
    final border = outgoing
        ? _outgoingTextColor.withValues(alpha: 0.22)
        : c.divider.withValues(alpha: 0.9);
    final headerFill = outgoing
        ? _outgoingTextColor.withValues(alpha: 0.16)
        : c.insetFill.withValues(alpha: 0.9);
    final cellFill = outgoing
        ? _outgoingTextColor.withValues(alpha: 0.07)
        : c.card.withValues(alpha: 0.88);
    final stripedFill = outgoing
        ? _outgoingTextColor.withValues(alpha: 0.11)
        : c.insetFill.withValues(alpha: 0.72);
    final maxColumns = block.tableRows.fold<int>(
      0,
      (max, row) => row.length > max ? row.length : max,
    );
    if (maxColumns == 0) return const SizedBox.shrink();
    final rows = <TableRow>[];
    for (var rowIndex = 0; rowIndex < block.tableRows.length; rowIndex++) {
      final row = block.tableRows[rowIndex];
      rows.add(
        TableRow(
          children: [
            for (var column = 0; column < maxColumns; column++)
              _richTableCell(
                column < row.length ? row[column] : null,
                isFallbackHeader: rowIndex == 0,
                base: base,
                link: link,
                secondary: secondary,
                fill:
                    column < row.length &&
                        (row[column].isHeader || rowIndex == 0)
                    ? headerFill
                    : block.isStriped && rowIndex.isOdd
                    ? stripedFill
                    : cellFill,
              ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (block.caption.isNotEmpty) ...[
          ..._richTextWidgets(
            block.caption,
            base,
            link,
            outgoing,
            false,
            block.captionEntities,
          ),
          const SizedBox(height: 6),
        ],
        ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: ExcludeFromBackSwipe(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Table(
                defaultColumnWidth: const IntrinsicColumnWidth(),
                border: block.isBordered
                    ? TableBorder.all(color: border, width: 0.8)
                    : null,
                children: rows,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _richTableCell(
    RichMessageTableCell? cell, {
    required bool isFallbackHeader,
    required Color base,
    required Color link,
    required Color secondary,
    required Color fill,
  }) {
    final isHeader = cell?.isHeader ?? isFallbackHeader;
    final text = cell?.text ?? '';
    final horizontal = switch (cell?.horizontalAlignment) {
      'center' => 0.0,
      'right' => 1.0,
      _ => -1.0,
    };
    final vertical = switch (cell?.verticalAlignment) {
      'middle' => 0.0,
      'bottom' => 1.0,
      _ => -1.0,
    };
    return TableCell(
      verticalAlignment: TableCellVerticalAlignment.intrinsicHeight,
      child: Container(
        constraints: const BoxConstraints(
          minWidth: 72,
          maxWidth: 180,
          minHeight: 38,
        ),
        color: fill,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        alignment: Alignment(horizontal, vertical),
        child: text.isEmpty
            ? Text('', style: TextStyle(fontSize: 13, color: secondary))
            : Column(
                crossAxisAlignment: switch (cell?.horizontalAlignment) {
                  'center' => CrossAxisAlignment.center,
                  'right' => CrossAxisAlignment.end,
                  _ => CrossAxisAlignment.start,
                },
                mainAxisSize: MainAxisSize.min,
                children: _richTextWidgets(
                  text,
                  base,
                  link,
                  false,
                  false,
                  cell?.entities ?? const [],
                  isHeader ? 13.5 : 13,
                ),
              ),
      ),
    );
  }

  bool get _showsAiSummary =>
      message.aiSummaryLoading ||
      (message.aiSummaryText?.trim().isNotEmpty ?? false);

  Widget _aiSummaryBlock(bool outgoing, {double? width}) {
    final c = _colors;
    final base = outgoing ? _outgoingTextColor : _incomingTextColor;
    final secondary = outgoing
        ? _outgoingTextColor.withValues(alpha: _onBubbleSecondary)
        : c.textSecondary;
    final link = _messageLinkColor(outgoing);
    return Container(
      key: const ValueKey('messageAiSummaryBlock'),
      width: width ?? _bubbleMaxWidth(),
      decoration: BoxDecoration(
        color: outgoing
            ? _outgoingTextColor.withValues(alpha: 0.10)
            : AppTheme.brand.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border(left: BorderSide(color: AppTheme.brand, width: 2.5)),
      ),
      padding: const EdgeInsets.fromLTRB(10, 7, 10, 8),
      child: message.aiSummaryLoading
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppActivityIndicator(size: 13, color: secondary),
                const SizedBox(width: 8),
                Text(
                  AppStrings.t(
                    AppStringKeys.messageBubbleSummarizingPrivatelyWithTelegram,
                  ),
                  style: TextStyle(fontSize: 13, color: secondary),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AppIcon(
                      HeroAppIcons.wandMagicSparkles,
                      size: 14,
                      color: secondary,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      AppStrings.t(AppStringKeys.messageBubbleAISummary),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: secondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                ..._richTextWidgets(
                  message.aiSummaryText ?? '',
                  base,
                  link,
                  outgoing,
                  false,
                  message.aiSummaryEntities,
                ),
              ],
            ),
    );
  }

  Widget _translationBlock(
    bool outgoing, {
    double? width,
    ChatMessage? source,
  }) {
    source ??= message;
    final c = _colors;
    final base = outgoing ? _outgoingTextColor : _incomingTextColor;
    final secondary = outgoing
        ? _outgoingTextColor.withValues(alpha: _onBubbleSecondary)
        : c.textSecondary;
    final link = _messageLinkColor(outgoing);
    if (source.isTranslating) {
      return SelectionContainer.disabled(
        child: Container(
          key: const ValueKey('messageTranslationBlock'),
          width: width ?? _bubbleMaxWidth(),
          decoration: BoxDecoration(
            color: outgoing
                ? _outgoingTextColor.withValues(alpha: 0.10)
                : c.insetFill.withValues(alpha: 0.80),
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border(left: BorderSide(color: secondary, width: 2.5)),
          ),
          padding: const EdgeInsets.fromLTRB(10, 7, 10, 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppActivityIndicator(size: 13, color: secondary),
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
    if (widget.bubble.translationDisplayStyle == TranslationDisplayStyle.both) {
      final divider = outgoing
          ? _outgoingTextColor.withValues(alpha: 0.22)
          : c.divider;
      return Container(
        key: const ValueKey('messageTranslationBlock'),
        width: width ?? _bubbleMaxWidth(),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: divider, width: 0.5)),
        ),
        padding: const EdgeInsets.only(top: 7),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: _richTextWidgets(
            source.translationText ?? '',
            base,
            link,
            outgoing,
            false,
            source.translationEntities,
          ),
        ),
      );
    }
    return Container(
      key: const ValueKey('messageTranslationBlock'),
      width: width ?? _bubbleMaxWidth(),
      decoration: BoxDecoration(
        color: outgoing
            ? _outgoingTextColor.withValues(alpha: 0.10)
            : c.insetFill.withValues(alpha: 0.80),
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
                fontWeight: FontWeight.w500,
                color: secondary,
              ),
            ),
          ),
          const SizedBox(height: 4),
          ..._richTextWidgets(
            source.translationText ?? '',
            base,
            link,
            outgoing,
            false,
            source.translationEntities,
          ),
        ],
      ),
    );
  }

  Widget _linkPreviewCard(
    MessageLinkPreview preview,
    bool outgoing, {
    required double maxWidth,
  }) {
    final c = _colors;
    final base = outgoing ? _outgoingTextColor : _incomingTextColor;
    final secondary = outgoing
        ? _outgoingTextColor.withValues(alpha: _onBubbleSecondary)
        : c.textSecondary;
    final link = _messageLinkColor(outgoing);
    final previewLine = _messagePreviewLineColor(outgoing);
    const accentWidth = 3.0;
    final media = _linkPreviewMedia(
      preview,
      math.max(1.0, maxWidth - accentWidth),
    );
    Widget mobileSelectionDisabled(Widget child) =>
        widget.bubble.mobileTextSelectionAreaKey == null
        ? child
        : SelectionContainer.disabled(child: child);
    final textChildren = <Widget>[
      if (preview.siteName.isNotEmpty)
        mobileSelectionDisabled(
          Text(
            preview.siteName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: _messageSiteNameColor(outgoing),
            ),
          ),
        ),
      if (preview.title.isNotEmpty)
        mobileSelectionDisabled(
          Text(
            preview.title,
            style: TextStyle(
              fontSize: 15,
              height: 1.2,
              fontWeight: FontWeight.w500,
              color: base,
            ),
          ),
        ),
      if (preview.description.isNotEmpty)
        ..._richTextWidgets(
          preview.description,
          base,
          link,
          outgoing,
          false,
          preview.descriptionEntities,
          15,
          true,
          messageLinkPreviewDescriptionMaxLines,
        ),
      if (preview.displayUrl.isNotEmpty)
        mobileSelectionDisabled(
          Text(
            preview.displayUrl,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: secondary),
          ),
        ),
    ];

    final translucentBackground = _messageColors == null
        ? outgoing
              ? _outgoingTextColor.withValues(alpha: 0.10)
              : c.insetFill.withValues(alpha: 0.85)
        : _messageAccentFill(previewLine);
    // Decorative bubbles may contain ornaments across their stretchable
    // center. Precomposing the preview fill keeps those pixels from showing
    // through the card while retaining the same tint.
    final cardBackground = _usesDecorativeBubbleBackground
        ? Color.alphaBlend(
            translucentBackground,
            outgoing ? _outgoingBubbleColor : _incomingBubbleColor,
          )
        : translucentBackground;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: preview.url.isEmpty
          ? null
          : () {
              if (preview.hasInstantView ||
                  LinkPreviewFixer.isTwitterUrl(preview.url)) {
                unawaited(
                  openInstantViewPage(context, preview.url, waitForPage: false),
                );
                return;
              }
              unawaited(openLink(context, preview.url));
            },
      child: TapCursor(
        enabled: preview.url.isNotEmpty,
        child: Container(
          key: ValueKey('messageLinkPreviewCard-${message.id}'),
          width: maxWidth,
          decoration: BoxDecoration(
            color: cardBackground,
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border(
              left: BorderSide(color: previewLine, width: accentWidth),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (media != null && preview.showMediaAboveDescription)
                mobileSelectionDisabled(media),
              if (textChildren.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < textChildren.length; i++) ...[
                        if (i > 0) const SizedBox(height: 4),
                        textChildren[i],
                      ],
                    ],
                  ),
                ),
              if (media != null && !preview.showMediaAboveDescription)
                mobileSelectionDisabled(media),
              if (preview.hasInstantView)
                Container(
                  key: ValueKey('messageInstantViewBadge-${message.id}'),
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  decoration: BoxDecoration(
                    color: link.withValues(alpha: 0.10),
                    border: Border(
                      top: BorderSide(
                        color: previewLine.withValues(alpha: 0.18),
                        width: 0.67,
                      ),
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      AppIcon(HeroAppIcons.flash, size: 13, color: link),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          AppStrings.t(AppStringKeys.instantViewTitle),
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: link,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // MARK: - Music

  Widget _musicCard(MessageMusic music, bool outgoing) {
    final c = _colors;
    final maxWidth = math.min(MediaQuery.sizeOf(context).width * 0.70, 300.0);
    final caption = _caption();
    final performer = (music.performer ?? '').trim();
    final player = MusicPlayerController.shared;
    final canPlay = music.file != null && widget.bubble.onPlayMusic != null;
    final toggle = canPlay ? () => widget.bubble.onPlayMusic!(message) : null;
    // The player notifies ~17 times a second while any track plays, and it is a
    // global singleton — so the card chrome, title and performer stay outside
    // the builders. Only the cover art and the progress row read the position.
    final card = Container(
      width: maxWidth,
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: _messageBorderRadius(10),
        border: Border.all(color: c.divider, width: 0.5),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 13, 14, 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        music.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 18,
                          height: 1.25,
                          fontWeight: FontWeight.w500,
                          color: c.textPrimary,
                        ),
                      ),
                      if (performer.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Text(
                          performer,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 16,
                            height: 1.25,
                            color: c.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                AnimatedBuilder(
                  animation: player,
                  builder: (context, _) {
                    final active = player.isActive(music.file);
                    return _musicCover(
                      music.cover,
                      loading: active && player.isLoading,
                      playing: active && player.isPlaying,
                      onTap: toggle,
                      pressed: _musicPressed,
                      onTapDown: canPlay
                          ? () => setState(() => _musicPressed = true)
                          : null,
                      onTapEnd: canPlay
                          ? () => setState(() => _musicPressed = false)
                          : null,
                    );
                  },
                ),
              ],
            ),
          ),
          Divider(height: 1, thickness: 0.5, color: c.divider),
          AnimatedBuilder(
            animation: player,
            builder: (context, _) {
              if (!player.isActive(music.file)) return _musicProviderBar();
              final total = player.total.inMilliseconds > 0
                  ? player.total
                  : Duration(seconds: music.duration);
              final position = player.position;
              final totalMs = math.max(1, total.inMilliseconds);
              final value = (position.inMilliseconds / totalMs).clamp(0.0, 1.0);
              return _musicProgressBar(
                value: value.toDouble(),
                position: position,
                total: total,
                canPlay: canPlay,
                onChanged: player.seekFraction,
                onChangeEnd: player.seekFraction,
              );
            },
          ),
        ],
      ),
    );
    return _attachmentWithCaption(card, outgoing, caption: caption);
  }

  Widget _attachmentWithCaption(
    Widget attachment,
    bool outgoing, {
    String? caption,
  }) {
    caption ??= _caption();
    if (caption == null) return attachment;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: outgoing
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        attachment,
        const SizedBox(height: 4),
        _textBubble(caption, outgoing),
      ],
    );
  }

  Widget _musicProviderBar() {
    final c = _colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 7, 14, 8),
      child: Row(
        children: [
          Container(
            width: 18,
            height: 18,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppTheme.tagRed,
              borderRadius: BorderRadius.circular(4),
            ),
            child: const AppIcon(
              HeroAppIcons.music,
              color: Colors.white,
              size: 14,
            ),
          ),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              AppStringKeys.netemoMusicLabel.l10n(context),
              style: TextStyle(fontSize: 14, color: c.textSecondary),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _musicProgressBar({
    required double value,
    required Duration position,
    required Duration total,
    required bool canPlay,
    required ValueChanged<double> onChanged,
    required ValueChanged<double> onChangeEnd,
  }) {
    final c = _colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 14, 0),
      child: Row(
        children: [
          Expanded(
            child: AppValueScrubber(
              value: value,
              min: 0,
              max: 1,
              compact: true,
              trackColor: c.divider,
              semanticLabel: AppStrings.t(AppStringKeys.composerAudio),
              semanticValueFormatter: (value) =>
                  formatMediaDuration((total.inSeconds * value).round()),
              onChanged: canPlay ? onChanged : null,
              onChangeEnd: canPlay ? onChangeEnd : null,
            ),
          ),
          const SizedBox(width: 4),
          SizedBox(
            width: 70,
            child: Text(
              '${formatMediaDuration(position.inSeconds)}/'
              '${total.inSeconds > 0 ? formatMediaDuration(total.inSeconds) : '--:--'}',
              textAlign: TextAlign.right,
              style: TextStyle(fontSize: 11, color: c.textSecondary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _musicCover(
    TdFileRef? cover, {
    required bool loading,
    required bool playing,
    required bool pressed,
    VoidCallback? onTap,
    VoidCallback? onTapDown,
    VoidCallback? onTapEnd,
  }) {
    const size = 58.0;
    final art = cover != null
        ? TDImage(
            photo: cover,
            cacheWidth: _cachePx(size),
            cacheHeight: _cachePx(size),
          )
        : // The play button sits in the middle; a note under it showed through.
          ColoredBox(color: AppTheme.brand.withValues(alpha: 0.12));
    return Semantics(
      label: AppStrings.t(AppStringKeys.musicPlayerPlay),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onTapDown: (_) => onTapDown?.call(),
        onTapCancel: onTapEnd,
        onTapUp: (_) => onTapEnd?.call(),
        child: TapCursor(
          enabled: onTap != null,
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.control),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: [
                art,
                AnimatedContainer(
                  duration: const Duration(milliseconds: 90),
                  color: Colors.black.withValues(alpha: pressed ? 0.34 : 0.18),
                ),
                Center(
                  child: Container(
                    width: 32,
                    height: 32,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.42),
                      shape: BoxShape.circle,
                    ),
                    child: loading
                        ? const AppActivityIndicator(
                            size: 15,
                            color: Colors.white,
                          )
                        : AppIcon(
                            playing ? HeroAppIcons.pause : HeroAppIcons.play,
                            color: Colors.white,
                            size: 17,
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // MARK: - Call log bubble (custom: icon + status, tap to redial)

  /// A messageCall rendered like the reference app's call-log bubble: a phone/video glyph plus
  /// the call's outcome (通话时长 MM:SS when it connected, otherwise 已取消 /
  /// 未接听 / 已拒绝). Tapping the bubble places the same kind of call again
  /// (点击重拨). The glyph sits toward the bubble's outer edge like profile.
  Widget _callBubble(bool outgoing) {
    final isVideo = message.callIsVideo;
    final connected = message.callDuration > 0;
    final baseColor = outgoing ? _outgoingTextColor : _incomingTextColor;

    String label;
    bool missed = false;
    if (connected) {
      label = AppStrings.t(AppStringKeys.messageBubbleCallDuration, {
        'value1': formatCallDuration(message.callDuration),
      });
    } else {
      switch (message.callDiscardReason) {
        case 'callDiscardReasonDeclined':
          label = AppStrings.t(
            outgoing
                ? AppStringKeys.messageBubbleCallDeclinedByOther
                : AppStringKeys.messageBubbleCallDeclined,
          );
          missed = !outgoing;
        case 'callDiscardReasonMissed':
          label = AppStrings.t(
            outgoing
                ? AppStringKeys.messageBubbleCallNoAnswer
                : AppStringKeys.messageBubbleCallMissed,
          );
          missed = !outgoing;
        default: // HungUp / Empty / Disconnected with no duration
          label = AppStrings.t(AppStringKeys.messageBubbleCallCanceled);
      }
    }
    final accent = missed ? AppTheme.tagRed : baseColor;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.bubble.onRedial == null
          ? null
          : () => widget.bubble.onRedial!(isVideo),
      child: TapCursor(
        enabled: widget.bubble.onRedial != null,
        child: _bubbleBackground(
          outgoing: outgoing,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          borderRadius: _messageBorderRadius(6),
          // Call glyph always on the left of the status, both directions.
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(
                isVideo ? HeroAppIcons.video : HeroAppIcons.phone,
                size: 18,
                color: accent,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(fontSize: 15, color: accent),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The "forwarded from" line above the bubble content. Tap-through to the
  /// original message when the ids resolve; always in-bubble, never on the
  /// outside band.
  Widget _forwardHeader(bool outgoing) {
    final textColor = _messageForwardedNameColor(outgoing);
    final accent = _usesDecorativeBubbleBackground
        ? textColor
        : _messageColors == null && !outgoing
        ? AppTheme.brand
        : textColor;
    final canOpenOriginal =
        widget.bubble.onOpenForwarded != null &&
        message.forwardFromChatId != null &&
        message.forwardFromMessageId != null &&
        message.forwardFromMessageId! > 0;
    return GestureDetector(
      key: ValueKey('messageForwardHeader-${message.id}'),
      behavior: HitTestBehavior.opaque,
      onTap: canOpenOriginal
          ? () => widget.bubble.onOpenForwarded!.call(message)
          : null,
      child: TapCursor(
        enabled: canOpenOriginal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(
              HeroAppIcons.forward,
              size: 11,
              color: accent.withValues(alpha: 0.9),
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
                  fontSize: AppTextSize.chatSecondary(
                    AppTextSize.messageBody(),
                  ),
                  fontWeight: FontWeight.w500,
                  color: textColor,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Inline-bot attribution shown above inline-sent content: `via @bot`.
  Widget _viaBotHeader(bool outgoing) {
    final textColor = _messageForwardedNameColor(outgoing);
    return GestureDetector(
      key: ValueKey('messageViaBotHeader-${message.id}'),
      behavior: HitTestBehavior.opaque,
      onTap: widget.bubble.onTapViaBot != null
          ? () => widget.bubble.onTapViaBot!.call(message)
          : null,
      child: TapCursor(
        enabled: widget.bubble.onTapViaBot != null,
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
                  fontSize: AppTextSize.chatSecondary(
                    AppTextSize.messageBody(),
                  ),
                  fontWeight: FontWeight.w500,
                  color: textColor,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The floor width of a background-less message's reply marker. The marker is
  /// a thin rule + author + one-line preview; below this it stops being legible.
  static const double _stickerReplyMinWidth = 150;

  /// A background-less message (sticker, round video) that answers another
  /// message carries its reply marker ABOVE the content, where the reference client
  /// draws the sticker reply over the empty bubble. A sticker is not a card,
  /// so it does not get the filled quote block: the reference client paints the sticker
  /// reply as a thin accent line with the author and a one-line preview in the
  /// wallpaper's reply ink. The marker keeps a readable floor width and never
  /// grows past the bubble lane.
  Widget _withReplyAboveContent(
    Widget content,
    bool outgoing,
    double contentWidth,
  ) {
    if (message.replyPreviewText == null) return content;
    // A 120dp sticker would make a 120dp quote unreadable, so the marker keeps
    // a readable floor instead of hugging the artwork. The band under the
    // sticker is therefore told the artwork's own width (see
    // [_canvasBandWidth]): the outside clock still closes on the PICTURE's
    // right edge, not on the marker's.
    final width = math.min(
      _bubbleMaxWidth(),
      math.max(contentWidth, _stickerReplyMinWidth),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: outgoing
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        SizedBox(width: width, child: _stickerReplyMarker(outgoing)),
        const SizedBox(height: 6),
        content,
      ],
    );
  }

  /// The reference client's reply line for a background-less sticker: a faint rounded
  /// wash in the quoted author's colour, a 3px rule, the author and the quoted
  /// line, with the author's reply-header emoji scattered behind them. Tapping
  /// still opens the original message.
  Widget _stickerReplyMarker(bool outgoing) {
    // A sticker has no bubble to carry the reply, so the marker draws its own
    // opaque plate and uses the reference client's sticker-specific ink
    // instead of the quoted author's accent: accent text over an arbitrary
    // sticker picture disappears. Light surfaces use the link blue/grey,
    // dark surfaces white, exactly like the reference client's
    // `chat_stickerReply{Line,NameText,MessageText}`.
    final plate = servicePlateBackground(context.colors);
    final line = _brightness == Brightness.dark
        ? Colors.white
        : context.colors.linkBlue;
    final faded = _brightness == Brightness.dark
        ? Colors.white.withValues(alpha: 0.82)
        : context.colors.textSecondary;
    final sender = message.replyToSender ?? '';
    final targetId = message.replyToMessageId;
    final bubble = widget.bubble;
    final canOpen =
        bubble.onOpenReply != null || bubble.onOpenReplyInChat != null;
    final openOriginal = targetId == null || !canOpen
        ? null
        : () {
            final originChatId = message.replyToChatId;
            final currentChatId = message.chatId;
            if (originChatId != null &&
                currentChatId != null &&
                originChatId != currentChatId &&
                bubble.onOpenReplyInChat != null) {
              bubble.onOpenReplyInChat!(
                originChatId,
                targetId,
                message.replyToSender,
              );
              return;
            }
            bubble.onOpenReply?.call(targetId, message.id);
          };
    final preview = (message.replyPreviewText ?? '').trim();
    final emojiId = _replySenderBackgroundEmojiId;
    return GestureDetector(
      key: const ValueKey('messageReplyOpenOriginal'),
      behavior: HitTestBehavior.opaque,
      onTap: openOriginal,
      child: TapCursor(
        enabled: openOriginal != null,
        child: Container(
          key: const ValueKey('messageReplyQuote'),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: plate,
            borderRadius: BorderRadius.circular(6),
            border: Border(left: BorderSide(color: line, width: 3)),
          ),
          child: Stack(
            children: [
              if (emojiId != 0)
                Positioned.fill(
                  child: IgnorePointer(
                    child: _ReplyEmojiWatermark(
                      key: const ValueKey('messageReplySenderEmojiStatus'),
                      id: emojiId,
                      color: line,
                      hasQuote: message.replyToQuote != null,
                    ),
                  ),
                ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  message.replyToImage != null ? 8 : 10,
                  5,
                  10,
                  5,
                ),
                child: IgnorePointer(
                  child: Row(
                    children: [
                      if (message.replyToImage != null) ...[
                        SizedBox(
                          key: const ValueKey('messageReplyStickerThumb'),
                          width: 34,
                          height: 34,
                          child: TDImage(
                            photo:
                                message.replyToImage?.thumbnail ??
                                message.replyToImage,
                            cornerRadius: 4,
                            cacheWidth: _cachePx(34),
                            cacheHeight: _cachePx(34),
                          ),
                        ),
                        const SizedBox(width: 5),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text.rich(
                              TextSpan(
                                children: [
                                  if (sender.isNotEmpty)
                                    TextSpan(
                                      text: sender,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                ],
                              ),
                              key: const ValueKey('messageReplyStickerAuthor'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                height: 1.3,
                                color: line,
                              ),
                            ),
                            if (preview.isNotEmpty)
                              Text(
                                preview,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: AppTextSize.callout,
                                  height: 1.3,
                                  color: faded,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 引用 quote block shown above a reply's text.
  ///
  /// The reference client's reply line, not a second bubble: a faint wash in the quoted
  /// author's peer colour, a 3px rule, the author in that colour with their
  /// reply-header emoji scattered behind the panel, then the quoted body one
  /// step below the message's size. The colour applies in both directions (see
  /// [_replyAccentColor]); the settings switch turns the author styling off and
  /// leaves one plain theme-coloured marker.
  Widget _replyQuote(bool outgoing) {
    final accentColors = _replyAccentColors(outgoing);
    final line = accentColors.first;
    final faded = _messageReplyTextColor(outgoing);
    final sender = message.replyToSender ?? '';
    final targetId = message.replyToMessageId;
    final bubble = widget.bubble;
    final canOpen =
        bubble.onOpenReply != null || bubble.onOpenReplyInChat != null;
    final openOriginal = targetId == null || !canOpen
        ? null
        : () {
            final originChatId = message.replyToChatId;
            final currentChatId = message.chatId;
            if (originChatId != null &&
                currentChatId != null &&
                originChatId != currentChatId &&
                bubble.onOpenReplyInChat != null) {
              bubble.onOpenReplyInChat!(
                originChatId,
                targetId,
                message.replyToSender,
              );
              return;
            }
            bubble.onOpenReply?.call(targetId, message.id);
          };
    final emojiId = _replySenderBackgroundEmojiId;
    final hasThumb = message.replyToImage != null;
    // The reference client's reply panel: a content-sized rounded block, a
    // 3dp accent rule on the leading edge, the accent at 10% behind it (12% on
    // a dark page), a bold 14pt author and a 14pt preview — one line, or five
    // for an explicit quote. It never stretches to the bubble's width: a short
    // reply to a short message is a short panel.
    // No Align/Expanded wrapper: either would take the bubble's full width and
    // stretch a two-word panel across the row. The column's start alignment
    // keeps the hugged panel on the leading edge.
    return GestureDetector(
      key: const ValueKey('messageReplyOpenOriginal'),
      behavior: HitTestBehavior.opaque,
      onTap: openOriginal,
      child: TapCursor(
        enabled: openOriginal != null,
        child: Container(
          key: const ValueKey('messageReplyQuote'),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: line.withValues(
              alpha: _brightness == Brightness.dark ? 0.12 : 0.10,
            ),
            borderRadius: BorderRadius.circular(4),
            // A collectible accent's second colour belongs in the rule, not in
            // the name or a gradient wash: one colour keeps the plain border,
            // two or more swap it for the striped rule the reference client
            // draws (see ReplyQuoteRule) — still at rest, marching only while
            // the message is being sent.
            border: accentColors.length > 1
                ? null
                : Border(left: BorderSide(color: line, width: 3)),
          ),
          child: Stack(
            children: [
              if (accentColors.length > 1)
                Positioned(
                  key: const ValueKey('messageReplyRule'),
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: 3,
                  child: ReplyQuoteRule(
                    colors: accentColors,
                    loading: message.isSending,
                    reversed: outgoing,
                  ),
                ),
              if (emojiId != 0)
                Positioned.fill(
                  child: IgnorePointer(
                    child: _ReplyEmojiWatermark(
                      key: const ValueKey('messageReplySenderEmojiStatus'),
                      id: emojiId,
                      color: line,
                      hasQuote: message.replyToQuote != null,
                    ),
                  ),
                ),
              Padding(
                // The thumbnail sits at 8/5 in the reference panel and the
                // text starts 3pt after it; without a thumbnail the text
                // takes the panel's own 10pt inset.
                padding: EdgeInsets.fromLTRB(
                  // The stripe rule is a positioned layer, not a border: the
                  // content keeps the border's 3dp inset by hand.
                  (hasThumb ? 8 : 10) + (accentColors.length > 1 ? 3 : 0),
                  5,
                  10,
                  5,
                ),
                child: IgnorePointer(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (message.replyToImage != null) ...[
                        SizedBox(
                          key: const ValueKey('messageReplyMediaPreview'),
                          width: 34,
                          height: 34,
                          child: TDImage(
                            photo:
                                message.replyToImage?.thumbnail ??
                                message.replyToImage,
                            cornerRadius: 4,
                            cacheWidth: _cachePx(34),
                            cacheHeight: _cachePx(34),
                          ),
                        ),
                        const SizedBox(width: 5),
                      ],
                      Flexible(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (sender.isNotEmpty)
                              _replySenderName(sender, accentColors, line),
                            if ((message.replyPreviewText ?? '')
                                .isNotEmpty) ...[
                              const SizedBox(height: 1),
                              _replyPreviewText(
                                faded,
                                outgoing,
                                maxLines: message.replyToQuote != null ? 5 : 1,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // URLs (group 1), @username mentions (group 2), and #hashtags (group 3).
  // The lookbehind stops email local-parts (user@host), @@ and ## from being
  // matched as mentions/tags.
  static final _linkRegExp = RegExp(
    r'((?:https?:\/\/|www\.|t\.me\/|tg:\/\/)[^\s]+)|(?<![\w@])(@[A-Za-z0-9_]{4,32})|(?<![\w#])(#[A-Za-z0-9_\u3040-\u30ff\u3400-\u9fff\uac00-\ud7af]+)',
    caseSensitive: false,
    unicode: true,
  );

  /// The URL branch of [_linkRegExp] on its own: a URL run in the message text
  /// that may run across an entity boundary, so the whole link is underlined.
  static final _detectedLinkRegExp = RegExp(
    r'(?:https?:\/\/|www\.|t\.me\/|tg:\/\/)[^\s]+',
    caseSensitive: false,
    unicode: true,
  );

  /// The quoted author's name in ONE solid colour.
  ///
  /// The reference client paints the reply author with the single name colour its
  /// `getColorId` resolved; the split two-colour name only exists on the
  /// author line of the message itself, never inside a reply marker. The
  /// gradient here made a quote's name read as a different kind of label.
  Widget _replySenderName(String sender, List<Color> colors, Color line) {
    return Text.rich(
      TextSpan(
        text: sender,
        style: const TextStyle(fontWeight: FontWeight.w500),
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 14,
        color: colors.isNotEmpty ? colors.first : line,
      ),
    );
  }

  /// The quoted reply's preview, spaced like the body it answers and set one
  /// step below it (14pt at the default body size), the reference client's
  /// reply-text size.
  Widget _replyPreviewText(Color faded, bool outgoing, {int maxLines = 1}) {
    final spaced = _displaySpacing(
      message.replyPreviewText ?? '',
      message.replyPreviewEntities,
    );
    return _richText(
      spaced.text,
      faded,
      faded,
      0,
      spaced.text.length,
      outgoing,
      false,
      maxLines: maxLines,
      entities: spaced.entities,
      fontSize: AppTextSize.callout,
      // A fade paints a vertical gradient over the LAST line's bottom half,
      // which reads as something covering the preview. The reply panel
      // truncates with an ellipsis instead.
      overflow: TextOverflow.ellipsis,
    );
  }

  Widget _richText(
    String text,
    Color base,
    Color link,
    int start,
    int end,
    bool outgoing,
    bool appendMeta, {
    int? maxLines,
    List<MessageTextEntity>? entities,
    double fontSize = 15,
    bool bodyLeading = true,
    TextOverflow? overflow,
  }) {
    final effectiveFontSize = _chatFontSize(fontSize);
    final customEmojiCount = (entities ?? message.textEntities)
        .where(
          (e) =>
              !e.isBlockQuote &&
              e.isCustomEmoji &&
              e.customEmojiId != null &&
              e.offset < end &&
              e.end > start,
        )
        .length;
    // One or two emoji are cheaper with their own small boundary; a line full
    // of them is cheaper as one paragraph-sized layer.
    final batchEmojiRepaints = customEmojiCount > 4;
    final children = _entitySpans(
      text,
      start,
      end,
      base,
      link,
      entities ?? message.textEntities,
      effectiveFontSize,
      outgoing,
      batchEmojiRepaints: batchEmojiRepaints,
    );
    if (appendMeta) {
      children.add(_metaSpan(outgoing));
    }
    final hasCustomEmoji = customEmojiCount > 0;
    // Apply leading to body-sized message runs, including quotes/captions,
    // never to an ancestor subtree. Code WidgetSpans resolve their own ambient
    // style; pre blocks and smaller UI retain their existing line metrics.
    final bodyStyle = bodyLeading && fontSize == AppTextSize.messageBody()
        ? AppTextStyle.messageBody(base)
        : const TextStyle();
    final style = DefaultTextStyle.of(context).style.merge(
      TextStyle(
        fontSize: effectiveFontSize,
        color: base,
        height: bodyStyle.height ?? (hasCustomEmoji ? 1.0 : null),
        leadingDistribution: bodyStyle.leadingDistribution,
      ),
    );
    // A fading paragraph wraps its inline children in a save layer and then
    // translates and restores the canvas. A resolved custom emoji composites
    // (tint filter, Lottie), which swaps the canvas mid-paint: the fade lands
    // as a dark band and everything painted after it in the bubble shifts out
    // of place. Inline widgets therefore truncate with an ellipsis instead.
    final effectiveOverflow =
        overflow ??
        (maxLines == null
            ? TextOverflow.clip
            : children.any(_containsWidgetSpan)
            ? TextOverflow.ellipsis
            : TextOverflow.fade);
    return Builder(
      builder: (context) {
        final rich = RichText(
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: maxLines,
          overflow: effectiveOverflow,
          textHeightBehavior: hasCustomEmoji
              ? const TextHeightBehavior(
                  applyHeightToFirstAscent: false,
                  applyHeightToLastDescent: false,
                  leadingDistribution: TextLeadingDistribution.even,
                )
              : null,
          text: TextSpan(style: style, children: children),
          selectionRegistrar: SelectionContainer.maybeOf(context),
          selectionColor:
              Theme.of(context).textSelectionTheme.selectionColor ??
              AppTheme.brand.withValues(alpha: 0.28),
        );
        // The glyphs inside this paragraph share one animation clock and one
        // repaint pass. Giving each glyph its own boundary made a message with
        // a wall of custom emoji upload one texture per glyph per frame; one
        // boundary around the paragraph keeps that to a single layer.
        return SelectableTextCursor(
          child: batchEmojiRepaints ? RepaintBoundary(child: rich) : rich,
        );
      },
    );
  }

  static bool _containsWidgetSpan(InlineSpan span) {
    var found = false;
    span.visitChildren((child) {
      found = child is WidgetSpan;
      return !found;
    });
    return found;
  }

  Widget _quoteBlock(
    MessageTextEntity quote,
    String text,
    int start,
    int end,
    Color base,
    Color link,
    bool outgoing,
    List<MessageTextEntity> entities,
    double fontSize,
    bool bodyLeading,
  ) {
    final key = '${quote.offset}:${quote.length}';
    final quoteColor = _messageQuoteColor(outgoing);
    final quoteLink = !outgoing && _messageColors != null ? quoteColor : link;
    final expanded =
        !quote.isExpandableBlockQuote || _expandedQuotes.contains(key);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: quote.isExpandableBlockQuote
          ? () {
              setState(() {
                if (expanded) {
                  _expandedQuotes.remove(key);
                } else {
                  _expandedQuotes.add(key);
                }
              });
            }
          : null,
      child: TapCursor(
        enabled: quote.isExpandableBlockQuote,
        child: Container(
          key: ValueKey('messageBlockQuote-${message.id}-$key'),
          decoration: BoxDecoration(
            color: _messageColors == null
                ? base.withValues(alpha: 0.07)
                : _messageAccentFill(quoteColor),
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border(left: BorderSide(color: quoteColor, width: 3)),
          ),
          padding: const EdgeInsets.fromLTRB(9, 6, 8, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _richText(
                text,
                base,
                quoteLink,
                start,
                end,
                false,
                false,
                maxLines: expanded ? null : 3,
                entities: entities,
                fontSize: fontSize,
                bodyLeading: bodyLeading,
              ),
              if (quote.isExpandableBlockQuote) ...[
                const SizedBox(height: 4),
                SelectionContainer.disabled(
                  child: Text(
                    AppStrings.t(
                      expanded
                          ? AppStringKeys.messageBubbleCollapse
                          : AppStringKeys.messageBubbleExpandQuote,
                    ),
                    style: TextStyle(
                      fontSize: 12,
                      color: quoteColor,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _preBlock(
    MessageTextEntity pre,
    String text,
    int start,
    int end,
    Color base,
    Color link,
    List<MessageTextEntity> entities,
    double fontSize,
  ) {
    final c = _colors;
    final language = (pre.language ?? '').trim();
    final code = text.substring(start, end);
    // The reference client shrinks a preformatted run with its own length
    // (chat_msgTextCode{,2,3}Paint) and draws the language label one step under
    // the body size, so a long shell block stops towering over the message.
    final codeSize = AppTextSize.messageCode(fontSize, code.length);
    final languageSize = AppTextSize.messageCodeLanguage(fontSize, code.length);
    final codeBackground = _codeBackgroundColor;
    return GestureDetector(
      key: ValueKey('message-code-block-${message.id}-$start-$end'),
      behavior: HitTestBehavior.opaque,
      onTap: () => _copyMonospaceText(code),
      child: TapCursor(
        child: Container(
          width: _bubbleMaxWidth(),
          decoration: BoxDecoration(
            color: codeBackground,
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: c.divider, width: 0.5),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (language.isNotEmpty)
                SelectionContainer.disabled(
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(10, 5, 10, 4),
                    color:
                        (_brightness == Brightness.dark
                                ? Colors.white
                                : Colors.black)
                            .withValues(alpha: 0.045),
                    child: Text(
                      language,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: languageSize,
                        height: 1.2,
                        color: c.textSecondary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              // The code wraps at the bubble width instead of scrolling on one
              // line, so a long shell run shows every character without a
              // sideways drag (the reference client's horizontal pre scroll hid
              // the tail of the command off-screen).
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
                child: _richText(
                  text,
                  base,
                  link,
                  start,
                  end,
                  false,
                  false,
                  entities: entities,
                  fontSize: codeSize,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Color get _codeBackgroundColor {
    return (_brightness == Brightness.dark ? Colors.white : Colors.black)
        .withValues(alpha: 0.05);
  }

  Widget _imageContent(TdFileRef image, bool outgoing) {
    final geometry = _imagePreviewGeometry();
    final caption = _caption();
    final grouped = _groupsMediaCaption(caption);
    final frameSize = Size(
      grouped
          ? _groupedMediaWidth(geometry.frameSize.width, caption!)
          : geometry.frameSize.width,
      geometry.frameSize.height,
    );
    final mediaRadius = grouped && _showsMessageBubbleSurface ? 0.0 : 10.0;
    final mediaBorderRadius = _messageBorderRadius(mediaRadius);
    // The thumbnail CROPS into the frame the geometry chose: the shape is the
    // target, the photo fills it. The old blurred-letterbox branch shrank the
    // picture inside bars instead, which read as a stretched, padded card.
    final media = GestureDetector(
      onTap: () => widget.bubble.onOpenImage?.call(message),
      child: TapCursor(
        child: Semantics(
          image: true,
          label: AppStrings.t(AppStringKeys.historyKindPhoto),
          child: SizedBox(
            width: frameSize.width,
            height: frameSize.height,
            child: ClipRRect(
              key: ValueKey('messageMediaClip-${message.id}'),
              borderRadius: mediaBorderRadius,
              child: TDImage(
                photo: image,
                cornerRadius: 0,
                cacheWidth: _cachePx(frameSize.width),
                cacheHeight: _cachePx(frameSize.height),
                showProgress: true,
              ),
            ),
          ),
        ),
      ),
    );
    final mediaWithApplyAction = widget.bubble.onApplyMessageBubble == null
        ? media
        : Stack(
            children: [
              media,
              Positioned(
                left: 8,
                right: 8,
                bottom: 8,
                child: GestureDetector(
                  key: const ValueKey('messageBubbleApplyAction'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () =>
                      widget.bubble.onApplyMessageBubble?.call(message),
                  child: TapCursor(
                    child: Container(
                      height: 36,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: AppTheme.brand,
                        borderRadius: BorderRadius.circular(AppRadius.control),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.18),
                            blurRadius: 8,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AppIcon(
                            HeroAppIcons.palette,
                            size: 16,
                            color: AppTheme.onBrand,
                          ),
                          const SizedBox(width: 7),
                          Text(
                            AppStrings.t(AppStringKeys.messageBubbleApply),
                            style: TextStyle(
                              color: AppTheme.onBrand,
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
    return _mediaWithCaption(
      media: MessageMediaSpoiler(
        message: message,
        width: frameSize.width,
        height: frameSize.height,
        borderRadius: mediaBorderRadius,
        child: mediaWithApplyAction,
      ),
      mediaWidth: frameSize.width,
      caption: caption,
      outgoing: outgoing,
    );
  }

  Widget _mediaWithCaption({
    required Widget media,
    required double mediaWidth,
    required String? caption,
    required bool outgoing,
  }) {
    final hasForwardHeader = message.hasForwardAttribution;
    final hasViaBotHeader = message.hasViaBotAttribution;
    final hasAttributionHeader = hasForwardHeader || hasViaBotHeader;
    final hasReplyQuote = message.replyPreviewText != null;
    if (!_groupsMediaCaption(caption)) {
      final attributedMedia = hasAttributionHeader || hasReplyQuote
          ? _bubbleBackground(
              key: ValueKey(
                hasAttributionHeader
                    ? 'messageForwardedMedia-${message.id}'
                    : 'messageRepliedMedia-${message.id}',
              ),
              outgoing: outgoing,
              constraints: BoxConstraints.tightFor(width: mediaWidth),
              padding: EdgeInsets.zero,
              borderRadius: _messageBorderRadius(8),
              // The clock never rides the artwork: a photo's time hangs in
              // the outside band, 4dp under the picture, so it cannot land on
              // the image itself. A caption bubble owns its own clock.
              showClock: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (hasForwardHeader)
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        10,
                        7,
                        10,
                        hasViaBotHeader ? 2 : 6,
                      ),
                      child: _forwardHeader(outgoing),
                    ),
                  if (hasViaBotHeader)
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        10,
                        hasForwardHeader ? 0 : 7,
                        10,
                        6,
                      ),
                      child: _viaBotHeader(outgoing),
                    ),
                  if (hasReplyQuote)
                    Padding(
                      // A full-width marker reads as a second bubble glued to
                      // the album edge. Keep it substantial (the lane minus a
                      // small inset) but leave the card's edge visible.
                      padding: EdgeInsets.fromLTRB(
                        6,
                        hasAttributionHeader ? 0 : 6,
                        6,
                        6,
                      ),
                      child: SizedBox(
                        width: math.max(0, mediaWidth - 12),
                        child: _replyQuote(outgoing),
                      ),
                    ),
                  media,
                ],
              ),
            )
          : media;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: outgoing
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          attributedMedia,
          if (caption != null) ...[
            const SizedBox(height: 4),
            _textBubble(
              caption,
              outgoing,
              includeForwardHeader: !hasAttributionHeader,
              includeViaBotHeader: !hasViaBotHeader,
              includeReplyQuote: false,
              // A captioned media bubble and its caption share one width.
              // Otherwise the caption hugs its text and reads as a narrower
              // second bubble under a full-width photo.
              width: hasReplyQuote ? mediaWidth : null,
            ),
          ],
        ],
      );
    }

    final c = _colors;
    final replacesOriginal = _translationReplacesOriginalFor(message);
    final displayCaption = replacesOriginal
        ? message.translationText ?? ''
        : caption!;
    final baseColor = replacesOriginal
        ? _translatedOnlyTextColor(outgoing)
        : outgoing
        ? _outgoingTextColor
        : _incomingTextColor;
    final linkColor = replacesOriginal
        ? Color.lerp(_messageLinkColor(outgoing), AppTheme.brand, 0.30)!
        : _messageLinkColor(outgoing);
    final captionEntities = replacesOriginal
        ? message.translationEntities
        : _activeTextEntities;
    // The caption's last line carries the clock whenever it can hold it, the
    // way a text bubble's does: the paragraph reserves the clock's box at its
    // end, so the card does not grow. A line that cannot hold the box wraps one
    // under it — the strip a long caption has always had. A translation block
    // below the caption and an RTL paragraph (the box would land at the wrong
    // end of the line) keep the plain strip.
    final translationBelowCaption =
        _showsTranslationBlockFor(message) && !replacesOriginal;
    final inlineCaptionClock =
        _showsClockInside &&
        displayCaption.trim().isNotEmpty &&
        Directionality.of(context) == TextDirection.ltr &&
        !translationBelowCaption &&
        _clockFitsLastLine(
          displayCaption,
          captionEntities,
          baseColor,
          linkColor,
          15,
          math.max(0, mediaWidth - 12),
          _insideClockWidth(outgoing) + _insideClockGap,
          outgoing,
        );
    return Container(
      // The media owns the attached bubble's width. Letting the caption (or
      // its translation/attribution) size this column leaves an empty strip
      // beside portrait previews, which have a smaller fixed width.
      width: mediaWidth,
      decoration: _showsMessageBubbleSurface
          ? BoxDecoration(
              color: outgoing ? _outgoingBubbleColor : _incomingBubbleColor,
              borderRadius: _messageBorderRadius(8),
              border: outgoing || _messageColors != null
                  ? null
                  : Border.all(color: c.divider, width: 0.5),
            )
          : null,
      clipBehavior: _showsMessageBubbleSurface ? Clip.antiAlias : Clip.none,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasForwardHeader)
            Padding(
              padding: EdgeInsets.fromLTRB(10, 7, 10, hasViaBotHeader ? 2 : 6),
              child: _forwardHeader(outgoing),
            ),
          if (hasViaBotHeader)
            Padding(
              padding: EdgeInsets.fromLTRB(10, hasForwardHeader ? 0 : 7, 10, 6),
              child: _viaBotHeader(outgoing),
            ),
          if (hasReplyQuote)
            Padding(
              padding: EdgeInsets.fromLTRB(
                6,
                hasAttributionHeader ? 0 : 6,
                6,
                6,
              ),
              // The marker spans the picture, exactly like the caption-less
              // media bubble: an intrinsic-width quote read as a second, small
              // card hovering over the photo instead of the reply line.
              child: SizedBox(
                width: math.max(0, mediaWidth - 12),
                child: _replyQuote(outgoing),
              ),
            ),
          media,
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 7, 6, 3),
            // Every captioned card keeps the clock in the same corner a text
            // bubble uses; it never follows the caption's last word.
            child: _withMediaInsideClock(
              _mobileSelectableText(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (replacesOriginal)
                      KeyedSubtree(
                        key: const ValueKey('messageTranslatedOnlyText'),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: _richTextWidgets(
                            displayCaption,
                            baseColor,
                            linkColor,
                            outgoing,
                            inlineCaptionClock,
                            captionEntities,
                          ),
                        ),
                      )
                    else
                      _desktopQuoteSource(
                        message,
                        displayCaption,
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: _richTextWidgets(
                            displayCaption,
                            baseColor,
                            linkColor,
                            outgoing,
                            inlineCaptionClock,
                            captionEntities,
                          ),
                        ),
                        entities: captionEntities,
                      ),
                    if (_showsTranslationBlockFor(message)) ...[
                      const SizedBox(height: 7),
                      _translationBlock(outgoing, width: double.infinity),
                    ],
                  ],
                ),
              ),
              outgoing,
              reserved: inlineCaptionClock,
            ),
          ),
        ],
      ),
    );
  }

  Widget _staticStickerContent(TdFileRef image) {
    final size = _stickerSize();
    return _stickerTap(
      SizedBox(
        key: ValueKey('messageStaticStickerPaint-${message.id}'),
        width: size.width,
        height: size.height,
        child: TDImage(
          photo: image,
          fit: BoxFit.contain,
          cacheWidth: _cachePx(size.width),
          cacheHeight: _cachePx(size.height),
        ),
      ),
    );
  }

  /// Whether this message's video plays inside the bubble, the way official
  /// clients autoplay GIFs, video messages and short videos.
  bool get _autoplaysVideoInline => shouldAutoplayVideoInline(
    contentType: message.contentType,
    fileSizeBytes: message.videoFileSize,
    width: message.imageWidth,
    height: message.imageHeight,
  );

  /// A video message: a muted looping preview when it is small enough to play
  /// in place, otherwise its thumbnail with a play button. Both carry the
  /// duration badge, and tapping either opens the full player with sound.
  Widget _videoContent(bool outgoing) {
    final size = _imageDisplaySize();
    final caption = _caption();
    final dur = message.videoDuration ?? 0;
    final grouped = _groupsMediaCaption(caption);
    final mediaRadius = grouped && _showsMessageBubbleSurface ? 0.0 : 10.0;
    final inline = _autoplaysVideoInline && message.video != null;
    final media = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => (widget.bubble.onOpenAnimation ?? widget.bubble.onPlayVideo)
          ?.call(message),
      onLongPress: () => _handleLongPress(MessageActionSource.video),
      onSecondaryTapUp: (details) =>
          _handleSecondaryTapUp(details, MessageActionSource.video),
      child: TapCursor(
        child: SizedBox(
          key: inline ? ValueKey('message-inline-video-${message.id}') : null,
          width: size.width,
          height: size.height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ClipRRect(
                borderRadius: _messageBorderRadius(mediaRadius),
                child: inline
                    ? LoopingVideoView(
                        file: message.video!,
                        fallback: message.image,
                        fit: BoxFit.cover,
                        showDownloadProgress: true,
                      )
                    : message.image != null
                    ? TDImage(
                        photo: message.image,
                        accountSlot: widget.bubble.accountSlot,
                        cornerRadius: 0,
                        cacheWidth: _cachePx(size.width),
                        cacheHeight: _cachePx(size.height),
                        showProgress: true,
                      )
                    : VideoPosterFallback(
                        file: message.video!,
                        accountSlot: widget.bubble.accountSlot,
                      ),
              ),
              // Play button.
              if (!inline)
                Center(
                  child: Container(
                    width: 48,
                    height: 48,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.45),
                      shape: BoxShape.circle,
                    ),
                    child: const AppIcon(
                      HeroAppIcons.play,
                      color: Colors.white,
                      size: 24,
                    ),
                  ),
                ),
              // Duration badge, with the muted marker an inline preview needs.
              if (dur > 0)
                Positioned(
                  left: 6,
                  bottom: 6,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          formatMediaDuration(dur),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                          ),
                        ),
                        if (inline) ...[
                          const SizedBox(width: 4),
                          const AppIcon(
                            HeroAppIcons.volumeXmark,
                            color: Colors.white,
                            size: 12,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    final framed = _groupedVideoFrame(
      media,
      size,
      caption,
      _messageBorderRadius(mediaRadius),
    );
    return _mediaWithCaption(
      media: MessageMediaSpoiler(
        message: message,
        width: framed.width,
        height: size.height,
        borderRadius: _messageBorderRadius(mediaRadius),
        child: framed.media,
      ),
      mediaWidth: framed.width,
      caption: caption,
      outgoing: outgoing,
    );
  }

  /// Telegram GIFs arrive as silent MP4 animations. Start them inline and
  /// repeat indefinitely; tapping still opens the full media viewer.
  Widget _animationContent(bool outgoing) {
    final size = _gifDisplaySize();
    final caption = _caption();
    final grouped = _groupsMediaCaption(caption);
    final mediaRadius = grouped && _showsMessageBubbleSurface ? 0.0 : 10.0;
    final media = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => (widget.bubble.onOpenAnimation ?? widget.bubble.onPlayVideo)
          ?.call(message),
      onLongPress: () => _handleLongPress(MessageActionSource.video),
      onSecondaryTapUp: (details) =>
          _handleSecondaryTapUp(details, MessageActionSource.video),
      child: TapCursor(
        child: ClipRRect(
          borderRadius: _messageBorderRadius(mediaRadius),
          child: SizedBox(
            key: ValueKey('message-animation-${message.id}'),
            width: size.width,
            height: size.height,
            child: LoopingVideoView(
              file: message.video!,
              fallback: message.image,
              // The looping view defaults to `contain`; a GIF that does not
              // match its 60% frame would then shrink inside bars instead of
              // filling the bubble the way a photo does.
              fit: BoxFit.cover,
              showDownloadProgress: true,
            ),
          ),
        ),
      ),
    );
    final framed = _groupedVideoFrame(
      media,
      size,
      caption,
      _messageBorderRadius(mediaRadius),
    );
    return _mediaWithCaption(
      media: MessageMediaSpoiler(
        message: message,
        width: framed.width,
        height: size.height,
        borderRadius: _messageBorderRadius(mediaRadius),
        child: framed.media,
      ),
      mediaWidth: framed.width,
      caption: caption,
      outgoing: outgoing,
    );
  }

  // MARK: - Voice

  Widget _voiceBubble(
    MessageVoice voice,
    bool outgoing, {
    bool showClock = true,
  }) {
    final c = _colors;
    final decorative = _usesDecorativeBubbleBackground;
    final fg = outgoing
        ? _outgoingTextColor
        : decorative
        ? _incomingTextColor
        : AppTheme.brand;
    final track = fg.withValues(alpha: outgoing ? 0.35 : 0.25);
    return AnimatedBuilder(
      animation: _voice,
      builder: (context, _) {
        final total = _voice.total.inMilliseconds > 0
            ? _voice.total
            : Duration(seconds: voice.duration);
        final frac = total.inMilliseconds > 0
            ? (_voice.position.inMilliseconds / total.inMilliseconds).clamp(
                0.0,
                1.0,
              )
            : 0.0;
        final played = _voice.isPlaying || _voice.position > Duration.zero;
        final timeText = played
            ? formatMediaDuration(_voice.position.inSeconds)
            : formatMediaDuration(voice.duration);
        return _bubbleBackground(
          outgoing: outgoing,
          constraints: const BoxConstraints.tightFor(width: 210),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          borderRadius: _messageBorderRadius(6),
          showClock: showClock,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Semantics(
                    label: _voice.isPlaying
                        ? AppStrings.t(AppStringKeys.musicPlayerPause)
                        : AppStrings.t(AppStringKeys.musicPlayerPlay),
                    button: true,
                    child: GestureDetector(
                      onTap: () {
                        if (!_voice.isPlaying) {
                          widget.bubble.onContentOpened?.call(message);
                        }
                        unawaited(_voice.toggleVoice(voice.file));
                      },
                      child: TapCursor(
                        child: Container(
                          width: 32,
                          height: 32,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: outgoing
                                ? _outgoingTextColor.withValues(alpha: 0.25)
                                : AppTheme.brand.withValues(alpha: 0.12),
                          ),
                          child: _voice.isLoading
                              ? AppActivityIndicator(size: 14, color: fg)
                              : AppIcon(
                                  _voice.isPlaying
                                      ? HeroAppIcons.pause
                                      : HeroAppIcons.play,
                                  size: 14,
                                  color: fg,
                                ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: NaturalLayoutBuilder(
                      height: 22,
                      builder: (ctx, box) {
                        final w = box.maxWidth;
                        void seekAt(double dx) =>
                            _voice.seekFraction(dx / w, voice.duration);
                        double moved(double by) => (frac + by).clamp(0.0, 1.0);
                        String at(double by) =>
                            formatMediaDuration((total * moved(by)).inSeconds);
                        return Semantics(
                          slider: true,
                          label: AppStrings.t(AppStringKeys.historyKindVoice),
                          value: at(0),
                          increasedValue: at(0.1),
                          decreasedValue: at(-0.1),
                          onIncrease: () => unawaited(
                            _voice.seekFraction(moved(0.1), voice.duration),
                          ),
                          onDecrease: () => unawaited(
                            _voice.seekFraction(moved(-0.1), voice.duration),
                          ),
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            excludeFromSemantics: true,
                            onTapDown: (d) => seekAt(d.localPosition.dx),
                            onHorizontalDragStart: (d) =>
                                seekAt(d.localPosition.dx),
                            onHorizontalDragUpdate: (d) =>
                                seekAt(d.localPosition.dx),
                            child: SizedBox(
                              height: 22,
                              child: Stack(
                                alignment: Alignment.centerLeft,
                                children: [
                                  Container(
                                    height: 3,
                                    decoration: BoxDecoration(
                                      color: track,
                                      borderRadius: BorderRadius.circular(2),
                                    ),
                                  ),
                                  FractionallySizedBox(
                                    widthFactor: frac,
                                    child: Container(
                                      height: 3,
                                      decoration: BoxDecoration(
                                        color: fg,
                                        borderRadius: BorderRadius.circular(2),
                                      ),
                                    ),
                                  ),
                                  Align(
                                    alignment: Alignment(frac * 2 - 1, 0),
                                    child: Container(
                                      width: 11,
                                      height: 11,
                                      decoration: BoxDecoration(
                                        color: fg,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  if (!voice.isListened) ...[
                    const SizedBox(width: 6),
                    UnplayedDot(color: fg),
                  ],
                  const SizedBox(width: 7),
                  GestureDetector(
                    key: const ValueKey('voicePlaybackSpeed'),
                    behavior: HitTestBehavior.opaque,
                    onTap: _voice.cycleSpeed,
                    child: TapCursor(
                      child: Text(
                        _voice.speed == 1
                            ? timeText
                            : '${_voice.speed.toStringAsFixed(_voice.speed == 1.5 ? 1 : 0)}×',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: _voice.speed == 1
                              ? FontWeight.w400
                              : FontWeight.w500,
                          color: outgoing
                              ? _outgoingTextColor.withValues(alpha: 0.9)
                              : decorative
                              ? _incomingTextColor.withValues(alpha: 0.9)
                              : c.textSecondary,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (voice.transcription.isNotEmpty ||
                  voice.transcriptionPending ||
                  voice.transcriptionError != null ||
                  widget.bubble.onTranscribeVoice != null) ...[
                const SizedBox(height: 7),
                GestureDetector(
                  key: const ValueKey('voiceTranscription'),
                  behavior: HitTestBehavior.opaque,
                  onTap: voice.transcriptionPending
                      ? null
                      : () => widget.bubble.onTranscribeVoice?.call(message),
                  child: TapCursor(
                    enabled: !voice.transcriptionPending,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AppIcon(HeroAppIcons.microphone, size: 15, color: fg),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            voice.transcription.isNotEmpty
                                ? voice.transcription
                                : voice.transcriptionPending
                                ? AppStrings.t(
                                    AppStringKeys.messageTranscribing,
                                  )
                                : voice.transcriptionError ??
                                      AppStrings.t(
                                        AppStringKeys.messageTranscribeVoice,
                                      ),
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.25,
                              color: outgoing
                                  ? _outgoingTextColor.withValues(alpha: 0.88)
                                  : decorative
                                  ? _incomingTextColor.withValues(alpha: 0.88)
                                  : c.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  // MARK: - Location

  Widget _locationBubble(MessageLocation location) {
    final c = _colors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => LocationDetailView(
            location: location,
            chatId: message.chatId,
            messageId: message.id,
          ),
        ),
      ),
      child: TapCursor(
        child: Container(
          width: 220,
          decoration: BoxDecoration(
            color: c.card,
            borderRadius: _messageBorderRadius(10),
            border: Border.all(color: c.divider, width: 0.5),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      (location.title?.isNotEmpty ?? false)
                          ? location.title!
                          : AppStrings.t(
                              location.isLive
                                  ? AppStringKeys.liveLocation
                                  : AppStringKeys.composerLocation,
                            ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: _incomingTextColor,
                      ),
                    ),
                    if ((location.address?.isNotEmpty ?? false) ||
                        location.isLive) ...[
                      const SizedBox(height: 3),
                      Text(
                        location.isLive
                            ? liveLocationStatus(location)
                            : location.address!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: c.textSecondary),
                      ),
                    ],
                  ],
                ),
              ),
              _MapThumbnail(
                latitude: location.latitude,
                longitude: location.longitude,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // MARK: - File card

  Widget _fileCard(MessageDocument _, bool outgoing) =>
      _fileAlbumCard(<ChatMessage>[message], outgoing);

  Widget _fileAlbumCard(List<ChatMessage> sources, bool outgoing) {
    final c = _colors;
    final themed = _messageColors != null;
    final messageSurface = outgoing
        ? _outgoingBubbleColor
        : _incomingBubbleColor;
    final messageText = outgoing ? _outgoingTextColor : _incomingTextColor;
    final surface = themed ? messageSurface : c.card;
    final itemText = themed ? messageText : _incomingTextColor;
    final secondary = themed
        ? messageText.withValues(alpha: _onBubbleSecondary)
        : c.textSecondary;
    final divider = themed ? messageText.withValues(alpha: 0.16) : c.divider;
    final captionText = themed ? messageText : c.textPrimary;
    final captionLink = themed ? _messageLinkColor(outgoing) : c.linkBlue;
    ChatMessage? captionSource;
    var caption = '';
    for (final source in sources) {
      if (source.document == null) continue;
      final candidate = _fileCaptionText(source);
      if (candidate.isEmpty) continue;
      captionSource = source;
      caption = candidate;
      break;
    }
    ChatMessage? translationSource = captionSource;
    if (translationSource == null) {
      for (final source in sources) {
        if (_showsTranslationFor(source)) {
          translationSource = source;
          break;
        }
      }
    }
    final replacesOriginal =
        captionSource != null && _translationReplacesOriginalFor(captionSource);
    final displayCaption = replacesOriginal
        ? captionSource.translationText ?? ''
        : caption;
    final displayCaptionEntities = replacesOriginal
        ? captionSource.translationEntities
        : captionSource?.textEntities ?? const <MessageTextEntity>[];
    final displayCaptionColor = replacesOriginal
        ? _translatedOnlyTextColor(outgoing)
        : captionText;
    final displayCaptionLink = replacesOriginal
        ? Color.lerp(captionLink, AppTheme.brand, 0.30)!
        : captionLink;
    final singleGif =
        sources.length == 1 && _isGifDocument(sources.single.document!);
    return Container(
      key: ValueKey('messageDocumentAlbumCard-${message.id}'),
      width: _bubbleMaxWidth(),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: _messageBorderRadius(6),
        border: themed ? null : Border.all(color: c.divider, width: 0.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var index = 0; index < sources.length; index++) ...[
            if (index > 0)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Container(height: 0.5, color: divider),
              ),
            _fileAlbumItem(
              sources[index],
              primaryColor: itemText,
              secondaryColor: secondary,
              surfaceColor: surface,
            ),
          ],
          if (captionSource != null) ...[
            SizedBox(height: sources.length == 1 ? 10 : 2),
            if (!singleGif)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Container(height: 0.5, color: divider),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
              child: _mobileSelectableText(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _desktopQuoteSource(
                      captionSource,
                      replacesOriginal ? '' : displayCaption,
                      KeyedSubtree(
                        key: replacesOriginal
                            ? const ValueKey('messageTranslatedOnlyText')
                            : null,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: _richTextWidgets(
                            displayCaption,
                            displayCaptionColor,
                            displayCaptionLink,
                            outgoing,
                            false,
                            displayCaptionEntities,
                          ),
                        ),
                      ),
                      entities: displayCaptionEntities,
                    ),
                    if (translationSource != null &&
                        _showsTranslationBlockFor(translationSource)) ...[
                      const SizedBox(height: 4),
                      _translationBlock(
                        outgoing,
                        width: double.infinity,
                        source: translationSource,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
          if (captionSource == null &&
              translationSource != null &&
              _showsTranslationBlockFor(translationSource)) ...[
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
              child: _translationBlock(
                outgoing,
                width: double.infinity,
                source: translationSource,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _fileAlbumItem(
    ChatMessage source, {
    required Color primaryColor,
    required Color secondaryColor,
    required Color surfaceColor,
  }) {
    final doc = source.document!;
    final isGif = _isGifDocument(doc);
    final itemKey = _fileItemKeys.putIfAbsent(source.id, GlobalKey.new);
    final layoutKey =
        source.id == widget.bubble.targetMediaMessageId &&
            widget.bubble.targetMediaKey != null
        ? widget.bubble.targetMediaKey
        : itemKey;
    return GestureDetector(
      key: ValueKey('messageDocumentAlbumFile-${source.id}'),
      behavior: HitTestBehavior.opaque,
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => FileDetailView(
            doc: doc,
            accountSlot: widget.bubble.accountSlot,
            chatId: source.chatId ?? message.chatId,
            messageId: source.id,
          ),
        ),
      ),
      onLongPress: () => _handleGroupedFileLongPress(source, itemKey),
      onSecondaryTapUp: (details) =>
          _handleGroupedFileSecondaryTap(source, details.globalPosition),
      child: TapCursor(
        child: isGif && doc.file != null
            ? SizedBox(
                key: layoutKey,
                width: 236,
                height: 180,
                child: TDImage(
                  photo: doc.file,
                  cornerRadius: 4,
                  showProgress: true,
                ),
              )
            : Padding(
                key: layoutKey,
                padding: const EdgeInsets.all(8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            doc.fileName,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 15, color: primaryColor),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            formatByteSize(doc.size),
                            style: TextStyle(
                              fontSize: 12,
                              color: secondaryColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    _fileGlyph(doc, source.id, surfaceColor: surfaceColor),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _fileGlyph(
    MessageDocument document,
    int messageId, {
    required Color surfaceColor,
  }) {
    return SizedBox(
      width: 44,
      height: 48,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          DocumentFileIcon(
            key: ValueKey('documentFileIcon-$messageId'),
            fileName: document.fileName,
            extension: document.ext,
          ),
          Positioned(
            right: -3,
            bottom: -2,
            child: Container(
              width: 18,
              height: 18,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppTheme.brand,
                shape: BoxShape.circle,
                border: Border.all(color: surfaceColor, width: 1.5),
              ),
              child: const AppIcon(
                HeroAppIcons.arrowDown,
                size: 10,
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }

  AppColors get c => _colors;
}

/// The ghost's deleted chip on the band under the bubble: padding 5/2,
/// control radius, 12pt icon, 11pt w500 label, colors handed in by
/// [_withFloatingMeta] so it reads as a sibling of the reply count and the
/// edited mark. Tap-through except for the long-press, which forwards to
/// the bubble's own action menu (the mirror actions live there). The icon
/// and label honour the global badge-style setting (icon / text / both).
class _GhostBandChip extends StatelessWidget {
  const _GhostBandChip({
    super.key,
    this.onLongPress,
    required this.foreground,
    required this.background,
  });

  final VoidCallback? onLongPress;

  final Color foreground;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: MessageHistorySettings.shared,
      builder: (context, _) {
        final style = MessageHistorySettings.shared.badgeStyle;
        final showIcon = style != GhostBadgeStyle.text;
        final showText = style != GhostBadgeStyle.icon;
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onLongPress: onLongPress,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(AppRadius.control),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showIcon) ...[
                  AppIcon(HeroAppIcons.trash, size: 12, color: foreground),
                ],
                if (showIcon && showText) const SizedBox(width: 3),
                if (showText)
                  Flexible(
                    child: Text(
                      AppStringKeys.historyDeletedLabel.l10n(context),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textScaler: TextScaler.noScaling,
                      style: TextStyle(
                        color: foreground,
                        fontSize: 11,
                        height: 1.1,
                        fontWeight: FontWeight.w500,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// One glyph of the reply marker's background-emoji scatter: its offset from
/// the marker's anchor in dp, its scale, and whether it is drawn only when the
/// reply quotes an explicit selection (`ReplyMessageLine.IconCoords`).
class _ReplyEmojiGlyph {
  const _ReplyEmojiGlyph(
    this.dx,
    this.dy,
    this.scale,
    this.alpha, {
    this.quoteOnly = false,
  });

  final double dx;
  final double dy;
  final double scale;
  final double alpha;
  final bool quoteOnly;
}

/// One reply-header glyph.
///
/// Custom emoji resolve in two stages — sticker metadata, then the file
/// download — and the old direct [CustomEmojiView] painted a square
/// placeholder between them over the reply's tinted panel. The view now shows
/// nothing until the asset is decoded (no placeholder), so the scatter simply
/// fades in when it is ready.
class _ReplyEmojiAssetGlyph extends StatelessWidget {
  const _ReplyEmojiAssetGlyph({
    required this.id,
    required this.size,
    required this.color,
  });

  final int id;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) =>
      CustomEmojiView(id: id, size: size, color: color, animate: false);
}

/// The reference client's reply-header emoji: the quoted author's peer-colour background
/// emoji (`user.background_custom_emoji_id`), scattered as nine faint glyphs
/// toward the marker's trailing edge exactly like
/// `ReplyMessageLine.drawBackground`. The account's own emoji status is never
/// drawn here — a reply shows the NAME COLOUR's emoji, not a status badge.
class _ReplyEmojiWatermark extends StatelessWidget {
  const _ReplyEmojiWatermark({
    super.key,
    required this.id,
    required this.color,
    required this.hasQuote,
  });

  final int id;
  final Color color;
  final bool hasQuote;

  static const List<_ReplyEmojiGlyph> _glyphs = [
    _ReplyEmojiGlyph(4, -6.33, 1.0, 1.0),
    _ReplyEmojiGlyph(30, 3, 0.78, 0.9),
    _ReplyEmojiGlyph(46, -17, 0.6, 0.6),
    _ReplyEmojiGlyph(69.66, -0.666, 0.87, 0.7),
    _ReplyEmojiGlyph(98, -12.6, 1.03, 0.3),
    _ReplyEmojiGlyph(51, 24, 1.0, 0.5),
    _ReplyEmojiGlyph(6.33, 20, 0.77, 0.7),
    _ReplyEmojiGlyph(-19, 12, 0.8, 0.6, quoteOnly: true),
    _ReplyEmojiGlyph(-22, 36, 0.7, 0.5, quoteOnly: true),
  ];

  @override
  Widget build(BuildContext context) => NaturalLayoutBuilder(
    builder: (context, constraints) {
      final rect = Offset.zero & constraints.biggest;
      // The scatter hangs off the panel's trailing edge, vertically centred on
      // the first line. An explicit quote pulls it 12dp further in, and the
      // two entries marked quote-only join it. Glyphs that fall outside the
      // panel are clipped, as in the reference's canvas.clipRect.
      var x0 = math.max(rect.right - 15, rect.center.dx);
      if (hasQuote) x0 -= 12;
      final y0 = math.min(rect.center.dy, rect.top + 21);
      return ClipRect(
        child: Stack(
          children: [
            for (var i = 0; i < _glyphs.length; i++)
              if (!_glyphs[i].quoteOnly || hasQuote)
                Builder(
                  builder: (_) {
                    final glyph = _glyphs[i];
                    // The reference client sets the drawable bounds to ±dp(10)*scale,
                    // i.e. a 20dp glyph at scale 1, and dims every entry by
                    // 0.30 * its own alpha multiplier.
                    final size = 20 * glyph.scale;
                    return Positioned(
                      key: ValueKey('messageReplySenderEmojiStatusGlyph$i'),
                      left: x0 - glyph.dx - size / 2,
                      top: y0 + glyph.dy - size / 2,
                      width: size,
                      height: size,
                      child: Opacity(
                        opacity: 0.30 * glyph.alpha,
                        child: _ReplyEmojiAssetGlyph(
                          id: id,
                          size: size,
                          color: color,
                        ),
                      ),
                    );
                  },
                ),
          ],
        ),
      );
    },
  );
}
