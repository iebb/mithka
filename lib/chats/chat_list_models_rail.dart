part of 'chat_list_view.dart';

class ChatListController extends ChangeNotifier {
  final sideFolders = ValueNotifier<Widget?>(null);
  Object? _sideFoldersOwner;
  bool _disposed = false;

  void publishSideFolders(Object owner, Widget? child) {
    if (_disposed) return;
    _sideFoldersOwner = owner;
    sideFolders.value = child;
  }

  void clearSideFolders(Object owner) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_disposed && identical(owner, _sideFoldersOwner)) {
        sideFolders.value = null;
      }
    });
  }

  /// The folder choices the chat list currently offers and the one it shows,
  /// mirrored for surfaces outside the list (the Messages tab's long-press
  /// menu). The list stays the owner: these are a read-only copy of its model.
  final folderChoices = ValueNotifier<ChatFolderChoices>(
    const ChatFolderChoices(),
  );

  void publishFolderChoices(ChatFolderChoices choices) {
    if (_disposed || folderChoices.value == choices) return;
    folderChoices.value = choices;
  }

  @override
  void dispose() {
    _disposed = true;
    sideFolders.dispose();
    folderChoices.dispose();
    super.dispose();
  }

  int _selectFolderRequests = 0;
  int? _requestedFolderId;
  int get selectFolderRequests => _selectFolderRequests;

  /// The folder the latest [selectFolder] asked for; `null` is "All chats".
  int? get requestedFolderId => _requestedFolderId;

  /// Asks the chat list to switch to [folderId] exactly as its own folder tabs
  /// would. An id the list no longer offers is ignored there.
  void selectFolder(int? folderId) {
    _requestedFolderId = folderId;
    _selectFolderRequests++;
    notifyListeners();
  }

  int _scrollToFirstUnreadRequests = 0;
  int _toggleFirstUnreadRequests = 0;
  int _markAllReadRequests = 0;
  int _newChatRequests = 0;
  int _focusSearchRequests = 0;
  bool _toggleRequestMayHaveUnread = false;
  int get scrollToFirstUnreadRequests => _scrollToFirstUnreadRequests;
  int get toggleFirstUnreadRequests => _toggleFirstUnreadRequests;
  int get markAllReadRequests => _markAllReadRequests;
  int get newChatRequests => _newChatRequests;
  int get focusSearchRequests => _focusSearchRequests;
  bool get toggleRequestMayHaveUnread => _toggleRequestMayHaveUnread;

  void scrollToFirstUnread() {
    _scrollToFirstUnreadRequests++;
    notifyListeners();
  }

  void toggleFirstUnreadOrTop({required bool mayHaveUnread}) {
    _toggleRequestMayHaveUnread = mayHaveUnread;
    _toggleFirstUnreadRequests++;
    notifyListeners();
  }

  void markAllRead() {
    _markAllReadRequests++;
    notifyListeners();
  }

  void openNewChat() {
    _newChatRequests++;
    notifyListeners();
  }

  void focusSearch() {
    _focusSearchRequests++;
    notifyListeners();
  }
}

class ChatFolderRail extends StatelessWidget {
  const ChatFolderRail({
    super.key,
    required this.filters,
    required this.selectedFolderId,
    this.onSelect,
    this.keyForFolder,
    this.onMenu,
    this.highlights = const {},
    this.showUnreadBadges = false,
    this.badgeOverflowMode = UnreadBadgeOverflowMode.capped,
    this.roundUnreadCounts = false,
  });
  final List<ChatFilterOption> filters;
  final int? selectedFolderId;
  final ValueChanged<ChatFilterOption>? onSelect;
  final Key? Function(int? folderId)? keyForFolder;

  /// Opens the folder's command sheet. A secondary click on the row reaches it
  /// on desktop; a primary click still selects the folder.
  final ValueChanged<ChatFilterOption>? onMenu;

  /// Live page-transition highlights; omitted for a settled folder rail.
  final Map<int?, double> highlights;

  /// Whether folder labels carry their unread-chat count.
  final bool showUnreadBadges;

  /// Formats the badge count; capped by default like every other unread
  /// badge until the user asks for exact numbers.
  final UnreadBadgeOverflowMode badgeOverflowMode;

  /// Whether four-digit counts shorten to `4K`, matching the unread-badge
  /// rounding switch.
  final bool roundUnreadCounts;

