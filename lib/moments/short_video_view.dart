import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app/app_navigator.dart';
import '../app/ipad_window_chrome.dart';
import '../chat/chat_picker_view.dart';
import '../chat/chat_view.dart';
import '../chat/media/video_player_view.dart';
import '../components/app_icons.dart';
import '../components/app_interactive_surface.dart';
import '../components/error_toast.dart';
import '../components/labeled_tap.dart';
import '../components/photo_avatar.dart';
import '../components/ui_components.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_image_loader.dart';
import '../tdlib/td_models.dart';
import '../theme/app_motion.dart';
import '../theme/app_theme.dart';

class ShortVideoLauncher {
  const ShortVideoLauncher._();

  static Future<void> open(BuildContext context) async {
    final chat = await pushAppChatRoute<ChatSummary>(
      context,
      MaterialPageRoute(builder: (_) => const _ShortVideoChatPicker()),
    );
    if (chat == null || !context.mounted) return;
    await pushAppChatRoute<void>(
      context,
      MaterialPageRoute(builder: (_) => ShortVideoView(chat: chat)),
    );
  }
}

class _ShortVideoChatPicker extends StatefulWidget {
  const _ShortVideoChatPicker();

  @override
  State<_ShortVideoChatPicker> createState() => _ShortVideoChatPickerState();
}

class _ShortVideoChatPickerState extends State<_ShortVideoChatPicker> {
  Set<int>? _eligibleChatIds;

  @override
  void initState() {
    super.initState();
    unawaited(_loadEligibleChats());
  }

  Future<void> _loadEligibleChats() async {
    final preferences = await SharedPreferences.getInstance();
    final key = 'shortVideo.maxDurationSeconds.${TdClient.shared.activeSlot}';
    final maxSeconds = (preferences.getInt(key) ?? 179).clamp(15, 600);
    final ids = <int>{};
    await Future.wait([
      _scanChatList({'@type': 'chatListMain'}, maxSeconds, ids),
      _scanChatList({'@type': 'chatListArchive'}, maxSeconds, ids),
    ]);
    if (mounted) setState(() => _eligibleChatIds = ids);
  }

