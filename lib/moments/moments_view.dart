//
//  moments_view.dart
//
//  The 动态 tab: friends' Telegram Stories (TDLib active stories). Each row is a
//  friend whose active stories are grouped; tapping opens a full-screen viewer.
//  Port of the Swift `MomentsView` / `MomentsViewModel`.
//

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:provider/provider.dart';
import 'package:visibility_detector/visibility_detector.dart';

import '../app/app_navigator.dart';
import '../app/bottom_bar_layout.dart';
import '../app/chat_deep_link_controller.dart';
import '../app/desktop/desktop_video_window.dart';
import '../app/ipad_window_chrome.dart';
import '../app/video_split_controller.dart';
import '../chat/chat_picker_view.dart';
import '../chat/chat_view.dart';
import '../chat/composer/outgoing_attachment.dart';
import '../chat/composer/rich_text_composer_view.dart';
import '../chat/composer/rich_text_format.dart';
import '../chat/forward_handoff.dart';
import '../chat/media/image_preview.dart';
import '../chat/media/music_player_controller.dart';
import '../chat/media/shared_media_view.dart';
import '../chat/media/video_playback_queue.dart';
import '../chat/media/video_player_view.dart';
import '../chat/messages/forward_markdown.dart';
import '../chat/messages/media_album_layout.dart';
import '../chat/messages/media_spoiler.dart';
import '../chat/messages/message_preview_text.dart';
import '../chat/messages/message_reaction_availability.dart';
import '../chat/messages/pangu_spacing.dart';
import '../chat/messages/quick_reaction_choice.dart';
import '../chat/messages/telegram_rich_text.dart';
import '../chat/stickers/animated_sticker_view.dart';
import '../chat/stickers/custom_emoji.dart';
import '../chat/stickers/video_sticker_view.dart';
import '../chats/chat_list_view_model.dart';
import '../components/app_anchored_menu.dart';
import '../components/app_icons.dart';
import '../components/app_interactive_surface.dart';
import '../components/app_text_selection_toolbar.dart';
import '../components/desktop_content_constraint.dart';
import '../components/discard_guard.dart';
import '../components/drawer_avatar.dart';
import '../components/empty_state.dart';
import '../components/enter_to_send.dart';
import '../components/labeled_tap.dart';
import '../components/photo_avatar.dart';
import '../components/root_tab_header.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../components/vip_badge.dart';
import '../l10n/app_localizations.dart';
import '../media/app_asset_picker.dart';
import '../platform/adaptive_platform.dart';
import '../profile/adaptive_profile_launcher.dart';
import '../profile/profile_header_background.dart';
import '../tdlib/display_text.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_motion.dart';
import '../theme/app_theme.dart';
import '../theme/date_text.dart';
import '../theme/theme_controller.dart';
import 'short_video_availability.dart';
import 'short_video_view.dart';
import 'story_authoring_view.dart';
import 'story_management_view.dart';
import 'story_service.dart';
import 'story_viewer_view.dart';

part 'moments_post_detail_composer.dart';
part 'moments_post_widgets.dart';
part 'moments_stories.dart';

class StoryGroup {
  StoryGroup({
    required this.chatId,
    required this.name,
    this.photo,
    required this.storyIds,
    required this.hasUnread,
    required this.order,
    required this.date,
  });
  final int chatId;
  final String name;
  final TdFileRef? photo;
  final List<int> storyIds;
  final bool hasUnread;

  /// TDLib sort weight — `last_story.date` plus flag bits (unread/premium/…).
  /// Sort by this, but never render it as a timestamp.
  final int order;

  /// Unix time of the newest story; what rows display.
  final int date;
}

class ChannelPost {
  ChannelPost({
    required this.channel,
    required this.message,
    required this.accountSlot,
    this.threadTarget,
    this.authorName,
    this.authorPhoto,
    this.likeNames,
    this.comments,
    List<ChatMessage>? messages,
  }) : messages = messages ?? <ChatMessage>[message];

  final ChatSummary channel;
  final ChatMessage message;
  final int accountSlot;
  final List<ChatMessage> messages;
  ChannelPostThreadTarget? threadTarget;
  String? authorName;
  TdFileRef? authorPhoto;
  List<String>? likeNames;
  List<ChannelPostComment>? comments;

  /// Bumped when metadata hydration fills this post in place. The feed row
  /// listens to it, so a resolved author/like/comment rebuilds that one row
  /// instead of every visible row through a feed-wide setState.
  final ValueNotifier<int> revision = ValueNotifier<int>(0);
}

/// Whether a channel post has anything its feed row can paint.
///
/// Service banners (the channel's photo or name changed, a member joined) are
/// not posts: the row has no body for them and drew an empty card with just a
/// header and an action row. Payloads the row cannot draw (a poll, a
/// location, a voice note) have the same shape — their text is a bracketed
/// preview label the row deliberately suppresses. The feed drops those
/// instead; the chat transcript still shows the service banner and the media.
@visibleForTesting
bool channelPostHasBody(ChannelPost post) {
  for (final message in post.messages) {
    if (message.isService) continue;
    final text = message.text.trim();
    if (text.isNotEmpty && !(text.startsWith('[') && text.endsWith(']'))) {
      return true;
    }
    if (message.isAlbumVisualMedia) return true;
    if (message.video != null) return true;
    if (message.music != null) return true;
    if (_hasStickerMedia(message)) return true;
  }
  // A forwarded post with no body still names its source, and a reply quote
  // is content of its own.
  if (post.message.hasForwardAttribution) return true;
  return post.message.replyToMessageId != null;
}

class ChannelPostThreadTarget {
  const ChannelPostThreadTarget({
    required this.chatId,
    required this.messageThreadId,
  });

  final int chatId;
  final int messageThreadId;
}

/// The `getMessageThreadHistory` request for a channel post's comments.
///
/// A post's own coordinates (`chat_id` = the channel, `message_id` = the post)
/// make TDLib resolve the thread itself, and for a post nobody has commented on
/// yet that resolution ends in a 500 "Receive messages in an unexpected chat":
/// the reply search returns nothing, so the linked discussion chat the result
/// has to be replayed in stays unknown, while the thread it already resolved
/// points exactly there. The thread coordinates `getMessageThread` returns
/// address the same thread without that resolution and answer an empty list for
/// a fresh post. Only a post whose thread is not resolved yet falls back to its
/// own coordinates.
@visibleForTesting
Map<String, dynamic> channelPostCommentsRequest({
  required ChannelPost post,
  ChannelPostThreadTarget? target,
  int fromMessageId = 0,
  int offset = 0,
  int limit = 100,
}) => {
  '@type': 'getMessageThreadHistory',
  'chat_id': target?.chatId ?? post.channel.id,
  'message_id': target?.messageThreadId ?? post.message.id,
  'from_message_id': fromMessageId,
  'offset': offset,
  'limit': limit,
};

/// One walk through a channel's history for the Moments feed.
@visibleForTesting
class ChannelHistoryLoad {
  const ChannelHistoryLoad({
    required this.messages,
    required this.reachedStart,
    required this.reconnected,
    this.oldestMessageId,
    this.oldestDate,
  });

  /// Every message the walk read below its starting cursor, service
  /// messages included; the feed filters those itself.
  final List<ChatMessage> messages;

  /// A page held nothing older than its cursor: the channel's first message
  /// has been read.
  final bool reachedStart;

  /// A walk from the newest message met the history loaded before it, so
  /// nothing between the two was skipped.
  final bool reconnected;

  /// The lowest message id read, and that message's date. Everything newer
  /// than it, back to the cursor, is in [messages].
  final int? oldestMessageId;
  final int? oldestDate;
}

typedef ChannelHistoryQuery =
    Future<Map<String, dynamic>> Function(Map<String, dynamic> request);

/// Pages a channel's history backwards from [fromMessageId] (0 = newest).
///
/// TDLib chooses how many messages a `getChatHistory` page carries, and the
/// first page of a channel it has not cached yet usually holds only the last
/// message. Reading one page per channel left a channel's earlier posts —
/// an album an hour older than its latest text, say — out of the feed. The
/// walk keeps paging until [wanted] messages arrived, the channel's start was
/// reached, or [maxPages] pages were read. With [knownNewestMessageId] (a
/// refresh of a channel already in the feed) it instead pages until it meets
/// that loaded history again.
///
/// `from_message_id` is inclusive, so a page repeats its cursor; only ids
/// below it count. A first-page failure is rethrown; a later one keeps what
/// already arrived.
@visibleForTesting
Future<ChannelHistoryLoad> loadChannelHistory({
  required ChannelHistoryQuery query,
  required int chatId,
  required int fromMessageId,
  required int wanted,
  int? knownNewestMessageId,
  int maxPages = 5,
  bool Function()? cancelled,
}) async {
  final messages = <ChatMessage>[];
  var cursor = fromMessageId;
  var reachedStart = false;
  var reconnected = false;
  int? oldestId;
  int? oldestDate;
  for (var page = 0; page < maxPages; page++) {
    final Map<String, dynamic> response;
    try {
      response = await query({
        '@type': 'getChatHistory',
        'chat_id': chatId,
        'from_message_id': cursor,
        'offset': 0,
        'limit': wanted,
        'only_local': false,
      });
    } catch (_) {
      if (page == 0) rethrow;
      break;
    }
    if (cancelled?.call() == true) break;
    var advanced = false;
    for (final raw
        in response.objects('messages') ?? const <Map<String, dynamic>>[]) {
      final id = raw.int64('id');
      if (id == null || (cursor != 0 && id >= cursor)) continue;
      advanced = true;
      if (oldestId == null || id < oldestId) {
        oldestId = id;
        oldestDate = raw.integer('date') ?? oldestDate;
      }
      final message = TDParse.message(raw);
      if (message != null) messages.add(message);
    }
    if (!advanced) {
      reachedStart = true;
      break;
    }
    cursor = oldestId!;
    if (knownNewestMessageId != null) {
      if (cursor <= knownNewestMessageId) {
        reconnected = true;
        break;
      }
    } else if (messages.length >= wanted) {
      break;
    }
  }
  return ChannelHistoryLoad(
    messages: messages,
    reachedStart: reachedStart,
    reconnected: reconnected,
    oldestMessageId: oldestId,
    oldestDate: oldestDate,
  );
}

class _MomentsFeedScrollAnchor {
  const _MomentsFeedScrollAnchor({required this.key, required this.leading});

  final GlobalKey key;
  final double leading;
}

final Map<String, double> _channelMomentsScrollOffsets = {};

class _FeedPosition {
  const _FeedPosition(this.date, this.chatId, this.messageId);

  final int date;
  final int chatId;
  final int messageId;

  bool isAfter(_FeedPosition? other) =>
      other == null ||
      date > other.date ||
      (date == other.date && messageId > other.messageId);

  static _FeedPosition? fromJson(Map<String, dynamic>? json) {
    final date = json?.integer('date');
    final chatId = json?.int64('chat_id');
    final id = json?.int64('message_id');
    if (date == null ||
        date <= 0 ||
        chatId == null ||
        chatId == 0 ||
        id == null ||
        id <= 0) {
      return null;
    }
    return _FeedPosition(date, chatId, id);
  }
}

// A ranked batch (especially For You) can't be fetched again by offset.
// Keep the position and message until its channel can be resolved.
typedef _FeedEntry = ({ChatMessage message, ChannelPost? post});

@visibleForTesting
bool isNativeMomentsFeedUnavailable(Object error) {
  if (error is! TdError) return false;
  final message = error.message.toUpperCase();
  // Older TDLib versions may not expose the native feed methods and answer
  // with an unknown-method error instead of a permission denial.
  final unknownMethod =
      error.code == 400 &&
      (message.contains('UNKNOWN METHOD') ||
          message.contains('METHOD_NOT_FOUND') ||
          message.contains('METHOD NOT FOUND'));
  return error.code == 403 ||
      message.contains('ACCESS_DENIED') ||
      message.contains('PREMIUM_ACCOUNT_REQUIRED') ||
      message.contains('METHOD_INVALID') ||
      message.contains('UNKNOWN CLASS') ||
      unknownMethod;
}

class _MomentsHistorySnapshot {
  const _MomentsHistorySnapshot(
    this.posts,
    this.offset,
    this.nonMutedOnly,
    this.postableChannels,
    this.nextOffset,
    this.hasMore,
    this.readPosition,
    this.recommendationHead, {
    this.useChannelHistoryFallback = false,
    this.fallbackLoadedChannels = const {},
    this.fallbackExhaustedChannels = const {},
    this.fallbackOldestMessageByChannel = const {},
    this.fallbackOldestDateByChannel = const {},
    this.fallbackRecommendedChannels = const [],
  });

  final Map<(int, int), _FeedEntry> posts;
  final double offset;
  final bool nonMutedOnly;
  final List<ChatSummary> postableChannels;
  final String nextOffset;
  final bool hasMore;
  final _FeedPosition? readPosition;
  final Set<(int, int)> recommendationHead;
  final bool useChannelHistoryFallback;
  final Set<int> fallbackLoadedChannels;
  final Set<int> fallbackExhaustedChannels;
  final Map<int, int> fallbackOldestMessageByChannel;
  final Map<int, int> fallbackOldestDateByChannel;
  final List<ChatSummary> fallbackRecommendedChannels;
}

