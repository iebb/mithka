part of 'chat_view.dart';

extension _ChatViewChrome on _ChatViewState {
  Future<void> _showBusinessBotControls() async {
    final changed = await showAppModalSheet<bool>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => BusinessBotChatControlSheet(
        chatId: widget.chatId,
        botName: AppStrings.t(AppStringKeys.chatConnectedBusinessBot),
        paused: _vm.businessBotPaused,
      ),
    );
    if (changed == true) await _vm.refreshPeerRestrictionState();
  }

  Future<void> _openChannelMoments() async {
    ChatSummary? channel;
    try {
      channel = TDParse.chat(
        await TdClient.shared.queryForSlot({
          '@type': 'getChat',
          'chat_id': _vm.chatId,
        }, _vm.accountSlot),
      );
    } catch (_) {}
    if (!mounted) return;
    if (channel == null) {
      showToast(context, AppStringKeys.topicPostContentActionFailed);
      return;
    }
    final feedChannel = channel;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChannelMomentsView(channel: feedChannel),
      ),
    );
  }

  void _openTopicTranscript(int? topicId) {
    if (topicId == widget.forumTopicId) return;
    _prepareExitState();
    final onOpenTopicTranscript = widget.onOpenTopicTranscript;
    if (onOpenTopicTranscript != null) {
      onOpenTopicTranscript(topicId);
      return;
    }
    if (ChatPane.replace(
      context,
      (onBack) => ChatView(
        // A distinct key per transcript: ChatView reads its topic only once.
        key: ValueKey(('pane-topic-transcript', widget.chatId, topicId)),
        chatId: widget.chatId,
        title: widget.title,
        forumTopicId: topicId,
        showBackButton: widget.showBackButton,
        headerHeight: widget.headerHeight,
        headerColor: widget.headerColor,
        showHeaderDivider: widget.showHeaderDivider,
        trailingPane: widget.trailingPane,
        trailingPaneWidth: widget.trailingPaneWidth,
        onTrailingPaneToggle: widget.onTrailingPaneToggle,
        exitController: widget.exitController,
        onChatKindResolved: widget.onChatKindResolved,
        onInfoPressed: widget.onInfoPressed,
        onOpenFullInfo: widget.onOpenFullInfo,
        onOpenUserProfile: widget.onOpenUserProfile,
        onBack: onBack,
      ),
    )) {
      return;
    }
    unawaited(
      replaceWithAppChatRoute<void, void>(
        context,
        AppChatPageRoute<void>(
          // An in-place topic swap: the new transcript dissolves over this one
          // while both pages paint the same header and tab strip, so the
          // chrome stays pinned and only the conversation changes.
          contentSwap: true,
          transitionDuration: AppMotion.swap,
          reverseTransitionDuration: Duration.zero,
          builder: (_) => ChatView(
            chatId: widget.chatId,
            title: widget.title,
            forumTopicId: topicId,
          ),
        ),
      ),
    );
  }

  ForumTopicOption? _topicById(int? id) {
    if (id == null) return null;
    for (final topic in _vm.forumTopics) {
      if (topic.id == id) return topic;
    }
    return null;
  }

  Future<void> _openCreateTopicDialog() async {
    final draft = await showDialog<TopicDraft>(
      context: context,
      builder: (dialogContext) => TopicDraftDialog(
        title: AppStrings.t(AppStringKeys.groupAdministrationNewTopic),
        initialName: '',
        initialColor:
            topicIconColors[_vm.forumTopics.length % topicIconColors.length],
        initialCustomEmojiId: 0,
        canChangeColor: true,
      ),
    );
    if (!mounted || draft == null || draft.name.isEmpty) return;
    try {
      final created = await _vm.createForumTopic(
        name: draft.name,
        iconColor: draft.color,
        iconCustomEmojiId: draft.customEmojiId,
      );
      // Open the fresh topic the way iOS does after creation.
      if (mounted && created != null && created != 0) {
        _openTopicTranscript(created);
      }
    } catch (error) {
      if (!mounted) return;
      showToast(
        context,
        AppStrings.t(
          AppStringKeys.groupAdministrationCouldnTCreateTopicValue1,
          {'value1': error},
        ),
      );
    }
  }

  Future<void> _editTopic(ForumTopicOption topic) async {
    if (topic.isGeneral) return;
    final draft = await showDialog<TopicDraft>(
      context: context,
      builder: (dialogContext) => TopicDraftDialog(
        title: AppStrings.t(AppStringKeys.groupAdministrationEditTopic),
        initialName: topic.name,
        initialColor: topic.iconColor == 0
            ? topicIconColors.first
            : topic.iconColor,
        initialCustomEmojiId: topic.iconCustomEmojiId,
        canChangeColor: false,
      ),
    );
    if (!mounted || draft == null || draft.name.isEmpty) return;
    try {
      await _vm.editForumTopic(
        forumTopicId: topic.id,
        name: draft.name,
        iconCustomEmojiId: draft.customEmojiId,
      );
    } catch (error) {
      if (!mounted) return;
      showToast(
        context,
        AppStrings.t(AppStringKeys.groupAdministrationCouldnTEditTopicValue1, {
          'value1': error,
        }),
      );
    }
  }

  Future<void> _deleteTopic(ForumTopicOption topic) async {
    if (topic.isGeneral || !_vm.canDeleteTopic(topic)) return;
    final ok = await confirmDialog(
      context,
      title: AppStrings.t(
        AppStringKeys.groupAdministrationDeleteTopicAndMessages,
        {'value1': topic.name},
      ),
      confirmText: AppStringKeys.chatDelete,
      destructive: true,
    );
    if (!ok || !mounted) return;
    // The dialog can stay open across a rights change, a revocation or an
    // account switch; re-verify the current state before anything
    // destructive is sent.
    final current = _topicById(topic.id);
    if (current == null || !_vm.canDeleteTopic(current)) return;
    try {
      await _vm.deleteForumTopic(current.id);
      if (widget.forumTopicId == topic.id) {
        _openTopicTranscript(null);
      }
    } catch (error) {
      if (!mounted) return;
      showToast(
        context,
        AppStrings.t(
          AppStringKeys.groupAdministrationCouldnTDeleteTopicValue1,
          {'value1': error},
        ),
      );
    }
  }

  Future<void> _toggleTopicPinned(ForumTopicOption topic) async {
    try {
      await _vm.setForumTopicPinned(topic.id, pinned: !topic.isPinned);
    } catch (error) {
      if (!mounted) return;
      showToast(
        context,
        AppStrings.t(AppStringKeys.groupAdministrationCouldnTPinTopicValue1, {
          'value1': error,
        }),
      );
    }
  }

  Future<void> _toggleTopicMuted(ForumTopicOption topic) async {
    try {
      await _vm.setForumTopicMuted(topic.id, muted: !topic.isMuted);
    } catch (error) {
      if (!mounted) return;
      showToast(
        context,
        topicActionErrorText(
          AppStrings.t(AppStringKeys.topicChatMuteFailed),
          error,
        ),
      );
    }
  }

  Future<void> _toggleTopicClosed(ForumTopicOption topic) async {
    try {
      await _vm.setForumTopicClosed(topic.id, closed: !topic.isClosed);
    } catch (error) {
      if (!mounted) return;
      showToast(
        context,
        topicActionErrorText(
          AppStrings.t(AppStringKeys.topicPostContentActionFailed),
          error,
        ),
      );
    }
  }

  Future<void> _markTopicRead(ForumTopicOption topic) =>
      _vm.markForumTopicRead(topic);

  Future<void> _markAllTopicsRead() async {
    try {
      await _vm.markForumTopicsRead(_vm.forumTopics.map((topic) => topic.id));
    } catch (_) {
      // Every read failed: the rows were rolled back; say so once.
      if (!mounted) return;
      showToast(
        context,
        AppStrings.t(AppStringKeys.topicChatMarkAllReadFailed),
      );
      return;
    }
    if (!mounted) return;
    if (_vm.takeBulkReadFailure()) {
      showToast(
        context,
        AppStrings.t(AppStringKeys.topicChatMarkAllReadFailed),
      );
    }
  }

  Future<void> _showTopicRowMenu(
    TopicNavigationItem item,
    Offset? globalPosition,
  ) async {
    final topic = _topicById(item.id);
    if (topic == null) return;
    // The creator deletion carve-out depends on the topic's live history
    // (at most 11 messages, none from other users), so probe before the menu
    // is offered. Rights-based eligibility is already known synchronously, and
    // a bot topic chat offers Delete without the probe.
    if (!topic.isGeneral &&
        !_vm.isBotTopicChat &&
        _vm.canDeleteForumTopics != true &&
        _vm.creatorOfTopic(topic)) {
      await _vm.ensureTopicCreatorDeletable(topic.id);
      if (!mounted) return;
    }
    await showTopicRowMenuSheet(
      context: context,
      topic: item,
      actions: topicRowActions(
        topic: item,
        canManage: _vm.canPinAndEditTopics,
        canDelete: _vm.canDeleteTopic(topic),
        canClose: _vm.canCloseTopic(topic),
        onMarkRead: () => _markTopicRead(topic),
        onTogglePinned: () => _toggleTopicPinned(topic),
        onToggleMuted: () => _toggleTopicMuted(topic),
        onEdit: () => _editTopic(topic),
        onToggleClosed: () => _toggleTopicClosed(topic),
        onDelete: () => _deleteTopic(topic),
      ),
    );
  }

  Future<void> _showTopicSelector() async {
    if (!_vm.supportsTopics) return;
    if (_vm.forumTopics.isEmpty && !_vm.forumTopicsLoading) {
      await _vm.loadForumTopics();
    }
    if (!mounted) return;
    if (_vm.forumTopics.isEmpty) {
      showToast(
        context,
        _vm.forumTopicsLoading
            ? AppStringKeys.chatLoadingTopics
            : AppStringKeys.chatNoTopics,
      );
      return;
    }
    final c = context.colors;
    // Desktop/wide-tablet layouts present the sheet centered with every
    // corner rounded; only the phone bottom-sheet form rounds the top edge.
    final centered = appModalUsesCenteredPresentation(
      MediaQuery.sizeOf(context),
    );
    final currentTopicId = widget.forumTopicId;
    await showAppModalSheet<void>(
      context: context,
      backgroundColor: c.background,
      shape: RoundedRectangleBorder(
        borderRadius: centered
            ? BorderRadius.circular(AppRadius.xl)
            : const BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetContext) => SafeArea(
        // Live, like the strip above the transcript: a message that lands
        // while the list is open reorders its rows and bumps counters, and
        // the transcript the user is in stays marked.
        child: ListenableBuilder(
          listenable: _vm,
          builder: (_, _) {
            final topics = _vm.forumTopics;
            if (topics.isEmpty) return const SizedBox.shrink();
            return ListView.separated(
              key: const ValueKey('topic-selector-list'),
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: topics.length + 1,
              separatorBuilder: (_, _) =>
                  Divider(height: 1, indent: 56, color: c.divider),
              itemBuilder: (_, index) {
                final all = index == 0;
                final topic = all ? null : topics[index - 1];
                final current = topic?.id == currentTopicId;
                return ChatListSelectionHighlight(
                  key: ValueKey('topic-selector-row-${topic?.id ?? "all"}'),
                  selected: current,
                  // The same anchored menu the topic tabs open, but hung off
                  // the finger that pressed the row: a long press on a list
                  // row is a pointer gesture, so the menu has to open where
                  // the finger is, not at the row's box.
                  child: GestureDetector(
                    onLongPressStart: topic == null
                        ? null
                        : (details) {
                            final press = details.globalPosition;
                            unawaited(
                              _showTopicMenu(
                                topic,
                                Rect.fromLTWH(press.dx, press.dy, 0, 0),
                              ),
                            );
                          },
                    child: ListTile(
                      leading: _forumTopicIcon(topic, all, c, current: current),
                      title: Text(
                        (all ? AppStringKeys.topicChatAllTopics : topic!.name)
                            .l10n(context),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: current ? AppTheme.brand : c.textPrimary,
                          fontSize: 16,
                          fontWeight: current ? FontWeight.w500 : null,
                        ),
                      ),
                      // The centered sheet variant lays tiles out at a narrow
                      // width; an unsized badge can exceed the whole row, so
                      // wrap the trailing slot in a bounded box.
                      trailing: _topicSelectorTrailing(topic, all, current),
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        _openTopicTranscript(topic?.id);
                      },
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }

  Future<void> _openPinnedFromBar(ChatMessage pinned) async {
    await _scrollToMessage(pinned.id, pinnedJump: true);
  }

  void _goToPreviousPinned() {
    final pinned = _vm.previousPinnedMessage();
    if (pinned != null) {
      unawaited(_scrollToMessage(pinned.id, pinnedJump: true));
    }
  }

  void _goToNextPinned() {
    final pinned = _vm.nextPinnedMessage();
    if (pinned != null) {
      unawaited(_scrollToMessage(pinned.id, pinnedJump: true));
    }
  }

  Future<bool> _scrollToMessage(
    int messageId, {
    bool pinnedJump = false,
    double? alignment,
    bool forceAlignment = false,
    bool Function()? isCancelled,
    bool trackJumpWaiting = true,
  }) async {
    _claimTranscriptViewport();
    return _scrollToMessageAndReport(
      messageId,
      pinnedJump: pinnedJump,
      alignment: alignment,
      forceAlignment: forceAlignment,
      isCancelled: isCancelled,
      trackJumpWaiting: trackJumpWaiting,
    );
  }

  Future<void> _openReplyMessage(int messageId, [int? sourceMessageId]) async {
    // Capture before the viewport is claimed: the claim marks a navigation in
    // progress and the recorded origin is the frame the reader just left.
    // `sourceMessageId` is the row that carried the marker — the reference client's
    // `fromMessageId`, the arrow's return target.
    _captureJumpOrigin(sourceMessageId: sourceMessageId);
    _claimTranscriptViewport();
    final didReachTarget = await _scrollToMessageAndReport(messageId);
    if (!didReachTarget || !mounted) return;
    // The reference client confirms the destination on every platform. Keeping this
    // desktop-only left a phone reply jump with no visible landing mark.
    _flashLinkedMessageHighlight(messageId);
    // The arrow is refreshed inside the jump itself and shown unconditionally
    // (`canShowPagedownButton = true`), so the way back exists the moment the
    // jump lands — even next to the tail.
    _refreshJumpDownVisibility(landed: true);
  }

  /// Waits (a bounded handful of frames) for the message a link named to be
  /// mounted, then paints the same landing glow a reply jump paints.
  void _scheduleInitialTargetHighlight(int messageId, [int frame = 0]) {
    if (!mounted || _linkedMessageHighlightId == messageId) return;
    if (_mountedTranscriptEntries.containsKey(messageId)) {
      _flashLinkedMessageHighlight(messageId);
      return;
    }
    // The reveal may need a page load; 90 frames is well past the anchor
    // settling, and a target that never arrives simply gets no glow.
    if (frame >= 90) return;
    scheduleChatPostFrame(
      () => _scheduleInitialTargetHighlight(messageId, frame + 1),
    );
  }

  void _flashLinkedMessageHighlight(int messageId) {
    _linkedMessageHighlightFadeTimer?.cancel();
    _linkedMessageHighlightClearTimer?.cancel();
    _updateState(() {
      _linkedMessageHighlightId = messageId;
      _linkedMessageHighlightActive = true;
      _linkedMessageHighlightEpoch++;
    });
    _linkedMessageHighlightFadeTimer = Timer(
      _ChatViewState._linkedMessageHighlightHold,
      () {
        if (!mounted || _linkedMessageHighlightId != messageId) return;
        _updateState(() => _linkedMessageHighlightActive = false);
        // The row starts fading on the frame this state change is built, not
        // on the timer tick itself. Hold the id until that fade has actually
        // run, then drop the wrapper so the next jump paints it fresh.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted ||
              _linkedMessageHighlightActive ||
              _linkedMessageHighlightId != messageId) {
            return;
          }
          _linkedMessageHighlightClearTimer = Timer(
            _ChatViewState._linkedMessageHighlightFade,
            () {
              if (!mounted || _linkedMessageHighlightId != messageId) return;
              _updateState(() => _linkedMessageHighlightId = null);
            },
          );
        });
      },
    );
  }

  Future<bool> _scrollToMessageAndReport(
    int messageId, {
    bool pinnedJump = false,
    double? alignment,
    bool forceAlignment = false,
    bool alignUnreadDivider = false,
    bool Function()? isCancelled,

    /// Whether this call owns the shared jump-waiting state. The first-unread
    /// jump tracks the whole operation itself and relays here with this off,
    /// so nested tracking can't hide the indicator mid-jump.
    bool trackJumpWaiting = true,
  }) async {
    if (isCancelled?.call() ?? false) return false;
    if (!mounted) return false;
    // Which way the reader is travelling, measured before a page load can
    // replace the window: toward newer messages or toward older ones.
    final departureId = _topmostVisibleMessageId();
    final towardNewer = departureId != null && messageId > departureId;
    _updateState(() => _setScrollTarget(messageId, forceNavigation: true));
    final navigationGeneration = _scrollTargetGeneration;
    bool targetCancelled() =>
        !_isCurrentScrollTarget(messageId, navigationGeneration) ||
        (isCancelled?.call() ?? false);
    final jumpGeneration = trackJumpWaiting
        ? _jumpWaiting.beginJump(messageId)
        : null;
    var didReach = false;
    try {
      // The target key moves to the requested row during layout. Waiting for
      // that frame prevents an already-loaded jump from reusing the previous
      // pinned row's context.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || targetCancelled()) return false;
      if (_vm.messages.any((m) => m.id == messageId)) {
        didReach = await _ensureMessageVisibleAndReport(
          messageId,
          navigationGeneration: navigationGeneration,
          pinnedJump: pinnedJump,
          alignment: alignment,
          forceAlignment: forceAlignment,
          alignUnreadDivider: alignUnreadDivider,
          towardNewer: towardNewer,
          isCancelled: targetCancelled,
        );
        return didReach;
      }
      final loaded = await _vm.loadAroundMessage(
        messageId,
        scrollToTarget: false,
        isCancelled: targetCancelled,
      );
      if (!loaded || !mounted || targetCancelled()) return false;
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || targetCancelled()) return false;
      didReach = await _ensureMessageVisibleAndReport(
        messageId,
        navigationGeneration: navigationGeneration,
        pinnedJump: pinnedJump,
        alignment: alignment,
        forceAlignment: forceAlignment,
        alignUnreadDivider: alignUnreadDivider,
        towardNewer: towardNewer,
        isCancelled: targetCancelled,
      );
      return didReach;
    } finally {
      if (jumpGeneration != null) {
        _jumpWaiting.endJump(generation: jumpGeneration);
        // The wait is over: if it did not land and nothing superseded it,
        // say so instead of leaving the reader in silence.
        if (!didReach && mounted && !targetCancelled()) {
          _reportJumpFailure();
        }
      }
    }
  }

  void _openHashtagSearch(String hashtag) {
    final tag = hashtag.trim();
    if (tag.isEmpty) return;
    _openSearch(initialQuery: tag.startsWith('#') ? tag : '#$tag');
  }

  void _onSearchChanged() {
    final active = _search.isActive;
    if (active == _searchActive) return;
    _searchActive = active;
    if (mounted) _updateState(() {});
  }

  void _openSearch({String? initialQuery}) {
    if (_isSelecting) _exitSelection();
    _search.open(initialQuery: initialQuery);
  }

  void _closeSearch() {
    if (!_search.isActive) return;
    _updateState(() => _searchHighlightId = null);
    _search.close();
  }

  Future<void> _openSearchResult(
    ChatMessage result, {
    required bool automatic,
  }) async {
    _updateState(() => _searchHighlightId = result.id);
    // A phone gives up most of its height to the keyboard, so a deliberate
    // jump puts it away — the message asked for should be the thing on screen.
    // A query's own landing must not, or typing would close the keyboard on
    // every pause.
    if (!automatic && !_searchResultsPaneVisible) _search.focusNode.unfocus();
    await _scrollToMessage(
      result.id,
      alignment: 0.38,
      forceAlignment: true,
      // A query's own landing can outlive the query: the history fetch it may
      // need takes longer than the next keystroke. Aborting it beats racing it.
      isCancelled: automatic
          ? () => _search.activeMessageId != result.id
          : null,
    );
  }

  bool _searchUsesResultsPane(double conversationWidth) =>
      _search.isActive &&
      chatSearchUsesResultsPane(
        windowSize: MediaQuery.sizeOf(context),
        conversationWidth: conversationWidth,
      );

  Future<void> _jumpToDateMessage(ChatMessage message) async {
    _search.focusNode.unfocus();
    await _scrollToMessage(message.id, alignment: 0.38, forceAlignment: true);
  }

  /// Runs the whole calendar jump under one waiting generation: the date
  /// lookup can outlast the indicator threshold long before a target message
  /// id exists, and the landing scroll must not restart or drop that window.
  Future<void> _jumpToDate(DateTime date) async {
    final session = _search.sessionToken;
    if (session == 0) return;
    bool isCancelled() => !mounted || !_search.isCurrentSession(session);
    if (isCancelled()) return;

    final jumpGeneration = _jumpWaiting.beginJump();
    _search.focusNode.unfocus();
    var didReach = false;
    try {
      final lookup = await _search.messageAtDate(date);
      if (!lookup.current || isCancelled()) return;
      final message = lookup.message;
      if (message == null) {
        if (isCancelled()) return;
        if (!mounted) return;
        showToast(
          context,
          lookup.emptyDay
              ? AppStringKeys.chatSearchNoMessagesAtDate.l10n(context)
              : AppStringKeys.chatSearchDateJumpFailed.l10n(context),
        );
        return;
      }

      didReach = await _scrollToMessage(
        message.id,
        alignment: 0.38,
        forceAlignment: true,
        isCancelled: isCancelled,
        trackJumpWaiting: false,
      );
      if (didReach || isCancelled()) return;
      if (!mounted) return;
      showToast(context, AppStringKeys.chatSearchDateJumpFailed.l10n(context));
    } finally {
      if (mounted) _jumpWaiting.endJump(generation: jumpGeneration);
    }
  }

  Future<void> _ensureMessageVisible(
    int messageId, {
    required int navigationGeneration,
    bool pinnedJump = false,
    bool instant = false,
    double? alignment,
    bool forceAlignment = false,
  }) async {
    await _ensureMessageVisibleAndReport(
      messageId,
      navigationGeneration: navigationGeneration,
      pinnedJump: pinnedJump,
      instant: instant,
      alignment: alignment,
      forceAlignment: forceAlignment,
    );
  }

  Future<bool> _ensureMessageVisibleAndReport(
    int messageId, {
    required int navigationGeneration,
    bool pinnedJump = false,
    bool instant = false,
    double? alignment,
    bool forceAlignment = false,
    bool alignUnreadDivider = false,
    bool towardNewer = false,
    bool Function()? isCancelled,
  }) async {
    bool targetCancelled() =>
        !_isCurrentScrollTarget(messageId, navigationGeneration) ||
        (isCancelled?.call() ?? false);

    final targetAlignment =
        alignment ?? (pinnedJump ? pinnedMessageScrollAlignment : 0.3);
    var stagedAtTranscriptCenter = false;
    var prePositioned = false;
    for (var tries = 0; tries < 6; tries++) {
      if (targetCancelled()) return false;
      // Unread navigation targets the divider, not a fraction of the message
      // body. For an oversized post, aligning its body at 12% would put the
      // beginning and the divider hundreds of pixels above the viewport.
      final activeKey = alignUnreadDivider ? _unreadKey : _targetKey;
      final ctx = activeKey.currentContext;
      if (ctx != null && ctx.mounted) {
        if (pinnedJump && alignment == null && _scroll.hasClients) {
          final aligned = await _alignPinnedMessage(
            messageId,
            navigationGeneration: navigationGeneration,
            instant: instant,
            isCancelled: isCancelled,
          );
          if (aligned && targetCancelled()) {
            return false;
          }
          if (aligned) {
            if (mounted && !targetCancelled()) {
              _updateState(() => _setScrollTarget(null));
              return true;
            }
            return false;
          }
        }
        // Do not realign a message that is already fully on screen. Reply,
        // search, and other linked-message jumps used to always force the row
        // to 30% of the viewport, which made an already-visible target bounce.
        // A row hanging half off an edge is NOT "already there": the reader
        // tapped to read it, so it still gets brought in.
        if (!forceAlignment && _isKeyFullyVisible(activeKey)) {
          if (mounted && !targetCancelled()) {
            _updateState(() => _setScrollTarget(null));
            return true;
          }
          return false;
        }
        if (!mounted || !ctx.mounted || targetCancelled()) return false;
        final aligned = await _alignMessageTarget(
          activeKey,
          alignment: targetAlignment,
          instant: instant,
          pinnedJump: pinnedJump,
          isCancelled: targetCancelled,
        );
        if (!mounted || targetCancelled()) return false;
        // A correction pass can lose the row's context without the navigation
        // being cancelled, and the jump is over either way. Holding the target
        // past that point stalls new-message auto-scroll, short-transcript
        // fill, and parked-pivot repair for as long as the chat stays open.
        _updateState(() => _setScrollTarget(null));
        return aligned;
      }
      if (!_scroll.hasClients) return false;
      // A loaded target can be arbitrarily far from the currently laid-out
      // sliver children. Move the bidirectional transcript's center to that
      // row once; unlike an absolute height estimate, this guarantees Flutter
      // will build the target even when every preceding row was underestimated.
      if (!stagedAtTranscriptCenter &&
          _stageMessageAtTranscriptCenter(messageId)) {
        stagedAtTranscriptCenter = true;
      } else {
        final estimate = _estimateMessageOffset(
          messageId,
          targetAlignment,
          beforeUnreadDivider: alignUnreadDivider,
        );
        if (estimate != null) _scroll.jumpTo(estimate);
      }
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || targetCancelled()) return false;
      // The staged row is laid out now: put it on the far side of its landing
      // spot before the animated pass, so the sweep follows the message order.
      if (stagedAtTranscriptCenter && !prePositioned) {
        prePositioned = true;
        final stagedCtx =
            (alignUnreadDivider ? _unreadKey : _targetKey).currentContext;
        if (stagedCtx != null && stagedCtx.mounted) {
          _prePositionStagedTarget(
            alignUnreadDivider ? _unreadKey : _targetKey,
            targetAlignment,
            towardNewer: towardNewer,
          );
          await WidgetsBinding.instance.endOfFrame;
          if (!mounted || targetCancelled()) return false;
        }
      }
    }
    if (mounted && !targetCancelled()) {
      _updateState(() => _setScrollTarget(null));
    }
    return false;
  }

  Future<bool> _alignMessageTarget(
    GlobalKey targetKey, {
    required double alignment,
    required bool instant,
    required bool pinnedJump,
    required bool Function() isCancelled,
  }) async {
    for (var pass = 0; pass < 3; pass++) {
      if (isCancelled()) return false;
      final ctx = targetKey.currentContext;
      if (ctx == null || !ctx.mounted) return false;
      // Nothing reflowed during the previous pass, so the remaining correction
      // animations would only spend their duration re-issuing the offset the
      // row already sits at.
      if (pass > 0 && _isTargetAtAlignment(targetKey, alignment)) return true;
      final travelBefore = pass == 0 ? _rowViewportTop(targetKey) : null;
      await Scrollable.ensureVisible(
        ctx,
        alignment: alignment,
        duration: instant
            ? Duration.zero
            : _jumpScrollDuration(
                targetKey,
                alignment,
                pass: pass,
                pinnedJump: pinnedJump,
              ),
        // Accelerate into the move and settle out of it: a decelerate-only
        // curve starts at full speed, which reads as a flick rather than a
        // guided jump.
        curve: Curves.easeInOutCubic,
      );
      if (isCancelled()) return false;
      await WidgetsBinding.instance.endOfFrame;
      if (pass == 0 && travelBefore != null) {
        final after = _rowViewportTop(targetKey);
        if (after != null) debugChatJumpRowTravel = after - travelBefore;
      }
    }
    return !isCancelled();
  }

  /// The row's top in viewport pixels, or null when it is not laid out.
  double? _rowViewportTop(GlobalKey key) {
    final render = key.currentContext?.findRenderObject();
    final viewport = _transcriptViewportKey.currentContext?.findRenderObject();
    if (render is! RenderBox ||
        !render.attached ||
        viewport is! RenderBox ||
        !viewport.attached) {
      return null;
    }
    return render.localToGlobal(Offset.zero, ancestor: viewport).dy;
  }

  bool _isTargetAtAlignment(GlobalKey targetKey, double alignment) {
    final target = _scrollOffsetForAlignment(targetKey, alignment);
    if (target == null) return false;
    return (target - _scroll.position.pixels).abs() <= 0.5;
  }

  /// The scroll offset that puts the row at [alignment], or null when the row
  /// is not laid out.
  double? _scrollOffsetForAlignment(GlobalKey targetKey, double alignment) {
    if (!_scroll.hasClients) return null;
    final object = targetKey.currentContext?.findRenderObject();
    if (object == null || !object.attached) return null;
    final viewport = RenderAbstractViewport.maybeOf(object);
    if (viewport == null) return null;
    return clampScrollOffset(
      _scroll.position,
      viewport.getOffsetToReveal(object, alignment).offset,
    );
  }

  /// A jump's motion scales with the ground it covers.
  ///
  /// One fixed duration read as a flick across twenty screens and as a crawl
  /// across two rows. About 1.6 px/ms with a floor and a ceiling keeps a short
  /// hop snappy and a long sweep legible; the correction passes after a row
  /// reflows stay brief, and reduced motion skips the animation entirely.
  Duration _jumpScrollDuration(
    GlobalKey targetKey,
    double alignment, {
    required int pass,
    required bool pinnedJump,
  }) {
    if (pass > 0) return const Duration(milliseconds: 80);
    if (AppMotion.isReduced(context)) return Duration.zero;
    final target = _scrollOffsetForAlignment(targetKey, alignment);
    if (target == null) {
      return pinnedJump
          ? const Duration(milliseconds: 140)
          : const Duration(milliseconds: 220);
    }
    final distance = (target - _scroll.position.pixels).abs();
    debugChatJumpScrollDistance = distance;
    if (distance <= 1) return Duration.zero;
    final duration = Duration(
      milliseconds: (distance / 1.6).clamp(160.0, 460.0).round(),
    );
    debugChatJumpScrollDuration = duration;
    return duration;
  }

  Future<bool> _alignPinnedMessage(
    int messageId, {
    required int navigationGeneration,
    required bool instant,
    bool Function()? isCancelled,
  }) async {
    bool targetCancelled() =>
        !_isCurrentScrollTarget(messageId, navigationGeneration) ||
        (isCancelled?.call() ?? false);

    for (var pass = 0; pass < 3; pass++) {
      if (targetCancelled()) return false;
      final activeKey = _targetKey;
      final targetObject = activeKey.currentContext?.findRenderObject();
      final viewportObject = _transcriptViewportKey.currentContext
          ?.findRenderObject();
      if (targetObject is! RenderBox ||
          !targetObject.attached ||
          viewportObject is! RenderBox ||
          !viewportObject.attached ||
          !_scroll.hasClients) {
        return false;
      }
      final target = pinnedMessageTargetScrollOffset(
        _scroll.position,
        targetTop: targetObject.localToGlobal(Offset.zero).dy,
        viewportTop: viewportObject.localToGlobal(Offset.zero).dy,
      );
      if ((target - _scroll.position.pixels).abs() <= 0.5) return true;
      if (instant) {
        _scroll.jumpTo(target);
      } else {
        await _scroll.animateTo(
          target,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
        );
      }
      if (targetCancelled()) return false;
      await WidgetsBinding.instance.endOfFrame;
      if (targetCancelled()) return false;
    }
    return !targetCancelled();
  }

  bool _isKeyFullyVisible(GlobalKey key) {
    final ctx = key.currentContext;
    if (ctx == null) return false;
    final renderObject = ctx.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.attached) return false;
    final viewportObject = _transcriptViewportKey.currentContext
        ?.findRenderObject();
    if (viewportObject is! RenderBox || !viewportObject.attached) return false;
    final targetTop = renderObject.localToGlobal(Offset.zero).dy;
    final targetBottom = targetTop + renderObject.size.height;
    final viewportTop = viewportObject.localToGlobal(Offset.zero).dy;
    final viewportBottom = viewportTop + viewportObject.size.height;
    final pinnedOverlayInset =
        !_search.isActive && _vm.pinnedMessage != null && !_vm.pinnedDismissed
        ? pinnedMessageTargetTopInset
        : 0.0;
    // The viewport already excludes the header, bottom composer, keyboard,
    // and safe areas. Comparing against those widgets' assumed heights was the
    // source of false "already visible" results after an Android resize.
    // A pixel of slack for fractional layout, not the old 24 px: that
    // tolerance let a row clipped by the composer or the pinned bar count as
    // visible, so tapping its reply marker only flashed the highlight.
    return targetTop >= viewportTop + pinnedOverlayInset - 1 &&
        targetBottom <= viewportBottom + 1;
  }

  /// The topic tab strip: a folder-tab-styled selector pinned under the
  /// header, shown for forum groups and bot topic chats on narrow layouts —
  /// the whole chat included, where the "All" tab is the selected one. Wide
  /// shells render their rail instead. Any topic chat can dock the strip at
  /// the side or above the composer, the way the reference client's vertical tabs do.
  Widget? _topicTabsOrNull(ThemeController theme) {
    if (!_topicsKnown || usesSplitSelectionLayout(MediaQuery.sizeOf(context))) {
      return null;
    }
    final topics = [
      for (final topic in _vm.forumTopics) _topicNavigationItem(topic),
    ];
    void toggle() => unawaited(_toggleTopicTabsPlacement());
    final placement = _effectiveTopicTabsPlacement;
    if (placement == TopicTabsPlacement.side) {
      return TopicTabsSideBar(
        chatId: widget.chatId,
        topics: topics,
        selectedTopicId: widget.forumTopicId,
        onSelected: _openTopicTranscript,
        canCreateTopics: _vm.canCreateForumTopics,
        showUnreadBadges: theme.showFolderUnreadBadges,
        badgeOverflowLabel: theme.formatUnreadCount,
        isLoading: _vm.forumTopicsLoading && _vm.forumTopics.isEmpty,
        onLongPress: _showTopicTabMenu,
        onTogglePlacement: toggle,
        reordering: _reorderingTopicTabs,
        onReorder: _reorderTopicTabs,
        onReorderDone: () => _updateState(() => _reorderingTopicTabs = false),
        onMarkRead: (id) {
          final topic = _topicById(id);
          if (topic != null) unawaited(_markTopicRead(topic));
        },
      );
    }
    return TopicTabStrip(
      chatId: widget.chatId,
      topics: topics,
      selectedTopicId: widget.forumTopicId,
      onSelected: _openTopicTranscript,
      canCreateTopics: _vm.canCreateForumTopics,
      showUnreadBadges: theme.showFolderUnreadBadges,
      badgeOverflowLabel: theme.formatUnreadCount,
      isLoading: _vm.forumTopicsLoading && _vm.forumTopics.isEmpty,
      onLongPress: _showTopicTabMenu,
      placement: placement,
      onTogglePlacement: toggle,
      reordering: _reorderingTopicTabs,
      onReorder: _reorderTopicTabs,
      onReorderDone: () => _updateState(() => _reorderingTopicTabs = false),
      onMarkRead: (id) {
        final topic = _topicById(id);
        if (topic != null) unawaited(_markTopicRead(topic));
      },
    );
  }

  /// Restores this chat's saved tabs placement without rebuilding into the
  /// default first: the store keeps an in-memory copy, so the toggle survives
  /// transcript swaps even before the disk answer lands.
  Future<void> _loadTopicTabsPlacement() async {
    final chatId = widget.chatId;
    final placement = await TopicTabsPlacementStore.shared.load(
      _sessionKey.accountSlot,
      chatId,
    );
    if (!mounted || widget.chatId != chatId) return;
    if (placement == _topicTabsPlacement) return;
    _updateState(() => _topicTabsPlacement = placement);
  }

  Future<void> _toggleTopicTabsPlacement() async {
    final next = nextTopicTabsPlacement(_topicTabsPlacement);
    _updateState(() => _topicTabsPlacement = next);
    await TopicTabsPlacementStore.shared.save(
      _sessionKey.accountSlot,
      widget.chatId,
      next,
    );
  }

  /// Commits a dragged pinned-tab order: the view model reorders the strip,
  /// rail and topic list first, then sends `setPinnedForumTopics`.
  void _reorderTopicTabs(List<int> pinnedIds) {
    unawaited(() async {
      final error = await _vm.reorderPinnedForumTopics(pinnedIds);
      if (!mounted || error == null) return;
      showToast(
        context,
        AppStrings.t(
          AppStringKeys.groupAdministrationCouldnTReorderPinnedTopicsValue1,
          {'value1': error},
        ),
      );
    }());
  }

  /// The read-all menu behind a long press on the mention pill: one anchored

  /// row that clears every mention, mirroring the reference client's ReadAllMentionsMenu

  /// over the chat's side control. Reactions need no menu — that long press

  /// clears them directly.

  Future<void> _showReadAllMentionsMenu(Rect anchor) => showAppAnchoredMenu(
    context: context,
    anchor: anchor,
    actions: [
      AppMenuAction(
        key: 'read-all-mentions',
        label: AppStrings.t(AppStringKeys.chatListMarkAllRead),
        icon: HeroAppIcons.check,
        onSelected: () => unawaited(_markAllMentionsRead()),
      ),
    ],
  );
  Future<void> _markAllMentionsRead() async {
    if (!await _vm.markAllMentionsRead() && mounted) {
      showToast(context, AppStrings.t(AppStringKeys.channelMarkAllReadFailed));
    }
  }

  Future<void> _markAllReactionsRead() async {
    if (!await _vm.markAllReactionsRead() && mounted) {
      showToast(context, AppStrings.t(AppStringKeys.channelMarkAllReadFailed));
    }
  }

  /// Opens the channel's linked chat (discussion group or direct messages)

  /// from the bottom panel. The title paints the header until TDLib answers

  /// with the real one, so the cached chat is read first.

  Future<void> _openChannelLinkedChat(int chatId) async {
    if (chatId == 0) return;
    var title = '';
    try {
      final chat = await TdClient.shared.query({
        '@type': 'getChat',
        'chat_id': chatId,
      });
      title = chat.str('title') ?? '';
    } catch (_) {}
    if (title.isEmpty) title = _vm.peerTitle;
    if (!mounted) return;
    await openChatFromCurrentWindow(context, chatId: chatId, title: title);
  }

  /// Follows the topic a send just started from this bot topic chat's "All"

  /// view: the reference client selects the freshly created topic's tab the moment the

  /// send creates it, and the message must not stay stranded in a mixed list.

  ///

  /// The switch is scheduled for after the frame: the notification it rides in

  /// on can arrive mid-send, and replacing this transcript synchronously would

  /// tear it down under the caller.

  void _maybeOpenCreatedBotTopic() {
    final topicId = _vm.consumePendingBotTopicOpen();
    if (topicId == null || topicId == widget.forumTopicId) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _exitStatePrepared) return;
      _openTopicTranscript(topicId);
    });
  }

  /// mute and mark-read stay available to everyone.

  /// The tab's long press resolves the tab to its topic row and opens the

  /// shared menu. A tab strip is a bar the menu belongs to, so the menu hugs

  /// its bottom edge instead of hanging the default gap below it.

  Future<void> _showTopicTabMenu(TopicNavigationItem item, Rect anchor) async {
    final topic = _topicById(item.id);
    if (topic == null) return;
    await _showTopicMenu(topic, anchor, gap: AppSpacing.xs);
  }

  /// The topic menu, the way the reference client opens ItemOptions over a long-pressed

  /// tab or list row: pin / edit / close-reopen / delete, each gated by the

  /// rights the row menu uses. No name header — the tab or row under the

  /// finger already names the topic. The creator deletion carve-out probes the

  /// topic's live history before Delete can be offered; a bot topic chat has

  /// no such probe.

  Future<void> _showTopicMenu(
    ForumTopicOption topic,
    Rect anchor, {
    double gap = 8,
  }) async {
    if (!topic.isGeneral &&
        !_vm.isBotTopicChat &&
        _vm.canDeleteForumTopics != true &&
        _vm.creatorOfTopic(topic)) {
      await _vm.ensureTopicCreatorDeletable(topic.id);
      if (!mounted) return;
    }
    final actions = <AppMenuAction>[
      if (_vm.canPinAndEditTopics)
        AppMenuAction(
          key: 'pin',
          label: AppStrings.t(
            topic.isPinned
                ? AppStringKeys.chatListUnpin
                : AppStringKeys.chatInfoPin,
          ),
          icon: HeroAppIcons.pin,
          onSelected: () => unawaited(_toggleTopicPinned(topic)),
        ),
      if (_vm.canPinAndEditTopics && !topic.isGeneral)
        AppMenuAction(
          key: 'edit',
          label: AppStrings.t(AppStringKeys.groupAdministrationEditTopic),
          icon: HeroAppIcons.pen,
          onSelected: () => unawaited(_editTopic(topic)),
        ),
      // The reference client's FilterReorder lives on a pinned tab's menu: only pins
      // have a server-side order to rewrite.
      if (_vm.canReorderPinnedTopics && topic.isPinned)
        AppMenuAction(
          key: 'reorder-tabs',
          label: AppStrings.t(AppStringKeys.topicTabsReorder),
          icon: HeroAppIcons.arrowsRightLeft,
          onSelected: () => _updateState(() => _reorderingTopicTabs = true),
        ),
      // The strip's leading arrow is the quick control; repeating the move in
      // the tab menu makes the interaction reachable from any topic tab.
      AppMenuAction(
        key: 'tabs-position',
        label: AppStrings.t(
          topicTabsMoveLabelKey(_effectiveTopicTabsPlacement),
        ),
        icon: topicTabsMoveIcon(_effectiveTopicTabsPlacement),
        onSelected: () => unawaited(_toggleTopicTabsPlacement()),
      ),
      if (_vm.canCloseTopic(topic))
        AppMenuAction(
          key: 'close',
          label: AppStrings.t(
            topic.isClosed
                ? AppStringKeys.topicChatReopenTopic
                : AppStringKeys.topicChatCloseTopic,
          ),
          icon: topic.isClosed ? HeroAppIcons.eye : HeroAppIcons.lock,
          onSelected: () => unawaited(_toggleTopicClosed(topic)),
        ),
      if (_vm.canDeleteTopic(topic))
        AppMenuAction(
          key: 'delete',
          label: AppStrings.t(AppStringKeys.channelDeleteTopic),
          icon: HeroAppIcons.trash,
          destructive: true,
          onSelected: () => unawaited(_deleteTopic(topic)),
        ),
    ];
    if (actions.isEmpty) return;
    await showAppAnchoredMenu(
      context: context,
      anchor: anchor,
      actions: actions,
      gap: gap,
    );
  }

  /// The selector row's trailing slot: a brand check for the transcript the

  /// user is already in, the unread pill for the others (both when the open

  /// topic was manually marked unread).

  Widget? _topicSelectorTrailing(
    ForumTopicOption? topic,
    bool all,
    bool current,
  ) {
    final unread = !all && topic != null && topic.unreadCount > 0;
    if (!current && !unread) return null;
    return SizedBox(
      width: 64,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          if (current)
            AppIcon(HeroAppIcons.check, size: 18, color: AppTheme.brand),
          if (unread) ...[
            if (current) const SizedBox(width: AppSpacing.xs + 2),
            UnreadBadge(
              key: ValueKey('topic-selector-unread-${topic.id}'),
              count: topic.unreadCount,
              muted: topic.isMuted,
            ),
          ],
        ],
      ),
    );
  }
}