  double _highlight(ChatFilterOption filter) =>
      highlights[filter.folderId] ??
      (filter.folderId == selectedFolderId ? 1 : 0);
  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final showBadges = showUnreadBadges;
    return ListView(
      key: const PageStorageKey('side-chat-folders'),
      padding: const EdgeInsets.only(bottom: 8),
      children: [
        for (final filter in filters)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onSecondaryTapDown: onMenu == null || !isDesktopTargetPlatform()
                ? null
                : (_) => onMenu!(filter),
            child: _FolderNameHint(
              key: ValueKey((filter.folderId, filter.title.l10n(context))),
              message: filter.title.l10n(context),
              hintKey: ValueKey(
                'side-folder-name-tooltip-${filter.folderId ?? 'all'}',
              ),
              child: AppInteractiveSurface(
                key: keyForFolder?.call(filter.folderId),
                semanticLabel: filter.title.l10n(context),
                selected: filter.folderId == selectedFolderId,
                borderRadius: BorderRadius.circular(AppRadius.control),
                onTap: () => onSelect?.call(filter),
                child: Container(
                  key: ValueKey('side-folder-${filter.folderId ?? 'all'}'),
                  constraints: const BoxConstraints(minHeight: 56),
                  padding: const EdgeInsets.symmetric(
                    vertical: 8,
                    horizontal: 2,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(AppRadius.control),
                    color: c.linkBlue.withValues(
                      alpha: 0.10 * _highlight(filter),
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // The count floats over the glyph's top-right corner,
                      // like the app-icon badge above the rail, so the label
                      // keeps the full rail width.
                      SizedBox.square(
                        dimension: 22,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            ChatFolderIcon(
                              filter.isAll ? 'All' : filter.iconName,
                              size: 22,
                              color: Color.lerp(
                                c.textSecondary,
                                c.linkBlue,
                                _highlight(filter),
                              )!,
                            ),
                            if (showBadges &&
                                !filter.isAll &&
                                filter.unreadChatCount > 0)
                              Positioned(
                                key: ValueKey(
                                  'side-folder-badge-${filter.folderId}',
                                ),
                                right: -12,
                                top: -6,
                                child: FolderUnreadBadge(
                                  label: badgeOverflowMode.format(
                                    filter.unreadChatCount,
                                    round: roundUnreadCounts,
                                  ),
                                  accent: filter.hasUnmutedUnread,
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        filter.title.l10n(context),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 11,
                          height: 1.15,
                          fontWeight: _highlight(filter) >= 0.5
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: Color.lerp(
                            c.textSecondary,
                            c.linkBlue,
                            _highlight(filter),
                          ),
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
  }
}

/// The rail's full-name hover label uses owned styling and no touch gesture.
class _FolderNameHint extends StatefulWidget {
  const _FolderNameHint({
    super.key,
    required this.message,
    required this.hintKey,
    required this.child,
  });

  final String message;
  final Key hintKey;
  final Widget child;

  @override
  State<_FolderNameHint> createState() => _FolderNameHintState();
}

class _FolderNameHintState extends State<_FolderNameHint> {
  final _overlay = OverlayPortalController();
  Timer? _timer;

  void _hide() {
    _timer?.cancel();
    _timer = null;
    _overlay.hide();
  }

  void _enter() {
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 450), () {
      _timer = null;
      if (mounted) _overlay.show();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => OverlayPortal.overlayChildLayoutBuilder(
    controller: _overlay,
    overlayChildBuilder: (context, info) {
      final anchor = MatrixUtils.transformRect(
        info.childPaintTransform,
        Offset.zero & info.childSize,
      );
      if (!anchor.overlaps(Offset.zero & info.overlaySize)) {
        return const SizedBox.shrink();
      }
      final c = context.colors;
      return IgnorePointer(
        child: ExcludeSemantics(
          // AppInteractiveSurface already exposes the complete folder name.
          child: CustomSingleChildLayout(
            delegate: _FolderNameHintLayout(anchor),
            child: Container(
              key: widget.hintKey,
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.sm,
              ),
              decoration: BoxDecoration(
                color: c.panelBackground,
                border: Border.all(color: c.divider),
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Text(
                widget.message,
                style: TextStyle(
                  color: c.textPrimary,
                  fontSize: 12,
                  height: 1.2,
                  decoration: TextDecoration.none,
                ),
              ),
            ),
          ),
        ),
      );
    },
    child: MouseRegion(
      onEnter: (_) => _enter(),
      onExit: (_) => _hide(),
      child: Listener(
        onPointerDown: (_) => _hide(),
        onPointerSignal: (_) => _hide(),
        child: widget.child,
      ),
    ),
  );
}

class _FolderNameHintLayout extends SingleChildLayoutDelegate {
  const _FolderNameHintLayout(this.anchor);
  final Rect anchor;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.loose(
        Size(
          math.min(320, math.max(0, constraints.maxWidth - 16)),
          math.max(0, constraints.maxHeight - 16),
        ),
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final maxX = math.max(0.0, size.width - childSize.width);
    final maxY = math.max(0.0, size.height - childSize.height);
    final marginX = math.min(8.0, maxX / 2);
    final marginY = math.min(8.0, maxY / 2);
    final right = anchor.right + 6;
    final left = right + childSize.width <= size.width - 8
        ? right
        : anchor.left - childSize.width - 6;
    return Offset(
      left.clamp(marginX, maxX - marginX),
      (anchor.center.dy - childSize.height / 2).clamp(marginY, maxY - marginY),
    );
  }

  @override
  bool shouldRelayout(_FolderNameHintLayout oldDelegate) =>
      anchor != oldDelegate.anchor;
}

class ChatListSelection {
  const ChatListSelection({
    required this.chatId,
    required this.title,
    this.chat,
    this.resolvedKind,
    this.initialMessageId,
    this.forumTopicId,
    this.composerFocusRequestId = 0,
    this.pendingForwardHandoff,
  });

  ChatListSelection.fromChat(
    ChatSummary chat, {
    this.composerFocusRequestId = 0,
  }) : chatId = chat.id,
       title = chat.title,
       chat = chat,
       resolvedKind = chat.kind,
       initialMessageId = null,
       forumTopicId = null,
       pendingForwardHandoff = null;

  final int chatId;
  final String title;
  final ChatSummary? chat;
  final ChatKind? resolvedKind;
  final int? initialMessageId;

  /// The forum topic shown as an ordinary transcript when topics are folded
  /// into the group chat; null shows the whole chat.
  final int? forumTopicId;
  final int composerFocusRequestId;

  /// A forward picked in another chat (forward-to-chat). Non-null only on the
  /// selection a forward flow creates; it is handed to the transcript's
  /// composer once and never re-applied on rebuilds.
  final ForwardMessagesHandoff? pendingForwardHandoff;

  ChatKind? get kind => chat?.kind ?? resolvedKind;
  bool get isForum => chat?.isForum ?? false;
  bool get supportsTopics => chat?.supportsTopics ?? false;

  ChatListSelection withResolvedKind(ChatKind kind) => ChatListSelection(
    chatId: chatId,
    title: title,
    chat: chat,
    resolvedKind: kind,
    initialMessageId: initialMessageId,
    forumTopicId: forumTopicId,
    composerFocusRequestId: composerFocusRequestId,
    pendingForwardHandoff: pendingForwardHandoff,
  );

  /// Whether [other] would land on the transcript this selection already
  /// shows — same conversation, same topic, same jump target, and no fresh
  /// composer-focus request that needs its own build.
  ///
  /// A caller uses this to decide that tapping the row means "go to the newest
  /// message" rather than "open something else".
  bool showsSameTranscript(ChatListSelection other) =>
      chatId == other.chatId &&
      forumTopicId == other.forumTopicId &&
      initialMessageId == other.initialMessageId &&
      composerFocusRequestId == other.composerFocusRequestId;

  ChatListSelection withForumTopic(int? topicId) => ChatListSelection(
    chatId: chatId,
    title: title,
    chat: chat,
    resolvedKind: resolvedKind,
    forumTopicId: topicId,
    composerFocusRequestId: composerFocusRequestId,
    pendingForwardHandoff: pendingForwardHandoff,
  );
}

/// Keeps the active conversation visually anchored in split layouts.
///
/// The subtle wash composes the user-selected brand color over the row's
/// current themed surface. The short leading rail stays crisp in both light
/// and dark/custom themes without changing the row's hit testing.
class ChatListSelectionHighlight extends StatelessWidget {
  const ChatListSelectionHighlight({
    super.key,
    required this.selected,
    required this.child,
  });

  static const tintKey = ValueKey('chat-list-selected-tint');
  static const railKey = ValueKey('chat-list-selected-rail');
  static const semanticsKey = ValueKey('chat-list-selected-semantics');

  final bool selected;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!selected) return child;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final brand = AppTheme.brand;
    return Semantics(
      key: semanticsKey,
      container: true,
      selected: true,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          child,
          Positioned.fill(
            child: IgnorePointer(
              child: ColoredBox(
                key: tintKey,
                color: brand.withValues(alpha: isDark ? 0.13 : 0.08),
              ),
            ),
          ),
          PositionedDirectional(
            start: 0,
            top: AppSpacing.sm,
            bottom: AppSpacing.sm,
            child: IgnorePointer(
              child: Container(
                key: railKey,
                width: 3,
                decoration: BoxDecoration(
                  color: brand,
                  borderRadius: const BorderRadiusDirectional.horizontal(
                    end: Radius.circular(2),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Live archive-list data handed to the adaptive shell when Archived Chats
/// should replace only the list pane.
///
/// The chat list remains mounted behind that pane, so the model keeps
/// exposing current archive contents — and the pane's edit mode drives the
/// same batch commands (unarchive, mute, delete, read, folders) the list does.
class ArchivedChatListSelection {
  const ArchivedChatListSelection({required this.model});

  final ChatListViewModel model;
}

bool chatListPreviewSupportsQuickReply(ChatSummary chat) =>
    !chat.supportsTopics &&
    switch (chat.kind) {
      ChatKind.privateChat ||
      ChatKind.group ||
      ChatKind.bot ||
      ChatKind.secret => true,
      ChatKind.channel || ChatKind.unknown => false,
    };

/// Returns the exact leading offset for a chat-list item.
///
/// Chat rows do not include a separator in their layout, so even a fractional
/// per-row adjustment accumulates into a visible error for targets farther
/// down the list.
double chatListItemScrollOffset({
  required int itemIndex,
  required double rowHeight,
  required double maxScrollExtent,
  double leadingExtent = 0,
}) => math.min(leadingExtent + itemIndex * rowHeight, maxScrollExtent);

/// Keeps the pull-down archive slot after the search row when search is shown.
int chatListPullDownArchiveItemIndex({required bool showSearch}) =>
    showSearch ? 1 : 0;

/// Keeps the touch-first pull-down archive interaction on mobile while making
/// the same preference explicitly reachable with a mouse on native desktop.
ArchivedChatsDisplayMode effectiveChatListArchiveDisplayMode(
  ArchivedChatsDisplayMode requested, {
  TargetPlatform? platform,
  bool isWeb = kIsWeb,
}) => requested.effectiveForPlatform(platform: platform, isWeb: isWeb);

/// Scroll physics for the chat list.
///
/// With a pull-down archive slot, top overscroll must move the viewport (the
/// archive row is revealed by the negative offset itself), so the list keeps
/// elastic physics on every platform — damped by [ChatListArchivePullPhysics]
/// so the pull has the reference client's parallax (45% → 20% of the finger
/// travel) instead of the elastic curve's lighter resistance. Without the
/// slot there is nothing to reveal and the list falls back to the platform
/// default — an Android-style glow with zero content displacement instead of
/// a long rubber-band. This mirrors how the reference client gates its
/// archive pull-down on `hasHiddenArchive()`: the elasticity is a property of
/// the interaction being available, not of the list.
///
/// While a folder swipe drag is steering the pager [folderDragActive] the list
/// is not draggable at all, so a vertical scroll already in flight is cancelled
/// instead of stacking on top of the horizontal folder travel — the Flutter
/// counterpart of the reference client calling
/// requestDisallowInterceptTouchEvent from its pager.
///
/// The branches use different physics *types* on purpose: Scrollable only
/// rebuilds its ScrollPosition when the physics type chain changes, so a
/// same-type physics whose flag flipped would keep driving the position with
/// the stale instance.
ScrollPhysics _chatListScrollPhysics(
  bool pullDownArchiveSlot, {
  bool folderDragActive = false,
  double rowHeight = 0,
}) => folderDragActive
    ? const NeverScrollableScrollPhysics()
    : pullDownArchiveSlot
    ? AlwaysScrollableScrollPhysics(
        parent: ChatListArchivePullPhysics(rowHeight: rowHeight),
      )
    : const AlwaysScrollableScrollPhysics();

/// Returns the distance that leading chat-list content must move up to cancel
/// the viewport's native top overscroll in the same frame.
double chatListTopOverscrollOffset(
  double scrollPixels, {
  double minScrollExtent = 0,
}) => math.max(0.0, minScrollExtent - scrollPixels).toDouble();

/// Pull-down archive geometry, ported from the reference client's
/// `PullForegroundDrawable` constants:
///
/// * [kArchivePullSnapHeight] — the archive arms only once 85% of its row is
///   out. Revealing at 45% of a row (the previous value) made the gesture a
///   hair trigger next to the reference client.
/// * [kArchivePullStartParallax] / [kArchivePullEndParallax] — a finger delta
///   moves the list by 45% of its length at the start, easing down to 20% as
///   the row comes fully out. That damping is the "it stalls, pull harder"
///   feel of the interaction.
/// * [kArchivePullMinPullingTime] — a pull that has not lasted this long
///   never opens the archive, so a quick flick over the top edge cannot
///   reveal it.
const double kArchivePullSnapHeight = 0.85;
const double kArchivePullStartParallax = 0.45;
const double kArchivePullEndParallax = 0.25;
const Duration kArchivePullMinPullingTime = Duration(milliseconds: 200);

/// Whether the current pull has crossed the archive reveal threshold.
bool chatListShouldRevealPullDownArchive({
  required double pullOffset,
  required double rowHeight,
}) => rowHeight > 0 && pullOffset >= rowHeight * kArchivePullSnapHeight;

/// Reference-client damping for the pull-down archive.
///
/// While the archive row is still coming out, a finger delta moves the list
/// by `startPullParallax − endPullParallax · k` of its length, where `k` is
/// the fraction of the row already revealed. Flutter's own elastic friction
/// is far lighter at these small overscrolls, which is what made the mithka
/// pull feel effortless: it reached the old 45% threshold after a short
/// swipe. With this curve the row crawls out from under the finger and only
/// speeds up as it fills the slot, exactly like `PullForegroundDrawable`.
///
/// Only the top-edge pull is damped; every other direction and edge keeps
/// [BouncingScrollPhysics] behaviour. The class must stay distinct from
/// [BouncingScrollPhysics] so a live [ScrollPosition] can tell the two apart
/// when the archive slot appears or disappears.
class ChatListArchivePullPhysics extends BouncingScrollPhysics {
  const ChatListArchivePullPhysics({required this.rowHeight, super.parent});

  /// Height of one chat row — `k` is measured in revealed rows.
  final double rowHeight;

  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) {
    // `offset` is the finger's own delta: positive while the list is being
    // pulled down past its top edge (the caller subtracts the returned value
    // from `pixels`, so returning a fraction of it is the parallax).
    if (offset > 0 &&
        rowHeight > 0 &&
        position.pixels <= position.minScrollExtent) {
      final revealed =
          ((position.minScrollExtent - position.pixels) / rowHeight).clamp(
            0.0,
            1.0,
          );
      final parallax =
          kArchivePullStartParallax - kArchivePullEndParallax * revealed;
      return offset * parallax;
    }
    return super.applyPhysicsToUserOffset(position, offset);
  }

  @override
  bool operator ==(Object other) =>
      super == other &&
      other is ChatListArchivePullPhysics &&
      other.rowHeight == rowHeight;

  @override
  int get hashCode => Object.hash(super.hashCode, rowHeight);
}

/// Whether forward scrolling has carried the revealed archive row out of the
/// list.
///
/// The reference client keeps the archive row as an ordinary list item: it
/// scrolls up with the chats and, the moment it leaves the viewport, the
/// adapter drops the item (`firstVisibleItemPosition != 0` → archive state
/// HIDDEN) and lays the list out from the first chat. There is no sticky
/// header and no collapse animation — the row has to be pulled out again.
/// [leadingExtent] is the search row above it, which scrolls away first.
bool chatListShouldHidePullDownArchive({
  required double scrollPixels,
  required double minScrollExtent,
  required double rowHeight,
  double leadingExtent = 0,
}) => scrollPixels - minScrollExtent >= leadingExtent + rowHeight;

/// Keeps leading pull-down content visually fixed while the surrounding list
/// uses bouncing scroll physics.
class ChatListTopOverscrollPin extends StatelessWidget {
  const ChatListTopOverscrollPin({
    super.key,
    required this.controller,
    required this.child,
    this.enabled = true,
  });

  final ScrollController controller;
  final Widget child;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    return AnimatedBuilder(
      animation: controller,
      child: child,
      builder: (context, child) {
        final positions = controller.positions;
        final position = positions.length == 1 ? positions.single : null;
        final pullOffset = position != null && position.hasContentDimensions
            ? chatListTopOverscrollOffset(
                position.pixels,
                minScrollExtent: position.minScrollExtent,
              )
            : 0.0;
        return Transform.translate(
          offset: Offset(0, -pullOffset),
          child: child,
        );
      },
    );
  }
}

/// Mithka's arrival transition for the pulled-out archive row.
///
/// The reference client grows the row out of an archive-coloured bloom and
/// bounces the assistant avatar (`PullForegroundDrawable.startOutAnimation`:
/// 250ms `EASE_OUT_QUINT`, then a 7% avatar bounce). Mithka keeps the bloom
/// but turns it into light around the avatar: the archive's amber tight, the
/// app's own brand colour spilling wider on a dark canvas. The content fades
/// in and drops into place from under the folder strip, and the halo is gone
/// by the time the row has settled.
class ChatListPullDownArchiveReveal extends StatefulWidget {
  const ChatListPullDownArchiveReveal({super.key, required this.child});

  final Widget child;

  @override
  State<ChatListPullDownArchiveReveal> createState() =>
      _ChatListPullDownArchiveRevealState();
}

class _ChatListPullDownArchiveRevealState
    extends State<ChatListPullDownArchiveReveal>
    with SingleTickerProviderStateMixin {
  /// One clock for the whole arrival. The slot's own extent grows first
  /// (AppMotion.deliberate, ~280ms) with the row's background — the same
  /// colour as the list — so what the eye sees is the chats settling; the
  /// content then blooms in only once the slot is nearly full, which keeps a
  /// half-height avatar from ever being visible. The glow peaks as the slot
  /// finishes and dies out over the following ~250ms.
  static const Duration _duration = Duration(milliseconds: 420);

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _duration,
  );

  late final Animation<double> _content = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0.36, 0.85, curve: AppMotion.standard),
  );

  late final Animation<double> _glow = _controller.drive(
    TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 0,
          end: 1,
        ).chain(CurveTween(curve: Curves.easeOut)),
        weight: 50,
      ),
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 1,
          end: 0,
        ).chain(CurveTween(curve: Curves.easeInCubic)),
        weight: 50,
      ),
    ]),
  );

  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    // A reduced-motion session gets the settled row, not a flicker.
    if (AppMotion.isReduced(context)) {
      _controller.value = 1;
    } else {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _glow,
      // The row subtree is built once: only the wrappers animate, so the row
      // never re-measures its text at 60fps.
      child: AnimatedBuilder(
        animation: _content,
        child: widget.child,
        builder: (context, child) => Opacity(
          key: const ValueKey('archive-reveal-content'),
          opacity: _content.value,
          child: Transform.translate(
            // Comes down out of the folder strip as it fades in.
            offset: Offset(0, -8 * (1 - _content.value)),
            child: child,
          ),
        ),
      ),
      builder: (context, child) => CustomPaint(
        key: const ValueKey('archive-reveal-glow'),
        foregroundPainter: ChatListArchiveRevealGlow(
          progress: _glow.value,
          archiveColor: archivedChatsAccent,
          brandColor: AppTheme.brand,
          dark: Theme.of(context).brightness == Brightness.dark,
        ),
        child: child,
      ),
    );
  }
}

/// The light the archive row arrives on, falling from above.
///
/// Everything vertical: the slot's top edge — the seam under the folder strip
/// — carries the brightest band, and the wash dies out before the row's
/// bottom, so the row reads as lit from over the pull rather than glowing
/// around its avatar. The archive's amber is the light's own colour; on a dark
/// canvas a wider, fainter band of the app's brand colour trails underneath
/// it.
///
/// Dark surfaces get additive light ([BlendMode.plus]); a light row can only
/// be tinted, because adding colour to white stays white, so there the light
/// is a soft warm wash rather than a brightness lift.
class ChatListArchiveRevealGlow extends CustomPainter {
  const ChatListArchiveRevealGlow({
    required this.progress,
    required this.archiveColor,
    required this.brandColor,
    required this.dark,
  });

  /// Envelope value, 0 when the light is gone.
  final double progress;

  final Color archiveColor;
  final Color brandColor;

  /// Additive light has far more room on a dark canvas; on a light one the
  /// wash turns into haze, so it is both shallower and fainter there.
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0) return;
    final rect = Offset.zero & size;
    // The brand band reaches lower and wider, so it has to be dimmer to stay
    // an ambient glow rather than a second light source.
    if (dark) {
      _band(canvas, rect, brandColor, 0.11 * progress, const [
        (0.0, 1.0),
        (0.55, 0.32),
        (1.0, 0.0),
      ]);
    }
    _band(canvas, rect, archiveColor, (dark ? 0.30 : 0.15) * progress, const [
      (0.0, 1.0),
      (0.42, 0.46),
      (0.78, 0.10),
      (1.0, 0.0),
    ]);
  }

  /// A vertical wash anchored at the row's top edge: [ramp] pairs a stop with
  /// the fraction of the peak alpha the light has there.
  void _band(
    Canvas canvas,
    Rect rect,
    Color color,
    double peakAlpha,
    List<(double, double)> ramp,
  ) {
    final paint = Paint()
      // Light on a dark canvas is additive; on a light one it can only be a
      // soft tint, because adding colour to white stays white.
      ..blendMode = dark ? BlendMode.plus : BlendMode.srcOver
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          for (final (_, alpha) in ramp)
            color.withValues(alpha: peakAlpha * alpha),
        ],
        stops: [for (final (stop, _) in ramp) stop],
      ).createShader(rect);
    canvas.drawRect(rect, paint);
  }