class ChannelPostComment {
  const ChannelPostComment({
    required this.chatId,
    required this.messageId,
    required this.senderName,
    required this.text,
    this.entities = const [],
    this.senderPhoto,
    this.date = 0,
    this.replyToChatId,
    this.replyToMessageId,
    this.replyToSenderName,
    this.reactionCount = 0,
  });

  final int chatId;
  final int messageId;
  final String senderName;
  final String text;
  final List<MessageTextEntity> entities;
  final TdFileRef? senderPhoto;
  final int date;
  final int? replyToChatId;
  final int? replyToMessageId;
  final String? replyToSenderName;
  final int reactionCount;
}

class _LoadedPostComment {
  const _LoadedPostComment({required this.chatId, required this.message});

  final int chatId;
  final ChatMessage message;
}

bool _isChannelSelfPost(ChannelPost post) {
  final senderId = post.message.senderId;
  if (senderId != null) return senderId == post.channel.id;

  final senderTitle = post.message.senderTitle?.trim();
  if (senderTitle == null || senderTitle.isEmpty) return false;
  return senderTitle == post.channel.title.trim();
}

Future<bool> _canPostToChannel(ChatSummary channel, int meId, int slot) async {
  try {
    final member = await TdClient.shared.queryForSlot({
      '@type': 'getChatMember',
      'chat_id': channel.id,
      'member_id': {'@type': 'messageSenderUser', 'user_id': meId},
    }, slot);
    final status = member.obj('status');
    switch (status?.type) {
      case 'chatMemberStatusCreator':
        return true;
      case 'chatMemberStatusAdministrator':
        return status?.obj('rights')?.boolean('can_post_messages') ?? true;
    }
  } catch (_) {}
  return false;
}

Color _momentQuoteFill(AppColors c) =>
    c.groupedBackground.withValues(alpha: 0.88);

@visibleForTesting
enum MomentsReactionAction { hidden, sendThumbsUp, openSelector }

@visibleForTesting
MomentsReactionAction momentsReactionAction(
  MessageReactionAvailability? availability,
) {
  if (availability == null || !availability.canAdd) {
    return MomentsReactionAction.hidden;
  }
  return availability.allows(const QuickReactionChoice.emoji('👍'))
      ? MomentsReactionAction.sendThumbsUp
      : MomentsReactionAction.openSelector;
}

const double desktopMomentsFeedMaxWidth = 760;

/// Keeps the desktop timeline readable without changing phone/tablet sizing.
class MomentsDesktopFeedLane extends StatelessWidget {
  const MomentsDesktopFeedLane({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!isDesktopTargetPlatform()) return child;
    return ColoredBox(
      key: const ValueKey('desktop-moments-feed-lane'),
      color: context.colors.groupedBackground,
      child: DesktopContentConstraint(
        maxWidth: desktopMomentsFeedMaxWidth,
        child: child,
      ),
    );
  }
}

class MomentsView extends StatefulWidget {
  const MomentsView({
    super.key,
    this.onOpenDetail,
    this.storyService,
    this.desktopSidebar = false,
  });

  final ValueChanged<Widget>? onOpenDetail;
  final StoryService? storyService;
  final bool desktopSidebar;

  @override
  State<MomentsView> createState() => _MomentsViewState();
}

class _MomentsViewState extends State<MomentsView> {
  // Owned by the Moments root, not a process-wide cache of account messages.
  PageStorageBucket _channelHistory = PageStorageBucket();
  final _channels = ChatListViewModel();
  final _stories = MomentsViewModel();
  late final StoryService _storyService = widget.storyService ?? StoryService();
  StreamSubscription<int>? _accountSub;
  bool _canPublishStories = false;
  int _storyPermissionGeneration = 0;

  @override
  void initState() {
    super.initState();
    _channels.addListener(_onChannels);
    _stories.addListener(_onStories);
    _channels.onAppear();
    _stories.start();
    _accountSub = TdClient.shared.subscribeActiveSlotChanges().listen((_) {
      _channelHistory = PageStorageBucket();
      if (mounted) setState(() => _canPublishStories = false);
      unawaited(_loadStoryPublishingPermission());
    });
    unawaited(_loadStoryPublishingPermission());
  }

  @override
  void dispose() {
    _channels.removeListener(_onChannels);
    _stories.removeListener(_onStories);
    _accountSub?.cancel();
    _channels.dispose();
    _stories.dispose();
    super.dispose();
  }

  void _onChannels() {
    if (mounted) setState(() {});
  }

  void _onStories() {
    if (mounted) setState(() {});
  }

  Future<void> _loadStoryPublishingPermission() async {
    final generation = ++_storyPermissionGeneration;
    var allowed = false;
    try {
      allowed = await _storyService.canPostAnyStory();
    } catch (_) {}
    if (mounted && generation == _storyPermissionGeneration) {
      setState(() => _canPublishStories = allowed);
    }
  }

  List<ChatSummary> get _unreadChannels => _allChannels
      .where((chat) => chat.unreadCount > 0 || chat.isMarkedUnread)
      .toList();

  List<ChatSummary> get _allChannels {
    final byId = <int, ChatSummary>{};
    for (final chat in [..._channels.chats, ..._channels.archived]) {
      if (chat.kind == ChatKind.channel) byId[chat.id] = chat;
    }
    return byId.values.toList();
  }

  int get _newPostCount => _unreadChannels.fold<int>(
    0,
    (sum, chat) => sum + (chat.unreadCount > 0 ? chat.unreadCount : 1),
  );