  Future<void> _scanChatList(
    Map<String, dynamic> chatList,
    int maxSeconds,
    Set<int> result,
  ) async {
    var offset = '';
    for (var page = 0; page < 20; page++) {
      try {
        final response = await TdClient.shared.query({
          '@type': 'searchMessages',
          'chat_list': chatList,
          'query': '',
          'offset': offset,
          'limit': 100,
          'filter': {'@type': 'searchMessagesFilterVideo'},
          'min_date': 0,
          'max_date': 0,
        });
        final rawMessages =
            response.objects('messages') ?? const <Map<String, dynamic>>[];
        for (final raw in rawMessages) {
          final message = TDParse.message(raw);
          final duration = message?.videoDuration ?? 0;
          final chatId = message?.chatId;
          if (chatId != null && duration > 0 && duration <= maxSeconds) {
            result.add(chatId);
          }
        }
        final next = response.str('next_offset') ?? '';
        if (next.isEmpty || next == offset) break;
        offset = next;
      } catch (_) {
        break;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final eligible = _eligibleChatIds;
    if (eligible == null) {
      return Scaffold(
        backgroundColor: context.colors.background,
        body: Column(
          children: [
            NavHeader(
              title: AppStringKeys.shortVideoChooseAShortVideoChat,
              onBack: () => Navigator.of(context).pop(),
            ),
            const Expanded(
              child: Center(child: AppActivityIndicator(size: 24)),
            ),
          ],
        ),
      );
    }
    return ChatPickerView(
      title: AppStrings.t(AppStringKeys.shortVideoChooseAShortVideoChat),
      allowedChatIds: eligible,
      allowContacts: false,
      emptyText: AppStrings.t(AppStringKeys.shortVideoNoChatsMatchingDuration),
    );
  }
}

class ShortVideoView extends StatefulWidget {
  const ShortVideoView({super.key, required this.chat});

  final ChatSummary chat;

  @override
  State<ShortVideoView> createState() => _ShortVideoViewState();
}

class _ShortVideoViewState extends State<ShortVideoView> {
  static const _defaultMaxSeconds = 179;
  static const _minimumMaxSeconds = 15;
  static const _maximumMaxSeconds = 600;

  final _pageController = PageController();
  late final int _accountSlot;
  List<ChatMessage> _videos = const [];
  bool _loading = true;
  bool _failed = false;
  int _currentPage = 0;
  int _maxSeconds = _defaultMaxSeconds;

  String get _preferenceKey => 'shortVideo.maxDurationSeconds.$_accountSlot';

  @override
  void initState() {
    super.initState();
    _accountSlot = TdClient.shared.activeSlot;
    unawaited(_initialize());
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _initialize() async {
    final preferences = await SharedPreferences.getInstance();
    _maxSeconds = (preferences.getInt(_preferenceKey) ?? _defaultMaxSeconds)
        .clamp(_minimumMaxSeconds, _maximumMaxSeconds);
    await _loadVideos();
  }

  Future<void> _loadVideos() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _failed = false;
      });
    }
    try {
      final response = await TdClient.shared.queryForSlot({
        '@type': 'searchChatMessages',
        'chat_id': widget.chat.id,
        'query': '',
        'sender_id': null,
        'from_message_id': 0,
        'offset': 0,
        'limit': 100,
        'filter': {'@type': 'searchMessagesFilterVideo'},
      }, _accountSlot);
      final videos = (response.objects('messages') ?? const [])
          .map(TDParse.message)
          .whereType<ChatMessage>()
          .where(
            (message) =>
                message.video != null &&
                (message.videoDuration ?? 0) > 0 &&
                message.videoDuration! <= _maxSeconds,
          )
          .toList();
      if (!mounted) return;
      setState(() {
        _videos = videos;
        _currentPage = 0;
        _loading = false;
      });
      _prefetchNextVideo(0);
      if (_pageController.hasClients) _pageController.jumpToPage(0);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  Future<void> _configureDuration() async {
    var draft = _maxSeconds.toDouble();
    final selected = await showAppModalSheet<int>(
      context: context,
      backgroundColor: const Color(0xFF171719),
      showDragHandle: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 4, 22, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  AppStrings.t(
                    AppStringKeys.shortVideoMaximumShortVideoDuration,
                  ),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _durationLabel(draft.round()),
                  style: const TextStyle(color: Colors.white70, fontSize: 15),
                ),
                AppValueScrubber(
                  value: draft,
                  min: _minimumMaxSeconds.toDouble(),
                  max: _maximumMaxSeconds.toDouble(),
                  divisions: 39,
                  color: Colors.white,
                  trackColor: Colors.white24,
                  semanticLabel: AppStrings.t(
                    AppStringKeys.shortVideoMaximumShortVideoDuration,
                  ),
                  semanticValueFormatter: (value) =>
                      _durationLabel(value.round()),
                  onChanged: (value) => setSheetState(() => draft = value),
                ),
                SizedBox(
                  width: double.infinity,
                  child: AppInteractiveSurface(
                    onTap: () => Navigator.of(sheetContext).pop(draft.round()),
                    borderRadius: BorderRadius.circular(AppRadius.card),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 46),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(AppRadius.card),
                      ),
                      child: Text(
                        AppStrings.t(AppStringKeys.composerFormatApply),
                        style: AppTextStyle.bodyLarge(
                          Colors.black,
                          weight: AppTextWeight.medium,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (selected == null || selected == _maxSeconds) return;
    final preferences = await SharedPreferences.getInstance();
    await preferences.setInt(_preferenceKey, selected);
    if (!mounted) return;
    setState(() => _maxSeconds = selected);
    await _loadVideos();
  }

  String _durationLabel(int seconds) {
    final minutes = seconds ~/ 60;
    final remainder = seconds % 60;
    if (minutes == 0) {
      return AppStrings.t(AppStringKeys.tdMessageSecondsDuration, {
        'value1': remainder,
      });
    }
    if (remainder == 0) {
      return AppStrings.t(AppStringKeys.tdMessageMinutesDuration, {
        'value1': minutes,
      });
    }
    return AppStrings.t(AppStringKeys.shortVideoMinutesSeconds, {
      'value1': minutes,
      'value2': remainder.toString().padLeft(2, '0'),
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragEnd: (details) {
          if ((details.primaryVelocity ?? 0) < -280) {
            Navigator.of(context).maybePop();
          }
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (_loading)
              const Center(
                child: AppActivityIndicator(size: 24, color: Colors.white),
              )
            else if (_failed)
              _failedState()
            else if (_videos.isEmpty)
              _emptyState()
            else
              PageView.builder(
                controller: _pageController,
                scrollDirection: Axis.vertical,
                itemCount: _videos.length,
                onPageChanged: (page) {
                  setState(() => _currentPage = page);
                  _prefetchNextVideo(page);
                },
                itemBuilder: (context, index) => _videoPage(index),
              ),
            _topBar(),
          ],
        ),
      ),
    );
  }

  Widget _videoPage(int index) {
    final message = _videos[index];
    final active = index == _currentPage;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (active)
          VideoPlayerView(
            key: ValueKey('short-video-$_accountSlot-${message.video!.id}'),
            video: message.video!,
            accountSlot: _accountSlot,
            thumb: message.image,
            width: message.imageWidth,
            height: message.imageHeight,
            presentation: VideoPlayerPresentation.embedded,
            compactControls: true,
            sourceChatId: widget.chat.id,
            messageId: message.id,
            onClose: () => Navigator.of(context).maybePop(),
          )
        else
          _thumbnail(message),
        Positioned(
          left: 18,
          right: 82,
          bottom: MediaQuery.paddingOf(context).bottom + 28,
          child: IgnorePointer(child: _caption(message)),
        ),
        Positioned(
          right: 14,
          bottom: MediaQuery.paddingOf(context).bottom + 88,
          child: _engagementActions(message),
        ),
      ],
    );
  }