  @override
  bool shouldRepaint(ChatListArchiveRevealGlow oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.archiveColor != archiveColor ||
      oldDelegate.brandColor != brandColor ||
      oldDelegate.dark != dark;
}

/// Animates the pull-down archive row without letting viewport overscroll move
/// the row's painted position.
class ChatListPullDownArchiveSlot extends StatelessWidget {
  const ChatListPullDownArchiveSlot({
    super.key,
    required this.controller,
    required this.rowHeight,
    required this.visible,
    required this.child,
    this.duration = const Duration(milliseconds: 180),
  });

  final ScrollController controller;
  final double rowHeight;
  final bool visible;
  final Widget child;

  /// Reveal clock for the row sliding into its slot; null drops or raises the
  /// row in a single frame. AnimatedSize with a zero duration re-dirties
  /// itself inside layout, so the instant case must not use it at all.
  final Duration? duration;

  @override
  Widget build(BuildContext context) {
    final content = visible
        ? SizedBox(height: rowHeight, child: child)
        : const SizedBox(width: double.infinity);
    final clock = duration;
    return ChatListTopOverscrollPin(
      controller: controller,
      child: clock == null
          ? content
          : AnimatedSize(
              duration: clock,
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: content,
            ),
    );
  }
}

enum ChatListSwipeAction { none, switchFolders, switchAccounts }

@visibleForTesting
enum ChatListConnectionStatus { online, connecting, disconnected }

@visibleForTesting
ChatListConnectionStatus chatListConnectionStatusForTdState(String? stateType) {
  return switch (stateType) {
    'connectionStateReady' ||
    'connectionStateUpdating' => ChatListConnectionStatus.online,
    'connectionStateWaitingForNetwork' => ChatListConnectionStatus.disconnected,
    _ => ChatListConnectionStatus.connecting,
  };
}

@visibleForTesting
class ChatListConnectionStatusView extends StatelessWidget {
  const ChatListConnectionStatusView({super.key, required this.status});

