//
//  chat_list_view.dart
//
//  The 消息 tab: a custom reference header (avatar → profile drawer, name +
//  online, trailing "+") over a search pill and the chat list. Rows use a custom
//  left-swipe that reveals flush, full-height action blocks (置顶 / 标为未读 /
//  删除), matching the reference rather than the rounded native swipe. The "+"
//  opens a dropdown of create actions. Port of the Swift `ChatListView`.
//

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/platform/app_haptics.dart';
import 'package:provider/provider.dart';

import '../app/account_notice_strip.dart';
import '../app/adaptive_split_layout.dart';
import '../app/app_navigator.dart';
import '../app/bottom_bar_layout.dart';
import '../app/desktop/desktop_chat_list_title_bar_anchors.dart';
import '../app/desktop/desktop_chat_window.dart';
import '../app/desktop/desktop_panel_dialog.dart';
import '../app/horizontal_safe_viewport.dart';
import '../app/ipad_window_chrome.dart';
import '../app/top_corner_cluster.dart';
import '../auth/account_store.dart';
import '../auth/auth_manager.dart';
import '../chat/chat_picker_view.dart';
import '../chat/chat_view.dart';
import '../chat/forward_handoff.dart';
import '../chat/links_search/link_handler.dart';
import '../chat/stickers/custom_emoji.dart';
import '../communities/community_models.dart';
import '../communities/community_view.dart';
import '../components/anchored_menu_overlay.dart';
import '../components/app_anchored_menu.dart';
import '../components/app_confirm_dialog.dart';
import '../components/app_icons.dart';
import '../components/app_interactive_surface.dart';
import '../components/app_press_ripple.dart';
import '../components/chat_folder_icons.dart';
import '../components/desktop_affordances.dart';
import '../components/drawer_controller.dart' as dc;
import '../components/labeled_tap.dart';
import '../components/list_keyboard.dart';
import '../components/peer_trust_badge.dart';
import '../components/root_tab_header.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../contacts/add_people_view.dart';
import '../contacts/create_group_view.dart';
import '../l10n/error_text.dart';
import '../platform/system_ui.dart';
import '../profile/emoji_status_picker.dart';
import '../security/local_app_lock_controller.dart';
import '../settings/chat_folder_management_view.dart';
import '../settings/chat_folder_service.dart';
import '../settings/desktop_hotkey_controller.dart';
import '../settings/local_premium.dart';
import '../settings/profile_account/edit_field_view.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_motion.dart';
import '../theme/app_theme.dart';
import '../theme/date_text.dart';
import '../theme/saved_messages_identity.dart';
import '../theme/theme_controller.dart';
import 'archived_chats_view.dart';
import 'chat_delete_dialog.dart';
import 'chat_delete_policy.dart';
import 'chat_folder_tab_menu.dart';
import 'chat_folder_tag_controller.dart';
import 'chat_list_preview.dart';
import 'chat_list_search_pill.dart';
import 'chat_list_view_model.dart';
import 'chat_removal_actions.dart';
import 'chat_row_metrics.dart';
import 'chat_row_view.dart';
import 'chat_selection_actions.dart';
import 'chat_selection_header.dart';
import 'filtered_chats_view.dart';
import 'local_folder_order_store.dart';
import 'qr_scanner_view.dart';
import 'search_view.dart';

part 'chat_list_menus_swipe.dart';
part 'chat_list_models_rail.dart';

class ChatListView extends StatefulWidget {
  const ChatListView({
    super.key,
    this.controller,
    this.onChatSelected,
    this.onCommunitySelected,
    this.onOpenArchived,
    this.onOpenChatInSeparateWindow,
    this.desktopSidebar = false,
    this.selectedChatId,
    this.selectedCommunityId,
  });

  final ChatListController? controller;
  final ValueChanged<ChatListSelection>? onChatSelected;
  final ValueChanged<CommunityListSelection>? onCommunitySelected;
  final ValueChanged<ArchivedChatListSelection>? onOpenArchived;
  final Future<void> Function(ChatSummary)? onOpenChatInSeparateWindow;
  final bool desktopSidebar;
  final int? selectedChatId;
  final int? selectedCommunityId;

  @override
  State<ChatListView> createState() => _ChatListViewState();
}