  void _openDetail(Widget detail) {
    if (widget.onOpenDetail != null) {
      widget.onOpenDetail!(detail);
      return;
    }
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => detail));
  }

  Future<void> _createStory() async {
    if (!_canPublishStories) return;
    final changed = await Navigator.of(context, rootNavigator: true).push<bool>(
      AppPageRoute<bool>(
        fullscreenDialog: true,
        pageBuilder: (_, _, _) => StoryAuthoringView(service: _storyService),
      ),
    );
    if (changed == true) _stories.refresh();
    await _loadStoryPublishingPermission();
  }

  Future<void> _manageStories() async {
    try {
      final chatId = await _storyService.savedMessagesChatId();
      if (!mounted) return;
      await Navigator.of(context).push(
        AppPageRoute<void>(
          pageBuilder: (_, _, _) =>
              StoryManagementView(chatId: chatId, service: _storyService),
        ),
      );
      _stories.refresh();
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          context.l10n.t(AppStringKeys.storiesOpenFailed, {'value1': error}),
        );
      }
    }
  }

  void _openChannelMoments({bool forYou = false}) {
    _openDetail(
      ChannelMomentsView(
        forYou: forYou,
        historyStorage: _channelHistory,
        isRootTab: widget.onOpenDetail != null,
        title: widget.onOpenDetail == null
            ? AppStrings.t(AppStringKeys.tabMoments)
            : AppStrings.t(AppStringKeys.tabFriendMoments),
      ),
    );
  }

  void _openMusic() {
    _openDetail(
      SharedMediaView(
        chatId: 0,
        title: AppStrings.t(AppStringKeys.momentsMusic),
        initialTab: 5,
        displayTitle: AppStringKeys.momentsMusic,
        lockedTab: true,
      ),
    );
  }

  void _openVideos() {
    _openDetail(
      SharedMediaView(
        chatId: 0,
        title: AppStrings.t(AppStringKeys.sharedMediaVideos),
        initialTab: 4,
        displayTitle: AppStringKeys.sharedMediaVideos,
        lockedTab: true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final theme = context.watch<ThemeController>();
    final useDesktopSidebar =
        widget.desktopSidebar && isDesktopTargetPlatform();
    if (useDesktopSidebar) return _desktopSidebar(c);
    return Material(
      color: c.groupedBackground,
      child: Column(
        children: [
          if (!widget.desktopSidebar)
            RootTabHeader(
              key: const ValueKey('moments-root-header'),
              leading: theme.hideBottomBar ? const DrawerAvatar() : null,
              title: AppStrings.t(AppStringKeys.tabMoments),
            ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.only(bottom: BottomBarInset.of(context)),
              children: [
                StoryShelf(
                  model: _stories,
                  canPublish: _canPublishStories,
                  onCreate: _createStory,
                  onManage: _manageStories,
                ),
                const SizedBox(height: AppSpacing.md),
                Container(
                  color: c.background,
                  child: Column(
                    children: [
                      _menuRow(
                        icon: HeroAppIcons.star.data,
                        iconColor: const Color(0xFFFFBE00),
                        title: AppStrings.t(AppStringKeys.tabMoments),
                        trailing: _channelActivity(),
                        onTap: _openChannelMoments,
                      ),
                      _menuRow(
                        icon: HeroAppIcons.heart.data,
                        iconColor: const Color(0xFFE65776),
                        title: AppStrings.t(AppStringKeys.momentsForYou),
                        onTap: () => _openChannelMoments(forYou: true),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Container(
                  color: c.background,
                  child: Column(
                    children: [
                      _menuRow(
                        icon: HeroAppIcons.music.data,
                        iconColor: const Color(0xFFFF8A2A),
                        title: AppStrings.t(AppStringKeys.momentsMusic),
                        onTap: _openMusic,
                      ),
                      _menuRow(
                        icon: HeroAppIcons.video.data,
                        iconColor: const Color(0xFF7B61FF),
                        title: AppStrings.t(AppStringKeys.sharedMediaVideos),
                        onTap: _openVideos,
                      ),
                    ],
                  ),
                ),
                if (theme.showShortVideos &&
                    shortVideosAvailableOnPlatform()) ...[
                  const SizedBox(height: AppSpacing.md),
                  Container(
                    color: c.background,
                    child: _menuRow(
                      icon: HeroAppIcons.video.data,
                      iconColor: const Color(0xFFFF4D67),
                      title: AppStrings.t(AppStringKeys.momentsShortVideos),
                      onTap: () => ShortVideoLauncher.open(context),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _desktopSidebar(AppColors c) {
    return Material(
      key: const ValueKey('desktop-moments-sidebar'),
      color: c.groupedBackground,
      child: Column(
        children: [
          Container(
            key: const ValueKey('desktop-moments-header'),
            height: 58,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
            alignment: Alignment.centerLeft,
            decoration: BoxDecoration(
              color: c.background,
              border: Border(
                bottom: BorderSide(color: c.divider, width: AppMetric.divider),
              ),
            ),
            child: Text(
              AppStringKeys.tabMoments.l10n(context),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: c.textPrimary,
                fontSize: 19,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(AppSpacing.md),
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.card),
                  child: StoryShelf(
                    model: _stories,
                    canPublish: _canPublishStories,
                    onCreate: _createStory,
                    onManage: _manageStories,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                _desktopMenuCard([
                  _desktopMenuRow(
                    key: const ValueKey('desktop-moments-friends'),
                    icon: HeroAppIcons.star,
                    iconColor: const Color(0xFFFFBE00),
                    title: AppStringKeys.tabFriendMoments.l10n(context),
                    trailing: _channelActivity(compact: true),
                    onTap: _openChannelMoments,
                  ),
                  _desktopMenuRow(
                    key: const ValueKey('desktop-moments-for-you'),
                    icon: HeroAppIcons.heart,
                    iconColor: const Color(0xFFE65776),
                    title: AppStringKeys.momentsForYou.l10n(context),
                    onTap: () => _openChannelMoments(forYou: true),
                  ),
                ]),
                const SizedBox(height: AppSpacing.md),
                _desktopMenuCard([
                  _desktopMenuRow(
                    key: const ValueKey('desktop-moments-music'),
                    icon: HeroAppIcons.music,
                    iconColor: const Color(0xFFFF8A2A),
                    title: AppStringKeys.momentsMusic.l10n(context),
                    onTap: _openMusic,
                  ),
                  Divider(height: 1, indent: 58, color: c.divider),
                  _desktopMenuRow(
                    key: const ValueKey('desktop-moments-videos'),
                    icon: HeroAppIcons.video,
                    iconColor: const Color(0xFF7B61FF),
                    title: AppStrings.t(
                      AppStringKeys.sharedMediaVideos,
                    ).l10n(context),
                    onTap: _openVideos,
                  ),
                ]),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _desktopMenuCard(List<Widget> children) {
    final c = context.colors;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: c.background,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: c.divider, width: AppMetric.divider),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: children),
    );
  }

  Widget _desktopMenuRow({
    required Key key,
    required AppIconData icon,
    required Color iconColor,
    required String title,
    required VoidCallback onTap,
    Widget? trailing,
  }) {
    final c = context.colors;
    return AppInteractiveSurface(
      key: key,
      semanticLabel: title,
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.card),
      child: SizedBox(
        height: 58,
        child: Row(
          children: [
            const SizedBox(width: AppSpacing.md),
            Container(
              width: 34,
              height: 34,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: iconColor.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
              ),
              child: AppIcon(icon, size: 20, color: iconColor),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: c.textPrimary,
                ),
              ),
            ),
            if (trailing != null)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 132),
                child: trailing,
              ),
            const SizedBox(width: AppSpacing.sm),
            AppIcon(HeroAppIcons.chevronRight, size: 16, color: c.textTertiary),
            const SizedBox(width: AppSpacing.md),
          ],
        ),
      ),
    );
  }

  Widget _menuRow({
    required IconData icon,
    required Color iconColor,
    required String title,
    required VoidCallback onTap,
    Widget? trailing,
  }) {
    final c = context.colors;
    return AppInteractiveSurface(
      onTap: onTap,
      child: SizedBox(
        height: 50,
        child: Row(
          children: [
            const SizedBox(width: AppSpacing.xl),
            SizedBox(width: 36, child: Icon(icon, size: 25, color: iconColor)),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Text(
                title.l10n(context),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 16, color: c.textPrimary),
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: AppSpacing.md),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 190),
                child: trailing,
              ),
            ],
            const SizedBox(width: AppSpacing.md),
            AppIcon(HeroAppIcons.chevronRight, size: 18, color: c.textTertiary),
            const SizedBox(width: AppSpacing.xl),
          ],
        ),
      ),
    );
  }

  /// [compact] is the desktop column: there the full "11 new posts" squeezed
  /// the row's own title into an ellipsis, so only the number stays visible and
  /// the sentence moves to the tooltip and screen readers.
  Widget _channelActivity({bool compact = false}) {
    final unread = _unreadChannels;
    if (unread.isEmpty) return const SizedBox.shrink();
    final c = context.colors;
    final avatars = unread.take(2).toList();
    final newPosts = AppLocalizations.of(
      context,
    ).format(AppStringKeys.momentsNewPostsCount, '$_newPostCount');
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (compact)
          Tooltip(
            message: newPosts,
            child: Text(
              '$_newPostCount',
              semanticsLabel: newPosts,
              maxLines: 1,
              style: TextStyle(fontSize: 13, color: c.textSecondary),
            ),
          )
        else
          Flexible(
            child: Text(
              newPosts,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, color: c.textSecondary),
            ),
          ),
        const SizedBox(width: AppSpacing.sm),
        SizedBox(
          width: avatars.length == 1 ? 30 : 48,
          height: 30,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              for (var i = 0; i < avatars.length; i++)
                Positioned(
                  left: i * 18,
                  child: Container(
                    padding: const EdgeInsets.all(1.5),
                    decoration: BoxDecoration(
                      color: c.background,
                      shape: BoxShape.circle,
                    ),
                    child: PhotoAvatar(
                      title: avatars[i].title,
                      photo: avatars[i].photo,
                      size: 27,
                      square: true,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class ChannelMomentsView extends StatelessWidget {
  const ChannelMomentsView({
    super.key,
    this.isRootTab = false,
    this.forYou = false,
    this.title = AppStringKeys.tabMoments,
    this.channel,
    this.onOpenDetail,
    this.historyStorage,
  });

  final bool isRootTab;
  final bool forYou;
  final String title;

  /// Opens one channel’s full history when entered from its chat.
  final ChatSummary? channel;
  final ValueChanged<Widget>? onOpenDetail;
  final PageStorageBucket? historyStorage;

  @override
  Widget build(BuildContext context) => StreamBuilder<int>(
    stream: TdClient.shared.subscribeActiveSlotChanges(),
    builder: (context, _) {
      final slot = TdClient.shared.activeSlot;
      return _ChannelMomentsFeed(
        key: ValueKey((slot, forYou, channel?.id)),
        view: this,
        accountSlot: slot,
      );
    },
  );
}

class _ChannelMomentsFeed extends StatefulWidget {
  const _ChannelMomentsFeed({
    super.key,
    required this.view,
    required this.accountSlot,
  });
  final ChannelMomentsView view;
  final int accountSlot;

  @override
  State<_ChannelMomentsFeed> createState() => _ChannelMomentsViewState();
}

class _ChannelMomentsViewState extends State<_ChannelMomentsFeed>
    with WidgetsBindingObserver {
  final _visible = <Key, _FeedPosition>{};
  _FeedPosition? _readPosition;
  Timer? _readTimer;
  bool _sendingRead = false;
  bool _activeRoute = false;
  bool get _following => _scopedChannel == null && !view.forYou;

  ChannelMomentsView get view => widget.view;
  final _model = ChatListViewModel();
  final _replyController = TextEditingController();
  final _replyFocus = FocusNode();
  late final ScrollController _scroll;
  double _lastScrollOffset = 0;
  late final String _scrollSessionKey;
  final Map<String, GlobalKey> _postWidgetKeys = {};
  double? _pendingScrollOffset;
  bool _scrollRestoreScheduled = false;
  bool _seekingAnchor = false;
  StreamSubscription? _tdSub;
  Timer? _refreshTimer;
  Timer? _metadataHydrationTimer;
  Timer? _windowHydrationTimer;
  final _entries = <(int, int), _FeedEntry>{};
  Iterable<ChannelPost> get _resolvedPosts =>
      _entries.values.map((entry) => entry.post).nonNulls;
  Set<int>? _missingChatIds;
  Set<int> get _missingChats => _missingChatIds ??= {
    for (final entry in _entries.entries)
      if (entry.value.post == null) entry.key.$1,
  };
  String _nextOffset = '';
  Set<(int, int)> _recommendationHead = const {};
  int _oldestMessageId = 0;
  bool _hasMore = true;
  bool _loadFailed = false;
  bool _failedLoadingOlder = false;
  bool _useChannelHistoryFallback = false;
  bool _pendingFallbackModelReload = false;
  final Set<int> _fallbackLoadedChannels = {};
  final Set<int> _fallbackExhaustedChannels = {};
  final Set<int> _fallbackFailedChannels = {};
  final Map<int, int> _fallbackOldestMessageByChannel = {};
  final Map<int, int> _fallbackOldestDateByChannel = {};
  List<ChatSummary> _fallbackRecommendedChannels = const [];
  final Set<String> _loadingLikeNames = {};
  final Set<String> _loadingComments = {};
  final Set<String> _loadingReplyQuotes = {};
  final Set<String> _loadingThreadTargets = {};
  List<ChatSummary> _postableChannels = const [];
  String _postableSignature = '';
  ChannelPost? _replyPost;
  int? _meUserId;
  int? _selectedPostChannelId;
  String _meName = AppStrings.t(AppStringKeys.chatMeLabel);
  TdFileRef? _mePhoto;
  int _meAccentColorId = -1;
  int _meProfileAccentColorId = -1;
  int _meProfileIconId = 0;
  int _meEmojiStatusId = 0;
  bool _meIsPremium = false;
  bool _loadingPosts = false;
  bool _loadingPostableChannels = false;
  bool _refreshingLatest = false;
  bool _nonMutedOnly = false;
  int _lastBuiltPostIndex = 0;
  int _hydratedWindowStart = 0;
  int _hydratedWindowEnd = 0;
  static const _perChannelPageSize = 30;
  static const _metadataHydrationLimit = 60;
  static const _feedLimit = 500;
  static const _fallbackBatchChannels = 24;
  static const _fallbackOlderChannels = 8;
  static const _fallbackConcurrency = 6;
  static const _fallbackInitialWanted = 10;
  static const _fallbackOlderWanted = 15;
  static const _fallbackMaxPages = 3;

  ChatSummary? get _scopedChannel => view.channel;

  bool get _current =>
      mounted && widget.accountSlot == TdClient.shared.activeSlot;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scrollSessionKey =
        '${widget.accountSlot}:${_scopedChannel?.id ?? (view.forYou ? "for-you" : "following")}';
    // A channel's own feed opens at its newest post, like its chat does.
    _pendingScrollOffset = _scopedChannel == null
        ? _channelMomentsScrollOffsets[_scrollSessionKey]
        : null;
    final saved = view.historyStorage?.readState(
      context,
      identifier: _scrollSessionKey,
    );
    if (saved is _MomentsHistorySnapshot) {
      _entries.addAll(saved.posts);
      _readPosition = saved.readPosition;
      _hasMore = saved.hasMore;
      _nextOffset = saved.nextOffset;
      _recommendationHead = saved.recommendationHead;
      _nonMutedOnly = saved.nonMutedOnly;
      _postableChannels = saved.postableChannels;
      _useChannelHistoryFallback = saved.useChannelHistoryFallback;
      _fallbackLoadedChannels.addAll(saved.fallbackLoadedChannels);
      _fallbackExhaustedChannels.addAll(saved.fallbackExhaustedChannels);
      _fallbackOldestMessageByChannel.addAll(
        saved.fallbackOldestMessageByChannel,
      );
      _fallbackOldestDateByChannel.addAll(saved.fallbackOldestDateByChannel);
      _fallbackRecommendedChannels = List.of(saved.fallbackRecommendedChannels);
      _lastScrollOffset = saved.offset;
      _pendingScrollOffset = null;
    }
    _scroll = ScrollController(initialScrollOffset: _lastScrollOffset);
    // Only Following needs joined chats for its composer and mute filter.
    if (_scopedChannel == null && !view.forYou) _model.addListener(_onModel);
    _scroll.addListener(_onScroll);
    _tdSub = TdClient.shared
        .updatesOfAny([
          if (_following) 'updateMithkaNewsFeedRead',
          'updateNewMessage',
          'updateMessageContent',
          'updateMessageEdited',
          'updateMessageInteractionInfo',
          'updateMessageUnreadReactions',
          'updateDeleteMessages',
          'updateChatAddedToList',
          'updateChatRemovedFromList',
          'updateUser',
          'updateAccentColors',
          'updateProfileAccentColors',
        ])
        .listen(_handleTdUpdate);
    if (_scopedChannel == null && !view.forYou) _model.onAppear();
    _loadMe();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_current) return;
      if (saved is _MomentsHistorySnapshot && saved.posts.isNotEmpty) {
        _schedulePostMetadataHydration();
        unawaited(_loadChannelPosts(refresh: true, restoring: true));
      } else {
        unawaited(_loadChannelPosts());
      }
    });
    _scheduleScrollRestore();
  }

  @override
  void dispose() {
    if (_scroll.hasClients) {
      _channelMomentsScrollOffsets[_scrollSessionKey] = _scroll.offset;
      _lastScrollOffset = _scroll.offset;
    }
    view.historyStorage?.writeState(
      context,
      _MomentsHistorySnapshot(
        Map.of(_entries),
        _lastScrollOffset,
        _nonMutedOnly,
        List.of(_postableChannels),
        _nextOffset,
        _hasMore,
        _readPosition,
        _recommendationHead,
        useChannelHistoryFallback: _useChannelHistoryFallback,
        fallbackLoadedChannels: Set.of(_fallbackLoadedChannels),
        fallbackExhaustedChannels: Set.of(_fallbackExhaustedChannels),
        fallbackOldestMessageByChannel: Map.of(_fallbackOldestMessageByChannel),
        fallbackOldestDateByChannel: Map.of(_fallbackOldestDateByChannel),
        fallbackRecommendedChannels: List.of(_fallbackRecommendedChannels),
      ),
      identifier: _scrollSessionKey,
    );
    WidgetsBinding.instance.removeObserver(this);
    _readTimer?.cancel();
    _model.removeListener(_onModel);
    _model.dispose();
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _tdSub?.cancel();
    _refreshTimer?.cancel();
    _metadataHydrationTimer?.cancel();
    _windowHydrationTimer?.cancel();
    _replyController.dispose();
    _replyFocus.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _activeRoute =
        TickerMode.valuesOf(context).enabled &&
        ModalRoute.isCurrentOf(context) != false;
    _scheduleRead();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _scheduleRead();

  bool get _canReport =>
      _current &&
      _following &&
      !_useChannelHistoryFallback &&
      _activeRoute &&
      !_seekingAnchor &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
      _pendingScrollOffset == null;

  Widget _trackVisibleMessage(ChatMessage message, Widget child) {
    final chatId = message.chatId;
    if (chatId == null) return child;
    final key = ValueKey((this, chatId, message.id));
    return VisibilityDetector(
      key: key,
      onVisibilityChanged: (info) {
        if (!_current) return;
        if (info.visibleFraction > 0) {
          _visible[key] = _FeedPosition(message.date, chatId, message.id);
        } else {
          _visible.remove(key);
        }
        _scheduleRead();
      },
      child: child,
    );
  }

  void _scheduleRead() {
    _readTimer?.cancel();
    if (!_canReport || _visible.isEmpty || _sendingRead) return;
    _readTimer = Timer(const Duration(milliseconds: 500), _reportVisibleRead);
  }

  Future<void> _reportVisibleRead() async {
    if (!_canReport || _sendingRead) return;
    // A scroll or a clipped album tile can have a pending paint notification.
    VisibilityDetectorController.instance.notifyNow();
    _FeedPosition? newest;
    for (final position in _visible.values) {
      if (position.isAfter(_readPosition) && position.isAfter(newest)) {
        newest = position;
      }
    }
    if (newest == null) return;
    _sendingRead = true;
    try {
      final result = await TdClient.shared.queryForSlot({
        '@type': 'readMithkaNewsFeed',
        'position': {
          '@type': 'mithkaFeedPosition',
          'date': newest.date,
          'chat_id': newest.chatId,
          'message_id': newest.messageId,
        },
      }, widget.accountSlot);
      if (!_current || result.type != 'ok') return;
      if (newest.isAfter(_readPosition)) _readPosition = newest;
    } catch (_) {
      // A later visibility change, resume or refresh retries the unacknowledged position.
      return;
    } finally {
      _sendingRead = false;
    }
    _scheduleRead();
  }

  void _onScroll() {
    _scheduleRead();
    if (!_scroll.hasClients) return;
    _lastScrollOffset = _scroll.offset;
    _channelMomentsScrollOffsets[_scrollSessionKey] = _scroll.offset;
    if (!_seekingAnchor &&
        _canLoadOlder &&
        _scroll.position.extentAfter < 600) {
      _loadChannelPosts(loadOlder: true);
    }
  }

  void _scheduleScrollRestore() {
    if (_pendingScrollOffset == null || _scrollRestoreScheduled) return;
    _scrollRestoreScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollRestoreScheduled = false;
      if (!mounted || !_scroll.hasClients) return;
      final pending = _pendingScrollOffset;
      if (pending == null) return;
      final position = _scroll.position;
      // Initial history loads arrive asynchronously. Do not clamp a saved
      // position to the first short page; wait for the feed to finish loading
      // so reopening lands at the same history location.
      if (pending > position.maxScrollExtent && _loadingPosts) {
        _scheduleScrollRestore();
        return;
      }
      if (pending > position.maxScrollExtent && _canLoadOlder) {
        _loadChannelPosts(loadOlder: true);
        _scheduleScrollRestore();
        return;
      }
      final next = pending.clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      _scroll.jumpTo(next);
      _pendingScrollOffset = null;
      _scheduleRead();
      _channelMomentsScrollOffsets[_scrollSessionKey] = next;
    });
  }

  _MomentsFeedScrollAnchor? _captureFeedScrollAnchor() {
    if (!_scroll.hasClients) return null;
    final current = _scroll.offset;
    final viewportExtent = _scroll.position.viewportDimension;
    for (final post in _posts) {
      final key = _postKey(post);
      final render = key.currentContext?.findRenderObject();
      if (render == null || !render.attached) continue;
      final viewport = RenderAbstractViewport.of(render);
      final leading = viewport.getOffsetToReveal(render, 0).offset - current;
      final extent = render.paintBounds.height;
      if (leading + extent > 0 && leading < viewportExtent) {
        return _MomentsFeedScrollAnchor(key: key, leading: leading);
      }
    }
    return null;
  }

  void _restoreFeedScrollAnchor(
    _MomentsFeedScrollAnchor? anchor,
    double fallbackOffset,
  ) {
    if (fallbackOffset <= 0 ||
        !_scroll.hasClients ||
        _scroll.offset != fallbackOffset) {
      return;
    }
    _seekingAnchor = true;
    void restore(Duration _) {
      if (!_current || !_scroll.hasClients) {
        _seekingAnchor = false;
        return;
      }
      final position = _scroll.position;
      final render = anchor?.key.currentContext?.findRenderObject();
      var next = fallbackOffset;
      if (position.isScrollingNotifier.value) {
        // A gesture takes precedence over restoring the pre-refresh layout.
        _seekingAnchor = false;
        _scheduleRead();
        return;
      }
      if (render != null && render.attached) {
        final viewport = RenderAbstractViewport.of(render);
        next = viewport.getOffsetToReveal(render, 0).offset - anchor!.leading;
      } else if (anchor != null && _feedIndexByKey.containsKey(anchor.key)) {
        // After a large prepend, a lazy list has no RenderBox for the old
        // anchor. Move a viewport at a time until its actual bounds exist.
        final visible = _captureFeedScrollAnchor();
        final currentIndex = _feedIndexByKey[visible?.key];
        final targetIndex = _feedIndexByKey[anchor.key]!;
        if (currentIndex != null && currentIndex != targetIndex) {
          final direction = targetIndex > currentIndex ? 1 : -1;
          final step =
              (position.pixels + direction * position.viewportDimension).clamp(
                position.minScrollExtent,
                position.maxScrollExtent,
              );
          if (step != position.pixels) {
            _scroll.jumpTo(step);
            WidgetsBinding.instance.addPostFrameCallback(restore);
            return;
          }
        }
      }
      next = next.clamp(position.minScrollExtent, position.maxScrollExtent);
      _scroll.jumpTo(next);
      _seekingAnchor = false;
      _scheduleRead();
    }

    WidgetsBinding.instance.addPostFrameCallback(restore);
  }

  void _onModel() {
    _channelsCache = null;
    _invalidateFeed();
    if (mounted) setState(() {});
    _loadPostableChannels();
    if (_useChannelHistoryFallback && _hasUnloadedFallbackChannels) {
      if (_loadingPosts) {
        _pendingFallbackModelReload = true;
      } else {
        unawaited(_loadChannelPosts());
      }
    }
  }

  Future<void> _loadMe() async {
    try {
      final me = await TdClient.shared.queryForSlot({
        '@type': 'getMe',
      }, widget.accountSlot);
      if (!mounted) return;
      setState(() => _applyMe(me));
      unawaited(_loadPostableChannels());
    } catch (_) {}
  }

  void _applyMe(Map<String, dynamic> me) {
    final name = TDParse.userName(me).trim();
    _meUserId = me.int64('id');
    if (name.isNotEmpty) _meName = name;
    _mePhoto = TDParse.smallPhoto(me.obj('profile_photo'));
    _meAccentColorId = me.integer('accent_color_id') ?? -1;
    _meProfileAccentColorId = me.integer('profile_accent_color_id') ?? -1;
    _meProfileIconId = me.int64('profile_background_custom_emoji_id') ?? 0;
    _meEmojiStatusId = TDParse.emojiStatusCustomEmojiId(me.obj('emoji_status'));
    _meIsPremium = me.boolean('is_premium') ?? false;
  }

  void _applyServerReadPosition(Map<String, dynamic>? json) {
    final read = _FeedPosition.fromJson(json);
    if (read != null && read.isAfter(_readPosition)) _readPosition = read;
  }

  void _handleTdUpdate(Map<String, dynamic> update) {
    if (!_current) return;
    switch (update.type) {
      case 'updateMithkaNewsFeedRead':
        _applyServerReadPosition(update.obj('position'));

      case 'updateAccentColors':
      case 'updateProfileAccentColors':
        if (mounted) setState(() {});

      case 'updateNewMessage':
      case 'updateMessageContent':
      case 'updateMessageEdited':
      case 'updateMessageInteractionInfo':
      case 'updateMessageUnreadReactions':
      case 'updateDeleteMessages':
        if (!_touchesMomentsFeed(update)) return;
        _invalidateCachedInteractions(update);
        final chatId =
            update.int64('chat_id') ?? update.obj('message')?.int64('chat_id');
        if (update.type == 'updateDeleteMessages') {
          final deleted = update.int64Array('message_ids') ?? const [];
          for (final id in deleted) {
            _entries.remove((chatId, id));
          }
          _invalidateFeed();
          setState(() {});
        } else if (_scopedChannel != null ||
            (!view.forYou &&
                update.type == 'updateNewMessage' &&
                _lastScrollOffset < 1)) {
          _refreshTimer?.cancel();
          _refreshTimer = Timer(
            const Duration(milliseconds: 450),
            _refreshLatest,
          );
        } else {
          final id = update.int64('message_id');
          if (chatId != null &&
              id != null &&
              _entries.containsKey((chatId, id))) {
            unawaited(_reloadFeedMessage(chatId, id));
          }
          _schedulePostMetadataHydration();
        }

      case 'updateChatAddedToList':
      case 'updateChatRemovedFromList':
        if (_scopedChannel == null && !view.forYou) {
          _refreshTimer?.cancel();
          _refreshTimer = Timer(
            const Duration(milliseconds: 450),
            _refreshLatest,
          );
        }

      // A color, profile icon or status changed in another view or on another
      // device repaints the header straight away.
      case 'updateUser':
        final user = update.obj('user');
        if (user == null || _meUserId == null) return;
        if (user.int64('id') != _meUserId || !mounted) return;
        setState(() => _applyMe(user));
    }
  }

  // Message updates for EVERY chat flow through _handleTdUpdate. _channels is
  // a computed getter and the thread-target scan walks all loaded posts, so
  // doing both per update is an allocation storm during sync bursts — the
  // relevant chat ids are cached until the feed or channel set changes.
  Set<int>? _feedChatIds;

  Set<int> get _feedChatIdSet => _feedChatIds ??= {
    for (final chat in _channels) chat.id,
    for (final key in _entries.keys) key.$1,
    for (final post in _resolvedPosts)
      if (post.threadTarget != null) post.threadTarget!.chatId,
  };

  bool _touchesMomentsFeed(Map<String, dynamic> update) {
    final rawMessage = update.obj('message');
    final chatId = update.int64('chat_id') ?? rawMessage?.int64('chat_id');
    if (chatId == null) return true;
    return _feedChatIdSet.contains(chatId);
  }

  void _invalidateCachedInteractions(Map<String, dynamic> update) {
    final rawMessage = update.obj('message');
    final chatId = update.int64('chat_id') ?? rawMessage?.int64('chat_id');
    final messageId = update.int64('message_id') ?? rawMessage?.int64('id');
    if (chatId == null) return;
    for (final post in _resolvedPosts) {
      if (post.channel.id == chatId &&
          (messageId == null || post.message.id == messageId)) {
        post.likeNames = null;
        post.comments = null;
      }
      if (post.threadTarget?.chatId == chatId) {
        post.comments = null;
      }
    }
  }

  Future<void> _reloadFeedMessage(int chatId, int id) async {
    final key = (chatId, id);
    final previous = _entries[key];
    if (previous == null) return;
    try {
      final raw = await TdClient.shared.queryForSlot({
        '@type': 'getMessage',
        'chat_id': chatId,
        'message_id': id,
      }, widget.accountSlot);
      if (!_current || !identical(previous.message, _entries[key]?.message)) {
        return;
      }
      final message = TDParse.message(raw, isChannel: true);
      if (message == null) return;
      setState(() {
        _entries[key] = _feedEntry(message, _entries[key]?.post?.channel);
        _invalidateFeed();
      });
      _schedulePostMetadataHydration();
    } catch (_) {}
  }

  Future<void> _refreshLatest() => _loadChannelPosts(refresh: true);

  List<ChatSummary>? _channelsCache;

  List<ChatSummary> get _channels {
    final cached = _channelsCache;
    if (cached != null) return cached;
    final scoped = _scopedChannel;
    if (scoped != null) return _channelsCache = [scoped];
    final byId = <int, ChatSummary>{};
    for (final chat in [..._model.chats, ..._model.archived]) {
      if (chat.kind == ChatKind.channel) {
        byId[chat.id] = chat;
      }
    }
    return _channelsCache = byId.values.toList(growable: false);
  }

  // Keep grouped rows stable while their metadata is being hydrated.
  List<ChannelPost>? _postsCache;
  Map<Key, int>? _postIndexByKey;

  void _invalidateFeed() {
    _postsCache = null;
    _missingChatIds = null;
    _postIndexByKey = null;
    _feedChatIds = null;
  }

  List<ChannelPost> get _posts {
    final cached = _postsCache;
    if (cached != null) return cached;
    final muteStates = {
      if (_nonMutedOnly)
        for (final chat in _channels) chat.id: chat.isMuted,
    };
    final posts = _resolvedPosts
        .where(
          (post) =>
              !post.message.isService &&
              (!_nonMutedOnly ||
                  !(muteStates[post.channel.id] ?? post.channel.isMuted)) &&
              channelPostHasBody(post),
        )
        .toList();
    if (_scopedChannel != null) {
      posts.sort((a, b) => b.message.id.compareTo(a.message.id));
    } else if (_useChannelHistoryFallback) {
      posts.sort((a, b) {
        final date = b.message.date.compareTo(a.message.date);
        if (date != 0) return date;
        final id = b.message.id.compareTo(a.message.id);
        return id != 0 ? id : b.channel.id.compareTo(a.channel.id);
      });
    }
    return _postsCache = _groupPostAlbums(posts);
  }

  bool get _canLoadOlder {
    if (_loadFailed) return false;
    if (_useChannelHistoryFallback) {
      return _posts.length < _feedLimit &&
          _fallbackCandidateChannels().any(
            (chat) =>
                !_fallbackExhaustedChannels.contains(chat.id) &&
                !_fallbackFailedChannels.contains(chat.id),
          );
    }
    return _hasMore &&
        (_missingChats.isEmpty ||
            _resolvedPosts.isNotEmpty && _entries.length < _feedLimit) &&
        (_scopedChannel != null || _posts.length < _feedLimit);
  }

  GlobalKey _postKey(ChannelPost post) {
    final identity = 'post-${post.channel.id}-${post.message.id}';
    return _postWidgetKeys.putIfAbsent(identity, GlobalKey.new);
  }

  static const _composerHeaderKey = ValueKey('moments-composer-header');

  /// Feed-list index per child key (composer header at 0, posts at i+1), so
  /// keyed rows are reused when a refresh prepends new posts.
  Map<Key, int> get _feedIndexByKey => _postIndexByKey ??= <Key, int>{
    if (!view.forYou) _composerHeaderKey: 0,
    for (var i = 0; i < _posts.length; i++)
      _postKey(_posts[i]): i + (view.forYou ? 0 : 1),
  };

  List<ChannelPost> _groupPostAlbums(List<ChannelPost> posts) {
    final grouped = <ChannelPost>[];
    final albums = <String, List<ChannelPost>>{};
    final consumed = <String>{};
    for (final post in posts) {
      final key = _postAlbumKey(post);
      if (key != null) (albums[key] ??= <ChannelPost>[]).add(post);
    }
    for (final post in posts) {
      final key = _postAlbumKey(post);
      if (key == null) {
        grouped.add(post);
        continue;
      }
      if (!consumed.add(key)) continue;
      final album = albums[key] ?? const <ChannelPost>[];
      album.sort((a, b) {
        final date = a.message.date.compareTo(b.message.date);
        return date != 0 ? date : a.message.id.compareTo(b.message.id);
      });
      if (album.length <= 1) {
        grouped.add(post);
        continue;
      }
      final primary = album.reduce(
        (a, b) => a.message.date >= b.message.date ? a : b,
      );
      grouped.add(
        ChannelPost(
          channel: primary.channel,
          message: primary.message,
          accountSlot: primary.accountSlot,
          threadTarget: primary.threadTarget,
          authorName: primary.authorName,
          authorPhoto: primary.authorPhoto,
          likeNames: primary.likeNames,
          comments: primary.comments,
          messages: album.map((item) => item.message).toList(),
        ),
      );
    }
    return grouped;
  }

  String? _postAlbumKey(ChannelPost post) {
    final message = post.message;
    if (message.mediaAlbumId == 0 || !message.isAlbumVisualMedia) {
      return null;
    }
    return '${post.channel.id}:${message.mediaAlbumId}';
  }

  ChatSummary? get _selectedPostChannel {
    if (_postableChannels.isEmpty) return null;
    final selectedId = _selectedPostChannelId;
    if (selectedId != null) {
      for (final channel in _postableChannels) {
        if (channel.id == selectedId) return channel;
      }
    }
    return _postableChannels.first;
  }

  Future<void> _loadPostableChannels() async {
    final meId = _meUserId;
    if (view.forYou || meId == null || _loadingPostableChannels) return;
    final channels = _channels;
    final signature = '$meId:${channels.map((c) => c.id).join(',')}';
    if (signature == _postableSignature) return;
    _postableSignature = signature;
    _loadingPostableChannels = true;
    final postable = <ChatSummary>[];
    for (final channel in channels) {
      if (!_current) return;
      if (await _canPostToChannel(channel, meId, widget.accountSlot)) {
        postable.add(channel);
      }
    }
    _loadingPostableChannels = false;
    if (!mounted) return;
    setState(() {
      _postableChannels = postable;
      if (postable.isEmpty) {
        _selectedPostChannelId = null;
      } else if (_selectedPostChannelId == null ||
          !postable.any((c) => c.id == _selectedPostChannelId)) {
        _selectedPostChannelId = postable.first.id;
      }
    });
  }

  _FeedEntry _feedEntry(ChatMessage message, ChatSummary? channel) => (
    message: message,
    post: channel == null
        ? null
        : ChannelPost(
            channel: channel,
            message: message,
            accountSlot: widget.accountSlot,
          ),
  );

  void _logFeedFailure(String stage, Object error, StackTrace stack) {
    final feed = _scopedChannel != null
        ? 'channel'
        : view.forYou
        ? 'for-you'
        : 'following';
    // TDLib errors and exception strings can include user content. Keep only
    // source locations inside the app, never raw stacks or request arguments.
    final frames = RegExp(
      r'package:mithka/[\w/]+\.dart:\d+:\d+',
    ).allMatches(stack.toString()).take(4).map((match) => match[0]).join(' ');
    debugPrint(
      'Moments $feed $stage failed: ${error.runtimeType}'
      '${error is TdError ? ' code=${error.code}' : ''} $frames',
    );
  }

  Map<int, ChatSummary> get _knownChannels => {
    for (final post in _resolvedPosts) post.channel.id: post.channel,
    for (final chat in _channels) chat.id: chat,
  };

  Future<void> _loadFeedChats(
    Iterable<int> ids,
    Map<int, ChatSummary> chats,
  ) async {
    final slot = widget.accountSlot;
    final missing = ids.where((id) => !chats.containsKey(id)).toSet();
    await Future.wait(
      missing.map((id) async {
        try {
          final raw = await TdClient.shared.queryForSlot({
            '@type': 'getChat',
            'chat_id': id,
          }, slot);
          if (!_current) return;
          final chat = TDParse.chat(raw);
          if (chat == null || chat.id != id || chat.kind != ChatKind.channel) {
            throw const FormatException('Invalid feed channel');
          }
          chats[id] = chat;
        } catch (error, stack) {
          if (_current) _logFeedFailure('getChat', error, stack);
        }
      }),
    );
  }

  Future<void> _retryFeedChats() async {
    final chats = _knownChannels;
    await _loadFeedChats(_missingChats, chats);
    if (!_current) return;
    // Work from the live map so a concurrent deletion can't be undone.
    _entries.updateAll(
      (key, entry) =>
          entry.post == null ? _feedEntry(entry.message, chats[key.$1]) : entry,
    );
    _scheduleRead();
  }

  Future<void> _loadChannelPosts({
    bool loadOlder = false,
    bool refresh = false,
    bool restoring = false,
    bool retryChats = false,
  }) async {
    if (!_current || _loadingPosts || (loadOlder && !_hasMore)) return;
    final slot = widget.accountSlot;
    final scoped = _scopedChannel;
    final anchor = refresh || retryChats ? _captureFeedScrollAnchor() : null;
    final offset = _scroll.hasClients ? _scroll.offset : 0.0;
    setState(() {
      _loadingPosts = true;
      _refreshingLatest = refresh;
      _loadFailed = false;
    });
    try {
      if (retryChats) {
        await _retryFeedChats();
        if (!_current) return;
      } else if (scoped != null) {
        final page = await loadChannelHistory(
          query: (request) => TdClient.shared.queryForSlot(request, slot),
          chatId: scoped.id,
          fromMessageId: loadOlder ? _oldestMessageId : 0,
          wanted: _perChannelPageSize,
          knownNewestMessageId: refresh && _entries.isNotEmpty
              ? _entries.values.map((p) => p.message.id).reduce(math.max)
              : null,
          cancelled: () => !_current,
        );
        if (!_current) return;
        if (refresh && !page.reconnected) _entries.clear();
        for (final message in page.messages) {
          _entries[(scoped.id, message.id)] = _feedEntry(message, scoped);
        }
        if (!refresh || !page.reconnected) {
          _oldestMessageId = page.oldestMessageId ?? _oldestMessageId;
          _hasMore = !page.reachedStart;
        }
      } else if (_useChannelHistoryFallback) {
        await _loadFallbackChannelPosts(loadOlder: loadOlder, refresh: refresh);
        if (!_current) return;
      } else {
        try {
          await _loadNativePosts(
            loadOlder: loadOlder,
            refresh: refresh,
            restoring: restoring,
          );
        } catch (error, stack) {
          if (_current && isNativeMomentsFeedUnavailable(error)) {
            _logFeedFailure(
              loadOlder
                  ? 'page'
                  : refresh
                  ? 'refresh'
                  : 'initial',
              error,
              stack,
            );
            _useChannelHistoryFallback = true;
            _nextOffset = '';
            _readTimer?.cancel();
            await _loadFallbackChannelPosts(
              loadOlder: false,
              refresh: refresh && _entries.isNotEmpty,
            );
          } else {
            rethrow;
          }
        }
        if (!_current) return;
      }
      _invalidateFeed();
      _schedulePostMetadataHydration();
      if (refresh || retryChats) _restoreFeedScrollAnchor(anchor, offset);
    } catch (error, stack) {
      if (_current) {
        _logFeedFailure(
          loadOlder
              ? 'page'
              : refresh
              ? 'refresh'
              : 'initial',
          error,
          stack,
        );
        _loadFailed = true;
        _failedLoadingOlder = loadOlder;
      }
    } finally {
      if (_current) {
        setState(() {
          _loadingPosts = false;
          _refreshingLatest = false;
        });
        var triggeredFallbackReload = false;
        if (_pendingFallbackModelReload && _useChannelHistoryFallback) {
          _pendingFallbackModelReload = false;
          if (_hasUnloadedFallbackChannels) {
            triggeredFallbackReload = true;
            unawaited(_loadChannelPosts());
          }
        }
        if (!triggeredFallbackReload) {
          _scheduleScrollRestore();
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!_current ||
                !_canLoadOlder ||
                !_scroll.hasClients ||
                _pendingScrollOffset != null) {
              return;
            }
            if (_scroll.position.extentAfter < 600) {
              _loadChannelPosts(loadOlder: true);
            }
          });
        }
      }
    }
  }

  List<ChatSummary> _fallbackCandidateChannels() {
    if (view.forYou) return List.of(_fallbackRecommendedChannels);
    final candidates = _channels
        .where((chat) => !_nonMutedOnly || !chat.isMuted)
        .toList();
    candidates.sort((a, b) {
      final date = b.date.compareTo(a.date);
      return date != 0 ? date : b.id.compareTo(a.id);
    });
    return candidates;
  }

  Future<void> _loadRecommendedFallbackChannels({required bool refresh}) async {
    if (!view.forYou) return;
    if (_fallbackRecommendedChannels.isNotEmpty && !refresh) return;
    final slot = widget.accountSlot;
    final response = await TdClient.shared.queryForSlot({
      '@type': 'getRecommendedChats',
    }, slot);
    if (!_current) return;
    final ids = response.int64Array('chat_ids') ?? const <int>[];
    if (ids.isEmpty) {
      if (!refresh) _fallbackRecommendedChannels = const [];
      return;
    }
    final chats = {
      for (final chat in _fallbackRecommendedChannels) chat.id: chat,
      ..._knownChannels,
    };
    await _loadFeedChats(ids, chats);
    if (!_current) return;
    final resolved = <ChatSummary>[];
    final seen = <int>{};
    for (final id in ids) {
      if (!seen.add(id)) continue;
      final chat = chats[id];
      if (chat != null && chat.kind == ChatKind.channel) {
        resolved.add(chat);
      }
    }
    if (resolved.isNotEmpty || !refresh) {
      _fallbackRecommendedChannels = resolved;
    }
  }

  bool get _hasUnloadedFallbackChannels => _fallbackCandidateChannels()
      .take(_fallbackBatchChannels)
      .any(
        (chat) =>
            !_fallbackLoadedChannels.contains(chat.id) &&
            !_fallbackFailedChannels.contains(chat.id),
      );

  int? _newestLoadedMessageIdForChannel(int chatId) {
    int? newest;
    for (final entry in _entries.entries) {
      if (entry.key.$1 != chatId) continue;
      final id = entry.value.message.id;
      if (newest == null || id > newest) newest = id;
    }
    return newest;
  }

  Future<void> _loadFallbackChannelPosts({
    required bool loadOlder,
    required bool refresh,
  }) async {
    final slot = widget.accountSlot;
    if (view.forYou) {
      await _loadRecommendedFallbackChannels(refresh: refresh);
      if (!_current) return;
    }
    final candidates = _fallbackCandidateChannels();
    if (candidates.isEmpty) {
      _hasMore = !view.forYou && _model.isInitialLoading;
      return;
    }

    final targets = <ChatSummary>[];
    final seenTargetIds = <int>{};
    void addTarget(ChatSummary channel) {
      if (seenTargetIds.add(channel.id)) targets.add(channel);
    }

    if (refresh) {
      _fallbackFailedChannels.clear();
      for (final channel in candidates.take(_fallbackBatchChannels)) {
        addTarget(channel);
      }
      for (final channel in candidates) {
        if (targets.length >= _fallbackBatchChannels) break;
        if (_fallbackLoadedChannels.contains(channel.id)) addTarget(channel);
      }
    } else if (loadOlder) {
      final loadedOpen =
          candidates
              .where(
                (chat) =>
                    _fallbackLoadedChannels.contains(chat.id) &&
                    !_fallbackExhaustedChannels.contains(chat.id) &&
                    !_fallbackFailedChannels.contains(chat.id),
              )
              .toList()
            ..sort(
              (a, b) => (_fallbackOldestDateByChannel[b.id] ?? b.date)
                  .compareTo(_fallbackOldestDateByChannel[a.id] ?? a.date),
            );
      for (final channel in loadedOpen.take(_fallbackOlderChannels)) {
        addTarget(channel);
      }
      if (targets.length < _fallbackOlderChannels) {
        for (final channel in candidates) {
          if (targets.length >= _fallbackOlderChannels) break;
          if (!_fallbackLoadedChannels.contains(channel.id) &&
              !_fallbackFailedChannels.contains(channel.id)) {
            addTarget(channel);
          }
        }
      }
    } else {
      for (final channel in candidates.take(_fallbackBatchChannels)) {
        if (!_fallbackLoadedChannels.contains(channel.id) &&
            !_fallbackFailedChannels.contains(channel.id)) {
          addTarget(channel);
        }
      }
    }

    if (targets.isEmpty) {
      _hasMore = _fallbackCandidateChannels().any(
        (chat) =>
            !_fallbackExhaustedChannels.contains(chat.id) &&
            !_fallbackFailedChannels.contains(chat.id),
      );
      return;
    }

    var cursorIndex = 0;
    var succeeded = 0;
    var failed = 0;
    final workers = math.min(_fallbackConcurrency, targets.length);
    await Future.wait(
      List.generate(workers, (_) async {
        while (_current && cursorIndex < targets.length) {
          final channel = targets[cursorIndex++];
          final alreadyLoaded = _fallbackLoadedChannels.contains(channel.id);
          final pagingOlder = loadOlder && alreadyLoaded;
          final knownNewest = refresh && alreadyLoaded
              ? _newestLoadedMessageIdForChannel(channel.id)
              : null;
          try {
            final page = await loadChannelHistory(
              query: (request) => TdClient.shared.queryForSlot(request, slot),
              chatId: channel.id,
              fromMessageId: pagingOlder
                  ? (_fallbackOldestMessageByChannel[channel.id] ?? 0)
                  : 0,
              wanted: pagingOlder
                  ? _fallbackOlderWanted
                  : _fallbackInitialWanted,
              knownNewestMessageId: knownNewest,
              maxPages: _fallbackMaxPages,
              cancelled: () => !_current,
            );
            if (!_current) return;
            succeeded++;
            _fallbackLoadedChannels.add(channel.id);
            if (refresh && !page.reconnected && knownNewest != null) {
              _entries.removeWhere((key, _) => key.$1 == channel.id);
              _fallbackOldestMessageByChannel.remove(channel.id);
              _fallbackOldestDateByChannel.remove(channel.id);
              _fallbackExhaustedChannels.remove(channel.id);
            }
            for (final message in page.messages) {
              _entries[(channel.id, message.id)] = _feedEntry(message, channel);
            }
            if (!refresh || !page.reconnected || knownNewest == null) {
              final oldestId = page.oldestMessageId;
              if (oldestId != null) {
                final previous = _fallbackOldestMessageByChannel[channel.id];
                if (previous == null || oldestId < previous) {
                  _fallbackOldestMessageByChannel[channel.id] = oldestId;
                }
              }
              final oldestDate = page.oldestDate;
              if (oldestDate != null) {
                final previous = _fallbackOldestDateByChannel[channel.id];
                if (previous == null || oldestDate < previous) {
                  _fallbackOldestDateByChannel[channel.id] = oldestDate;
                }
              }
              if (page.reachedStart) {
                _fallbackExhaustedChannels.add(channel.id);
              }
            }
          } catch (error, stack) {
            failed++;
            _fallbackFailedChannels.add(channel.id);
            if (_current) _logFeedFailure('channelHistory', error, stack);
          }
        }
      }),
    );
    if (!_current) return;
    _hasMore = _fallbackCandidateChannels().any(
      (chat) =>
          !_fallbackExhaustedChannels.contains(chat.id) &&
          !_fallbackFailedChannels.contains(chat.id),
    );
    if (succeeded == 0 && failed > 0 && _entries.isEmpty) {
      _loadFailed = true;
      _failedLoadingOlder = loadOlder;
    }
  }

  Future<void> _loadNativePosts({
    required bool loadOlder,
    required bool refresh,
    required bool restoring,
  }) async {
    final slot = widget.accountSlot;
    final chats = _knownChannels;
    final fresh = <(int, int), _FeedEntry>{};

    // A refreshed head can resolve the channel of an older, retained post.
    // Reuse those details without replacing live rows or fetching another page.
    void retain(MapEntry<(int, int), _FeedEntry> entry) {
      fresh.putIfAbsent(entry.key, () {
        final channel = chats[entry.key.$1];
        if (entry.value.post != null || channel == null) return entry.value;
        return _feedEntry(entry.value.message, channel);
      });
    }

    // Automatic pagination must not repeatedly query a missing channel.
    final attempted = <int>{if (loadOlder) ..._missingChats};
    final seenCursors = <String>{};
    final oldest = _entries.entries.lastOrNull;
    var cursor = loadOlder ? _nextOffset : '';
    Set<(int, int)>? recommendationHead;
    var hasNewRecommendations = false;
    // Collect the refresh before replacing any rows. A failed continuation
    // leaves the displayed window and its pagination cursor intact.
    while (_current && (view.forYou || seenCursors.add(cursor))) {
      final previousSize = fresh.length;
      final response = await TdClient.shared.queryForSlot({
        '@type': 'getMithkaNewsFeed',
        'for_you': view.forYou,
        'offset': cursor,
        'limit': _perChannelPageSize,
      }, slot);
      if (!_current) return;
      if (_following) _applyServerReadPosition(response.obj('read_position'));
      final raw = response['messages'];
      if (raw is! List ||
          response.type != null && response.type != 'mithkaNewsFeed') {
        throw const FormatException('Invalid feed response');
      }
      final messages = <(int, int), ChatMessage>{};
      for (final item in raw) {
        if (item is! Map<String, dynamic>) {
          throw const FormatException('Invalid feed item');
        }
        final message = TDParse.message(item, isChannel: true);
        final id = message?.chatId;
        if (message == null || message.id <= 0 || id == null || id == 0) {
          throw const FormatException('Missing feed message identity');
        }
        messages[(id, message.id)] = message;
      }
      await _loadFeedChats(
        messages.keys.map((key) => key.$1).where(attempted.add),
        chats,
      );
      if (!_current) return;
      (int, int)? overlap;
      for (final entry in messages.entries) {
        final key = entry.key;
        if (_entries.containsKey(key)) overlap = key;
        fresh[key] = _feedEntry(entry.value, chats[key.$1]);
      }
      if (view.forYou) {
        if (!loadOlder) recommendationHead ??= fresh.keys.toSet();
        hasNewRecommendations =
            fresh.length > previousSize &&
            (!loadOlder || fresh.keys.any((key) => !_entries.containsKey(key)));
        if (restoring &&
            hasNewRecommendations &&
            fresh.length < _entries.length) {
          continue;
        }
        break;
      }
      cursor = response.str('next_offset') ?? '';
      if (!refresh ||
          oldest == null ||
          cursor.isEmpty ||
          seenCursors.contains(cursor)) {
        break;
      }
      if (restoring) {
        // Edits and deletions could have arrived anywhere in the cached range
        // while the view was closed. Re-read through its oldest post.
        if (fresh.containsKey(oldest.key) ||
            fresh.isNotEmpty &&
                fresh.values.last.message.date < oldest.value.message.date) {
          break;
        }
      } else if (overlap != null) {
        final tail = _entries.entries
            .skipWhile((entry) => entry.key != overlap)
            .skip(1);
        if (tail.isNotEmpty) {
          for (final entry in tail) {
            retain(entry);
          }
          _entries
            ..clear()
            ..addAll(fresh);
          _scheduleRead();
          return; // Keep the cursor belonging to the retained tail.
        }
        break;
      }
    }
    if (!_current) return;
    if (view.forYou) {
      _hasMore = hasNewRecommendations;
      if (!loadOlder) {
        // For You has no cursor. Keep previously paged recommendations after
        // the newly ranked head, but retire superseded first-batch entries.
        if (refresh && !restoring) {
          for (final entry in _entries.entries) {
            if (!_recommendationHead.contains(entry.key)) {
              retain(entry);
            }
          }
        }
        _recommendationHead = recommendationHead ?? const {};
      }
    } else {
      _hasMore = cursor.isNotEmpty && !seenCursors.contains(cursor);
    }
    if (!loadOlder) _entries.clear();
    _entries.addAll(fresh);
    _nextOffset = cursor;
    _scheduleRead();
  }

  void _toggleNonMutedOnly() {
    setState(() {
      _nonMutedOnly = !_nonMutedOnly;
      _invalidateFeed();
    });
    if (_canLoadOlder && _posts.isEmpty) _loadChannelPosts(loadOlder: true);
  }

  // Hydration resolves one post at a time; a setState here rebuilt every
  // visible row (each one re-laying out its rich text) on nearly every frame
  // of the settle window. Bumping the revision repaints just that row.
  void _notifyPost(ChannelPost post) {
    if (!mounted) return;
    post.revision.value++;
  }

  void _schedulePostMetadataHydration() {
    _metadataHydrationTimer?.cancel();
    _metadataHydrationTimer = Timer(const Duration(milliseconds: 220), () {
      if (!mounted) return;
      _hydratePosts([
        ..._posts.take(_metadataHydrationLimit),
        ..._takeHydrationWindow(),
      ]);
    });
  }

  /// Rows past the head hydrate as they are built: a window around the first
  /// row built outside the previous window. A channel's own feed is read far
  /// deeper than the head.
  void _noteBuiltPost(int index) {
    if (index < _metadataHydrationLimit ||
        (index >= _hydratedWindowStart && index < _hydratedWindowEnd)) {
      return;
    }
    _lastBuiltPostIndex = index;
    _windowHydrationTimer?.cancel();
    _windowHydrationTimer = Timer(const Duration(milliseconds: 220), () {
      if (mounted) _hydratePosts(_takeHydrationWindow());
    });
  }

  List<ChannelPost> _takeHydrationWindow() {
    final feed = _posts;
    _hydratedWindowStart = math.max(
      _metadataHydrationLimit,
      _lastBuiltPostIndex - 30,
    );
    _hydratedWindowEnd = math.min(feed.length, _lastBuiltPostIndex + 20);
    if (_hydratedWindowStart >= _hydratedWindowEnd) return const [];
    return feed.sublist(_hydratedWindowStart, _hydratedWindowEnd);
  }

  void _hydratePosts(List<ChannelPost> posts) {
    if (posts.isEmpty) return;
    _loadAuthors(posts);
    _loadForwardAttributions(posts);
    _loadReplyQuotes(posts);
    _loadLikeNames(posts);
    _loadThreadTargets(posts);
    _loadComments(posts);
  }

  void _loadReplyQuotes(List<ChannelPost> posts) {
    for (final post in posts) {
      final message = post.message;
      final replyToMessageId = message.replyToMessageId;
      if (replyToMessageId == null || message.replyToPreview != null) {
        continue;
      }
      final key = '${post.channel.id}:${message.id}:$replyToMessageId';
      if (_loadingReplyQuotes.contains(key)) continue;
      _loadingReplyQuotes.add(key);
      _resolveReplyQuote(post, key);
    }
  }

  final Map<String, Future<String?>> _forwardNames = {};

  void _loadForwardAttributions(List<ChannelPost> posts) {
    for (final post in posts) {
      for (final message in post.messages) {
        if (message.forwardOrigin?.trim().isNotEmpty == true) continue;
        final userId = message.forwardFromUserId;
        final chatId = message.forwardFromChatId;
        if (userId == null && chatId == null) continue;
        final key = '${post.accountSlot}:$userId:$chatId';
        final pending = _forwardNames.putIfAbsent(key, () async {
          try {
            final raw = await TdClient.shared.queryForSlot({
              '@type': userId != null ? 'getUser' : 'getChat',
              if (userId != null) 'user_id': userId else 'chat_id': chatId,
            }, post.accountSlot);
            return userId != null ? TDParse.userName(raw) : raw.str('title');
          } catch (_) {
            return null;
          }
        });
        unawaited(
          pending.then((name) {
            if (name == null || name.trim().isEmpty) {
              _forwardNames.remove(key);
              return;
            }
            message.forwardOrigin = name;
            _notifyPost(post);
          }),
        );
      }
    }
  }

  Future<void> _resolveReplyQuote(ChannelPost post, String key) async {
    final message = post.message;
    final replyToMessageId = message.replyToMessageId;
    if (replyToMessageId == null) {
      _loadingReplyQuotes.remove(key);
      return;
    }
    try {
      final raw = await TdClient.shared.queryForSlot({
        '@type': 'getMessage',
        'chat_id': post.channel.id,
        'message_id': replyToMessageId,
      }, post.accountSlot);
      final quoted = TDParse.message(raw);
      if (quoted == null) return;
      message.replyToPreview = _replyPreview(quoted);
      message.replyToImage = quoted.previewImage;
      message.replyToImageWidth = quoted.imageWidth;
      message.replyToImageHeight = quoted.imageHeight;
      message.replyToSender =
          await _senderName(quoted, accountSlot: post.accountSlot) ??
          post.channel.title;
    } catch (_) {
      message.replyToPreview ??= '';
      message.replyToSender ??= post.channel.title;
    } finally {
      _loadingReplyQuotes.remove(key);
      _notifyPost(post);
    }
  }

  void _loadComments(List<ChannelPost> posts) {
    for (final post in posts) {
      if (post.message.commentCount <= 0) continue;
      final key = '${post.channel.id}:${post.message.id}';
      if (_loadingComments.contains(key) || post.comments != null) continue;
      _loadingComments.add(key);
      _loadCommentsForPost(post, key);
    }
  }

  void _loadThreadTargets(List<ChannelPost> posts) {
    for (final post in posts) {
      if (post.threadTarget != null) continue;
      final key = '${post.channel.id}:${post.message.id}';
      if (_loadingThreadTargets.contains(key)) continue;
      _loadingThreadTargets.add(key);
      _resolveThreadTarget(post, key);
    }
  }

  Future<ChannelPostThreadTarget?> _resolveThreadTarget(
    ChannelPost post, [
    String? loadingKey,
  ]) async {
    if (post.threadTarget != null) return post.threadTarget;
    final key = loadingKey ?? '${post.channel.id}:${post.message.id}';
    var shouldNotify = false;
    try {
      try {
        final properties = await TdClient.shared.queryForSlot({
          '@type': 'getMessageProperties',
          'chat_id': post.channel.id,
          'message_id': post.message.id,
        }, post.accountSlot);
        if (properties.boolean('can_get_message_thread') == false) return null;
      } catch (_) {}
      final target = await _fetchChannelPostThreadTarget(post);
      if (target == null) return null;
      post.threadTarget = target;
      shouldNotify = true;
      return target;
    } catch (_) {
      return null;
    } finally {
      _loadingThreadTargets.remove(key);
      if (shouldNotify) _notifyPost(post);
    }
  }

  Future<void> _loadCommentsForPost(ChannelPost post, String key) async {
    try {
      final target = await _resolveThreadTarget(post);
      final response = await TdClient.shared.queryForSlot(
        channelPostCommentsRequest(post: post, target: target, limit: 5),
        post.accountSlot,
      );
      final rawMessages =
          response.objects('messages') ?? const <Map<String, dynamic>>[];
      final entries = <_LoadedPostComment>[];
      for (final raw in rawMessages) {
        final message = TDParse.message(raw);
        if (message == null ||
            message.isService ||
            message.id == post.message.id ||
            message.id == target?.messageThreadId ||
            _commentText(message).isEmpty) {
          continue;
        }
        entries.add(
          _LoadedPostComment(
            chatId: raw.int64('chat_id') ?? post.channel.id,
            message: message,
          ),
        );
      }
      entries.sort((a, b) => a.message.date.compareTo(b.message.date));
      final comments = <ChannelPostComment>[];
      for (final entry in entries.take(4)) {
        final message = entry.message;
        final senderName = await _senderName(
          message,
          accountSlot: post.accountSlot,
        );
        comments.add(
          ChannelPostComment(
            chatId: entry.chatId,
            messageId: message.id,
            senderName:
                senderName ?? AppStrings.t(AppStringKeys.topicChatUsers),
            text: _commentText(message),
            entities: _commentEntities(message),
          ),
        );
      }
      post.comments = comments;
    } catch (_) {
      post.comments = const [];
    } finally {
      _loadingComments.remove(key);
      _notifyPost(post);
    }
  }

  String _commentText(ChatMessage message) {
    // A comment can be a photo or a file with no caption; the raw text is
    // empty there, so the row names its kind like every other preview does.
    return messagePreviewText(message).trim();
  }

  String _replyPreview(ChatMessage message) {
    final text = messagePreviewText(message).trim();
    return text.isEmpty
        ? AppStrings.t(AppStringKeys.chatSearchMessageResultLabel)
        : text;
  }

  List<MessageTextEntity> _commentEntities(ChatMessage message) {
    // The comment text is shown trimmed; keep the formatting by re-addressing
    // the entities to the trimmed string instead of dropping them all.
    return trimTextForDisplay(message.text, message.textEntities).entities;
  }

  void _loadLikeNames(List<ChannelPost> posts) {
    for (final post in posts) {
      if (_reactionCount(post.message) <= 0) continue;
      final key = '${post.channel.id}:${post.message.id}';
      if (_loadingLikeNames.contains(key) || post.likeNames != null) continue;
      _loadingLikeNames.add(key);
      _loadLikeNamesForPost(post, key);
    }
  }

  void _loadAuthors(List<ChannelPost> posts) {
    for (final post in posts) {
      if (_isChannelSelfPost(post)) {
        post.authorName = null;
        post.authorPhoto = null;
        continue;
      }
      if (post.authorName != null) continue;
      _resolvePostAuthor(post);
    }
  }

  Future<void> _resolvePostAuthor(ChannelPost post) async {
    if (_isChannelSelfPost(post)) {
      post.authorName = null;
      post.authorPhoto = null;
      return;
    }
    final senderId = post.message.senderId;
    final previousName = post.authorName;
    final previousPhoto = post.authorPhoto;
    try {
      if (senderId != null && senderId > 0) {
        final user = await TdClient.shared.queryForSlot({
          '@type': 'getUser',
          'user_id': senderId,
        }, post.accountSlot);
        final name = TDParse.userName(user).trim();
        if (name.isNotEmpty) post.authorName = name;
        post.authorPhoto = TDParse.smallPhoto(user.obj('profile_photo'));
      } else if (senderId != null && senderId < 0) {
        final chat = await TdClient.shared.queryForSlot({
          '@type': 'getChat',
          'chat_id': senderId,
        }, post.accountSlot);
        final name = chat.str('title')?.trim();
        if (name != null && name.isNotEmpty) post.authorName = name;
        post.authorPhoto = TDParse.smallPhoto(chat.obj('photo'));
      } else {
        final title = post.message.senderTitle?.trim();
        if (title != null && title.isNotEmpty) {
          post.authorName = title;
        }
      }
    } catch (_) {}
    // Anonymous channel posts resolve to the same nothing they started with.
    if (post.authorName == previousName && post.authorPhoto == previousPhoto) {
      return;
    }
    _notifyPost(post);
  }

  Future<void> _loadLikeNamesForPost(ChannelPost post, String key) async {
    try {
      final response = await TdClient.shared.queryForSlot({
        '@type': 'getMessageAddedReactions',
        'chat_id': post.channel.id,
        'message_id': post.message.id,
        'reaction_type': {'@type': 'reactionTypeEmoji', 'emoji': '👍'},
        'offset': '',
        'limit': 4,
      }, post.accountSlot);
      final raw =
          response.objects('added_reactions') ??
          response.objects('reactions') ??
          const <Map<String, dynamic>>[];
      final names = <String>[];
      for (final item in raw) {
        final name = await _reactionSenderName(
          item.obj('sender_id'),
          accountSlot: post.accountSlot,
        );
        if (name != null && !names.contains(name)) names.add(name);
      }
      post.likeNames = names;
    } catch (_) {
      post.likeNames = const [];
    } finally {
      _loadingLikeNames.remove(key);
      _notifyPost(post);
    }
  }

  Future<String?> _reactionSenderName(
    Map<String, dynamic>? sender, {
    int? accountSlot,
  }) async {
    final slot = accountSlot ?? TdClient.shared.activeSlot;
    try {
      switch (sender?.type) {
        case 'messageSenderUser':
          final userId = sender?.int64('user_id');
          if (userId == null) return null;
          final user = await TdClient.shared.queryForSlot({
            '@type': 'getUser',
            'user_id': userId,
          }, slot);
          final name = TDParse.userName(user).trim();
          return name.isEmpty ? null : name;
        case 'messageSenderChat':
          final chatId = sender?.int64('chat_id');
          if (chatId == null) return null;
          final chat = await TdClient.shared.queryForSlot({
            '@type': 'getChat',
            'chat_id': chatId,
          }, slot);
          final name = chat.str('title')?.trim();
          return name == null || name.isEmpty ? null : name;
      }
    } catch (_) {}
    return null;
  }

  Future<String?> _senderName(ChatMessage message, {int? accountSlot}) async {
    final slot = accountSlot ?? TdClient.shared.activeSlot;
    final senderId = message.senderId;
    if (senderId == null) {
      final title = message.senderTitle?.trim();
      return title != null && title.isNotEmpty ? title : null;
    }
    try {
      if (senderId > 0) {
        final user = await TdClient.shared.queryForSlot({
          '@type': 'getUser',
          'user_id': senderId,
        }, slot);
        final name = TDParse.userName(user).trim();
        return name.isEmpty ? null : name;
      }
      final chat = await TdClient.shared.queryForSlot({
        '@type': 'getChat',
        'chat_id': senderId,
      }, slot);
      final name = chat.str('title')?.trim();
      return name == null || name.isEmpty ? null : name;
    } catch (_) {
      final title = message.senderTitle?.trim();
      return title != null && title.isNotEmpty ? title : null;
    }
  }

  int _reactionCount(ChatMessage message) =>
      message.reactions.fold<int>(0, (sum, reaction) => sum + reaction.count);

  void _beginReply(ChannelPost post) {
    setState(() {
      _replyPost = post;
      _replyController.clear();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _replyFocus.requestFocus();
    });
  }

  void _beginReplyFromInline(ChannelPost post, BuildContext anchorContext) {
    _beginReply(post);
    _hideInlineReplyBehindComposer(anchorContext);
  }

  Future<void> _hideInlineReplyBehindComposer(
    BuildContext anchorContext,
  ) async {
    await Future<void>.delayed(const Duration(milliseconds: 320));
    if (!mounted || !_scroll.hasClients) return;
    if (!anchorContext.mounted) return;
    final box = anchorContext.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final media = MediaQuery.of(context);
    final bottomHiddenTop = media.size.height - media.viewInsets.bottom - 92;
    final bottom = box.localToGlobal(Offset.zero).dy + box.size.height;
    if (bottom >= bottomHiddenTop) return;
    final delta = bottomHiddenTop - bottom + 6;
    final next = (_scroll.offset - delta).clamp(
      _scroll.position.minScrollExtent,
      _scroll.position.maxScrollExtent,
    );
    if ((next - _scroll.offset).abs() < 1) return;
    unawaited(
      _scroll.animateTo(
        next,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  bool _sendingReply = false;

  Future<void> _sendQuickReply() async {
    final post = _replyPost;
    final text = _replyController.text.trim();
    if (post == null || text.isEmpty || _sendingReply) return;
    _sendingReply = true;
    try {
      final target = await _resolveThreadTarget(post);
      if (target == null) {
        if (mounted) {
          showToast(context, AppStringKeys.momentsReplyUnavailable);
        }
        return;
      }
      await _sendThreadReply(target, text, accountSlot: post.accountSlot);
      _replyController.clear();
      if (mounted) showToast(context, AppStringKeys.momentsReplied);
    } catch (e) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.momentsReplyFailed, {'value1': e}),
        );
      }
    } finally {
      _sendingReply = false;
    }
  }

  Future<void> _sendThreadReply(
    ChannelPostThreadTarget target,
    String text, {
    int? accountSlot,
  }) async {
    final slot = accountSlot ?? TdClient.shared.activeSlot;
    final content = {
      '@type': 'inputMessageText',
      'text': {'@type': 'formattedText', 'text': text},
    };
    try {
      await TdClient.shared.queryForSlot({
        '@type': 'sendMessage',
        'chat_id': target.chatId,
        'topic_id': {
          '@type': 'messageTopicThread',
          'message_thread_id': target.messageThreadId,
        },
        'input_message_content': content,
      }, slot);
    } catch (_) {
      await TdClient.shared.queryForSlot({
        '@type': 'sendMessage',
        'chat_id': target.chatId,
        'reply_to': {
          '@type': 'inputMessageReplyToMessage',
          'message_id': target.messageThreadId,
        },
        'input_message_content': content,
      }, slot);
    }
  }

  Future<void> _openNewPostComposer() async {
    final sent = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ChannelPostComposerView(
          channels: _postableChannels,
          initialChannel: _selectedPostChannel,
        ),
      ),
    );
    if (sent == true) {
      _refreshAfterPost();
    }
  }

  void _openPostDetail(ChannelPost post) {
    final detail = ChannelPostDetailView(
      post: post,
      showBackButton: view.onOpenDetail == null,
    );
    if (view.onOpenDetail != null) {
      view.onOpenDetail!(detail);
      return;
    }
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => detail));
  }

  void _openSearch() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ChannelMomentsSearchView(
          channels: _channels,
          meName: _meName,
          mePhoto: _mePhoto,
        ),
      ),
    );
  }

  void _refreshAfterPost() => unawaited(_refreshLatest());

  /// Telegram's profile color for the signed-in user, or their name color when
  /// no profile color is set. A single channel keeps its photo background.
  List<Color>? _profileHeaderColors(BuildContext context) {
    if (_scopedChannel != null) return null;
    final client = TdClient.shared;
    return profileHeaderColors(
          profileAccentColorId: _meProfileAccentColorId,
          accentColorId: _meAccentColorId >= 0
              ? _meAccentColorId
              : (_meUserId ?? 0) % 7,
          dark: Theme.of(context).brightness == Brightness.dark,
          profileAccentColors: client.latestProfileAccentColorsUpdate,
          accentColors: client.latestAccentColorsUpdate,
        ) ??
        [AppTheme.brand];
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final posts = _posts;
    final useDesktopLayout = isDesktopTargetPlatform();
    final scoped = _scopedChannel;
    return Material(
      color: c.groupedBackground,
      child: Column(
        children: [
          NavHeader(
            title:
                scoped?.title ??
                (view.forYou ? AppStringKeys.momentsForYou : view.title).l10n(
                  context,
                ),
            onBack: view.isRootTab ? null : () => Navigator.of(context).pop(),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Muting filters which channels merge; one channel has none.
                if (scoped == null && !view.forYou) ...[
                  AppInteractiveSurface(
                    onTap: _toggleNonMutedOnly,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(8, 8, 0, 8),
                      child: Icon(
                        _nonMutedOnly
                            ? HeroAppIcons.solidBell.data
                            : HeroAppIcons.bell.data,
                        size: 24,
                        color: _nonMutedOnly ? AppTheme.brand : c.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.lg),
                ],
                LabeledTap(
                  label: AppStrings.t(AppStringKeys.groupAdminRefresh),
                  key: const ValueKey('moments-refresh-latest'),
                  onTap: _refreshingLatest ? null : _refreshLatest,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 0, 8),
                    child: AppIcon(
                      HeroAppIcons.arrowsRotate,
                      size: 22,
                      color: _refreshingLatest ? c.textTertiary : c.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.lg),
                if (!view.forYou)
                  LabeledTap(
                    label: AppStrings.t(AppStringKeys.topicChatSearch),
                    onTap: _openSearch,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 0, 8),
                      child: AppIcon(
                        HeroAppIcons.magnifyingGlass,
                        size: 25,
                        color: c.textPrimary,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(child: _feed(posts, useDesktopLayout: useDesktopLayout)),
          if (_replyPost != null) _quickReplyBar(),
        ],
      ),
    );
  }

  Widget _feed(List<ChannelPost> posts, {required bool useDesktopLayout}) {
    final c = context.colors;
    final headerCount = view.forYou ? 0 : 1;
    final showRetry = _loadFailed || _missingChats.isNotEmpty;
    final list = ListView.builder(
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: useDesktopLayout
          ? const EdgeInsets.symmetric(vertical: AppSpacing.lg)
          : EdgeInsets.zero,
      itemCount:
          headerCount + posts.length + (posts.isEmpty || showRetry ? 1 : 0),
      findChildIndexCallback: (key) => _feedIndexByKey[key],
      itemBuilder: (context, i) {
        if (headerCount == 1 && i == 0) {
          // A channel's own feed is headed by the channel, like a profile.
          final scoped = _scopedChannel;
          final composer = _MomentsComposerHeader(
            name: scoped?.title ?? _meName,
            photo: scoped == null ? _mePhoto : scoped.photo,
            backgroundColor: AppTheme.brand.withValues(
              alpha: Theme.of(context).brightness == Brightness.dark
                  ? 0.25
                  : 0.13,
            ),
            profileColors: _profileHeaderColors(context),
            profileIconId: scoped == null ? _meProfileIconId : 0,
            emojiStatusId: scoped == null ? _meEmojiStatusId : 0,
            isPremium: scoped == null && _meIsPremium,
            canCompose: _postableChannels.isNotEmpty,
            onCompose: _openNewPostComposer,
          );
          return KeyedSubtree(
            key: _composerHeaderKey,
            child: useDesktopLayout ? _desktopFeedCard(composer) : composer,
          );
        }
        if (showRetry && i == headerCount + posts.length) {
          return Center(
            child: AppInteractiveSurface(
              onTap: () => _loadFailed
                  ? _loadChannelPosts(
                      loadOlder: _failedLoadingOlder,
                      refresh: !_failedLoadingOlder,
                    )
                  : _loadChannelPosts(retryChats: true),
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Text(
                  '${AppStringKeys.momentsFeedLoadFailed.l10n(context)} · ${AppStringKeys.groupManagementRetry.l10n(context)}',
                  style: TextStyle(color: AppTheme.brand),
                ),
              ),
            ),
          );
        }
        if (posts.isEmpty) {
          final empty = SizedBox(height: 260, child: _empty());
          return useDesktopLayout ? _desktopFeedCard(empty) : empty;
        }
        final index = i - headerCount;
        final post = posts[index];
        _noteBuiltPost(index);
        // Listening to the post's own revision keeps metadata hydration from
        // rebuilding (and re-laying out the rich text of) every other row.
        final row = ValueListenableBuilder<int>(
          valueListenable: post.revision,
          builder: (context, _, _) => ChannelPostRow(
            post: post,
            meName: _meName,
            mePhoto: _mePhoto,
            albumTileBuilder: _following && post.messages.length > 1
                ? _trackVisibleMessage
                : null,
            onOpenPost: _openPostDetail,
            onComment: _beginReplyFromInline,
          ),
        );
        final tracked = _following && post.messages.length == 1
            ? _trackVisibleMessage(post.message, row)
            : row;
        return KeyedSubtree(
          key: _postKey(post),
          child: useDesktopLayout
              ? _desktopFeedCard(tracked)
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    tracked,
                    if (index + 1 < posts.length)
                      const InsetDivider(leadingInset: 0),
                  ],
                ),
        );
      },
    );
    final refreshable = RefreshIndicator(
      onRefresh: _refreshLatest,
      color: AppTheme.brand,
      backgroundColor: c.background,
      notificationPredicate: (notification) => notification.depth == 0,
      child: list,
    );
    if (!useDesktopLayout) {
      return ColoredBox(color: c.background, child: refreshable);
    }
    return MomentsDesktopFeedLane(child: refreshable);
  }

  Widget _desktopFeedCard(Widget child) {
    final c = context.colors;
    final media = MediaQuery.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        0,
        AppSpacing.lg,
        AppSpacing.md,
      ),
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: c.background,
          borderRadius: BorderRadius.circular(AppRadius.card),
          border: Border.all(color: c.divider, width: AppMetric.divider),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(
                alpha: Theme.of(context).brightness == Brightness.dark
                    ? 0.16
                    : 0.035,
              ),
              blurRadius: 14,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: LayoutBuilder(
          builder: (context, constraints) => MediaQuery(
            data: media.copyWith(
              size: Size(constraints.maxWidth, media.size.height),
            ),
            child: child,
          ),
        ),
      ),
    );
  }

  Widget _quickReplyBar() {
    final c = context.colors;
    final post = _replyPost!;
    return Material(
      color: c.navBar,
      child: SafeArea(
        top: false,
        child: Container(
          decoration: BoxDecoration(
            color: c.navBar,
            border: Border(top: BorderSide(color: c.divider, width: 0.5)),
          ),
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  AppIcon(
                    HeroAppIcons.faceSmile,
                    size: 24,
                    color: c.textPrimary,
                  ),
                  const SizedBox(width: 18),
                  AppIcon(HeroAppIcons.font, size: 24, color: c.textPrimary),
                  const SizedBox(width: 18),
                  AppIcon(HeroAppIcons.image, size: 24, color: c.textPrimary),
                  const SizedBox(width: 18),
                  AppIcon(HeroAppIcons.at, size: 24, color: c.textPrimary),
                  const Spacer(),
                  LabeledTap(
                    label: AppStrings.t(AppStringKeys.confirmCancel),
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    onTap: () {
                      setState(() => _replyPost = null);
                      _replyFocus.unfocus();
                    },
                    child: AppIcon(
                      HeroAppIcons.xmark,
                      size: 20,
                      color: c.textTertiary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                constraints: const BoxConstraints(minHeight: 38),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: c.insetFill,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: EnterToSend(
                        controller: _replyController,
                        onSend: _sendQuickReply,
                        child: TextField(
                          controller: _replyController,
                          focusNode: _replyFocus,
                          minLines: 1,
                          maxLines: 3,
                          textInputAction: EnterToSend.action,
                          onSubmitted: (_) => _sendQuickReply(),
                          style: TextStyle(fontSize: 16, color: c.textPrimary),
                          decoration: InputDecoration(
                            border: InputBorder.none,
                            isCollapsed: true,
                            hintText: AppStrings.t(
                              AppStringKeys.momentsReplyToPlaceholder,
                              {'value1': post.channel.title},
                            ),
                            hintStyle: TextStyle(color: c.textTertiary),
                          ),
                        ),
                      ),
                    ),
                    LabeledTap(
                      label: AppStrings.t(AppStringKeys.composerSend),
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      onTap: _sendQuickReply,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 10),
                        child: ListenableBuilder(
                          listenable: _replyController,
                          builder: (context, _) => AppIcon(
                            HeroAppIcons.paperPlane,
                            size: 22,
                            color: AppTheme.brand.withValues(
                              alpha: _replyController.text.trim().isEmpty
                                  ? 0.4
                                  : 1,
                            ),
                          ),
                        ),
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

  Widget _empty() {
    final c = context.colors;
    final loading =
        _loadingPosts ||
        (_useChannelHistoryFallback &&
            !view.forYou &&
            _channels.isEmpty &&
            _model.isInitialLoading);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          loading
              ? const AppActivityIndicator(size: 24)
              : AppIcon(
                  HeroAppIcons.towerBroadcast,
                  size: 46,
                  color: AppTheme.brand,
                ),
          const SizedBox(height: 12),
          Text(
            (loading
                    ? AppStrings.t(AppStringKeys.channelsLoading)
                    : AppStringKeys.momentsNoChannelContent)
                .l10n(context),
            style: TextStyle(fontSize: 15, color: c.textSecondary),
          ),
        ],
      ),
    );
  }
}

class MomentsViewModel extends ChangeNotifier {
  List<StoryGroup> groups = [];
  StoryGroup? ownGroup;
  String selfName = '';
  TdFileRef? selfPhoto;
  bool loading = false;

  /// The stories could not be asked for, which is not the same as none.
  bool failed = false;
  final Map<int, StoryGroup> _map = {};
  int? _selfChatId;
  bool _started = false;
  StreamSubscription? _sub;

  void start() {
    if (_started) return;
    _started = true;
    loading = true;
    notifyListeners();
    _sub = TdClient.shared.updatesOf('updateChatActiveStories').listen(_handle);
    unawaited(_loadSelf());
    unawaited(_loadAll());
  }

  void refresh() {
    if (!_started) return;
    loading = true;
    failed = false;
    notifyListeners();
    unawaited(_loadAll());
  }

  Future<void> _loadSelf() async {
    try {
      final me = await TdClient.shared.query({'@type': 'getMe'});
      final userId = me.int64('id');
      if (userId == null) return;
      final chat = await TdClient.shared.query({
        '@type': 'createPrivateChat',
        'user_id': userId,
        'force': false,
      });
      _selfChatId = chat.int64('id');
      selfName = TDParse.userName(me);
      selfPhoto = TDParse.smallPhoto(me.obj('profile_photo'));
      _publish();
    } catch (_) {}
  }

  @override
  void dispose() {
    // Without this the leaked listener keeps notifying a disposed notifier
    // (and issuing getChat calls) after every Stories visit.
    unawaited(_sub?.cancel());
    _sub = null;
    super.dispose();
  }

  /// TDLib paginates active stories: each loadActiveStories pulls the next batch
  /// of friends with active stories (surfaced via updateChatActiveStories) and
  /// returns a 404 once the list is exhausted. A single call only ever shows the
  /// first few friends, so loop until done (capped) to surface everyone.
  Future<void> _loadAll() async {
    for (var i = 0; i < 15; i++) {
      var more = true;
      try {
        await TdClient.shared
            .query({
              '@type': 'loadActiveStories',
              'story_list': {'@type': 'storyListMain'},
            })
            .timeout(const Duration(seconds: 10));
        failed = false;
      } catch (error) {
        if (i == 0) failed = !(error is TdError && error.code == 404);
        // 404 (all loaded), a timeout, or any error → stop paging. Crucially we
        // must still drop the spinner below so the tab can't hang on a black
        // loading screen forever.
        more = false;
      }
      // First page settled (or failed) → clear the spinner and show whatever
      // arrived; later pages keep filling in via updateChatActiveStories.
      if (loading) {
        loading = false;
        notifyListeners();
      }
      if (!more) break;
    }
  }

  Future<void> _handle(Map<String, dynamic> update) async {
    final a = update.obj('active_stories');
    if (a == null) return;
    final chatId = a.int64('chat_id') ?? 0;
    if (chatId == 0) return;
    final order = a.int64('order') ?? 0;
    final infos = a.objects('stories') ?? const <Map<String, dynamic>>[];
    final storyIds = infos
        .map((s) => s.int64('story_id'))
        .whereType<int>()
        .toList();
    final newestDate = infos
        .map((s) => s.integer('date') ?? 0)
        .fold(0, math.max);

    if (storyIds.isEmpty) {
      _map.remove(chatId);
      _publish();
      loading = false;
      return;
    }

    final maxRead = a.integer('max_read_story_id') ?? 0;
    final hasUnread = storyIds.any((id) => id > maxRead);

    var name = '';
    TdFileRef? photo;
    try {
      final chat = await TdClient.shared.query({
        '@type': 'getChat',
        'chat_id': chatId,
      });
      name = chat.str('title') ?? '';
      photo = TDParse.smallPhoto(chat.obj('photo'));
    } catch (_) {}
    if (name.isEmpty) {
      name = _map[chatId]?.name ?? AppStrings.t(AppStringKeys.momentsUnknown);
    }

    _map[chatId] = StoryGroup(
      chatId: chatId,
      name: name,
      photo: photo,
      storyIds: storyIds,
      hasUnread: hasUnread,
      order: order,
      date: newestDate,
    );
    _publish();
    loading = false;
  }

  void _publish() {
    ownGroup = _selfChatId == null ? null : _map[_selfChatId];
    groups = _map.values.where((group) => group.chatId != _selfChatId).toList()
      ..sort((a, b) => b.order.compareTo(a.order));
    notifyListeners();
  }
}

/// The discussion thread holding [post]'s comments, or null when TDLib
/// reports none.
Future<ChannelPostThreadTarget?> _fetchChannelPostThreadTarget(
  ChannelPost post,
) async {
  final thread = await TdClient.shared.queryForSlot({
    '@type': 'getMessageThread',
    'chat_id': post.channel.id,
    'message_id': post.message.id,
  }, post.accountSlot);
  final chatId = thread.int64('chat_id');
  final threadId = thread.int64('message_thread_id');
  if (chatId == null || threadId == null || threadId == 0) return null;
  return ChannelPostThreadTarget(chatId: chatId, messageThreadId: threadId);
}