  static const indicatorKey = ValueKey('chat-list-connection-indicator');
  static const labelKey = ValueKey('chat-list-connection-label');

  final ChatListConnectionStatus status;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final label = switch (status) {
      ChatListConnectionStatus.online => AppStrings.t(
        AppStringKeys.presenceOnline,
      ),
      ChatListConnectionStatus.connecting => AppStrings.t(
        AppStringKeys.presenceConnecting,
      ),
      ChatListConnectionStatus.disconnected => AppStrings.t(
        AppStringKeys.presenceDisconnected,
      ),
    };
    final muted = status == ChatListConnectionStatus.disconnected;

    return Semantics(
      liveRegion: true,
      label: label,
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (status == ChatListConnectionStatus.connecting)
              SizedBox(
                key: indicatorKey,
                width: AppMetric.onlineDot + 2,
                height: AppMetric.onlineDot + 2,
                // Own layer: the spin runs for as long as the app is
                // connecting and would otherwise repaint the whole header.
                child: RepaintBoundary(
                  child: CircularProgressIndicator(
                    strokeWidth: 1.4,
                    color: c.textSecondary,
                    backgroundColor: c.textTertiary.withValues(alpha: 0.22),
                  ),
                ),
              )
            else
              Container(
                key: indicatorKey,
                width: AppMetric.onlineDot,
                height: AppMetric.onlineDot,
                decoration: BoxDecoration(
                  color: status == ChatListConnectionStatus.online
                      ? AppTheme.onlineDot
                      : c.textTertiary,
                  shape: BoxShape.circle,
                ),
              ),
            const SizedBox(width: AppSpacing.xs),
            // The status word is the only flexible part of the row: a scaled
            // up label (or a long locale) shrinks it to an ellipsis instead of
            // overflowing the header beside the dot.
            Flexible(
              child: Text(
                label,
                key: labelKey,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: AppTextSize.tiny,
                  color: muted ? c.textTertiary : c.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ChatListSwipeDecision {
  const ChatListSwipeDecision(this.action, this.horizontalDelta);

  static const none = ChatListSwipeDecision(ChatListSwipeAction.none, 0);

  final ChatListSwipeAction action;
  final double horizontalDelta;
}

ChatListSwipeDecision chatListSwipeDecision({
  required ChatListSwipeMode mode,
  required int peakPointerCount,
  required List<Offset> pointerDeltas,
  double distanceThreshold = 64,
  double individualDistanceThreshold = 24,
}) {
  final action = switch ((mode, peakPointerCount)) {
    (ChatListSwipeMode.chatActions, 2) => ChatListSwipeAction.switchFolders,
    (ChatListSwipeMode.chatActions, 3) => ChatListSwipeAction.switchAccounts,
    (ChatListSwipeMode.switchFolders, 1) => ChatListSwipeAction.switchFolders,
    (ChatListSwipeMode.switchFolders, 3) => ChatListSwipeAction.switchAccounts,
    _ => ChatListSwipeAction.none,
  };
  if (action == ChatListSwipeAction.none ||
      pointerDeltas.length != peakPointerCount ||
      pointerDeltas.isEmpty) {
    return ChatListSwipeDecision.none;
  }
  final direction = pointerDeltas.first.dx.sign;
  if (direction == 0 ||
      pointerDeltas.any(
        (delta) =>
            delta.dx.sign != direction ||
            delta.dx.abs() < individualDistanceThreshold,
      )) {
    return ChatListSwipeDecision.none;
  }
  final centroidDelta =
      pointerDeltas.reduce((a, b) => a + b) / pointerDeltas.length.toDouble();
  if (centroidDelta.dx.abs() < distanceThreshold ||
      centroidDelta.dx.abs() <
          centroidDelta.dy.abs() * chatListFolderDiagonalBias) {
    return ChatListSwipeDecision.none;
  }
  return ChatListSwipeDecision(action, centroidDelta.dx);
}

bool chatListRowSwipeActionsEnabled({
  required ChatListSwipeMode mode,
  required bool multiTouchActive,
}) => mode == ChatListSwipeMode.chatActions && !multiTouchActive;

/// Travel that arms the live folder drag. Matching the framework's touch slop
/// means the list only starts following once a tap has already been ruled out,
/// and it is the same distance at which a vertical drag would claim the scroll.
const double chatListFolderDragActivation = kTouchSlop;

/// How much vertical drift a folder swipe tolerates: the horizontal travel only
/// has to reach three quarters of the vertical one, so a diagonal (45°, or a
/// thumb drifting up to ~53°) still switches folders instead of scrolling.
///
/// The reference client compares `|dx| > dy` at the touch slop, which a diagonal release
/// passes only by chance; a phone thumb almost always drifts, and the pager is
/// the gesture users mean when they swipe sideways at all.
const double chatListFolderDiagonalBias = 0.75;

/// The reference client's flick gate for the folder pager.
///
/// `DialogsActivity.onTouchEvent` treats a release as a folder switch when
/// `|velX| >= AppUtils.getSwipeVelocity()` (850 in portrait, 1250 in
/// landscape) and `|velX| > |velY|`, even if the finger never travelled the
/// activation distance. Those numbers are PHYSICAL pixels per second — Android
/// MotionEvents are device pixels — while Flutter velocities are logical, so
/// the threshold is converted by the device pixel ratio.
double chatListFolderFlickVelocity({
  required double devicePixelRatio,
  required bool landscape,
}) => (landscape ? 1250.0 : 850.0) / math.max(1.0, devicePixelRatio);

/// Whether a live contact is a fast horizontal flick at the folder pager.
///
/// [minimumTravel] keeps a stationary press whose VelocityTracker happens to
/// report a spike from starting the pager; the reference client gets the same protection
/// from requiring the pointer to have moved at all.
bool chatListFolderFlick({
  required Offset travel,
  required Offset velocity,
  required double velocityThreshold,
  double minimumTravel = 6,
}) {
  if (travel.dx.abs() < minimumTravel) return false;
  // The contact itself must be a folder swipe: a mostly-vertical drag that
  // happens to end with a sideways velocity spike still belongs to the list.
  if (travel.dy.abs() > travel.dx.abs() / chatListFolderDiagonalBias) {
    return false;
  }
  final vx = velocity.dx;
  return travel.dx.sign == vx.sign &&
      vx.abs() >= velocityThreshold &&
      vx.abs() >= velocity.dy.abs() * chatListFolderDiagonalBias;
}

/// Where the list sits for a given finger travel. Inside the folder list the
/// list tracks the finger one to one; past the first or last folder it rubber
/// bands towards a limit so the edge is felt rather than dead.
double chatListFolderDragOffset({
  required double travel,
  required double width,
  required bool hasNeighbour,
}) {
  if (width <= 0) return 0;
  if (hasNeighbour) return travel.clamp(-width, width);
  final limit = width * 0.2;
  final damped = limit * (1 - 1 / (travel.abs() / limit + 1));
  return travel.isNegative ? -damped : damped;
}

/// Whether letting go here lands on the neighbouring folder. A flick commits on
/// its own; a slow drag has to have carried the list most of the way.
bool chatListFolderDragShouldCommit({
  required double offset,
  required double width,
  required double velocity,
  double distanceFraction = 0.3,
  double velocityThreshold = 380,
}) {
  if (width <= 0 || offset == 0) return false;
  final directedVelocity = velocity * (offset.isNegative ? -1 : 1);
  if (directedVelocity < -velocityThreshold) return false;
  return directedVelocity > velocityThreshold ||
      offset.abs() >= width * distanceFraction;
}

/// Holds the live chat list and the folder a swipe is heading for one page
/// apart, and slides the pair together as [offset] changes. [peekSide] is +1
/// when the incoming folder waits to the right.
///
/// Only the two transforms rebuild while the pair travels, so a drag never
/// rebuilds either list.
class ChatListFolderPanes extends StatelessWidget {
  const ChatListFolderPanes({
    super.key,
    required this.offset,
    required this.peekSide,
    required this.width,
    required this.current,
    this.peek,
  });

  static const peekKey = ValueKey('chat-list-folder-peek');

  final ValueListenable<double> offset;
  final double peekSide;
  final double width;
  final Widget current;
  final Widget? peek;

  @override
  Widget build(BuildContext context) {
    final peek = this.peek;
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          // The live list stays first so its element, and with it the shared
          // scroll position, survives the peek coming and going.
          _pane(child: current, adjacent: false),
          if (peek != null) _pane(key: peekKey, child: peek, adjacent: true),
        ],
      ),
    );
  }

  Widget _pane({Key? key, required Widget child, required bool adjacent}) {
    return AnimatedBuilder(
      key: key,
      animation: offset,
      child: child,
      builder: (context, child) => Transform.translate(
        offset: Offset(offset.value + (adjacent ? peekSide * width : 0), 0),
        child: child,
      ),
    );
  }
}

/// Tracks one uninterrupted touch contact sequence and classifies it only
/// after every finger lifts. Deferring dispatch prevents a two-finger folder
/// swipe from also becoming a three-finger account swipe when the third finger
/// lands slightly later.
class ChatListSwipeSession {
  final Map<int, Offset> _activePositions = <int, Offset>{};
  final Map<int, Offset> _candidateOrigins = <int, Offset>{};
  final Map<int, Offset> _finalPositions = <int, Offset>{};
  ChatListSwipeMode? _mode;
  int _peakPointerCount = 0;
  bool _blocked = false;
  bool _hadPointerEnd = false;
  bool _axisResolved = false;
  bool _scrolling = false;
  VelocityTracker? _velocity;
  int? _velocityPointer;