  void _prefetchNextVideo(int currentPage) {
    final nextPage = currentPage + 1;
    if (nextPage >= _videos.length) return;
    final next = _videos[nextPage].video;
    if (next == null) return;
    unawaited(TdFileCenter.shared.path(next.id, accountSlot: _accountSlot));
  }

  Widget _engagementActions(ChatMessage message) {
    final chosen = message.reactions.any((reaction) => reaction.chosen);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _engagementButton(
          icon: HeroAppIcons.heart,
          label: AppStrings.t(AppStringKeys.momentsLike),
          active: chosen,
          onTap: () => _toggleLike(message),
        ),
        const SizedBox(height: 16),
        _engagementButton(
          icon: HeroAppIcons.comments,
          label: AppStrings.t(AppStringKeys.momentsComments),
          onTap: () => _openComments(message),
        ),
      ],
    );
  }

  Widget _engagementButton({
    required AppIconData icon,
    required String label,
    required VoidCallback onTap,
    bool active = false,
  }) {
    return LabeledTap(
      label: label,
      borderRadius: BorderRadius.circular(AppRadius.md),
      onTap: onTap,
      child: SizedBox(
        width: 48,
        height: 48,
        child: Center(
          child: AppIcon(
            icon,
            size: 27,
            color: active ? const Color(0xFFFF4D67) : Colors.white,
          ),
        ),
      ),
    );
  }

  Future<void> _toggleLike(ChatMessage message) async {
    final previous = message.reactions;
    final chosen = previous.where((reaction) => reaction.chosen).firstOrNull;
    final type =
        chosen?.type ?? const {'@type': 'reactionTypeEmoji', 'emoji': '❤️'};
    if (chosen != null) {
      message.reactions = [
        for (final reaction in previous)
          if (identical(reaction, chosen))
            if (reaction.count > 1)
              MessageReaction(
                emoji: reaction.emoji,
                customEmojiId: reaction.customEmojiId,
                count: reaction.count - 1,
                chosen: false,
              )
            else
              reaction,
      ];
    } else {
      message.reactions = [
        ...previous,
        const MessageReaction(emoji: '❤️', count: 1, chosen: true),
      ];
    }
    setState(() {});
    try {
      await TdClient.shared.queryForSlot({
        '@type': chosen == null
            ? 'addMessageReaction'
            : 'removeMessageReaction',
        'chat_id': widget.chat.id,
        'message_id': message.id,
        'reaction_type': type,
        if (chosen == null) 'is_big': false,
        if (chosen == null) 'update_recent_reactions': true,
      }, _accountSlot);
    } catch (error) {
      message.reactions = previous;
      if (!mounted) return;
      setState(() {});
      showErrorToast(context, error);
    }
  }

  void _openComments(ChatMessage message) {
    pushAppChatRoute(
      context,
      AppChatPageRoute<void>(
        builder: (_) => ChatView(
          chatId: widget.chat.id,
          title: widget.chat.title,
          initialMessageId: message.id,
          seedMessage: message,
        ),
      ),
    );
  }

  Widget _thumbnail(ChatMessage message) {
    final mini = message.image?.miniThumb ?? message.video?.miniThumb;
    return ColoredBox(
      color: Colors.black,
      child: mini == null
          ? const SizedBox.expand()
          : Image.memory(mini, fit: BoxFit.contain, gaplessPlayback: true),
    );
  }

  Widget _caption(ChatMessage message) {
    final caption = message.text.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            PhotoAvatar(
              title: message.senderName ?? widget.chat.title,
              photo: message.senderPhoto ?? widget.chat.photo,
              size: 34,
              square: widget.chat.usesSquareAvatar,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message.senderName ?? widget.chat.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  shadows: [Shadow(blurRadius: 8)],
                ),
              ),
            ),
          ],
        ),
        if (caption.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            caption,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 15,
              height: 1.32,
              shadows: [Shadow(blurRadius: 10)],
            ),
          ),
        ],
      ],
    );
  }

  Widget _topBar() {
    return Positioned(
      left: 8,
      right: 8,
      top: topChromeInsetOf(context) + 6,
      child: Row(
        children: [
          _roundButton(
            icon: HeroAppIcons.chevronLeft,
            label: AppStrings.t(AppStringKeys.navigationBack),
            onTap: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              widget.chat.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.w600,
                shadows: [Shadow(blurRadius: 8)],
              ),
            ),
          ),
          _roundButton(
            icon: HeroAppIcons.gear,
            label: AppStrings.t(AppStringKeys.profileSettings),
            onTap: _configureDuration,
          ),
        ],
      ),
    );
  }

  Widget _roundButton({
    required AppIconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return LabeledTap(
      label: label,
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: Container(
        width: 42,
        height: 42,
        decoration: const BoxDecoration(
          color: Color(0x66000000),
          shape: BoxShape.circle,
        ),
        child: Center(child: AppIcon(icon, size: 21, color: Colors.white)),
      ),
    );
  }

  Widget _failedState() => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const AppIcon(
          HeroAppIcons.triangleExclamation,
          size: 38,
          color: Colors.white54,
        ),
        const SizedBox(height: AppSpacing.lg),
        Text(
          AppStrings.t(AppStringKeys.errorGeneric),
          style: const TextStyle(color: Colors.white, fontSize: 15),
        ),
        const SizedBox(height: AppSpacing.md),
        AppInteractiveSurface(
          onTap: () => unawaited(_loadVideos()),
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Text(
              AppStrings.t(AppStringKeys.privacyRetry),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _emptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AppIcon(HeroAppIcons.video, size: 48, color: Colors.white54),
            const SizedBox(height: 16),
            Text(
              AppStrings.t(
                AppStringKeys.shortVideoNoShortVideosMatchTheDuration,
              ),
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              AppStrings.t(AppStringKeys.shortVideoMaximumAcceptedDuration, {
                'value1': _durationLabel(_maxSeconds),
              }),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white60, fontSize: 14),
            ),
            const SizedBox(height: 18),
            AppInteractiveSurface(
              onTap: _configureDuration,
              borderRadius: BorderRadius.circular(AppRadius.card),
              hoverColor: Colors.white12,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.xxl,
                  vertical: AppSpacing.md,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadius.card),
                  border: Border.all(color: Colors.white38),
                ),
                child: Text(
                  AppStrings.t(AppStringKeys.shortVideoAdjustDuration),
                  style: AppTextStyle.bodyLarge(Colors.white),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