class _ChatListViewState extends State<ChatListView>
    with TickerProviderStateMixin {
  static const _searchPillExtent = ChatListSearchMetrics.pillExtent;

  final ChatListViewModel _model = ChatListViewModel(
    selectFirstFilterOnLoad: true,
    // Folder ids are account-scoped; the remembered folder must not leak
    // across accounts.
    accountSlot: TdClient.shared.activeSlot,
  );
  late final ScrollController _scrollController = _newScrollController();

  /// Drives the folder swipe. [_folderDrag] is the live horizontal travel of
  /// the chat list in pixels; it is kept out of `setState` so a drag repaints
  /// two transforms instead of rebuilding the whole tab.
  final ValueNotifier<double> _folderDrag = ValueNotifier<double>(0);
  late final AnimationController _folderSettleController;
  late final Animation<double> _folderSettle;
  ChatFilterOption? _folderPeek;
  double _folderPeekSide = 1;
  bool _folderDragActive = false;
  bool _folderDragHandled = false;
  double _folderDragOrigin = 0;
  double _folderPagerWidth = 0;
  double _folderSettleFrom = 0;
  double _folderSettleTo = 0;
  ChatFilterOption? _folderSettleTarget;
  VelocityTracker? _folderDragVelocity;
  String _meName = AppStrings.t(AppStringKeys.chatMeLabel);
  TdFileRef? _mePhoto;
  int _meStatusId = 0; // current emoji status, shown after the name
  bool _meIsPremium = false;
  int? _meId;
  StreamSubscription? _userSub;
  StreamSubscription? _connectionSub;
  StreamSubscription? _activeSlotSub;
  ChatListConnectionStatus _connectionStatus =
      ChatListConnectionStatus.connecting;
  int? _openSwipeChat;
  bool _showPlusMenu = false;
  final GlobalKey _addButtonKey = GlobalKey();

  /// Where the + menu hangs from, below whichever row holds the +.
  double? _plusMenuTop;
  bool _showFilterMenu = false;
  int? _pendingScrollToFirstUnreadRequest;
  bool _pendingScrollShouldToggle = false;
  bool _pendingToggleMayHaveUnread = false;
  int _lastHandledScrollToFirstUnreadRequest = 0;
  int _lastHandledToggleFirstUnreadRequest = 0;
  int _lastHandledMarkAllReadRequest = 0;
  int _lastHandledNewChatRequest = 0;
  int _lastHandledFocusSearchRequest = 0;

  /// Starts at the controller's current count, not zero: a list rebuilt for
  /// another account must not replay a folder the previous one was asked for.
  /// Set in [initState].
  int _lastHandledSelectFolderRequest = 0;
  int _pendingScrollAttempts = 0;
  bool _toggleUnreadTargetNext = true;
  bool _archiveRevealed = false;

  /// Frame timestamp of the top-edge pull that is currently stretching the
  /// list, or null when the pull is at rest. The reveal needs
  /// [kArchivePullMinPullingTime] of sustained pull, the same budget the
  /// reference client enforces before it shows the archive — without it a
  /// quick flick over the top edge opens the archive by accident.
  Duration? _archivePullStartedAt;

  /// True while a finger is on the list. The reference client only arms its
  /// archive latch while `isDragging`; keeping the same condition here also
  /// stops the spring-back after a fast flick from opening the archive a
  /// third of a second later, when the frame clock finally passes the minimum
  /// pulling time.
  bool _archivePullPointerActive = false;

  /// True for the build that removes the archive row from the layout. The
  /// drop happens off-screen and its extent is handed back to the scroll
  /// offset in the same frame, so the row must leave instantly instead of
  /// collapsing over the reveal animation's 180ms clock.
  bool _archiveDropInstant = false;

  double _refreshPullDistance = 0;
  bool _isRefreshing = false;
  bool _viewTickerEnabled = true;
  bool _modelDirtyWhileInactive = false;
  bool _reactivationFollowUpPending = false;
  int _lastVisibleRows = 1;
  double? _lastRowWidth;
  final ChatListSwipeSession _chatListSwipeSession = ChatListSwipeSession();
  final ScrollController _folderTabScrollController = ScrollController();
  final Map<int?, GlobalKey> _folderTabKeys = {};

  // The tab strip travels with the folder drag, the reference client's
  // `selectTabWithId(id, progress)`: while the chat list is being pulled
  // toward a neighbour, the strip slides the same fraction of the way toward
  // that neighbour's tab instead of waiting for the landing animation.
  double? _folderTabScrollFrom;
  double? _folderTabScrollTo;
  double _folderTabScrollAnchorProgress = 0;
  int? _folderTabScrollFolderId;

  /// The strip offset a folder drag starts from, so a reversed drag can put
  /// the tabs back exactly where the finger found them.
  double? _folderTabDragStartOffset;
  final Map<int?, GlobalKey> _sideFolderKeys = {};
  bool _foldersInSideRail = false;
  int _nextComposerFocusRequestId = 0;
  OverlayEntry? _desktopChatMenuEntry;
  OverlayEntry? _desktopPlusMenuEntry;

  // Tapping or holding a row's trailing metadata starts multi-select. Rows
  // toggle membership, and the header becomes a command bar over the selected
  // set.
  final Set<int> _selectedChatIds = {};
  bool _selectionMode = false;

  /// Edit-mode pinned drag: the dragged chat and the net slots it has
  /// crossed, shown as row shifts until the drop commits one reorder.
  int? _draggedChatId;

  /// True only for the build that clears the drag shifts together with the
  /// reorder — see [_dragShiftWrapper].
  bool _shiftsClearInstantly = false;
  final Map<int, int> _dragSlotsById = {};

  /// Coordinate space for the drag proxy — the list area below the header.
  final GlobalKey _dragProxyScopeKey = GlobalKey();

  /// Overlay drag proxy (the reference client's ItemTouchHelper overdraw child): the
  /// dragged row's pixels render above the whole list while the row itself
  /// stays in its slot holding the gesture. [_dragProxyTop] is the proxy's
  /// current top edge in the list coordinate space; on drop the proxy glides
  /// to the row's final slot before the commit rebuilds the list.
  int? _dragProxyChatId;
  double _dragProxyTop = 0;
  double _dragProxyHeight = 0;
  double _dragProxyOriginTop = 0;

  /// The edit-mode bar, keyed so "Add to folder" can hang its folder picker
  /// off the overflow button.
  final GlobalKey<ChatSelectionHeaderState> _selectionHeaderKey =
      GlobalKey<ChatSelectionHeaderState>();

  static const double _refreshPullThreshold = 72;

  ScrollController _newScrollController({double initialScrollOffset = 0}) {
    return ScrollController(initialScrollOffset: initialScrollOffset)
      ..addListener(_onScroll);
  }

  final _navigationKeys = <DesktopHotkeyRegistration>[];

  void _navigateChat(DesktopHotkeyAction action) {
    if (!mounted ||
        _selectionMode ||
        !TickerMode.valuesOf(context).enabled ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    final chats = _model
        .chatListEntries(
          communitiesEnabled: context
              .read<ThemeController>()
              .communitiesEnabled,
        )
        .whereType<CommunityChatEntry>()
        .map((e) => e.chat)
        .toList();
    if (chats.isEmpty) return;
    if (action == DesktopHotkeyAction.reopenChat) {
      final accounts = context.read<AccountStore>();
      final userId = accounts.activeSummary?.userId;
      if (userId == null) return;
      final id = DesktopChatWindowService.instance.takeClosedChat(
        accounts.activeSlot,
        userId,
        chats.map((c) => c.id).toSet(),
      );
      if (id != null) {
        unawaited(
          _openChatInSeparateWindow(chats.firstWhere((c) => c.id == id)),
        );
      }
      return;
    }
    final current = chats.indexWhere((c) => c.id == widget.selectedChatId);
    final previous = action == DesktopHotkeyAction.previousChat;
    final index = current < 0
        ? (previous ? chats.length - 1 : 0)
        : (current + (previous ? -1 : 1)) % chats.length;
    unawaited(_openChat(chats[index], focusComposer: true));
  }

  @override
  void initState() {
    super.initState();
    if (!kIsWeb && isDesktopTargetPlatform()) {
      for (final action in [
        DesktopHotkeyAction.previousChat,
        DesktopHotkeyAction.nextChat,
        DesktopHotkeyAction.reopenChat,
      ]) {
        _navigationKeys.add(
          DesktopHotkeyRegistry.instance.register(
            action,
            () => _navigateChat(action),
          ),
        );
      }
    }
    _folderSettleController = AnimationController(
      vsync: this,
      duration: AppMotion.deliberate,
    )..addStatusListener(_onFolderSettleStatus);
    _folderSettle = _folderSettleController.drive(
      CurveTween(curve: AppMotion.standard),
    );
    _folderSettleController.addListener(_onFolderSettleTick);
    _folderDrag.addListener(_onFolderDragTabScroll);
    _model.onAppear();
    _model.addListener(_onModel);
    _lastHandledSelectFolderRequest =
        widget.controller?.selectFolderRequests ?? 0;
    widget.controller?.addListener(_onControllerRequest);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _onControllerRequest();
    });
    _loadMe();
    // Keep the header's name/status/photo live — TDLib emits updateUser for us
    // when the status or profile changes.
    _userSub = TdClient.shared.updatesOf('updateUser').listen((u) {
      if (u.obj('user')?.int64('id') == _meId) _loadMe();
    });
    _connectionSub = TdClient.shared
        .updatesOf('updateConnectionState')
        .listen(_applyConnectionUpdate);
    _activeSlotSub = TdClient.shared.subscribeActiveSlotChanges().listen((_) {
      _refreshConnectionStatus();
    });
    _refreshConnectionStatus();
  }

  @override
  void setState(VoidCallback fn) {
    _builtRows.clear();
    super.setState(fn);
  }

  @override
  void reassemble() {
    _builtRows.clear();
    super.reassemble();
  }

  @override
  void didUpdateWidget(covariant ChatListView oldWidget) {
    _builtRows.clear();
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller == widget.controller) return;
    oldWidget.controller?.removeListener(_onControllerRequest);
    _lastHandledSelectFolderRequest =
        widget.controller?.selectFolderRequests ?? 0;
    widget.controller?.addListener(_onControllerRequest);
  }

  @override
  void didChangeDependencies() {
    _builtRows.clear();
    super.didChangeDependencies();
    final tickerEnabled = TickerMode.valuesOf(context).enabled;
    final reactivated = !_viewTickerEnabled && tickerEnabled;
    _viewTickerEnabled = tickerEnabled;
    if (!reactivated ||
        !_modelDirtyWhileInactive ||
        _reactivationFollowUpPending) {
      return;
    }
    // TickerMode.valuesOf registers an inherited-widget dependency, so the flip
    // that brings this list back already rebuilds it in this same frame with
    // everything the model applied while a conversation covered it. Only the
    // work that needs a finished frame is still owed: scheduling a second full
    // rebuild for the next frame put it in the middle of the returning
    // transition, where the list is rasterizing itself again anyway.
    _modelDirtyWhileInactive = false;
    _reactivationFollowUpPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _reactivationFollowUpPending = false;
      if (!mounted) return;
      if (!_viewTickerEnabled) {
        // Covered again before the frame ended: keep the follow-up owed so the
        // next reactivation runs it.
        _modelDirtyWhileInactive = true;
        return;
      }
      _showModelNotice();
      _runPendingScrollRequest();
    });
  }

  void _onModel() {
    if (!mounted) return;
    if (!_viewTickerEnabled) {
      _modelDirtyWhileInactive = true;
      return;
    }
    _modelDirtyWhileInactive = false;
    final changedRowIds = _model.notifiedRowIds;
    _showModelNotice();
    if (changedRowIds == null ||
        _builtRowsDay != DateText.dayStamp() ||
        // A lifted row shifts its neighbours by where they stand now.
        _draggedChatId != null) {
      setState(() {});
    } else {
      changedRowIds.forEach(_builtRows.remove);
      super.setState(() {});
    }
    _runPendingScrollRequest();
  }

  /// The chat rows as last built, by chat id.
  ///
  /// One message or one contact coming online touches one row, yet the header
  /// and the order around it have to rebuild. Handing back the same widget for
  /// the other rows lets them sit that rebuild out. Only the model can narrow
  /// it: `setState` empties this, so a path that forgets to opt out stays
  /// correct.
  final Map<int, ({ChatSummary chat, Widget row})> _builtRows = {};
  int _builtRowsDay = 0;

  /// Far more rows than any screen shows, and few enough to forget at once
  /// when a long scroll passes them.
  static const _maxBuiltRows = 128;

  Widget _chatRow(ChatSummary chat) {
    final built = _builtRows[chat.id];
    // A re-ingested chat is a new summary under the same id.
    if (built != null && identical(built.chat, chat)) return built.row;
    if (_builtRows.length >= _maxBuiltRows) _builtRows.clear();
    if (_builtRows.isEmpty) _builtRowsDay = DateText.dayStamp();
    final row = _dragShiftWrapper(chat, _swipeRow(chat));
    _builtRows[chat.id] = (chat: chat, row: row);
    return row;
  }

  void _showModelNotice() {
    final notice = _model.notice;
    if (notice == null || !mounted) return;
    _model.clearNotice();
    showToast(context, notice);
  }

  void _runPendingScrollRequest() {
    if (_pendingScrollToFirstUnreadRequest == null) return;
    _tryScrollToFirstUnread();
  }

  void _onScroll() {
    if (!mounted) return;
    final positions = _scrollController.positions;
    if (positions.length != 1) return;
    final position = positions.single;
    final theme = context.read<ThemeController>();
    final rowHeight = chatListRowExtentFor(
      context,
      listen: false,
      width: _lastRowWidth,
    );
    if (_pullDownArchiveEnabled && position.hasContentDimensions) {
      final pullOffset = chatListTopOverscrollOffset(
        position.pixels,
        minScrollExtent: position.minScrollExtent,
      );
      if (pullOffset <= 0) {
        _archivePullStartedAt = null;
      } else {
        _archivePullStartedAt ??=
            SchedulerBinding.instance.currentSystemFrameTimeStamp;
      }
      if (_pullDownArchiveArmed(position, rowHeight)) {
        _revealPullDownArchive();
      } else if (_archiveRevealed &&
          chatListShouldHidePullDownArchive(
            scrollPixels: position.pixels,
            minScrollExtent: position.minScrollExtent,
            rowHeight: _archiveExtent(),
            leadingExtent: _leadingListControlsExtent(theme),
          )) {
        _dropRevealedPullDownArchive(position);
      }
    }
    if (position.extentAfter < rowHeight * 8) {
      _model.loadMore();
    }
  }

  /// The pull-down archive exists at all: the All folder, at least one
  /// archived chat, and the pull-down display mode.
  bool get _pullDownArchiveEnabled {
    final theme = context.read<ThemeController>();
    return _model.isAllFilter &&
        _model.archived.isNotEmpty &&
        effectiveChatListArchiveDisplayMode(theme.archivedChatsDisplayMode) ==
            ArchivedChatsDisplayMode.pullDown;
  }

  /// Whether the current pull satisfies the reference client's reveal gates:
  /// 85% of the row is out (`SNAP_HEIGHT`), the pull has spent
  /// [kArchivePullMinPullingTime], and a finger still owns the list.
  ///
  /// The time is read off the frame clock, which widget tests advance with
  /// `pump`, so the harness and the device measure the same thing.
  bool _pullDownArchiveArmed(ScrollPosition position, double rowHeight) {
    if (_archiveRevealed || !_archivePullPointerActive) return false;
    if (!_pullDownArchiveEnabled) return false;
    final startedAt = _archivePullStartedAt;
    if (startedAt == null) return false;
    if (SchedulerBinding.instance.currentSystemFrameTimeStamp - startedAt <
        kArchivePullMinPullingTime) {
      return false;
    }
    return chatListShouldRevealPullDownArchive(
      pullOffset: chatListTopOverscrollOffset(
        position.pixels,
        minScrollExtent: position.minScrollExtent,
      ),
      rowHeight: rowHeight,
    );
  }

  /// The reference client commits the reveal on ACTION_UP as well: a pull
  /// that is already past the snap height and the minimum time shows the
  /// archive when the finger lifts, even if no further scroll event arrives
  /// to re-check it.
  void _armPullDownArchiveOnRelease() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    final rowHeight = chatListRowExtentFor(
      context,
      listen: false,
      width: _lastRowWidth,
    );
    if (_pullDownArchiveArmed(position, rowHeight)) {
      _revealPullDownArchive();
    }
  }

  /// Latches the archive row open.
  ///
  /// The reference client fires a KEYBOARD_TAP haptic the moment the pull
  /// passes its snap height and the archive becomes showable — the same
  /// `performHapticFeedback(KEYBOARD_TAP)` this `tap()` sends.
  void _revealPullDownArchive() {
    unawaited(AppHaptics.tap());
    setState(() {
      _archiveRevealed = true;
      _archiveDropInstant = false;
    });
  }

  /// Drops the revealed archive row once the user has scrolled it out of the
  /// list, exactly like the reference client's adapter — the row is an
  /// ordinary list item, not a sticky header, so it has to be pulled out
  /// again.
  ///
  /// The row leaves the layout while it is already off-screen, so the sliver
  /// shrinks above the viewport. Handing that height back to the offset in
  /// the same frame keeps the chat rows exactly where they are. It has to be
  /// instant: an AnimatedSize collapse would shave the extent over 180ms
  /// under an offset that was already corrected, dragging the list down.
  void _dropRevealedPullDownArchive(ScrollPosition position) {
    final removed = _archiveExtent();
    setState(() {
      _archiveRevealed = false;
      _archiveDropInstant = true;
    });
    final target = math.max(
      position.minScrollExtent,
      position.pixels - removed,
    );
    if (target < position.pixels) position.setPixels(target);
  }

  @override
  void dispose() {
    for (final key in _navigationKeys) {
      key.dispose();
    }
    widget.controller?.clearSideFolders(this);
    _dismissDesktopChatMenu();
    _dismissDesktopPlusMenu();
    _userSub?.cancel();
    _connectionSub?.cancel();
    _activeSlotSub?.cancel();
    widget.controller?.removeListener(_onControllerRequest);
    _folderSettleController.dispose();
    _folderDrag.removeListener(_onFolderDragTabScroll);
    _folderDrag.dispose();
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _folderTabScrollController.dispose();
    _model.removeListener(_onModel);
    _model.dispose();
    super.dispose();
  }

  Future<void> _loadMe() async {
    try {
      final me = await TdClient.shared.query({'@type': 'getMe'});
      final name = TDParse.userName(me);
      if (mounted) {
        setState(() {
          if (name.isNotEmpty) _meName = name;
          _mePhoto = TDParse.smallPhoto(me.obj('profile_photo'));
          _meStatusId = TDParse.emojiStatusCustomEmojiId(
            me.obj('emoji_status'),
          );
          _meIsPremium = LocalPremium.shared.premiumForMe(
            me.boolean('is_premium') ?? false,
          );
          _meId = me.int64('id');
          _model.meId = _meId;
        });
      }
    } catch (_) {}
  }

  void _applyConnectionUpdate(Map<String, dynamic> update) {
    _setConnectionStatus(
      chatListConnectionStatusForTdState(update.obj('state')?.type),
    );
  }

  void _setConnectionStatus(ChatListConnectionStatus status) {
    if (!mounted || status == _connectionStatus) return;
    setState(() => _connectionStatus = status);
  }

  /// Seeds the header from the last connection state TDLib reported for the
  /// active account.
  ///
  /// `updateConnectionState` is push-only and TDLib sends it just once per
  /// change, so a view that mounts after the account settled would otherwise
  /// have nothing to read. There is no request to ask with: TDLib has no
  /// `getConnectionState`, and `getCurrentState` would serialise the whole
  /// account to answer about one field. An unknown answer stays `connecting` —
  /// never `disconnected`, which would claim a state TDLib never reported.
  void _refreshConnectionStatus() {
    if (!mounted) return;
    final stateType = TdClient.shared.latestConnectionStateUpdate
        ?.obj('state')
        ?.type;
    _setConnectionStatus(
      stateType == null
          ? ChatListConnectionStatus.connecting
          : chatListConnectionStatusForTdState(stateType),
    );
  }

  Future<void> _openChat(ChatSummary chat, {bool focusComposer = false}) async {
    final composerFocusRequestId = focusComposer
        ? ++_nextComposerFocusRequestId
        : 0;
    final onChatSelected = widget.onChatSelected;
    if (onChatSelected != null) {
      onChatSelected(
        ChatListSelection.fromChat(
          chat,
          composerFocusRequestId: composerFocusRequestId,
        ),
      );
      return;
    }
    if (chat.isSavedMessages) {
      unawaited(
        pushAppChatRoute(
          context,
          _chatEntryRoute(
            ChatView(
              chatId: chat.id,
              title: chat.visibleTitle,
              seedMessage: chat.lastChatMessage,
              requestComposerFocusOnReady: focusComposer,
            ),
          ),
        ),
      );
      return;
    }
    if (chat.supportsTopics) {
      // Forum and bot topic chats open in the regular transcript; the
      // header's topic tab strip switches topics inline.
      unawaited(
        pushAppChatRoute(
          context,
          _chatEntryRoute(
            ChatView(
              chatId: chat.id,
              title: chat.title,
              seedMessage: chat.lastChatMessage,
              requestComposerFocusOnReady: focusComposer,
            ),
          ),
        ),
      );
      return;
    }
    unawaited(
      pushAppChatRoute(
        context,
        _chatEntryRoute(
          ChatView(
            chatId: chat.id,
            title: chat.title,
            seedMessage: chat.lastChatMessage,
            requestComposerFocusOnReady: focusComposer,
          ),
        ),
      ),
    );
  }

  void _openCommunity(CommunityGroupEntry entry) =>
      _openCommunityHub(entry.community);

  /// Opens the community hub, whether the caller came from the folded
  /// chat-list row or from a member chat's corner badge.
  void _openCommunityHub(CommunitySummary community) {
    if (!context.read<ThemeController>().communitiesEnabled) return;
    final selection = CommunityListSelection(
      community: community,
      chats: _model.chatsInCommunity(community.id),
      viewableChats: _model.viewableChatsInCommunity(community.id),
      onCollapsedChanged: (value) =>
          _model.setCommunityCollapsed(community.id, value),
      updates: _model,
      chatsProvider: () => _model.chatsInCommunity(community.id),
      viewableChatsProvider: () =>
          _model.viewableChatsInCommunity(community.id),
    );
    final onCommunitySelected = widget.onCommunitySelected;
    if (onCommunitySelected != null) {
      onCommunitySelected(selection);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CommunityView(
          community: selection.community,
          chats: selection.chats,
          viewableChats: selection.viewableChats,
          updates: selection.updates,
          chatsProvider: selection.chatsProvider,
          viewableChatsProvider: selection.viewableChatsProvider,
          onCollapsedChanged: selection.onCollapsedChanged,
        ),
      ),
    );
  }

  void _showAddMenu() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const AddPeopleView()));
  }

  void _createGroup() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const CreateGroupView()));
  }

  Future<void> _createChannel() async {
    final title = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => const EditFieldView(
          allowEmpty: false,
          actionLabel: AppStringKeys.chatInfoCreate,
          title: AppStringKeys.chatListCreateChannel,
          initial: '',
          hint: AppStringKeys.chatListChannelName,
        ),
      ),
    );
    if (title == null || title.isEmpty) return;
    try {
      final chat = await TdClient.shared.query({
        '@type': 'createNewSupergroupChat',
        'title': title,
        'is_channel': true,
        'description': '',
      });
      final id = chat.int64('id') ?? chat.int64('chat_id');
      if (!mounted || id == null) return;
      final selection = ChatListSelection(chatId: id, title: title);
      if (widget.onChatSelected != null) {
        widget.onChatSelected!(selection);
        return;
      }
      unawaited(
        pushAppChatRoute(
          context,
          _chatEntryRoute(ChatView(chatId: id, title: title)),
        ),
      );
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.chatListCreateChannelFailed);
      }
    }
  }

  void _selectPlusMenuItem(String label) {
    _dismissDesktopPlusMenu();
    setState(() => _showPlusMenu = false);
    switch (label) {
      case AppStringKeys.topicChatSearch:
        Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const SearchView()));
      case AppStringKeys.chatListScanQrCode:
        _openQrScanner();
      case AppStringKeys.chatListCreateGroup:
        _createGroup();
      case AppStringKeys.chatListCreateChannel:
        _createChannel();
      case AppStringKeys.chatListAddFriendOrGroup:
        _showAddMenu();
      case AppStringKeys.communityTitle:
        _openCommunityDirectory();
    }
  }

  void _openPlusMenu() {
    _dismissDesktopPlusMenu();
    if (!widget.desktopSidebar) {
      setState(() {
        _plusMenuTop = _plusMenuTopBelowButton();
        _showPlusMenu = true;
        _showFilterMenu = false;
      });
      return;
    }

    // Without the title bar mounted there is nothing to hang the menu off;
    // fall back to the in-pane menu rather than dropping the tap.
    final globalAnchor = DesktopChatListTitleBarAnchors.addButtonRect();
    if (globalAnchor == null) {
      setState(() {
        _showPlusMenu = true;
        _showFilterMenu = false;
      });
      return;
    }

    setState(() {
      _showPlusMenu = false;
      _showFilterMenu = false;
    });
    final overlay = Overlay.of(context, rootOverlay: true);
    // addButtonRect reports global coordinates but Positioned lays out in the
    // overlay's own space, and the two only coincide when the overlay starts
    // at the window origin.
    final overlayBox = overlay.context.findRenderObject();
    final anchor = overlayBox is RenderBox
        ? Rect.fromPoints(
            overlayBox.globalToLocal(globalAnchor.topLeft),
            overlayBox.globalToLocal(globalAnchor.bottomRight),
          )
        : globalAnchor;
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _DesktopTitleBarPlusMenuOverlay(
        anchor: anchor,
        onDismiss: () {
          if (identical(_desktopPlusMenuEntry, entry)) {
            _desktopPlusMenuEntry = null;
          }
          entry.remove();
        },
        child: PlusMenu(
          key: const ValueKey('desktop-title-bar-plus-menu'),
          onSelect: _selectPlusMenuItem,
          showCommunities:
              context.read<ThemeController>().communitiesEnabled &&
              _model.hasAvailableCommunities,
        ),
      ),
    );
    _desktopPlusMenuEntry = entry;
    overlay.insert(entry);
  }

  void _dismissDesktopPlusMenu() {
    final entry = _desktopPlusMenuEntry;
    _desktopPlusMenuEntry = null;
    entry?.remove();
  }

  void _openCommunityDirectory() {
    if (!context.read<ThemeController>().communitiesEnabled) return;
    final entries = [
      for (final community in _model.availableCommunities)
        CommunityGroupEntry(
          community: community,
          chats: [
            ..._model.chatsInCommunity(community.id),
            ..._model.viewableChatsInCommunity(community.id),
          ],
        ),
    ];
    if (entries.isEmpty) return;
    if (entries.length == 1) {
      _openCommunity(entries.single);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            _CommunityDirectoryView(entries: entries, onOpen: _openCommunity),
      ),
    );
  }

  Future<void> _openQrScanner() async {
    final value = await scanMessageQrCode(context);
    if (!mounted || value == null || value.trim().isEmpty) return;
    await openLink(context, value, keepTelegramInApp: true);
  }

  /// Opens the folder's popup menu.
  ///
  /// The "All chats" tab has no folder to edit, extend or delete, so it
  /// offers only the list-wide read and order commands. Every real folder
  /// gains the destructive delete row the reference client shows at the bottom of the
  /// same popup.
  Future<void> _showFolderMenu(ChatFilterOption filter, Rect anchor) async {
    final folderId = filter.folderId;
    await showAppAnchoredMenu(
      context: context,
      anchor: anchor,
      header: filter.title.l10n(context),
      actions: [
        if (folderId != null)
          AppMenuAction(
            key: 'edit',
            label: AppStrings.t(AppStringKeys.chatFolderManagementEditFolder),
            icon: HeroAppIcons.pen,
            onSelected: () => unawaited(_editFolder(filter)),
          ),
        if (folderId != null)
          AppMenuAction(
            key: 'add-chat',
            label: AppStrings.t(AppStringKeys.chatFolderManagementAddChat),
            icon: HeroAppIcons.plus,
            onSelected: () => unawaited(_addChatToFolder(filter)),
          ),
        AppMenuAction(
          key: 'mark-read',
          label: AppStrings.t(AppStringKeys.chatFolderManagementMarkAllRead),
          icon: HeroAppIcons.check,
          onSelected: () => unawaited(_markFolderRead(filter)),
        ),
        AppMenuAction(
          key: 'reorder',
          label: AppStrings.t(AppStringKeys.chatFolderManagementReorderFolders),
          icon: HeroAppIcons.bars,
          onSelected: () => unawaited(_reorderFolders()),
        ),
        if (folderId != null)
          AppMenuAction(
            key: 'delete',
            label: AppStrings.t(AppStringKeys.chatFolderManagementDeleteFolder),
            icon: HeroAppIcons.trash,
            destructive: true,
            onSelected: () => unawaited(_deleteFolder(filter)),
          ),
      ],
    );
  }

  /// Deletes a folder after a confirmation, offering to also leave chats
  /// that exist only inside a shared folder — the same flow the management
  /// screen's delete button runs.
  Future<void> _deleteFolder(ChatFilterOption filter) async {
    final id = filter.folderId;
    if (id == null) return;
    final client = TdClient.shared;
    final clientId = client.activeClientId;
    final service = ChatFolderService(
      query: (request) => client.queryTo(request, clientId),
    );
    final confirmed = await showAppConfirmDialog(
      context,
      title: AppStrings.t(AppStringKeys.passkeysDeleteMessage, {
        'value1': filter.title.l10n(context),
      }),
      confirmText: AppStringKeys.chatInfoRemove,
      destructive: true,
    );
    if (!confirmed || !mounted || client.activeClientId != clientId) return;
    try {
      var leaveChatIds = const <int>[];
      try {
        final suggested = await service.chatsToLeave(id);
        if (suggested.isNotEmpty && mounted) {
          final leave = await showAppConfirmDialog(
            context,
            title: AppStrings.t(
              suggested.length == 1
                  ? AppStringKeys.chatFolderManagementAlsoLeaveOneChat
                  : AppStringKeys.chatFolderManagementAlsoLeaveChats,
              {'value1': suggested.length},
            ),
            confirmText: AppStringKeys.chatInfoLeaveGroup,
            cancelText: AppStrings.t(
              AppStringKeys.chatFolderManagementKeepChats,
            ),
            destructive: true,
          );
          if (leave) leaveChatIds = suggested;
        }
      } catch (_) {
        // Ordinary folders don't have chats suggested for leaving.
      }
      if (!mounted || client.activeClientId != clientId) return;
      await service.delete(id, leaveChatIds: leaveChatIds);
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(
            AppStringKeys.chatFolderManagementCouldnTDeleteFolderValue1,
            {'value1': error},
          ),
        );
      }
    }
  }

  /// Opens the full folder editor and writes the returned draft back.
  Future<void> _editFolder(ChatFilterOption filter) async {
    final id = filter.folderId;
    if (id == null) return;
    final client = TdClient.shared;
    final clientId = client.activeClientId;
    final service = ChatFolderService(
      query: (request) => client.queryTo(request, clientId),
    );
    try {
      final raw = await service.getFolder(id);
      if (!mounted || client.activeClientId != clientId) return;
      final original = ChatFolderDraft.fromRaw(raw);
      final tagsEnabled =
          context.read<ChatFolderTagController?>()?.enabled ?? false;
      Widget editor(BuildContext _) => ChatFolderEditorView(
        initial: original,
        folderId: id,
        service: service,
        tagsEnabled: tagsEnabled,
      );
      final edited = isDesktopTargetPlatform()
          ? await showDesktopPanel<ChatFolderDraft>(context, builder: editor)
          : await Navigator.of(
              context,
              rootNavigator: true,
            ).push<ChatFolderDraft>(
              AppPageRoute(pageBuilder: (context, _, _) => editor(context)),
            );
      if (edited == null || !mounted || client.activeClientId != clientId) {
        return;
      }
      await service.edit(id, edited);
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(
            AppStringKeys.chatFolderManagementCouldnTUpdateFolderValue1,
            {'value1': error},
          ),
        );
      }
    }
  }

  /// Adds one picked chat to the folder's included rules.
  ///
  /// The folder is re-read after the picker closes so the merge keeps rules
  /// that changed while the picker was open, and a chat that was explicitly
  /// excluded stops being excluded once it is included.
  Future<void> _addChatToFolder(ChatFilterOption filter) async {
    final id = filter.folderId;
    if (id == null) return;
    final client = TdClient.shared;
    final clientId = client.activeClientId;
    final accountSlot = client.activeSlot;
    final service = ChatFolderService(
      query: (request) => client.queryTo(request, clientId),
    );
    try {
      final picked = await Navigator.of(context).push<ChatSummary>(
        AppPageRoute(
          pageBuilder: (_, _, _) => ChatPickerView(
            title: AppStrings.t(AppStringKeys.chatFolderManagementAddChat),
            accountSlot: accountSlot,
          ),
        ),
      );
      if (picked == null || !mounted || client.activeClientId != clientId) {
        return;
      }
      final raw = await service.getFolder(id);
      if (!mounted || client.activeClientId != clientId) return;
      final draft = ChatFolderDraft.fromRaw(raw);
      final excluded = {...draft.excludedChatIds}..remove(picked.id);
      await service.edit(
        id,
        draft.copyWith(
          includedChatIds: {...draft.includedChatIds, picked.id},
          excludedChatIds: excluded,
        ),
      );
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(
            AppStringKeys.chatFolderManagementCouldnTUpdateFolderValue1,
            {'value1': error},
          ),
        );
      }
    }
  }

  Future<void> _markFolderRead(ChatFilterOption filter) async {
    final id = filter.folderId;
    try {
      if (id == null) {
        // "All chats" is the whole account, not whichever folder happens to be
        // selected: the main list is enumerated through TDLib so chats this
        // view never loaded are cleared too.
        await _model.markAllChatsRead();
      } else {
        await _model.markFolderRead(id);
      }
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(
            AppStringKeys.chatFolderManagementCouldnTMarkAllReadValue1,
            {'value1': error},
          ),
        );
      }
    }
  }

  /// Opens the order sheet with every folder the account currently has.
  Future<void> _reorderFolders() async {
    final client = TdClient.shared;
    final clientId = client.activeClientId;
    final service = ChatFolderService(
      query: (request) => client.queryTo(request, clientId),
    );
    final update = client.latestChatFoldersUpdate;
    final accounts = context.read<AccountStore?>();
    final userId = _meId ?? accounts?.activeUserId;
    // Only a server Premium account may set the main list's position; the
    // local-premium switch stands in for it on this device. With neither,
    // the sheet keeps All chats pinned and shows a lock instead of a grip.
    final canMoveMainList =
        LocalPremium.shared.enabled ||
        (accounts?.activeSummary?.isPremium ?? false);
    final serverPosition = update?.integer('main_chat_list_position') ?? 0;
    final mainListPosition =
        LocalFolderOrderStore.shared.positionFor(userId) ?? serverPosition;
    try {
      var folders = await service.load(update);
      if (!mounted || client.activeClientId != clientId) return;
      if (folders.isEmpty) {
        // The bootstrap update may not be in the client cache yet; the tab
        // strip already knows the ids and names, and reorder only needs those.
        folders = [
          for (final option in _model.filters)
            if (option.folderId case final int folderId)
              ChatFolderRecord(
                id: folderId,
                title: option.title,
                raw: const <String, dynamic>{},
                hasInviteLinks: false,
              ),
        ];
      }
      if (folders.isEmpty) return;
      await showChatFolderReorderSheet(
        context: context,
        folders: folders,
        mainListPosition: mainListPosition,
        service: service,
        canMoveMainList: canMoveMainList,
        onMainListPositionSaved: (position) {
          LocalFolderOrderStore.shared.setPosition(userId, position);
        },
        // The sheet outlives this surface; a save after the account changed
        // would write the old folder order into the replacement account.
        canSave: () => mounted && client.activeClientId == clientId,
      );
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(
            AppStringKeys.chatFolderManagementCouldnTLoadChatFoldersValue1,
            {'value1': error},
          ),
        );
      }
    }
  }

  /// The pressed folder tab's rect in global coordinates, so its popup menu
  /// can hang off the tab itself; empty when the tab has no render object
  /// yet (the menu then refuses to open).
  Rect _folderTabRect(Key key) {
    final context = (key as GlobalKey).currentContext;
    final box = context?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return Rect.zero;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  void _selectFilter(ChatFilterOption filter) {
    if (!mounted) return;
    setState(() => _showFilterMenu = false);
    _switchToFilter(filter);
  }

  void _switchToFilter(ChatFilterOption filter) {
    if (_folderSettleController.isAnimating) {
      // Already on its way there: let the slide finish instead of restarting
      // it. Anything else in flight lands first, so the next slide starts from
      // a settled page rather than snapping back through zero.
      final pending = _folderSettleTarget;
      if (pending != null && pending.folderId == filter.folderId) return;
      _folderSettleController.stop();
      _finishFolderSettle();
    }
    final currentFolderId = _model.selectedFilter.folderId;
    if (filter.folderId == currentFolderId) return;
    final direction = _folderDirection(currentFolderId, filter.folderId);
    if (_folderPagerWidth <= 0 ||
        _folderDragActive ||
        AppMotion.isReduced(context)) {
      _folderDrag.value = 0;
      _commitFolderSwitch(filter, direction: direction);
      return;
    }
    // A tab tap gets the same slide a drag does, so both ways of changing
    // folders read as the list moving rather than the screen being swapped.
    setState(() {
      _folderPeek = filter;
      _folderPeekSide = direction;
    });
    _model.prefetchFolder(filter.folderId);
    _folderSettleTarget = filter;
    _ensureFolderTabVisible(filter.folderId, direction);
    _startFolderSettle(to: -direction * _folderPagerWidth, velocity: 0);
  }

  /// +1 when [toFolderId] sits after [fromFolderId] in the tab order, so the
  /// incoming list enters from the right.
  double _folderDirection(int? fromFolderId, int? toFolderId) {
    final filters = _model.filters;
    final from = filters.indexWhere((f) => f.folderId == fromFolderId);
    final to = filters.indexWhere((f) => f.folderId == toFolderId);
    if (from < 0 || to < 0) return 1;
    return to > from ? 1 : -1;
  }

  void _commitFolderSwitch(
    ChatFilterOption filter, {
    required double direction,
  }) {
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    setState(() {
      _folderPeek = null;
      _openSwipeChat = null;
      _archiveRevealed = false;
      _archivePullStartedAt = null;
      _archiveDropInstant = false;
      _refreshPullDistance = 0;
    });
    _model.selectFilter(filter);
    _ensureFolderTabVisible(filter.folderId, direction);
  }

  void _startFolderSettle({required double to, required double velocity}) {
    _folderSettleFrom = _folderDrag.value;
    _folderSettleTo = to;
    if (_folderSettleFrom == to) {
      _finishFolderSettle();
      return;
    }
    final distance = (to - _folderSettleFrom).abs();
    final width = math.max(_folderPagerWidth, 1);
    // Follow the release: a fast flick finishes in about the time the finger
    // would have needed to cover what is left.
    final coast = velocity.abs() > 1 ? distance / velocity.abs() * 1000 : null;
    final glide = 110 + 210 * (distance / width);
    _folderSettleController
      ..duration = Duration(
        milliseconds: (coast == null ? glide : math.min(glide, coast))
            .clamp(90, 320)
            .round(),
      )
      ..forward(from: 0);
  }

  void _onFolderSettleTick() {
    _folderDrag.value = ui.lerpDouble(
      _folderSettleFrom,
      _folderSettleTo,
      _folderSettle.value,
    )!;
  }

  void _onFolderSettleStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) _finishFolderSettle();
  }

  void _finishFolderSettle() {
    if (!mounted) return;
    final target = _folderSettleTarget;
    final direction = _folderPeekSide;
    _folderSettleTarget = null;
    // Dropping the travel and swapping the folder in the same frame hands the
    // peek's position straight to the real list, so nothing jumps on landing.
    // The tab strip's drag travel is dropped first: the same frame resets the
    // drag notifier to zero, and the strip must stay where the drag left it.
    _clearFolderTabScrollAnchor();
    _folderTabDragStartOffset = null;
    _folderDrag.value = 0;
    if (target == null) {
      setState(() => _folderPeek = null);
      _ensureFolderTabVisible(_model.selectedFilter.folderId, -direction);
      return;
    }
    _commitFolderSwitch(target, direction: direction);
  }

  /// Slides the strip with the folder drag. The reference client calls
  /// `selectTabWithId(next, progress)` on every move; the tab strip smooth
  /// scrolls to that tab while the list is still under the finger. Here the
  /// strip follows the same progress fraction, which also covers a target tab
  /// that is completely outside the viewport (all tabs are built).
  void _onFolderDragTabScroll() {
    final from = _folderTabScrollFrom;
    final to = _folderTabScrollTo;
    final width = _folderPagerWidth;
    if (from == null || to == null || width <= 0) return;
    if (!_folderTabScrollController.hasClients) return;
    final position = _folderTabScrollController.position;
    if (!position.hasContentDimensions) return;
    final progress = (_folderDrag.value.abs() / width).clamp(0.0, 1.0);
    final anchor = _folderTabScrollAnchorProgress;
    final t = anchor >= 0.999
        ? 1.0
        : ((progress - anchor) / (1 - anchor)).clamp(0.0, 1.0);
    final offset = ui.lerpDouble(from, to, t)!;
    final clamped = offset.clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if ((position.pixels - clamped).abs() < 0.1) return;
    _folderTabScrollController.jumpTo(clamped);
  }

  /// Anchors the strip's travel for [neighbour] at the drag's current
  /// [progress]; a null neighbour anchors back to the resting offset.
  void _anchorFolderTabScroll(ChatFilterOption? neighbour, double progress) {
    if (!_folderTabScrollController.hasClients) {
      _clearFolderTabScrollAnchor();
      return;
    }
    if (_folderTabScrollFolderId == neighbour?.folderId &&
        _folderTabScrollTo != null) {
      return;
    }
    final target = neighbour == null
        ? _folderTabDragStartOffset
        : _revealFolderTabOffset(neighbour.folderId);
    if (target == null) {
      _clearFolderTabScrollAnchor();
      return;
    }
    final from = _folderTabScrollController.offset;
    if ((from - target).abs() < 0.5) {
      _clearFolderTabScrollAnchor();
      return;
    }
    _folderTabScrollFrom = from;
    _folderTabScrollTo = target;
    _folderTabScrollAnchorProgress = progress.clamp(0.0, 1.0);
    _folderTabScrollFolderId = neighbour?.folderId;
  }

  void _clearFolderTabScrollAnchor() {
    _folderTabScrollFrom = null;
    _folderTabScrollTo = null;
    _folderTabScrollFolderId = null;
    _folderTabScrollAnchorProgress = 0;
  }

  /// The minimal strip offset that brings [folderId]'s tab fully into view,
  /// keeping the strip's own edge padding between the tab and the viewport
  /// edge: a tab that lands flush against the screen edge reads as clipped.
  /// Requires the tab to be built, which the strip guarantees by laying every
  /// tab out in a row (the reference can scroll to an unbuilt adapter
  /// position; a lazy Flutter list cannot).
  double? _revealFolderTabOffset(int? folderId) {
    final ctx = _folderTabKeys[folderId]?.currentContext;
    if (ctx == null) return null;
    final renderBox = ctx.findRenderObject() as RenderBox?;
    if (renderBox == null || !renderBox.hasSize) return null;
    final scrollableState = Scrollable.of(ctx);
    final viewportBox =
        scrollableState.context.findRenderObject() as RenderBox?;
    if (viewportBox == null) return null;
    final tabPos = renderBox.localToGlobal(Offset.zero);
    final viewPos = viewportBox.localToGlobal(Offset.zero);
    final tabLeft = tabPos.dx - viewPos.dx;
    final tabRight = tabLeft + renderBox.size.width;
    final viewportWidth = viewportBox.size.width;
    final current = _folderTabScrollController.offset;
    const gap = AppSpacing.lg;
    if (tabRight > viewportWidth) {
      return current + (tabRight - (viewportWidth - gap));
    }
    if (tabLeft < 0) return current + (tabLeft - gap);
    return current;
  }

  void _ensureFolderTabVisible(int? folderId, double direction) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final key = (_foldersInSideRail
          ? _sideFolderKeys
          : _folderTabKeys)[folderId];
      final ctx = key?.currentContext;
      if (ctx == null) return;
      final renderBox = ctx.findRenderObject() as RenderBox?;
      if (renderBox == null) return;

      // Scrollable.of asserts rather than returning null, so the row is either
      // inside a scrollable or this is a programming error worth surfacing.
      final scrollableState = Scrollable.of(ctx);
      final viewportBox =
          scrollableState.context.findRenderObject() as RenderBox?;
      if (viewportBox == null) return;

      final tabPos = renderBox.localToGlobal(Offset.zero);
      final viewPos = viewportBox.localToGlobal(Offset.zero);
      final vertical =
          axisDirectionToAxis(scrollableState.axisDirection) == Axis.vertical;
      final tabLeft = vertical ? tabPos.dy : tabPos.dx;
      final tabRight =
          tabLeft + (vertical ? renderBox.size.height : renderBox.size.width);
      final viewLeft = vertical ? viewPos.dy : viewPos.dx;
      final viewRight =
          viewLeft +
          (vertical ? viewportBox.size.height : viewportBox.size.width);

      // Leave the strip's own edge padding between the tab and the viewport
      // edge: a tab that lands flush against the screen edge reads as clipped.
      // The vertical side rail keeps its own layout, so the gap is horizontal
      // only.
      final gap = vertical ? 0.0 : AppSpacing.lg;
      final position = scrollableState.position;
      final current = position.pixels;
      double? target;
      if (direction > 0 && tabRight > viewRight - gap) {
        target = current + (tabRight - (viewRight - gap));
      } else if (direction < 0 && tabLeft < viewLeft + gap) {
        target = current + (tabLeft - (viewLeft + gap));
      } else {
        return;
      }
      final clamped = target.clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      if ((clamped - current).abs() < 0.5) return;
      final duration = AppMotion.duration(
        context,
        const Duration(milliseconds: 250),
      );
      if (duration == Duration.zero) {
        position.jumpTo(clamped);
        return;
      }
      unawaited(
        position.animateTo(
          clamped,
          duration: duration,
          curve: Curves.easeOutCubic,
        ),
      );
    });
  }

  void _onControllerRequest() {
    final markAllRequest = widget.controller?.markAllReadRequests ?? 0;
    if (markAllRequest > _lastHandledMarkAllReadRequest) {
      _lastHandledMarkAllReadRequest = markAllRequest;
      _model.markAllRead();
    }

    final selectFolderRequest = widget.controller?.selectFolderRequests ?? 0;
    if (selectFolderRequest > _lastHandledSelectFolderRequest) {
      _lastHandledSelectFolderRequest = selectFolderRequest;
      _selectRequestedFolder(widget.controller?.requestedFolderId);
    }

    final newChatRequest = widget.controller?.newChatRequests ?? 0;
    if (newChatRequest > _lastHandledNewChatRequest) {
      _lastHandledNewChatRequest = newChatRequest;
      _openPlusMenu();
    }

    final focusSearchRequest = widget.controller?.focusSearchRequests ?? 0;
    if (focusSearchRequest > _lastHandledFocusSearchRequest) {
      _lastHandledFocusSearchRequest = focusSearchRequest;
      Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const SearchView()));
    }

    final request = widget.controller?.scrollToFirstUnreadRequests ?? 0;
    if (request > _lastHandledScrollToFirstUnreadRequest) {
      _beginScrollRequest(request, toggle: false, mayHaveUnread: true);
    }

    final toggleRequest = widget.controller?.toggleFirstUnreadRequests ?? 0;
    if (toggleRequest > _lastHandledToggleFirstUnreadRequest) {
      _beginScrollRequest(
        toggleRequest,
        toggle: true,
        mayHaveUnread: widget.controller?.toggleRequestMayHaveUnread ?? false,
      );
    }
  }

  /// A folder picked outside the list (the Messages tab's long-press menu)
  /// switches the same way a folder tab tap does. A list that is not on screen
  /// has nothing to slide, so it commits at once and is already there when the
  /// tab comes back.
  void _selectRequestedFolder(int? folderId) {
    final filter = _model.filters
        .where((filter) => filter.folderId == folderId)
        .firstOrNull;
    if (filter == null || !mounted) return;
    setState(() => _showFilterMenu = false);
    if (_viewTickerEnabled) {
      _switchToFilter(filter);
      return;
    }
    if (_folderSettleController.isAnimating) {
      _folderSettleController.stop();
      _finishFolderSettle();
    }
    final currentFolderId = _model.selectedFilter.folderId;
    if (filter.folderId == currentFolderId) return;
    _folderDrag.value = 0;
    _commitFolderSwitch(
      filter,
      direction: _folderDirection(currentFolderId, filter.folderId),
    );
  }

  /// The choices the Messages tab menu mirrors: none while folders are not
  /// displayed or there is nothing to switch between.
  ChatFolderChoices _folderChoices(ChatFolderDisplayMode folderMode) {
    final filters = _model.filters;
    if (folderMode == ChatFolderDisplayMode.hidden || filters.length < 2) {
      return const ChatFolderChoices();
    }
    return ChatFolderChoices(
      filters: filters,
      selectedFolderId: _model.selectedFilter.folderId,
    );
  }

  void _beginScrollRequest(
    int request, {
    required bool toggle,
    required bool mayHaveUnread,
  }) {
    _pendingScrollToFirstUnreadRequest = request;
    _pendingScrollShouldToggle = toggle;
    _pendingToggleMayHaveUnread = mayHaveUnread;
    _pendingScrollAttempts = 0;
    // Jump inside the folder the reader is in. Forcing the All folder here
    // would also forget the remembered one (selectAllFilter clears it), and
    // The reference client toggles within the open folder too.
    _model.loadMore();
    _tryScrollToFirstUnread();
  }

  void _tryScrollToFirstUnread() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _pendingScrollToFirstUnreadRequest == null) return;
      if (!_scrollController.hasClients ||
          !_scrollController.position.hasContentDimensions) {
        _retryScrollToFirstUnread();
        return;
      }
      final firstUnread = _firstUnreadScrollOffset();
      final target = _targetScrollOffsetForRequest(firstUnread);
      if (target == null ||
          (_pendingScrollShouldToggle &&
              _pendingToggleMayHaveUnread &&
              firstUnread == null)) {
        _model.loadMore();
        _retryScrollToFirstUnread();
        return;
      }

      if (_pendingScrollShouldToggle) {
        _lastHandledToggleFirstUnreadRequest =
            _pendingScrollToFirstUnreadRequest!;
        _toggleUnreadTargetNext = firstUnread == null || target == 0;
      } else {
        _lastHandledScrollToFirstUnreadRequest =
            _pendingScrollToFirstUnreadRequest!;
      }
      _pendingScrollToFirstUnreadRequest = null;
      _pendingScrollShouldToggle = false;
      _pendingToggleMayHaveUnread = false;
      _pendingScrollAttempts = 0;
      _animateListTo(target);
    });
  }

  double? _targetScrollOffsetForRequest(double? firstUnread) {
    if (!_pendingScrollShouldToggle) return firstUnread;
    if (firstUnread == null) return 0;
    return _toggleUnreadTargetNext ? firstUnread : 0;
  }

  void _retryScrollToFirstUnread() {
    _pendingScrollAttempts++;
    if (_pendingScrollAttempts > 160) {
      final request = _pendingScrollToFirstUnreadRequest;
      final wasToggle = _pendingScrollShouldToggle;
      _pendingScrollToFirstUnreadRequest = null;
      _pendingScrollShouldToggle = false;
      _pendingToggleMayHaveUnread = false;
      _pendingScrollAttempts = 0;
      if (wasToggle && request != null) {
        _lastHandledToggleFirstUnreadRequest = request;
        _toggleUnreadTargetNext = true;
        _animateListTo(0);
      }
      return;
    }
    Future<void>.delayed(const Duration(milliseconds: 35), () {
      if (mounted) _tryScrollToFirstUnread();
    });
  }

  double? _firstUnreadScrollOffset() {
    final entries = _model.chatListEntries(
      communitiesEnabled: context.read<ThemeController>().communitiesEnabled,
    );
    final entryIndex = entries.indexWhere(
      (entry) => entry.showsUnreadIndicator,
    );
    if (entryIndex < 0) return null;

    final preceding = <double>[
      for (final entry in entries.take(entryIndex)) _entryExtent(entry),
    ];
    if (_model.isAllFilter && _model.filtered.isNotEmpty) {
      preceding.add(
        _summaryExtent(FilteredChatsRow(chats: _model.filtered).summary),
      );
    }
    final archiveMode = effectiveChatListArchiveDisplayMode(
      context.read<ThemeController>().archivedChatsDisplayMode,
    );
    final pullDownArchiveVisible =
        archiveMode == ArchivedChatsDisplayMode.pullDown && _archiveRevealed;
    if (_model.isAllFilter &&
        _model.archived.isNotEmpty &&
        (archiveMode.isInline || pullDownArchiveVisible)) {
      final archiveIndex = pullDownArchiveVisible
          ? 0
          : archiveMode.insertionIndex(
              chatCount: entries.length,
              visibleRows: _lastVisibleRows,
            );
      if (archiveIndex <= entryIndex) preceding.add(_archiveExtent());
    }
    // These builders contain no inter-row Divider/SizedBox. Do not add the
    // former estimated 0.5px: it accumulated drift on long unread jumps.
    return math.min(
      _scrollController.position.maxScrollExtent,
      chatRowCumulativeOffset(
        preceding,
        leadingExtent: _leadingListControlsExtent(
          context.read<ThemeController>(),
        ),
      ),
    );
  }

  double _summaryExtent(
    ChatSummary summary, {
    bool? pinned,
    double trailingWidth = 0,
    double titleAccessoryWidth = 0,
  }) => chatRowMetricsFor(
    context,
    summary,
    listen: false,
    width: _lastRowWidth,
    pinned: pinned,
    trailingWidth: trailingWidth,
    titleAccessoryWidth: titleAccessoryWidth,
  ).extent;

  double _entryExtent(CommunityChatListEntry entry) => switch (entry) {
    CommunityChatEntry(:final chat) => _summaryExtent(
      chat,
      pinned: _model.isPinnedInSelectedList(chat),
      titleAccessoryWidth:
          (chat.kind == ChatKind.secret ? 18 : 0) +
          PeerTrustBadge.widthIn(chat.trust) +
          (chat.peerEmojiStatusId != 0 &&
                  context
                      .read<ThemeController>()
                      .chatListStatusEmojiMode
                      .visible
              ? 21
              : 0),
    ),
    CommunityGroupEntry() => _summaryExtent(
      CommunityChatListRow(entry: entry).summary,
      trailingWidth: isDesktopTargetPlatform() ? 0 : 13,
      titleAccessoryWidth: 22,
    ),
  };

  double _archiveExtent() =>
      _summaryExtent(ArchivedChatsRow(archived: _model.archived).summary);

  void _animateListTo(double target) {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    final clamped = target.clamp(0.0, position.maxScrollExtent).toDouble();
    final distance = (position.pixels - clamped).abs();
    if (distance < 1) return;
    final duration = Duration(
      milliseconds: (220 + distance * 0.22).clamp(260, 520).round(),
    );
    _scrollController.animateTo(
      clamped,
      duration: duration,
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final theme = context.watch<ThemeController>();
    final folderMode = theme.chatFolderDisplayMode;
    // With folders not displayed the list must keep showing every chat, so
    // the "hide All" preference only applies while folders are on screen.
    _model.hideAllFilter =
        theme.hideAllChatsFolder && folderMode != ChatFolderDisplayMode.hidden;
    if (_model.selectionHiddenByFilterPreference) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _model.selectFirstVisibleFilterIfHidden();
      });
    }
    final isBot = context.watch<AccountStore?>()?.activeIsBotApi ?? false;
    final tabCount = isBot
        ? 1
        : 1 +
              (theme.showChannelsTab ? 1 : 0) +
              (theme.showContactsTab ? 1 : 0) +
              (theme.showMomentsTab ? 1 : 0);
    final sideFolders =
        widget.controller != null &&
        !kIsWeb &&
        (widget.desktopSidebar ||
            (!theme.hideBottomBar &&
                defaultTargetPlatform == TargetPlatform.iOS &&
                SideNavigationGeometry.of(
                      context,
                    )?.fits(tabCount, SideNavigationGeometry.itemExtent) ==
                    true));
    _foldersInSideRail = sideFolders;
    final folderRail =
        sideFolders &&
            folderMode == ChatFolderDisplayMode.tabs &&
            _model.filters.length > 1
        ? _memoizedChatFolderRail()
        : null;
    final controller = widget.controller;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(widget.controller, controller)) {
        controller?.publishSideFolders(this, folderRail);
        controller?.publishFolderChoices(_folderChoices(folderMode));
      }
    });
    if (folderMode == ChatFolderDisplayMode.hidden && !_model.isAllFilter) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_model.isAllFilter) {
          _model.selectAllFilter();
        }
      });
    }
    final showFolderTabs =
        !sideFolders &&
        folderMode == ChatFolderDisplayMode.tabs &&
        _model.filters.length > 1;
    final duoHeader =
        !widget.desktopSidebar &&
        !_selectionMode &&
        defaultTargetPlatform == TargetPlatform.iOS &&
        TopOcclusionGeometry.maybeOf(context)?.hasCornerStatusCluster == true;
    final addInFolderTabs = duoHeader && showFolderTabs;
    // The system back button leaves edit mode first (the reference client's action mode
    // consumes back the same way instead of leaving the screen).
    final Widget contents = Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          color: c.background,
          child: Column(
            children: [
              if (!widget.desktopSidebar)
                if (_selectionMode)
                  _selectionHeader()
                else
                  _header(
                    duoHeader: duoHeader,
                    addInFolderTabs: addInFolderTabs,
                  ),
              // Wide windows show it above the whole pane.
              if (!widget.desktopSidebar) const AccountNoticeStrip(),
              if (showFolderTabs)
                _chatFolderTabs(withAddButton: addInFolderTabs),
              Expanded(
                child: Listener(
                  behavior: HitTestBehavior.translucent,
                  onPointerDown: _handleGesturePointerDown,
                  onPointerMove: _handleGesturePointerMove,
                  onPointerUp: _handleGesturePointerUp,
                  onPointerCancel: _handleGesturePointerCancel,
                  // The reorder drag proxy paints above the list, inside the
                  // list's coordinate space (the reference client's ItemTouchHelper
                  // overdraw child). IgnorePointer keeps the pointer with
                  // the real row below, which owns the live gesture.
                  child: Stack(
                    key: _dragProxyScopeKey,
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fill(child: _folderPager()),
                      if (_dragProxyChatId != null) _dragProxy(),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        _plusMenuOverlay(visible: _showPlusMenu),
        _filterMenuOverlay(
          visible: folderMode == ChatFolderDisplayMode.menu && _showFilterMenu,
        ),
      ],
    );
    // Wrapping conditionally would swap the subtree root between modes and
    // dispose every row's gesture recognizers mid-press — the drag dies the
    // moment edit mode begins. The wrapper stays; only the flag flips.
    return PopScope(
      canPop: !_selectionMode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selectionMode) _exitSelectionMode();
      },
      child: contents,
    );
  }

  void _handleGesturePointerDown(PointerDownEvent event) {
    if (!kIsWeb && isDesktopTargetPlatform(defaultTargetPlatform)) return;
    final wasSuppressingRows = _chatListSwipeSession.suppressRowSwipes;
    final tracked = _chatListSwipeSession.pointerDown(
      pointer: event.pointer,
      position: event.position,
      kind: event.kind,
      mode: context.read<ThemeController>().chatListSwipeMode,
      timeStamp: event.timeStamp,
    );
    if (tracked &&
        wasSuppressingRows != _chatListSwipeSession.suppressRowSwipes) {
      setState(() {});
    }
  }

  void _handleGesturePointerMove(PointerMoveEvent event) {
    if (!kIsWeb && isDesktopTargetPlatform(defaultTargetPlatform)) return;
    _chatListSwipeSession.pointerMove(
      pointer: event.pointer,
      position: event.position,
      timeStamp: event.timeStamp,
    );
    _trackFolderDrag(event);
  }

  /// Steers the chat list with the fingers that are still down. The release
  /// classification stays as the fallback for gestures that never arm a drag.
  void _trackFolderDrag(PointerMoveEvent event) {
    final theme = context.read<ThemeController>();
    final mode = theme.chatListSwipeMode;
    final folderMode = theme.chatFolderDisplayMode;
    final travel = _chatListSwipeSession.liveCentroidDelta;
    if (_folderDragActive) {
      if (travel == null ||
          _chatListSwipeSession.liveDecision(mode).action !=
              ChatListSwipeAction.switchFolders) {
        // A late third finger turned this into an account switch.
        _cancelFolderDrag();
        return;
      }
      _folderDragVelocity?.addPosition(event.timeStamp, travel);
      _applyFolderDragTravel(travel.dx - _folderDragOrigin);
      return;
    }
    if (travel == null ||
        _folderPagerWidth <= 0 ||
        _model.filters.length < 2 ||
        folderMode == ChatFolderDisplayMode.hidden) {
      return;
    }
    // A travelled drag or a short fast flick. The flick has to arm here, while
    // the finger is still down: at release the row's tap recognizer would have
    // opened the chat already.
    final decision = _chatListSwipeSession.liveDecision(mode);
    final flick =
        decision.action != ChatListSwipeAction.switchFolders &&
        _chatListSwipeSession.liveFlick(
          mode,
          velocityThreshold: _folderFlickVelocity,
        );
    if (decision.action != ChatListSwipeAction.switchFolders && !flick) {
      return;
    }
    if (_folderSettleController.isAnimating) {
      // A second swipe arriving mid-slide lands the first one and picks up from
      // the folder it was heading to, so flicking through folders keeps up.
      _folderSettleController.stop();
      _finishFolderSettle();
    }
    _folderDragActive = true;
    _folderDragHandled = true;
    _clearFolderTabScrollAnchor();
    _folderTabDragStartOffset = _folderTabScrollController.hasClients
        ? _folderTabScrollController.offset
        : null;
    // Once the folder drag owns this contact the list must stop scrolling in
    // the same gesture: the reference client cancels the list's scroll via
    // requestDisallowInterceptTouchEvent, and here swapping to
    // non-draggable physics makes the Scrollable drop its gesture recognizers
    // and cancel any drag already in flight.
    setState(() {});
    // Start from where the gesture was recognised so the list does not jump by
    // the activation distance.
    _folderDragOrigin = travel.dx;
    _folderDragVelocity = VelocityTracker.withKind(event.kind)
      ..addPosition(event.timeStamp, travel);
    _applyFolderDragTravel(0);
  }

  /// The reference client's flick threshold in logical pixels per second for the
  /// current orientation.
  double get _folderFlickVelocity {
    final size = MediaQuery.sizeOf(context);
    return chatListFolderFlickVelocity(
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
      landscape: size.width > size.height,
    );
  }

  void _applyFolderDragTravel(double travel) {
    final neighbour = _folderNeighbour(travel);
    final progress = _folderPagerWidth <= 0
        ? 0.0
        : (_folderDrag.value.abs() / _folderPagerWidth).clamp(0.0, 1.0);
    if (!identical(neighbour, _folderPeek)) {
      setState(() {
        _folderPeek = neighbour;
        if (neighbour != null) _folderPeekSide = travel.isNegative ? 1 : -1;
      });
      if (neighbour != null) {
        _model.prefetchFolder(neighbour.folderId);
      }
    }
    _anchorFolderTabScroll(neighbour, progress);
    _folderDrag.value = chatListFolderDragOffset(
      travel: travel,
      width: _folderPagerWidth,
      hasNeighbour: neighbour != null,
    );
  }

  ChatFilterOption? _folderNeighbour(double travel) {
    if (travel == 0) return null;
    final filters = _model.filters;
    final current = filters.indexWhere(
      (filter) => filter.folderId == _model.selectedFilter.folderId,
    );
    if (current < 0) return null;
    final next = current + (travel.isNegative ? 1 : -1);
    if (next < 0 || next >= filters.length) return null;
    return filters[next];
  }

  void _cancelFolderDrag() {
    if (!_folderDragActive) return;
    _folderDragActive = false;
    _folderDragVelocity = null;
    _folderSettleTarget = null;
    setState(() {});
    _startFolderSettle(to: 0, velocity: 0);
  }

  void _releaseFolderDrag({required bool canceled}) {
    _folderDragActive = false;
    setState(() {});
    final velocity =
        _folderDragVelocity?.getVelocity().pixelsPerSecond.dx ?? 0.0;
    _folderDragVelocity = null;
    final peek = _folderPeek;
    final commit =
        !canceled &&
        peek != null &&
        chatListFolderDragShouldCommit(
          offset: _folderDrag.value,
          width: _folderPagerWidth,
          velocity: velocity,
          velocityThreshold: _folderFlickVelocity,
        );
    _folderSettleTarget = commit ? peek : null;
    if (AppMotion.isReduced(context)) {
      _finishFolderSettle();
      return;
    }
    _startFolderSettle(
      to: commit ? -_folderPeekSide * _folderPagerWidth : 0,
      velocity: velocity,
    );
  }

  void _handleGesturePointerUp(PointerUpEvent event) {
    if (!kIsWeb && isDesktopTargetPlatform(defaultTargetPlatform)) return;
    _handleGesturePointerEnd(event, canceled: false);
  }

  void _handleGesturePointerCancel(PointerCancelEvent event) {
    if (!kIsWeb && isDesktopTargetPlatform(defaultTargetPlatform)) return;
    _handleGesturePointerEnd(event, canceled: true);
  }

  void _handleGesturePointerEnd(PointerEvent event, {required bool canceled}) {
    final wasSuppressingRows = _chatListSwipeSession.suppressRowSwipes;
    if (_folderDragActive) _releaseFolderDrag(canceled: canceled);
    final decision = _chatListSwipeSession.pointerEnd(
      pointer: event.pointer,
      position: event.position,
      currentMode: context.read<ThemeController>().chatListSwipeMode,
      timeStamp: event.timeStamp,
      canceled: canceled,
    );
    if (wasSuppressingRows != _chatListSwipeSession.suppressRowSwipes) {
      setState(() {});
    }
    switch (decision?.action) {
      case ChatListSwipeAction.switchFolders:
        // A drag that followed the fingers has already settled itself.
        if (!_folderDragHandled) {
          _switchFolderBySwipe(decision!.horizontalDelta < 0 ? -1000 : 1000);
        }
      case ChatListSwipeAction.switchAccounts:
        _switchAccountBySwipe(decision!.horizontalDelta);
      case ChatListSwipeAction.none:
      case null:
        break;
    }
    if (decision != null) _folderDragHandled = false;
  }

  void _switchAccountBySwipe(double horizontalDelta) {
    final accounts = context.read<AccountStore>();
    final summaries = accounts.summaries;
    if (summaries.length < 2) return;
    final current = summaries.indexWhere(
      (account) => account.slot == accounts.activeSlot,
    );
    if (current < 0) return;
    final step = horizontalDelta < 0 ? 1 : -1;
    final next = (current + step) % summaries.length;
    accounts.switchTo(summaries[next].slot, context.read<AuthManager>());
  }

  // MARK: - Header

  Widget _header({required bool duoHeader, required bool addInFolderTabs}) {
    final c = context.colors;
    final theme = context.watch<ThemeController>();
    final appLock = context.watch<LocalAppLockController?>();
    final useFilterMenu =
        theme.chatFolderDisplayMode == ChatFolderDisplayMode.menu;
    final activeFilter = _model.selectedFilter;
    final showFilterTitle = useFilterMenu && !activeFilter.isAll;
    final filterTitle = showFilterTitle
        ? ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 132),
            child: Text(
              activeFilter.title.l10n(context),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: AppTextSize.callout,
                color: c.textSecondary,
              ),
            ),
          )
        : null;
    const rowPadding = RootTabHeaderMetrics.rowPadding;
    final row = Row(
      children: [
        RootTabAvatar(
          key: const ValueKey('chat-list-header-avatar-hit'),
          title: _meName,
          photo: _mePhoto,
          onTap: () => context.read<dc.DrawerController>().open(),
        ),
        // The avatar box is the full hit target; the gap after it closes the
        // artwork-to-title distance back to 12pt on every platform.
        SizedBox(width: RootTabHeaderMetrics.leadingGap),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      _meName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: rootTabHeaderTitleStyle(context),
                    ),
                  ),
                  if (_meStatusId != 0 &&
                      theme.chatListStatusEmojiMode.visible) ...[
                    const SizedBox(width: AppSpacing.xs + 1),
                    AppInteractiveSurface(
                      onTap: () => showEmojiStatusPicker(
                        context,
                        currentStatusId: _meStatusId,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          StatusEmojiView(
                            id: _meStatusId,
                            size: 18,
                            color: c.textPrimary,
                            animate: theme.chatListStatusEmojiMode.animate,
                          ),
                          if (_meIsPremium) ...[
                            const SizedBox(width: AppSpacing.xs),
                            AppIcon(
                              HeroAppIcons.chevronDown,
                              size: 14,
                              color: c.textTertiary,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
              ChatListConnectionStatusView(status: _connectionStatus),
            ],
          ),
        ),
        if (filterTitle != null) ...[
          const SizedBox(width: AppSpacing.md),
          if (duoHeader)
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: filterTitle,
              ),
            )
          else
            filterTitle,
          const SizedBox(width: AppSpacing.md),
        ],
        if (useFilterMenu && _model.filters.isNotEmpty)
          LabeledTap(
            label: AppStrings.t(AppStringKeys.appearanceChatFolders),
            borderRadius: BorderRadius.circular(AppRadius.md),
            onTap: () => setState(() {
              _dismissDesktopPlusMenu();
              _showFilterMenu = true;
              _showPlusMenu = false;
            }),
            child: SizedBox(
              width: AppMetric.hitTarget,
              height: AppMetric.hitTarget,
              child: AppIcon(
                HeroAppIcons.folder,
                size: AppIconSize.toolbar,
                color: c.textPrimary,
              ),
            ),
          ),
        if (appLock?.enabled == true) ...[
          const SizedBox(width: AppSpacing.xs),
          AppInteractiveSurface(
            key: const ValueKey('chat-list-app-lock'),
            semanticLabel: AppStringKeys.appLockLockNow.l10n(context),
            borderRadius: BorderRadius.circular(AppRadius.md),
            onTap: appLock!.lock,
            child: SizedBox(
              width: AppMetric.hitTarget,
              height: AppMetric.hitTarget,
              child: AppIcon(
                HeroAppIcons.lock,
                size: AppIconSize.toolbar,
                color: c.textPrimary,
              ),
            ),
          ),
        ],
        if (!addInFolderTabs) _addButton(anchorMenu: duoHeader),
      ],
    );
    Widget regularHeader() => AnnotatedRegion<SystemUiOverlayStyle>(
      value: systemUiOverlayStyleForSurface(c.listHeaderTint),
      child: Container(
        key: const ValueKey('messages-root-header'),
        color: c.listHeaderTint,
        padding: headerChromePaddingOf(context),
        child: Padding(padding: rowPadding, child: row),
      ),
    );
    if (!duoHeader) return regularHeader();

    // The profile shares the clock line, including in the opposite pane.
    return TopClusterRowBeside(
      builder: (context, slot) {
        if (slot == null) return regularHeader();
        final insets = TopClusterInsets.of(context);
        final padding = EdgeInsets.only(
          left: math.max(rowPadding.left, slot.insets.left) + insets.left,
          right: math.max(rowPadding.right, slot.insets.right) + insets.right,
        );
        // At large interface sizes, keep the normal safe-area row if the
        // controls and a hit target's width per label no longer fit.
        final target = AppMetric.chatHeaderHitTarget();
        final minimumWidth =
            AppMetric.chatHeaderAvatarSize() +
            AppSpacing.lg +
            target +
            (showFilterTitle ? target + 2 * AppSpacing.md : 0) +
            (useFilterMenu && _model.filters.isNotEmpty
                ? AppMetric.hitTarget
                : 0) +
            (appLock?.enabled == true
                ? AppSpacing.xs + AppMetric.hitTarget
                : 0) +
            (addInFolderTabs ? 0 : target);
        return LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth - padding.horizontal < minimumWidth) {
              return regularHeader();
            }
            return AnnotatedRegion<SystemUiOverlayStyle>(
              value: systemUiOverlayStyleForSurface(c.listHeaderTint),
              child: ColoredBox(
                key: const ValueKey('messages-root-header'),
                color: c.listHeaderTint,
                child: TopClusterRow(
                  slot: slot,
                  bottomGap: rowPadding.bottom,
                  child: Padding(padding: padding, child: row),
                ),
              ),
            );
          },
        );
      },
    );
  }

  /// The new chat / group / channel button: icon 29pt in a 44pt target.
  Widget _addButton({required bool anchorMenu}) {
    return LabeledTap(
      label: AppStrings.t(AppStringKeys.chatInfoCreate),
      key: const ValueKey('chat-list-header-add-hit'),
      borderRadius: BorderRadius.circular(AppRadius.md),
      onTap: _openPlusMenu,
      child: SizedBox(
        key: anchorMenu ? _addButtonKey : null,
        width: AppMetric.chatHeaderHitTarget(),
        height: AppMetric.chatHeaderHitTarget(),
        child: AppIcon(
          HeroAppIcons.plus,
          size: AppMetric.chatHeaderAddSize(),
          color: context.colors.textPrimary,
        ),
      ),
    );
  }

  /// How lit a tab is right now: the selected one hands its highlight over to
  /// the folder being swiped in as the list travels, so the strip moves with
  /// the drag instead of flipping once it lands.
  double _folderTabHighlight({required bool selected, required bool peeked}) {
    final width = _folderPagerWidth;
    if (width <= 0 || _folderPeek == null) return selected ? 1 : 0;
    final progress = (_folderDrag.value.abs() / width).clamp(0.0, 1.0);
    if (selected) return 1 - progress;
    return peeked ? progress : 0;
  }

  Widget? _sideRail;
  List<ChatFilterOption>? _sideRailFilters;
  int? _sideRailSelectedFolderId;
  ChatFilterOption? _sideRailPeek;
  double? _sideRailPagerWidth;

  /// The side rail is published into a [ValueNotifier] after every chat-list
  /// build, and a new widget makes the desktop navigation rail rebuild in the
  /// next frame. Reuse the published instance until an input the rail reads
  /// outside its own listeners changes; the drag offset and the theme are
  /// already listened to inside [_chatFolderRail].
  Widget _memoizedChatFolderRail() {
    final filters = _model.filters;
    final selectedFolderId = _model.selectedFilter.folderId;
    final peek = _folderPeek;
    final cached = _sideRail;
    if (cached != null &&
        identical(filters, _sideRailFilters) &&
        selectedFolderId == _sideRailSelectedFolderId &&
        identical(peek, _sideRailPeek) &&
        _folderPagerWidth == _sideRailPagerWidth) {
      return cached;
    }
    _sideRailFilters = filters;
    _sideRailSelectedFolderId = selectedFolderId;
    _sideRailPeek = peek;
    _sideRailPagerWidth = _folderPagerWidth;
    return _sideRail = _chatFolderRail();
  }

  Widget _chatFolderRail() => AnimatedBuilder(
    animation: _folderDrag,
    builder: (context, _) {
      final theme = context.watch<ThemeController>();
      return ChatFolderRail(
        filters: _model.filters,
        showUnreadBadges: theme.showFolderUnreadBadges,
        badgeOverflowMode: theme.unreadBadgeOverflowMode,
        roundUnreadCounts: theme.roundUnreadCounts,
        selectedFolderId: _model.selectedFilter.folderId,
        highlights: {
          for (final filter in _model.filters)
            filter.folderId: _folderTabHighlight(
              selected: filter.folderId == _model.selectedFilter.folderId,
              peeked: filter.folderId == _folderPeek?.folderId,
            ),
        },
        onSelect: _selectFilter,
        onMenu: (filter) => unawaited(
          _showFolderMenu(
            filter,
            _folderTabRect(
              (_foldersInSideRail
                      ? _sideFolderKeys
                      : _folderTabKeys)[filter.folderId] ??
                  GlobalKey(),
            ),
          ),
        ),
        keyForFolder: (id) => _sideFolderKeys.putIfAbsent(id, GlobalKey.new),
      );
    },
  );

  /// The edit-mode header (the reference client's dialog action mode bar): close button,
  /// selection count, direct commands — pin, mute, archive, delete — and the
  /// overflow column the reference client keeps the rest of the dialog actions in.
  ///
  /// The bar itself is [ChatSelectionHeader], shared with the archive page so
  /// both lists enter the same control height and draw the same 24px glyphs.
  Widget _selectionHeader() {
    final chats = _selectedChats;
    final hasSelection = chats.isNotEmpty;
    final allPinned = _selectionAllPinnedInList(chats);
    final allMuted = hasSelection && chats.every((chat) => chat.isMuted);
    final anyUnread = chats.any(
      (chat) => chat.unreadCount > 0 || chat.isMarkedUnread,
    );
    final folders = [
      for (final filter in _model.filters)
        if (!filter.isAll && filter.folderId != null) filter,
    ];
    return ChatSelectionHeader(
      key: _selectionHeaderKey,
      count: _selectedChatIds.length,
      onClose: _exitSelectionMode,
      commands: [
        ChatSelectionCommand(
          id: 'pin',
          label: AppStrings.t(
            allPinned ? AppStringKeys.chatListUnpin : AppStringKeys.chatInfoPin,
          ),
          icon: HeroAppIcons.pin,
          onTap: _selectionTogglePin,
        ),
        ChatSelectionCommand(
          id: 'mute',
          label: AppStrings.t(
            allMuted ? AppStringKeys.chatUnmute : AppStringKeys.callMute,
          ),
          icon: allMuted ? HeroAppIcons.bell : HeroAppIcons.bellSlash,
          onTap: _selectionToggleMute,
        ),
        ChatSelectionCommand(
          id: 'archive',
          label: AppStrings.t(AppStringKeys.chatListArchive),
          icon: HeroAppIcons.archiveBox,
          onTap: _selectionArchive,
        ),
        ChatSelectionCommand(
          id: 'delete',
          label: AppStrings.t(AppStringKeys.chatDelete),
          icon: HeroAppIcons.trash,
          destructive: true,
          onTap: () => unawaited(_selectionDelete()),
        ),
      ],
      overflow: [
        ChatSelectionCommand(
          id: 'read',
          label: AppStrings.t(
            anyUnread
                ? AppStringKeys.channelDirectMessagesMarkRead
                : AppStringKeys.chatListMarkUnread,
          ),
          icon: anyUnread ? HeroAppIcons.circleCheck : HeroAppIcons.envelope,
          onTap: _selectionToggleRead,
        ),
        ChatSelectionCommand(
          id: 'clear-history',
          label: AppStrings.t(AppStringKeys.chatInfoClearHistory),
          icon: HeroAppIcons.circleMinus,
          onTap: () => unawaited(_selectionClearHistory()),
        ),
        if (chatSelectionAllBlockable(chats))
          ChatSelectionCommand(
            id: 'block',
            label: AppStrings.t(AppStringKeys.chatListBlockUser),
            icon: HeroAppIcons.ban,
            destructive: true,
            onTap: () => unawaited(_selectionBlockUsers()),
          ),
        if (folders.isNotEmpty)
          ChatSelectionCommand(
            id: 'add-to-folder',
            label: AppStrings.t(AppStringKeys.chatListAddToFolder),
            icon: HeroAppIcons.folder,
            onTap: _selectionAddToFolder,
          ),
        if (_model.selectedFilter.folderId != null)
          ChatSelectionCommand(
            id: 'remove-from-folder',
            label: AppStrings.t(AppStringKeys.chatListRemoveFromFolder),
            icon: HeroAppIcons.folder,
            onTap: () => unawaited(_selectionRemoveFromFolder()),
          ),
        ChatSelectionCommand(
          id: 'select-all',
          label: AppStrings.t(AppStringKeys.chatListSelectAll),
          icon: HeroAppIcons.check,
          onTap: _selectAllVisible,
        ),
      ],
    );
  }

  void _selectionToggleRead() {
    final chats = _selectedChats;
    if (chats.isEmpty) return;
    toggleChatSelectionRead(_model, chats);
    _exitSelectionMode();
  }

  Future<void> _selectionClearHistory() async {
    final chats = _selectedChats;
    if (chats.isEmpty) return;
    final cleared = await clearChatSelectionHistory(context, _model, chats);
    if (mounted && cleared) _exitSelectionMode();
  }

  Future<void> _selectionBlockUsers() async {
    final chats = _selectedChats;
    if (chats.isEmpty) return;
    final blocked = await blockChatSelection(context, chats);
    if (mounted && blocked) _exitSelectionMode();
  }

  void _selectionAddToFolder() {
    final chats = _selectedChats;
    if (chats.isEmpty) return;
    final anchor = _selectionHeaderKey.currentState?.overflowButtonRect();
    _exitSelectionMode();
    unawaited(addChatSelectionToFolder(context, _model, chats, anchor: anchor));
  }

  Future<void> _selectionRemoveFromFolder() async {
    final chats = _selectedChats;
    if (chats.isEmpty) return;
    _exitSelectionMode();
    await removeChatSelectionFromFolder(context, _model, chats);
  }

  Widget _chatFolderTabs({required bool withAddButton}) {
    final c = context.colors;
    final theme = context.watch<ThemeController>();
    final showBadges = theme.showFolderUnreadBadges;
    final formatBadge = theme.formatUnreadCount;
    final selectedFolderId = _model.selectedFilter.folderId;
    // Hug the label: 38 holds the callout row (about 20) inside a 28dp capsule
    // with a little breathing room above and below — the old 44 left a blank
    // band between the avatar row and the tabs. The gesture hit region stays
    // 44pt tall so taps near the strip's edges still select a folder.
    final visualHeight = AppMetric.rowExtentFor(
      context,
      base: 38,
      lines: const [AppTextSize.callout],
    );
    final hitHeight = AppMetric.rowExtentFor(
      context,
      base: 44,
      lines: const [AppTextSize.callout],
    );
    // Every tab is laid out, not lazily built: a folder swipe can target a
    // tab that is entirely outside the viewport, and a lazy horizontal list
    // has no render object for it, so the strip could not travel to it (the
    // reported "目标文件夹在屏幕外时没反应"). A row also keeps the drag's
    // finger-locked scroll in [_onFolderDragTabScroll] addressable at once.
    final tabs = SingleChildScrollView(
      key: const ValueKey('chat-folder-tabs'),
      controller: _folderTabScrollController,
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
      child: Row(
        children: [
          for (var index = 0; index < _model.filters.length; index++) ...[
            // The capsule carries 12dp of internal padding on each side, so
            // a 4dp gap keeps the label-to-label spacing the strip had before
            // the underline became a pill.
            if (index > 0) const SizedBox(width: 4),
            _chatFolderTabItem(
              _model.filters[index],
              tabHeight: hitHeight,
              visualHeight: visualHeight,
              selectedFolderId: selectedFolderId,
              showBadges: showBadges,
              formatBadge: formatBadge,
              c: c,
            ),
          ],
        ],
      ),
    )._withChatFolderMouseDrag(context);
    final decoration = BoxDecoration(
      color: c.listHeaderTint,
      border: Border(bottom: BorderSide(color: c.divider, width: 0.5)),
    );
    final content = withAddButton
        ? _tabsWithAddButton(tabs, visualHeight)
        : tabs;
    // The viewport clips the search background at the bottom of the hit
    // lane. Continue its tint up to the divider until search scrolls away.
    final searchExtent = theme.showChatListSearch && !widget.desktopSidebar
        ? _searchSlotExtent()
        : 0.0;
    return SizedBox(
      key: const ValueKey('chat-folder-tabs-lane'),
      height: hitHeight,
      child: Stack(
        children: [
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: visualHeight,
            child: DecoratedBox(
              key: const ValueKey('chat-folder-tabs-visual'),
              decoration: decoration,
            ),
          ),
          if (searchExtent > 0 && hitHeight > visualHeight)
            Positioned(
              left: 0,
              right: 0,
              top: visualHeight,
              bottom: 0,
              child: ListenableBuilder(
                listenable: _scrollController,
                child: ColoredBox(
                  key: const ValueKey('chat-folder-search-background'),
                  color: c.listHeaderTint,
                ),
                builder: (context, child) {
                  final position = _scrollController.positions.singleOrNull;
                  return position != null && position.pixels >= searchExtent
                      ? const SizedBox.shrink()
                      : child!;
                },
              ),
            ),
          Positioned.fill(child: content),
        ],
      ),
    );
  }

  // Keep the button outside the scroll viewport so swiping to a distant
  // folder brings its label fully into view. Center the 44pt target on the
  // visual strip's axis (its labels sit on that midline); the extra hit
  // height below stays transparent.
  Widget _tabsWithAddButton(Widget tabs, double visualHeight) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return Row(
      children: [
        Expanded(
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (bounds) => LinearGradient(
              begin: rtl ? Alignment.centerRight : Alignment.centerLeft,
              end: rtl ? Alignment.centerLeft : Alignment.centerRight,
              colors: const [Color(0xFFFFFFFF), Color(0x00FFFFFF)],
              stops: [
                1 - AppSpacing.lg / math.max(AppSpacing.lg, bounds.width),
                1,
              ],
            ).createShader(bounds),
            child: tabs,
          ),
        ),
        Align(
          alignment: Alignment.topCenter,
          child: Transform.translate(
            offset: Offset(
              0,
              visualHeight / 2 - AppMetric.chatHeaderHitTarget() / 2,
            ),
            child: _addButton(anchorMenu: true),
          ),
        ),
        const SizedBox(width: AppSpacing.xxl),
      ],
    );
  }

  Widget _chatFolderTabItem(
    ChatFilterOption filter, {
    required double tabHeight,
    required double visualHeight,
    required int? selectedFolderId,
    required bool showBadges,
    required String Function(int count) formatBadge,
    required AppColors c,
  }) {
    final selected = filter.folderId == selectedFolderId;
    final peeked = filter.folderId == _folderPeek?.folderId;
    final key = _folderTabKeys.putIfAbsent(filter.folderId, GlobalKey.new);
    return AppInteractiveSurface(
      key: key,
      pressFeedback: false,
      borderRadius: BorderRadius.circular(14),
      onTap: () => _selectFilter(filter),
      onLongPress: () => _showFolderMenu(filter, _folderTabRect(key)),
      onSecondaryTap: () => _showFolderMenu(filter, _folderTabRect(key)),
      child: SizedBox(
        key: ValueKey('chat-folder-tab-hit-${filter.folderId ?? 'all'}'),
        height: tabHeight,
        child: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            height: visualHeight,
            child: Center(
              child: AnimatedBuilder(
                animation: _folderDrag,
                builder: (context, _) {
                  final highlight = _folderTabHighlight(
                    selected: selected,
                    peeked: peeked,
                  );
                  final accent = Color.lerp(
                    c.textSecondary,
                    AppTheme.brand,
                    highlight,
                  );
                  // The selected folder wears a capsule behind its icon and
                  // label (the reference client's tab selector): a 28dp pill,
                  // 14dp corner radius, the accent at ~20% alpha (50/255) with
                  // a 1dp accent stroke. The fill and stroke follow the same
                  // highlight the swipe animates. The capsule grows with its
                  // content so scaled labels are not clipped.
                  return Container(
                    key: ValueKey(
                      'chat-folder-tab-capsule-${filter.folderId ?? 'all'}',
                    ),
                    constraints: const BoxConstraints(minHeight: 28),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: AppTheme.brand.withValues(
                        alpha: (50 / 255) * highlight,
                      ),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    // The stroke rides the rim as a foreground so it never
                    // insets the label; its alpha tracks the highlight, so an
                    // unselected tab carries no visible outline.
                    foregroundDecoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: AppTheme.brand.withValues(alpha: highlight),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ChatFolderIcon(
                          filter.isAll ? 'All' : filter.iconName,
                          size: 17,
                          color: accent ?? c.textSecondary,
                        ),
                        const SizedBox(width: AppSpacing.xs + 1),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 168),
                          child: Text(
                            filter.title.l10n(context),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: AppTextSize.callout,
                              fontWeight: selected
                                  ? FontWeight.w500
                                  : FontWeight.w400,
                              color: c.textPrimary,
                            ),
                          ),
                        ),
                        if (showBadges &&
                            !filter.isAll &&
                            filter.unreadChatCount > 0) ...[
                          const SizedBox(width: 5),
                          // The badge takes the accent only when the folder
                          // holds an unmuted unread chat; an all-muted folder
                          // stays grey whether selected or not, matching
                          // Telegram's inactive folder badges.
                          FolderUnreadBadge(
                            label: formatBadge(filter.unreadChatCount),
                            accent: filter.hasUnmutedUnread,
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  // MARK: - Search

  // The pill's geometry lives with the pill: the archive draws the same one,
  // so measuring here would let the two screens drift.
  /// The folder strip's hit lane is taller than its painted strip; the search
  /// slot tucks under that transparent extension so the visual gap from the
  /// strip and the rows below stay where the 38pt strip put them.
  double get _folderTabStripOverlap {
    if (widget.desktopSidebar || _foldersInSideRail) return 0;
    final theme = context.read<ThemeController>();
    if (theme.chatFolderDisplayMode != ChatFolderDisplayMode.tabs ||
        _model.filters.length < 2) {
      return 0;
    }
    return AppMetric.rowExtentFor(
          context,
          base: 44,
          lines: const [AppTextSize.callout],
        ) -
        AppMetric.rowExtentFor(
          context,
          base: 38,
          lines: const [AppTextSize.callout],
        );
  }

  double _searchSlotExtent() =>
      ChatListSearchMetrics.slotExtent(
        context,
        desktopSidebar: widget.desktopSidebar,
      ) -
      _folderTabStripOverlap;

  Widget _searchPill() {
    if (!widget.desktopSidebar) {
      return ChatListSearchPill(
        topOverlap: _folderTabStripOverlap,
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => const SearchView())),
      );
    }
    final c = context.colors;
    final theme = context.watch<ThemeController>();
    final showFolder =
        theme.chatFolderDisplayMode == ChatFolderDisplayMode.menu &&
        _model.filters.isNotEmpty;
    if (!showFolder) return const SizedBox.shrink();
    return Container(
      key: const ValueKey('chat-list-desktop-toolbar'),
      color: c.listHeaderTint,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.lg,
        AppSpacing.sm,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          _desktopToolbarAction(
            key: const ValueKey('chat-list-desktop-folder'),
            icon: HeroAppIcons.folder,
            label: AppStringKeys.appearanceChatFolders.l10n(context),
            onTap: () => setState(() {
              _dismissDesktopPlusMenu();
              _showFilterMenu = true;
              _showPlusMenu = false;
            }),
          ),
        ],
      ),
    );
  }

  Widget _desktopToolbarAction({
    required Key key,
    required AppIconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    final c = context.colors;
    return AppInteractiveSurface(
      key: key,
      semanticLabel: label,
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: Container(
        width: AppMetric.searchHeight,
        height: AppMetric.searchHeight,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: c.searchFill,
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
        child: AppIcon(icon, size: 20, color: c.textPrimary),
      ),
    );
  }

  // MARK: - List

  /// Lays the live chat list and the folder it is being swiped towards side by
  /// side, then slides the pair with the finger. Only the transforms rebuild
  /// per frame; the lists themselves are untouched while they travel.
  Widget _folderPager() {
    return LayoutBuilder(
      builder: (context, geo) {
        _folderPagerWidth = geo.maxWidth;
        final peek = _folderPeek;
        return ChatListFolderPanes(
          offset: _folderDrag,
          peekSide: _folderPeekSide,
          width: geo.maxWidth,
          current: _chatList(),
          peek: peek == null ? null : _folderPeekList(peek),
        );
      },
    );
  }

  /// A read-only rendering of the folder a swipe is heading for. It never takes
  /// the shared scroll controller and never wires up row actions, so the list
  /// being left behind keeps its position and its gestures.
  Widget _folderPeekList(ChatFilterOption filter) => LayoutBuilder(
    builder: (context, constraints) => ChatRowWidth(
      width: constraints.maxWidth,
      child: Builder(
        builder: (context) => _folderPeekListContents(context, filter),
      ),
    ),
  );

  Widget _folderPeekListContents(
    BuildContext context,
    ChatFilterOption filter,
  ) {
    final c = context.colors;
    final theme = context.watch<ThemeController>();
    final entries = _model.chatListEntriesForFolder(
      filter.folderId,
      communitiesEnabled: theme.communitiesEnabled,
    );
    final searchExtent = _leadingListControlsExtent(theme);
    final showSearch = searchExtent > 0;
    final archiveMode = effectiveChatListArchiveDisplayMode(
      theme.archivedChatsDisplayMode,
    );
    final showInlineArchive =
        filter.isAll && _model.archived.isNotEmpty && archiveMode.isInline;
    return IgnorePointer(
      child: ExcludeSemantics(
        child: Container(
          color: c.background,
          child: LayoutBuilder(
            builder: (context, geo) {
              final rowH = chatListRowExtentFor(context);
              if (entries.isEmpty && !showInlineArchive) {
                return ListView(
                  primary: false,
                  physics: const NeverScrollableScrollPhysics(),
                  padding: EdgeInsets.only(bottom: BottomBarInset.of(context)),
                  children: [
                    if (showSearch) _searchPill(),
                    SizedBox(
                      height: math.max(180, geo.maxHeight - searchExtent),
                      child: _emptyChatList(),
                    ),
                  ],
                );
              }
              final archiveIndex = archiveMode.insertionIndex(
                chatCount: entries.length,
                visibleRows: math.max(1, (geo.maxHeight / rowH).ceil()),
              );
              return ListView.builder(
                primary: false,
                physics: const NeverScrollableScrollPhysics(),
                padding: EdgeInsets.only(bottom: BottomBarInset.of(context)),
                itemCount:
                    (showSearch ? 1 : 0) +
                    entries.length +
                    (showInlineArchive ? 1 : 0),
                itemBuilder: (context, index) {
                  if (showSearch && index == 0) return _searchPill();
                  final listIndex = showSearch ? index - 1 : index;
                  if (showInlineArchive && listIndex == archiveIndex) {
                    return _assistantRow();
                  }
                  final entryIndex =
                      showInlineArchive && listIndex > archiveIndex
                      ? listIndex - 1
                      : listIndex;
                  final entry = entries[entryIndex];
                  return switch (entry) {
                    CommunityChatEntry(:final chat) => _peekRow(
                      chat,
                      filter.folderId,
                    ),
                    CommunityGroupEntry() => _communityRow(entry),
                  };
                },
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _peekRow(ChatSummary chat, int? folderId) {
    final selected = widget.selectedChatId == chat.id;
    return ChatListSelectionHighlight(
      key: ValueKey(chat.id),
      selected: selected,
      child: ChatRowView(
        chat: chat,
        selected: selected,
        pinned: folderId == null
            ? null
            : _model.isPinnedInFolder(chat, folderId),
        avatarBadge: _communityBadge(
          chat,
          communitiesEnabled: context
              .read<ThemeController>()
              .communitiesEnabled,
        ),
      ),
    );
  }

  Widget _chatList() => LayoutBuilder(
    builder: (context, constraints) {
      _lastRowWidth = constraints.maxWidth;
      return ChatRowWidth(
        width: constraints.maxWidth,
        child: Builder(builder: _chatListContents),
      );
    },
  );

  Widget _chatListContents(BuildContext context) {
    final c = context.colors;
    final theme = context.watch<ThemeController>();
    final leadingControlsExtent = _leadingListControlsExtent(theme);
    final showLeadingControls = leadingControlsExtent > 0;
    final archiveMode = effectiveChatListArchiveDisplayMode(
      theme.archivedChatsDisplayMode,
    );
    return Container(
      color: c.background,
      child: LayoutBuilder(
        builder: (context, geo) {
          final rowH = chatListRowExtentFor(context);
          final searchHeight = leadingControlsExtent;
          final visibleRows = math.max(1, (geo.maxHeight / rowH).ceil());
          _lastVisibleRows = visibleRows;
          final entries = _model.chatListEntries(
            communitiesEnabled: theme.communitiesEnabled,
          );
          final hasFiltered = _model.isAllFilter && _model.filtered.isNotEmpty;
          final hasArchive = _model.isAllFilter && _model.archived.isNotEmpty;
          final showPulledDownArchive =
              hasArchive &&
              archiveMode == ArchivedChatsDisplayMode.pullDown &&
              _archiveRevealed;
          final hasPullDownArchiveSlot =
              hasArchive && archiveMode == ArchivedChatsDisplayMode.pullDown;
          final archiveIndex = archiveMode.insertionIndex(
            chatCount: entries.length,
            visibleRows: visibleRows,
          );
          final showInlineArchive = hasArchive && archiveMode.isInline;
          Widget list;
          if (entries.isEmpty &&
              _model.isInitialLoading &&
              !showInlineArchive &&
              !hasFiltered) {
            list = ListView.builder(
              controller: _scrollController,
              // Pull-down Archive depends on negative scroll extents, so the
              // elastic top overscroll exists only while the slot does.
              physics: _chatListScrollPhysics(
                hasPullDownArchiveSlot,
                folderDragActive: _folderDragActive,
                rowHeight: rowH,
              ),
              padding: EdgeInsets.only(bottom: BottomBarInset.of(context)),
              itemCount:
                  visibleRows +
                  (showLeadingControls ? 1 : 0) +
                  (hasPullDownArchiveSlot ? 1 : 0),
              itemBuilder: (context, index) {
                if (showLeadingControls && index == 0) {
                  return _pinnedSearchPill();
                }
                if (hasPullDownArchiveSlot &&
                    index ==
                        chatListPullDownArchiveItemIndex(
                          showSearch: showLeadingControls,
                        )) {
                  return _pullDownArchiveSlot(visible: showPulledDownArchive);
                }
                return const _ChatRowPlaceholder();
              },
            );
          } else if (entries.isEmpty && !showInlineArchive && !hasFiltered) {
            list = ListView(
              controller: _scrollController,
              physics: _chatListScrollPhysics(
                hasPullDownArchiveSlot,
                folderDragActive: _folderDragActive,
                rowHeight: rowH,
              ),
              padding: EdgeInsets.only(bottom: BottomBarInset.of(context)),
              children: [
                if (showLeadingControls) _pinnedSearchPill(),
                if (hasPullDownArchiveSlot)
                  _pullDownArchiveSlot(visible: showPulledDownArchive),
                SizedBox(
                  height: math.max(
                    180,
                    geo.maxHeight -
                        BottomBarInset.of(context) -
                        searchHeight -
                        (showPulledDownArchive ? rowH : 0),
                  ),
                  child: _emptyChatList(),
                ),
              ],
            );
          } else {
            list = ListView.builder(
              controller: _scrollController,
              physics: _chatListScrollPhysics(
                hasPullDownArchiveSlot,
                folderDragActive: _folderDragActive,
                rowHeight: rowH,
              ),
              padding: EdgeInsets.only(bottom: BottomBarInset.of(context)),
              itemCount:
                  (showLeadingControls ? 1 : 0) +
                  entries.length +
                  (hasPullDownArchiveSlot ? 1 : 0) +
                  (showInlineArchive ? 1 : 0) +
                  (hasFiltered ? 1 : 0),
              // A new message moves its chat to the top. Without this the
              // sliver matches rows by position, so every row above the old
              // slot is torn down and rebuilt from scratch: animation
              // controllers, avatar load and text layout included.
              findChildIndexCallback: (key) {
                final entryIndex = _entryIndexByKey(entries)[key];
                if (entryIndex == null) return null;
                return entryIndex +
                    (showLeadingControls ? 1 : 0) +
                    (hasPullDownArchiveSlot ? 1 : 0) +
                    (hasFiltered ? 1 : 0) +
                    (showInlineArchive && entryIndex >= archiveIndex ? 1 : 0);
              },
              itemBuilder: (context, index) {
                if (showLeadingControls && index == 0) {
                  return _pinnedSearchPill();
                }
                final contentIndex = showLeadingControls ? index - 1 : index;
                if (hasPullDownArchiveSlot && contentIndex == 0) {
                  return _pullDownArchiveSlot(visible: showPulledDownArchive);
                }
                final contentAfterPullDownArchive =
                    contentIndex - (hasPullDownArchiveSlot ? 1 : 0);
                if (hasFiltered && contentAfterPullDownArchive == 0) {
                  return _filteredChatsRow();
                }
                final listIndex = hasFiltered
                    ? contentAfterPullDownArchive - 1
                    : contentAfterPullDownArchive;
                if (showInlineArchive && listIndex == archiveIndex) {
                  return _assistantRow();
                }
                final entryIndex = showInlineArchive && listIndex > archiveIndex
                    ? listIndex - 1
                    : listIndex;
                final entry = entries[entryIndex];
                return switch (entry) {
                  CommunityChatEntry(:final chat) => _chatRow(chat),
                  CommunityGroupEntry() => _communityRow(entry),
                };
              },
            );
          }

          return Listener(
            // Read-only: the pointer records whether the top-edge pull is a
            // live drag. A Listener never joins the gesture arena, so the
            // list's own recognizers are unaffected.
            onPointerDown: (_) {
              _archivePullPointerActive = true;
              _archivePullStartedAt = null;
            },
            onPointerUp: (_) {
              _armPullDownArchiveOnRelease();
              _archivePullPointerActive = false;
            },
            onPointerCancel: (_) => _archivePullPointerActive = false,
            child: NotificationListener<ScrollNotification>(
              onNotification: _handleChatListPull,
              child: ListKeyboard(scroll: _scrollController, child: list),
            ),
          );
        },
      ),
    );
  }

  List<CommunityChatListEntry>? _entryIndexSource;
  Map<Key, int> _entryIndexCache = const {};

  /// Row key → position in [entries], rebuilt only when the model publishes a
  /// new projection. The keys match [_swipeRow] and [_communityRow].
  Map<Key, int> _entryIndexByKey(List<CommunityChatListEntry> entries) {
    if (identical(_entryIndexSource, entries)) return _entryIndexCache;
    final byKey = <Key, int>{};
    for (var i = 0; i < entries.length; i++) {
      final Key key = switch (entries[i]) {
        CommunityChatEntry(:final chat) => ValueKey(chat.id),
        CommunityGroupEntry(:final community) => ValueKey(
          'community-${community.id}',
        ),
      };
      byKey[key] = i;
    }
    _entryIndexSource = entries;
    return _entryIndexCache = byKey;
  }

  double _leadingListControlsExtent(ThemeController theme) {
    if (!widget.desktopSidebar) {
      return theme.showChatListSearch ? _searchSlotExtent() : 0;
    }
    final showFolder =
        theme.chatFolderDisplayMode == ChatFolderDisplayMode.menu &&
        _model.filters.isNotEmpty;
    return showFolder ? _searchPillExtent : 0;
  }

  /// The search row leads every chat-list page as an ordinary list item, so a
  /// top overscroll — the pull-down archive reveal on the All folder, or
  /// plain rubber-banding on a folder tab or an empty folder — would drag it
  /// down with the viewport. The pin cancels that travel so the row stays
  /// under the folder strip and the rows below are what stretch. Scrolling
  /// forward is untouched: the row simply scrolls away like any other item.
  Widget _pinnedSearchPill() {
    return ChatListTopOverscrollPin(
      controller: _scrollController,
      child: _searchPill(),
    );
  }

  /// The archive row's slot grows over one clock, matching the reference
  /// client sliding the row out on release (250ms `EASE_OUT_QUINT`).
  ///
  /// Null means "no animation": a reduced-motion session, and the off-screen
  /// drop, which must take the row out of the layout in a single frame.
  Duration? _pullDownArchiveRevealDuration(BuildContext context) =>
      AppMotion.isReduced(context) ? null : AppMotion.deliberate;

  Widget _pullDownArchiveSlot({required bool visible}) {
    return ChatListPullDownArchiveSlot(
      controller: _scrollController,
      rowHeight: _archiveExtent(),
      visible: visible,
      duration: _archiveDropInstant
          ? null
          : _pullDownArchiveRevealDuration(context),
      child: ChatListPullDownArchiveReveal(child: _assistantRow()),
    );
  }

  bool _handleChatListPull(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (_isRefreshing) return false;

    if (notification is ScrollStartNotification) {
      _refreshPullDistance = 0;
    } else if (notification is OverscrollNotification &&
        notification.overscroll < 0) {
      _refreshPullDistance += -notification.overscroll;
    } else if (notification is ScrollUpdateNotification &&
        notification.metrics.pixels < 0) {
      _refreshPullDistance = math.max(
        _refreshPullDistance,
        -notification.metrics.pixels,
      );
    } else if (notification is ScrollEndNotification) {
      final pull = _refreshPullDistance;
      _refreshPullDistance = 0;
      if (pull >= _refreshPullThreshold) {
        unawaited(_refreshChats());
      }
    }
    return false;
  }

  Future<void> _refreshChats() async {
    if (_isRefreshing) return;
    setState(() => _isRefreshing = true);
    try {
      await _model.refresh();
    } finally {
      if (mounted) setState(() => _isRefreshing = false);
    }
  }

  void _switchFolderBySwipe(double? velocity) {
    if (velocity == null || velocity.abs() < 240) return;
    if (context.read<ThemeController>().chatFolderDisplayMode ==
        ChatFolderDisplayMode.hidden) {
      return;
    }
    final filters = _model.filters;
    if (filters.length < 2) return;
    final current = filters.indexWhere(
      (filter) => filter.folderId == _model.selectedFilter.folderId,
    );
    if (current < 0) return;
    final next = velocity < 0 ? current + 1 : current - 1;
    if (next < 0 || next >= filters.length) return;
    _switchToFilter(filters[next]);
  }

  Widget _communityRow(CommunityGroupEntry entry) {
    return AppInteractiveSurface(
      key: ValueKey('community-${entry.community.id}'),
      onTap: () => _openCommunity(entry),
      child: ListKeyboardRow(
        id: 'community-${entry.community.id}',
        selected: widget.selectedCommunityId == entry.community.id,
        onOpen: () => _openCommunity(entry),
        child: CommunityChatListRow(
          entry: entry,
          selected: widget.selectedCommunityId == entry.community.id,
          onClearUnread: () {
            for (final chat in entry.chats) {
              _model.markRead(chat);
            }
          },
        ),
      ),
    );
  }

  /// A community's chats are ordinary rows again once "Show as One Chat" is
  /// off, and without this marker the hub has no entry point at all.
  Widget? _communityBadge(
    ChatSummary chat, {
    required bool communitiesEnabled,
  }) {
    final community = _model.communityBadgeFor(
      chat.id,
      communitiesEnabled: communitiesEnabled,
    );
    if (community == null) return null;
    return CommunityAvatarBadge(onTap: () => _openCommunityHub(community));
  }

  Widget _swipeRow(ChatSummary chat) {
    final selected = widget.selectedChatId == chat.id;
    final theme = context.watch<ThemeController>();
    final swipeMode = theme.chatListSwipeMode;
    final platform = Theme.of(context).platform;
    final desktopContextMenu = !kIsWeb && isDesktopTargetPlatform(platform);
    final desktopTouchGestures =
        desktopContextMenu &&
        (platform == TargetPlatform.windows ||
            platform == TargetPlatform.linux);
    final rowSwipeActionsEnabled =
        !_selectionMode &&
        chatListRowSwipeActionsEnabled(
          mode: swipeMode,
          multiTouchActive: _chatListSwipeSession.suppressRowSwipes,
        );
    // The pin state of the list the user is looking at, not the Main list's.
    final pinnedInList = _model.isPinnedInSelectedList(chat);
    final actions = pinnedInList
        ? [
            SwipeActionItem(
              title: AppStringKeys.chatListMarkUnread,
              color: const Color(0xFFF5A623),
              onTap: () => _model.markUnread(chat),
            ),
            SwipeActionItem(
              title: AppStringKeys.chatListUnpin,
              color: const Color(0xFF8E8E93),
              onTap: () => _model.togglePin(chat),
            ),
            SwipeActionItem(
              title: _deleteOrLeaveTitle(chat),
              color: AppTheme.tagRed,
              onTap: () => _confirmDeleteChat(chat),
            ),
          ]
        : [
            SwipeActionItem(
              title: AppStringKeys.chatInfoPin,
              color: const Color(0xFF3C8CF0),
              onTap: () => _model.togglePin(chat),
            ),
            SwipeActionItem(
              title: AppStringKeys.chatListMarkUnread,
              color: const Color(0xFFF5A623),
              onTap: () => _model.markUnread(chat),
            ),
            SwipeActionItem(
              title: _deleteOrLeaveTitle(chat),
              color: AppTheme.tagRed,
              onTap: () => _confirmDeleteChat(chat),
            ),
          ];
    void open() {
      // The pager can claim the contact on the same frame as the release,
      // before the row rebuilds without its tap recognizer; the release
      // must still switch folders instead of opening the chat.
      if (_folderDragActive) return;
      _selectionMode ? _toggleSelected(chat) : _openChat(chat);
    }

    return ChatSwipeRow(
      key: ValueKey(chat.id),
      rowId: chat.id,
      openRowId: _openSwipeChat,
      onOpenChanged: (id) => setState(() => _openSwipeChat = id),
      // A live folder drag owns this contact: the row's release must switch
      // folders, not open the chat it happens to be over.
      tapEnabled: !_folderDragActive,
      onTap: open,
      onLongPress: desktopContextMenu
          ? null
          : () {
              if (_selectionMode) {
                // Pinned rows in edit mode reserve long press for drag.
                if (!_model.isPinnedInSelectedList(chat)) {
                  _toggleSelected(chat);
                }
              } else {
                _showChatPreview(chat);
              }
            },
      dragReorderEnabled: _selectionMode && pinnedInList && !desktopContextMenu,
      onDragReorderStart: _handleDragProxyStart(chat),
      onDragReorderMove: _handleDragProxyMove,
      onDragReorderSlot: (slots) => _handleDragReorderSlot(chat, slots),
      onDragReorderEnd: () => _commitPinnedOrder(chatId: chat.id),
      contentVisible: _dragProxyChatId != chat.id,
      onSecondaryTapDown: desktopContextMenu
          ? (details) => _showDesktopChatMenu(chat, details.globalPosition)
          : null,
      // Windows and Linux still expose these actions to touchscreen users.
      // ChatSwipeRow filters that path to touch so a mouse drag never moves a
      // desktop row.
      horizontalSwipeEnabled:
          rowSwipeActionsEnabled &&
          (!desktopContextMenu || desktopTouchGestures),
      pressRippleEnabled: !desktopContextMenu,
      actions: actions,
      child: ListKeyboardRow(
        id: chat.id,
        selected: selected,
        onOpen: open,
        onMenu: desktopContextMenu
            ? (at) => _showDesktopChatMenu(chat, at)
            : null,
        child: ChatListSelectionHighlight(
          selected: selected || _selectionTint(chat),
          child: ChatRowView(
            chat: chat,
            selected: selected,
            pinned: _model.isPinnedInSelectedList(chat),
            onSelectFromTrailing:
                desktopContextMenu ||
                    _selectionMode ||
                    _folderDragActive ||
                    _openSwipeChat == chat.id
                ? null
                : (rowContext) {
                    if (_folderDragActive) return;
                    rowContext
                        .findAncestorStateOfType<_ChatSwipeRowState>()
                        ?._handleTap(() => _beginSelectionMode(chat));
                  },
            onClearUnread: () => _model.markRead(chat),
            avatarBadge: _communityBadge(
              chat,
              communitiesEnabled: theme.communitiesEnabled,
            ),
          ),
        ),
      ),
    );
  }

  bool _selectionTint(ChatSummary chat) =>
      _selectionMode && _selectedChatIds.contains(chat.id);

  /// The drag lifted [chat]: raise the overlay proxy at the row's current
  /// screen position. The row keeps its slot and gesture; its pixels move to
  /// the proxy drawn above the list.
  void Function(Offset globalTopLeft, Size size) _handleDragProxyStart(
    ChatSummary chat,
  ) {
    return (globalTopLeft, size) {
      final scope =
          _dragProxyScopeKey.currentContext?.findRenderObject() as RenderBox?;
      if (scope == null || !scope.attached) return;
      final localTop = scope.globalToLocal(globalTopLeft).dy;
      setState(() {
        _draggedChatId = chat.id;
        _dragProxyChatId = chat.id;
        _dragProxyTop = localTop;
        _dragProxyOriginTop = localTop;
        _dragProxyHeight = size.height;
      });
      unawaited(AppHaptics.tap());
    };
  }

  /// The finger moved [dy] from the press origin: the proxy follows.
  void _handleDragProxyMove(double dy) {
    if (_dragProxyChatId == null) return;
    setState(() => _dragProxyTop = _dragProxyOriginTop + dy);
  }

  /// One crossed row of an edit-mode drag. The list does not reorder yet:
  /// the dragged row's own translate shows the motion, its neighbours slide
  /// aside through [_dragShiftWrapper], and the whole move lands on the model
  /// in one piece when the finger lifts. (the reference client's ItemTouchHelper swaps
  /// pairs live, but its RecyclerView never rebuilds the recognizer mid-drag;
  //  deferring the reorder keeps this list's gesture alive.)
  void _handleDragReorderSlot(ChatSummary chat, int slots) {
    if (slots == 0) return;
    final band = _pinnedBand();
    final index = band.indexWhere((c) => c.id == chat.id);
    if (index < 0) return;
    final projected = index + (_dragSlotsById[chat.id] ?? 0) + slots;
    if (projected < 0 || projected >= band.length) return;
    _dragSlotsById[chat.id] = (_dragSlotsById[chat.id] ?? 0) + slots;
    // The same KEYBOARD_TAP the reference client fires while a drag crosses
    // rows — its ItemTouchHelper tick, not a clock tick.
    unawaited(AppHaptics.tap());
    setState(() {});
  }

  /// The drag ended: drop the proxy back onto the row (the reference client's recover
  /// animation — ItemTouchHelper animates the lifted view to its final slot
  /// and only then clears it), then apply the accumulated slot moves to the
  /// model as one reorder and push the pinned order once, the way the reference client
  /// commits reorderPinnedDialogs when the action-mode drag finishes.
  void _commitPinnedOrder({int? chatId}) {
    final id = chatId ?? _draggedChatId;
    final slots = id == null ? 0 : (_dragSlotsById[id] ?? 0);
    final willReorder = id != null && slots != 0;
    _dragSlotsById.clear();
    _draggedChatId = null;
    // The reorder lands in the same build that clears the neighbour shifts;
    // that frame must not animate the clear (the slot change already carries
    // the motion — the reference client's animator never sees this pass because its
    // adapter already held the final order during the drag).
    _shiftsClearInstantly = willReorder;
    if (_dragProxyChatId != null) {
      setState(() => _dragProxyChatId = null);
    }
    if (!willReorder) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _shiftsClearInstantly = false);
    });
    final band = _pinnedBand();
    final index = band.indexWhere((c) => c.id == id);
    if (index < 0) return;
    final target = (index + slots).clamp(0, band.length - 1);
    if (target == index) return;
    _model.reorderPinnedChat(chatId: id, targetChatId: band[target].id);
  }

  /// The lifted row's pixels, following the finger above the list. The reference client
  /// renders this through ItemTouchHelper: elevation raises the dragged cell
  /// over its siblings and its translation tracks the finger — Flutter's
  /// ListView has no child Z order, so the proxy draws in this Stack above
  /// the list instead, while the real row stays in its slot holding the
  /// gesture (content hidden, slot and size intact).
  Widget _dragProxy() {
    final entries = _model.chatListEntries(
      communitiesEnabled: context.read<ThemeController>().communitiesEnabled,
    );
    CommunityChatEntry? entry;
    for (final e in entries) {
      if (e is CommunityChatEntry && e.chat.id == _dragProxyChatId) {
        entry = e;
        break;
      }
    }
    if (entry == null) return const SizedBox.shrink();
    final chat = entry.chat;
    final c = context.colors;
    return Positioned(
      key: const ValueKey('chat-list-drag-proxy'),
      left: 0,
      right: 0,
      top: _dragProxyTop,
      height: _dragProxyHeight,
      child: IgnorePointer(
        child: Material(
          elevation: 6,
          color: c.background,
          shadowColor: Colors.black,
          child: ChatListSelectionHighlight(
            selected: _selectionTint(chat),
            child: ChatRowView(
              chat: chat,
              selected: widget.selectedChatId == chat.id,
              pinned: _model.isPinnedInSelectedList(chat),
              onClearUnread: () => _model.markRead(chat),
            ),
          ),
        ),
      ),
    );
  }

  /// During an edit-mode pinned drag, the neighbours the dragged row has
  /// passed slide one row extent in the opposite direction, so the band reads
  /// reordered without any list mutation until the drop. The slide is
  /// animated — the reference client's DialogsItemAnimator runs a move animation for
  /// exactly these neighbours — so rows glide aside instead of teleporting.
  ///
  /// Always wraps, even at offset zero: a wrapper that appears only mid-drag
  /// swaps the row's subtree root, deactivates its state, and kills the live
  /// gesture. AnimatedSlide animates a translate without ever changing the
  /// subtree shape.
  Widget _dragShiftWrapper(ChatSummary chat, Widget child) {
    final draggedId = _draggedChatId;
    var shift = 0.0;
    if (draggedId != null && draggedId != chat.id) {
      final slots = _dragSlotsById[draggedId] ?? 0;
      if (slots != 0) {
        final band = _pinnedBand();
        final draggedFrom = band.indexWhere((c) => c.id == draggedId);
        final myIndex = band.indexWhere((c) => c.id == chat.id);
        if (draggedFrom >= 0 && myIndex >= 0) {
          final draggedTo = (draggedFrom + slots).clamp(0, band.length - 1);
          final inBetween =
              myIndex > math.min(draggedFrom, draggedTo) &&
              myIndex <= math.max(draggedFrom, draggedTo);
          if (inBetween) {
            // AnimatedSlide's offset is a FRACTION of the child's own
            // height, and the band's rows share one extent — one row aside
            // is exactly 1.0. (Passing the pixel extent here multiplied the
            // painted shift by the row height: neighbours flew ~extent² off
            // the viewport instead of gliding one row, the way the reference client's
            // DialogsItemAnimator.animateMove moves them 180ms old→new.)
            shift = slots > 0 ? -1.0 : 1.0;
          }
        }
      }
    }
    return AnimatedSlide(
      // The sliver only reads the item's top-level key. Keying the row inside
      // would leave [findChildIndexCallback] unused, so a chat that moves to
      // the top would rebuild every row above its old slot from scratch.
      key: ValueKey(chat.id),
      offset: Offset(0, shift),
      // The commit frame re-slots the neighbours AND clears their offsets in
      // one build; animating that clear would stack both motions (a one-row
      // jump that glides back), so that one frame snaps instead.
      duration: _shiftsClearInstantly
          ? Duration.zero
          : AppMotion.duration(context, AppMotion.responsive),
      curve: AppMotion.standard,
      child: child,
    );
  }

  /// The pinned chats of the list being edited, top to bottom.
  List<ChatSummary> _pinnedBand() {
    final entries = _model.chatListEntries(
      communitiesEnabled: context.read<ThemeController>().communitiesEnabled,
    );
    return entries
        .whereType<CommunityChatEntry>()
        .map((entry) => entry.chat)
        .where(_model.isPinnedInSelectedList)
        .toList();
  }

  void _dismissDesktopChatMenu() {
    final entry = _desktopChatMenuEntry;
    _desktopChatMenuEntry = null;
    entry?.remove();
  }

  void _showDesktopChatMenu(ChatSummary chat, Offset globalPosition) {
    if (kIsWeb || !isDesktopTargetPlatform(defaultTargetPlatform)) return;
    if (_openSwipeChat != null) setState(() => _openSwipeChat = null);
    _dismissDesktopChatMenu();

    final overlay = Overlay.of(context);
    final overlayBox = overlay.context.findRenderObject() as RenderBox?;
    if (overlayBox == null || !overlayBox.hasSize) return;
    final anchor = overlayBox.globalToLocal(globalPosition);
    final openInSeparateWindow =
        widget.onOpenChatInSeparateWindow ??
        (DesktopChatWindowService.instance.isSupported
            ? _openChatInSeparateWindow
            : null);

    late final OverlayEntry entry;
    void dismiss() {
      if (_desktopChatMenuEntry != entry) return;
      _dismissDesktopChatMenu();
    }

    final owner = ChatPreviewAccounts.defaultPreviewAccounts.pinActiveOwner();
    final pinnedInList = _model.isPinnedInSelectedList(chat);
    entry = OverlayEntry(
      builder: (_) => DesktopChatContextMenu(
        anchor: anchor,
        isPinned: pinnedInList,
        hasUnread: chat.unreadCount > 0 || chat.isMarkedUnread,
        isMuted: chat.isMuted,
        deleteOrLeaveLabel: _deleteOrLeaveTitle(chat),
        onDismiss: dismiss,
        onTogglePin: () => _model.togglePin(chat),
        onToggleRead: () => chat.unreadCount > 0 || chat.isMarkedUnread
            ? _model.markRead(chat)
            : _model.markUnread(chat),
        onOpenSeparateWindow: openInSeparateWindow == null
            ? null
            : () => unawaited(openInSeparateWindow(chat)),
        onToggleMute: () => _model.toggleMute(chat),
        onArchive: () => _model.archive(chat, owner: owner),
        onDeleteOrLeave: () => unawaited(_confirmDeleteChat(chat)),
      ),
    );
    _desktopChatMenuEntry = entry;
    overlay.insert(entry);
  }

  Future<void> _openChatInSeparateWindow(ChatSummary chat) async {
    final theme = context.read<ThemeController>();
    final accounts = context.read<AccountStore>();
    final activeAccount = accounts.activeSummary;
    final opened = await DesktopChatWindowService.instance.open(
      DesktopChatWindowArguments(
        accountSlot: accounts.activeSlot,
        accountUserId: activeAccount?.userId,
        accountName: activeAccount?.name ?? 'Mithka',
        accountAvatarPath: activeAccount?.avatarPath,
        chatId: chat.id,
        title: chat.visibleTitle,
        localeTag: Localizations.localeOf(context).toLanguageTag(),
        dark: Theme.of(context).brightness == Brightness.dark,
        enterToSend: theme.enterToSend,
        palette: DesktopChatWindowPalette.fromColors(
          context.colors,
          brand: AppTheme.brand,
        ),
      ),
    );
    if (!opened && mounted) {
      showToast(context, AppStringKeys.desktopChatWindowUnavailable);
    }
  }

  void _showChatPreview(ChatSummary chat) {
    if (_openSwipeChat != null) setState(() => _openSwipeChat = null);
    final hasUnread = chat.unreadCount > 0 || chat.isMarkedUnread;
    // The preview's pin label/icon follow the list the row was opened from.
    final pinnedInList = _model.isPinnedInSelectedList(chat);
    final accounts = context.read<AccountStore>();
    final activeAccount = accounts.activeSummary;
    final avatarPath = activeAccount?.avatarPath?.trim();
    final owner = ChatPreviewAccounts.defaultPreviewAccounts.pinActiveOwner();
    unawaited(
      showChatListPreview(
        context,
        chat: chat,
        meName: activeAccount?.name,
        mePhoto: avatarPath == null || avatarPath.isEmpty
            ? null
            : TdFileRef(id: 0, localPath: avatarPath),
        pinned: pinnedInList,
        actions: [
          if (chatListPreviewSupportsQuickReply(chat))
            ChatListPreviewAction(
              label: AppStringKeys.chatInputBarReply,
              icon: HeroAppIcons.reply,
              onSelected: () => unawaited(_openChat(chat, focusComposer: true)),
            ),
          ChatListPreviewAction(
            label: AppStringKeys.linkHandlerOpenChat,
            icon: HeroAppIcons.message,
            onSelected: () => unawaited(_openChat(chat)),
          ),
          ChatListPreviewAction(
            label: hasUnread
                ? AppStringKeys.channelDirectMessagesMarkRead
                : AppStringKeys.chatListMarkUnread,
            icon: hasUnread ? HeroAppIcons.circleCheck : HeroAppIcons.envelope,
            onSelected: () =>
                hasUnread ? _model.markRead(chat) : _model.markUnread(chat),
          ),
          ChatListPreviewAction(
            label: pinnedInList
                ? AppStringKeys.chatListUnpin
                : AppStringKeys.chatInfoPin,
            icon: HeroAppIcons.pin,
            onSelected: () => _model.togglePin(chat),
          ),
          ChatListPreviewAction(
            label: AppStringKeys.chatListArchive,
            icon: HeroAppIcons.archiveBox,
            onSelected: () => _model.archive(chat, owner: owner),
          ),
          ChatListPreviewAction(
            label: chat.isMuted
                ? AppStringKeys.chatUnmute
                : AppStringKeys.callMute,
            icon: chat.isMuted ? HeroAppIcons.bell : HeroAppIcons.bellSlash,
            onSelected: () => _model.toggleMute(chat),
          ),
          ChatListPreviewAction(
            label: _deleteOrLeaveTitle(chat),
            icon: chatDeleteOrLeaveIcon(_deleteOrLeaveTitle(chat)),
            destructive: true,
            onSelected: () => unawaited(_confirmDeleteChat(chat)),
          ),
        ],
      ),
    );
  }

  // MARK: - Multi-select edit mode

  /// Enter edit mode with the chat whose trailing metadata was tapped.
  void _beginSelectionMode(ChatSummary chat) {
    unawaited(AppHaptics.tap());
    setState(() {
      _openSwipeChat = null;
      _selectionMode = true;
      _selectedChatIds
        ..clear()
        ..add(chat.id);
    });
  }

  void _exitSelectionMode() {
    if (!_selectionMode) return;
    setState(() {
      _selectionMode = false;
      _selectedChatIds.clear();
    });
  }

  void _toggleSelected(ChatSummary chat) {
    if (!_selectionMode) return;
    setState(() {
      if (!_selectedChatIds.add(chat.id)) _selectedChatIds.remove(chat.id);
      if (_selectedChatIds.isEmpty) _selectionMode = false;
    });
  }

  void _selectAllVisible() {
    final entries = _model.chatListEntries(
      communitiesEnabled: context.read<ThemeController>().communitiesEnabled,
    );
    setState(() {
      for (final entry in entries) {
        if (entry is CommunityChatEntry) _selectedChatIds.add(entry.chat.id);
      }
    });
  }

  List<ChatSummary> get _selectedChats => _model
      .chatListEntries(
        communitiesEnabled: context.read<ThemeController>().communitiesEnabled,
      )
      .whereType<CommunityChatEntry>()
      .map((entry) => entry.chat)
      .where((chat) => _selectedChatIds.contains(chat.id))
      .toList();

  /// The pin label follows the list being edited: a folder pins inside the
  /// folder (the same pinnedInList rule the preview uses).
  bool _selectionAllPinnedInList(Iterable<ChatSummary> chats) =>
      chats.isNotEmpty && chats.every(_model.isPinnedInSelectedList);

  void _selectionTogglePin() {
    final chats = _selectedChats;
    if (chats.isEmpty) return;
    final pin = !_selectionAllPinnedInList(chats);
    for (final chat in chats) {
      // togglePin flips per chat, so drive each row to the shared target.
      if (_model.isPinnedInSelectedList(chat) != pin) {
        _model.togglePin(chat);
      }
    }
    _exitSelectionMode();
  }

  void _selectionToggleMute() {
    final chats = _selectedChats;
    if (chats.isEmpty) return;
    final mute = !chats.every((chat) => chat.isMuted);
    for (final chat in chats) {
      if (chat.isMuted != mute) _model.toggleMute(chat);
    }
    _exitSelectionMode();
  }

  void _selectionArchive() {
    final chats = _selectedChats;
    if (chats.isEmpty) return;
    final owner = ChatPreviewAccounts.defaultPreviewAccounts.pinActiveOwner();
    for (final chat in chats) {
      _model.archive(chat, owner: owner);
    }
    _exitSelectionMode();
  }

  Future<void> _selectionDelete() async {
    final chats = _selectedChats;
    if (chats.isEmpty) return;
    final deleted = await deleteChatSelection(context, _model, chats);
    if (mounted && deleted) _exitSelectionMode();
  }

  Future<void> _confirmDeleteChat(ChatSummary chat) async {
    final isGroupOrChannel =
        chat.kind == ChatKind.group || chat.kind == ChatKind.channel;
    final savedMessagesResolution = await _model.resolveIsSavedMessages(chat);
    if (!mounted) return;
    if (savedMessagesResolution == null) {
      showToast(context, AppStringKeys.chatDeleteUnavailable);
      return;
    }
    final isSavedMessages = savedMessagesResolution;
    final capabilities = isSavedMessages
        ? const ChatDeleteCapabilities.selfOnly()
        : await _model.deleteCapabilities(chat);
    if (!mounted) return;
    if (!capabilities.canDelete) {
      showToast(context, AppStringKeys.chatDeleteUnavailable);
      return;
    }
    final ChatDeleteScope? scope;
    if (chat.kind == ChatKind.secret) {
      // One confirmation: a secret chat has no self/all scope to choose from,
      // so the scope sheet plus the final prompt asked the same question twice.
      final confirmed = await confirmSecretChatDeletion(
        context,
        chatTitle: chat.title,
      );
      scope = confirmed ? ChatDeleteScope.self : null;
    } else {
      scope = await showTwoStepChatDeleteDialog(
        context,
        title: AppStringKeys.chatListDeleteChatQuestion,
        selfOnlyDescription: isGroupOrChannel
            ? AppStrings.t(AppStringKeys.chatLeaveAndDeleteDescription, {
                'value1': chat.title,
              })
            : AppStrings.t(AppStringKeys.chatDeleteForMeDescription),
        capabilities: capabilities,
        isGroupOrChannel: isGroupOrChannel,
        isSavedMessages: isSavedMessages,
        chatTitle: chat.title,
        selfConfirmText: _deleteOrLeaveTitle(chat),
      );
    }
    if (!mounted || scope == null) return;
    try {
      if (isSavedMessages) {
        await _model.clearSavedMessages(chat);
      } else {
        await _model.deleteChat(chat, scope: scope);
      }
    } catch (error) {
      if (!mounted) return;
      final message = switch (error) {
        ChatRemovalUnavailable() => AppStringKeys.chatDeleteUnavailable,
        ChatLeaveHistoryCleanupFailed() =>
          chat.kind == ChatKind.channel
              ? AppStringKeys.chatLeaveHistoryCleanupFailedChannel
              : AppStringKeys.chatLeaveHistoryCleanupFailed,
        _ => friendlyErrorText(error),
      };
      showToast(
        context,
        message.trim().isEmpty ? AppStringKeys.chatDelete : message,
      );
    }
  }

  String _deleteOrLeaveTitle(ChatSummary chat) {
    if (chat.isSavedMessages) return AppStringKeys.savedMessagesClear;
    if (chat.kind == ChatKind.channel) {
      return AppStringKeys.topicChatLeaveChannel;
    }
    if (chat.kind == ChatKind.group) return AppStringKeys.chatInfoLeaveGroup;
    return AppStringKeys.chatDelete;
  }

  PageRoute<T> _chatEntryRoute<T>(ChatView child) {
    return AppChatPageRoute<T>(builder: (_) => child);
  }

  Widget _assistantRow() {
    return GestureDetector(
      onTap: _openArchivedChats,
      child: ListKeyboardRow(
        id: 'archive',
        onOpen: _openArchivedChats,
        child: TapCursor(
          child: ArchivedChatsRow(
            archived: _model.archived,
            onClearUnread: () => _model.markChatsRead(_model.archived),
          ),
        ),
      ),
    );
  }

  void _openArchivedChats() {
    final onOpenArchived = widget.onOpenArchived;
    if (onOpenArchived != null) {
      onOpenArchived(ArchivedChatListSelection(model: _model));
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => LiveArchivedChatsView(model: _model)),
    );
  }

  Widget _filteredChatsRow() {
    void open() => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ListenableBuilder(
          listenable: _model,
          builder: (_, _) => FilteredChatsView(
            chats: _model.filtered,
            onClearUnread: _model.markRead,
          ),
        ),
      ),
    );
    return GestureDetector(
      onTap: open,
      child: ListKeyboardRow(
        id: 'filtered',
        onOpen: open,
        child: TapCursor(
          child: FilteredChatsRow(
            chats: _model.filtered,
            onClearUnread: () => _model.markChatsRead(_model.filtered),
          ),
        ),
      ),
    );
  }

  // MARK: - "+" dropdown

  /// The menu's top just under the + artwork, in this view's coordinates:
  /// the + moves between the profile row and the folder tabs, and the row
  /// itself moves up beside a corner status cluster.
  double? _plusMenuTopBelowButton() {
    final button = _addButtonKey.currentContext?.findRenderObject();
    final view = context.findRenderObject();
    if (button is! RenderBox ||
        view is! RenderBox ||
        !button.attached ||
        !button.hasSize) {
      return null;
    }
    // Same overlap as the original anchor: 6pt into the 44pt target, which
    // leaves the menu 1.5pt under the 29pt artwork.
    return button
            .localToGlobal(Offset(0, button.size.height), ancestor: view)
            .dy -
        6;
  }

  Widget _plusMenuOverlay({required bool visible}) {
    return AnchoredMenuOverlay(
      visible: visible,
      top: _plusMenuTop ?? MediaQuery.paddingOf(context).top + 48,
      onDismiss: () => setState(() => _showPlusMenu = false),
      child: PlusMenu(
        onSelect: _selectPlusMenuItem,
        showCommunities:
            context.watch<ThemeController>().communitiesEnabled &&
            _model.hasAvailableCommunities,
      ),
    );
  }

  Widget _filterMenuOverlay({required bool visible}) {
    return AnchoredMenuOverlay(
      visible: visible,
      top: MediaQuery.paddingOf(context).top + 48,
      onDismiss: () => setState(() => _showFilterMenu = false),
      child: ChatFilterMenu(
        filters: _model.filters,
        selected: _model.selectedFilter,
        onSelect: _selectFilter,
      ),
    );
  }

  Widget _emptyChatList() {
    final c = context.colors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(HeroAppIcons.message, size: 34, color: c.textTertiary),
            const SizedBox(height: 12),
            Text(
              AppStringKeys.chatListNoChats.l10n(context),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 15,
                height: 1.35,
                color: c.textTertiary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