  bool get isActive => _activePositions.isNotEmpty;
  bool get suppressRowSwipes => isActive && _peakPointerCount > 1;

  /// Centroid travel of the fingers that opened this sequence, or null once one
  /// of them has lifted or a new one has joined. Unlike the release decision it
  /// keeps reporting after the gesture has been classified, so the list can
  /// follow the finger back past its start.
  Offset? get liveCentroidDelta {
    if (_blocked ||
        _hadPointerEnd ||
        _peakPointerCount == 0 ||
        _activePositions.length != _peakPointerCount) {
      return null;
    }
    var total = Offset.zero;
    for (final entry in _candidateOrigins.entries) {
      final current = _activePositions[entry.key];
      if (current == null) return null;
      total += current - entry.value;
    }
    return total / _peakPointerCount.toDouble();
  }

  /// Velocity of the single tracked finger, in logical pixels per second.
  Offset? get velocity => _velocity?.getVelocity().pixelsPerSecond;

  /// Whether the live contact is a fast horizontal flick, which starts the
  /// folder pager before it has travelled the activation distance.
  ///
  /// The reference client acts on the flick at release; a Flutter row's tap recognizer
  /// has already fired by then, so the pager has to claim the contact while
  /// the finger is still down. The release then commits through
  /// [chatListFolderDragShouldCommit], exactly like a travelled drag.
  ///
  /// Only the single-finger folder-swipe mode can arm this way. When the list
  /// is set to row actions, that same fast one-finger flick IS the row's action
  /// drawer; [chatListSwipeDecision] already knows a one-finger chatActions
  /// contact is not a folder swipe, but this fast path used to bypass that map
  /// and fought the drawer — the reported stutter. Folder switching in
  /// chatActions mode still works through the two-finger path.
  bool liveFlick(
    ChatListSwipeMode currentMode, {
    required double velocityThreshold,
  }) {
    if (_mode != currentMode ||
        _blocked ||
        _hadPointerEnd ||
        _scrolling ||
        _peakPointerCount != 1 ||
        currentMode != ChatListSwipeMode.switchFolders) {
      return false;
    }
    final travel = liveCentroidDelta;
    final velocity = this.velocity;
    if (travel == null || velocity == null) return false;
    return chatListFolderFlick(
      travel: travel,
      velocity: velocity,
      velocityThreshold: velocityThreshold,
    );
  }

  /// Classifies the gesture while the fingers are still down, using a short
  /// activation distance so the list starts moving with them.
  ChatListSwipeDecision liveDecision(ChatListSwipeMode currentMode) {
    if (_mode != currentMode || _scrolling || liveCentroidDelta == null) {
      return ChatListSwipeDecision.none;
    }
    // A non-null centroid guarantees every origin still has a finger on it.
    final deltas = [
      for (final entry in _candidateOrigins.entries)
        _activePositions[entry.key]! - entry.value,
    ];
    return chatListSwipeDecision(
      mode: currentMode,
      peakPointerCount: _peakPointerCount,
      pointerDeltas: deltas,
      distanceThreshold: chatListFolderDragActivation,
      individualDistanceThreshold: chatListFolderDragActivation * 0.5,
    );
  }

  bool pointerDown({
    required int pointer,
    required Offset position,
    required ui.PointerDeviceKind kind,
    required ChatListSwipeMode mode,
    required Duration timeStamp,
  }) {
    if (kind != ui.PointerDeviceKind.touch ||
        _activePositions.containsKey(pointer)) {
      return false;
    }
    if (_activePositions.isEmpty) {
      _reset();
      _mode = mode;
      // Only a single-finger contact can be a folder flick; a multi-touch
      // centroid is not a point path a VelocityTracker can follow.
      _velocity = VelocityTracker.withKind(kind)
        ..addPosition(timeStamp, position);
      _velocityPointer = pointer;
    } else if (_hadPointerEnd || _mode != mode) {
      _blocked = true;
    }
    _activePositions[pointer] = position;
    if (_activePositions.length > _peakPointerCount) {
      _peakPointerCount = _activePositions.length;
      _candidateOrigins
        ..clear()
        ..addAll(_activePositions);
      _finalPositions.clear();
      _axisResolved = false;
      _scrolling = false;
    }
    if (_peakPointerCount > 3) _blocked = true;
    return true;
  }

  void pointerMove({
    required int pointer,
    required Offset position,
    required Duration timeStamp,
  }) {
    if (!_activePositions.containsKey(pointer)) return;
    _activePositions[pointer] = position;
    if (_velocityPointer == pointer) {
      _velocity?.addPosition(timeStamp, position);
    }
    if (_axisResolved) return;
    // Whichever axis clears the activation distance first owns the gesture, so
    // a list already being scrolled cannot be turned sideways halfway through.
    final travel = liveCentroidDelta;
    if (travel == null) return;
    if (travel.dx.abs() < chatListFolderDragActivation &&
        travel.dy.abs() < chatListFolderDragActivation) {
      return;
    }
    _axisResolved = true;
    // Vertical only owns the gesture once it dominates the horizontal travel
    // by the same bias the release gate uses, so a diagonal stays a folder
    // swipe from the first move to the last.
    _scrolling = travel.dy.abs() > travel.dx.abs() / chatListFolderDiagonalBias;
  }

  ChatListSwipeDecision? pointerEnd({
    required int pointer,
    required Offset position,
    required ChatListSwipeMode currentMode,
    required Duration timeStamp,
    bool canceled = false,
  }) {
    if (!_activePositions.containsKey(pointer)) return null;
    _activePositions[pointer] = position;
    _finalPositions[pointer] = position;
    if (_velocityPointer == pointer) {
      _velocity?.addPosition(timeStamp, position);
    }
    _activePositions.remove(pointer);
    _hadPointerEnd = true;
    if (canceled) _blocked = true;
    if (_activePositions.isNotEmpty) return null;

    final deltas = <Offset>[];
    for (final entry in _candidateOrigins.entries) {
      final finalPosition = _finalPositions[entry.key];
      if (finalPosition == null) {
        _blocked = true;
        break;
      }
      deltas.add(finalPosition - entry.value);
    }
    final decision = !_blocked && !_scrolling && _mode == currentMode
        ? chatListSwipeDecision(
            mode: currentMode,
            peakPointerCount: _peakPointerCount,
            pointerDeltas: deltas,
          )
        : ChatListSwipeDecision.none;
    _reset();
    return decision;
  }

  void _reset() {
    _activePositions.clear();
    _candidateOrigins.clear();
    _finalPositions.clear();
    _velocity = null;
    _velocityPointer = null;
    _mode = null;
    _peakPointerCount = 0;
    _blocked = false;
    _hadPointerEnd = false;
    _axisResolved = false;
    _scrolling = false;
  }
}

Set<ui.PointerDeviceKind> chatFolderTabDragDevices(
  Set<ui.PointerDeviceKind> inherited,
) => {...inherited, ui.PointerDeviceKind.mouse};

extension on Widget {
  Widget _withChatFolderMouseDrag(BuildContext context) {
    final inheritedScrollBehavior = ScrollConfiguration.of(context);
    return ScrollConfiguration(
      behavior: inheritedScrollBehavior.copyWith(
        dragDevices: chatFolderTabDragDevices(
          inheritedScrollBehavior.dragDevices,
        ),
      ),
      child: this,
    );
  }
}

class CommunityListSelection {
  const CommunityListSelection({
    required this.community,
    required this.chats,
    required this.viewableChats,
    required this.onCollapsedChanged,
    this.updates,
    this.chatsProvider,
    this.viewableChatsProvider,
  });

  final CommunitySummary community;
  final List<ChatSummary> chats;
  final List<ChatSummary> viewableChats;
  final ValueChanged<bool> onCollapsedChanged;
  final Listenable? updates;
  final List<ChatSummary> Function()? chatsProvider;
  final List<ChatSummary> Function()? viewableChatsProvider;
}
