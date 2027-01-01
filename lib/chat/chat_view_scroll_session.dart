part of 'chat_view.dart';

extension _ChatViewScrollSession on _ChatViewState {
  void _onScroll() {
    if (!_scroll.hasClients) return;
    // Nothing below lays out or moves the position synchronously, so every
    // bottom check in this tick can share one render-tree measurement.
    _scrollTickActive = true;
    try {
      _handleScrollTick();
    } finally {
      _scrollTickActive = false;
      _scrollTickLoadedBottomOffset = null;
    }
  }

  void _handleScrollTick() {
    final pos = _scroll.position;
    final scrollingUp = pos.pixels < _lastScrollPixels;
    _lastScrollPixels = pos.pixels;
    _autoScrollPolicy.noteUserScroll(
      towardOlderMessages: pos.userScrollDirection == ScrollDirection.forward,
      isAtBottom: _isAtLoadedBottom(1),
    );
    // Persist cheap scalar state while the finger is moving. Capturing an
    // anchor walks every mounted transcript entry and performs layout-space
    // conversions, so defer that work until scrolling settles or the view
    // exits.
    _saveSessionScrollSnapshot(captureAnchor: false);
    _scheduleUnreadProgressUpdate();
    if (_selectionAnchorId != null && scrollingUp != _selectionScrollingUp) {
      _updateState(() => _selectionScrollingUp = scrollingUp);
    }
    // Sweeping toward an older target passes the oldest edge on the way; a
    // page load there merges a new window and re-pivots under the animation.
    if (_scrollTargetId == null &&
        pos.userScrollDirection == ScrollDirection.forward &&
        isNearOldest(pos, threshold: 500)) {
      unawaited(_loadOlderFromScroll());
    }
    if (_initialTranscriptReady &&
        _scrollTargetId == null &&
        pos.userScrollDirection == ScrollDirection.reverse &&
        _isNearBottom(500)) {
      unawaited(_vm.loadNewer());
    }
    final nearBottom = _vm.historyReachesLatest && _isNearBottom(80);
    if (_isAtLoadedBottom(1)) {
      _autoScrollPolicy.returnToBottom();
      if (!_hasTranscriptPointerDown) {
        _transcriptViewportClaimedByUser = false;
      }
    }
    if (nearBottom &&
        (_liveNewMessageCount > 0 ||
            (!_openAtLatest && !_bannerDismissed && _vm.unreadCount > 0))) {
      _updateTranscriptOverlay(() {
        _unreadProgress.clearLiveMessages();
        _bannerDismissed = true;
      });
    }
    if (nearBottom) _markReadAtBottomIfNeeded();
    // Show the jump-to-bottom button once scrolled up from the newest message.
    if (!_scroll.hasClients) return;
    _refreshJumpDownVisibility();
  }

  bool _onTranscriptUserScroll(UserScrollNotification notification) {
    if (notification.direction == ScrollDirection.idle) {
      final endedTowardLatest =
          _lastTranscriptUserScrollDirection == ScrollDirection.reverse;
      _lastTranscriptUserScrollDirection = ScrollDirection.idle;
      final protectedRestoredPosition = _restoredPositionGuard
          .finishUserScroll();
      _returnToLatestCoordinator.userDragEnded();
      if (endedTowardLatest && !protectedRestoredPosition) {
        unawaited(_continueHistoryIfNearLatest());
      }
    } else if (_initialTranscriptReady) {
      // A programmatic scroll (a jump landing, the bottom-follow, a pivot
      // rebase) reports a direction too, and treating it as the reader's hand
      // claimed the viewport and left a drag baseline behind: the next
      // release then measured the jump's own travel against it and discarded
      // the return target. Only the reader's own input may claim the
      // viewport: a drag, or a wheel/trackpad scroll — which arrives as a
      // pointer signal with no drag details, flagged just before its
      // notifications dispatch.
      if (!_transcriptDragInProgress && !_transcriptPointerScrollInProgress) {
        return false;
      }
      // A drag starting means the reader is leaving the composer: fold its
      // open panels the same way the OS folds the keyboard on drag.
      if (_lastTranscriptUserScrollDirection == ScrollDirection.idle &&
          notification.direction != ScrollDirection.idle) {
        _vm.dismissComposerPanels();
      }
      // Once an older-page request is in flight, a turn toward the latest
      // messages means the user has abandoned the pull. A later model frame
      // must not reveal that page by jumping the viewport back to the oldest
      // edge.
      if (notification.direction == ScrollDirection.reverse) {
        _revealLoadedOlderPage = false;
        _loadedOlderRevealPending = false;
      }
      _lastTranscriptUserScrollDirection = notification.direction;
      _restoredPositionGuard.noteUserScroll();
      _claimTranscriptViewport();
    }
    return false;
  }

  bool _onTranscriptScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    if (notification is UserScrollNotification) {
      _onTranscriptUserScroll(notification);
    }
    if (notification is ScrollStartNotification) {
      // Only a real drag carries `dragDetails`; a jump landing, the
      // bottom-follow and a pivot rebase all dispatch this notification with
      // null. `_onTranscriptUserScroll` uses this flag to tell the reader's
      // hand from the client's own motion.
      _transcriptDragInProgress = notification.dragDetails != null;
      _olderHistoryPull.reset();
      _beginFloatingDate();
    } else if (notification is ScrollEndNotification) {
      _transcriptDragInProgress = false;
      _transcriptPointerScrollInProgress = false;
      _olderHistoryPull.reset();
      _scheduleLoadedOlderReveal();
      _scheduleTranscriptBottomGapCorrection();
      _saveSessionScrollSnapshot();
      _scheduleHandoffRefresh();
      _endFloatingDate();
      return false;
    } else if (notification is ScrollUpdateNotification) {
      if (_olderHistoryPull.updateBouncingPosition(notification.metrics)) {
        _triggerOlderHistoryPull();
      }
      _updateFloatingDate();
    } else if (notification is OverscrollNotification) {
      if (isNearOldest(notification.metrics, threshold: 1) &&
          _olderHistoryPull.addClampedOverscroll(notification.overscroll)) {
        _triggerOlderHistoryPull();
      }
    }
    return false;
  }

  /// Shows the floating date plate as the transcript starts moving. The
  /// reference client's `showFloatingDateView(true)` only fades the plate in;
  /// the date itself is refreshed on every scroll tick.
  void _beginFloatingDate() {
    _floatingDateHideTimer?.cancel();
    _floatingDateHideTimer = null;
    _floatingDateScrolling = true;
    _updateFloatingDate();
  }

  /// Fades the plate out 500 ms after the scroll stops, the reference's
  /// `hideFloatingDateView(true)` with its 500 ms start delay. A fresh scroll
  /// in that window cancels the fade.
  void _endFloatingDate() {
    _floatingDateScrolling = false;
    _floatingDateHideTimer?.cancel();
    _floatingDateHideTimer = Timer(const Duration(milliseconds: 500), () {
      if (!mounted || _floatingDateScrolling) return;
      if (!_floatingDateVisible && !_floatingTopicVisible) return;
      _updateTranscriptOverlay(() {
        _floatingDateVisible = false;
        _floatingTopicVisible = false;
      });
    });
  }

  /// Resolves the date of the topmost message in the viewport and paints the
  /// plate, unless that row's own date separator is already on screen.
  ///
  /// A scroll notification can be dispatched from inside `performLayout`
  /// (a scroll position applying new content dimensions starts its ballistic
  /// activity, which emits `ScrollStartNotification`). Reading another
  /// render object's geometry there trips Flutter's `sizeAccessAllowed`
  /// assertion, so the measurement is always deferred to the frame's end.
  void _updateFloatingDate() {
    if (!_initialTranscriptReady || !mounted) return;
    if (!_floatingDateScrolling || _floatingDateUpdateScheduled) return;
    _floatingDateUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _floatingDateUpdateScheduled = false;
      if (!mounted || !_floatingDateScrolling) return;
      _resolveFloatingDate();
    });
  }

  void _resolveFloatingDate() {
    final viewport = _transcriptViewportKey.currentContext?.findRenderObject();
    if (viewport is! RenderBox || !viewport.attached) return;
    final viewportHeight = viewport.size.height;
    int? topMessageId;
    double? topOffset;
    for (final entry in _mountedTranscriptEntries.entries) {
      final box = entry.value;
      if (!box.attached) continue;
      final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
      final bottom = top + box.size.height;
      if (bottom <= 0 || top >= viewportHeight) continue;
      if (topOffset == null || top < topOffset) {
        topOffset = top;
        topMessageId = entry.key;
      }
    }
    if (topMessageId == null) return;
    final message = _vm.messageForId(topMessageId);
    if (message == null) return;
    // The separator lives directly above the row's message boundary, so a
    // message still sitting in the top ~40 px means its own date plate is
    // visible and the floating copy would be a duplicate.
    final messageTop = topOffset ?? 0;
    final separatorOnScreen =
        (_entryHasDateSeparator[topMessageId] ?? false) &&
        messageTop > -2 &&
        messageTop < 40;
    final unix = message.date;
    final visible = !separatorOnScreen;
    // In an all-topics forum transcript the topmost message also names its
    // topic. Hide the plate while that topic's own inline section header is
    // still at the top; otherwise it would duplicate the header on screen.
    final topicId = _showsForumTopicSections ? _topicSectionId(message) : null;
    var topicVisible = topicId != null;
    if (topicId != null && messageTop > -2 && messageTop < 40) {
      final index = _vm.messages.indexWhere((m) => m.id == topMessageId);
      if (index >= 0 && _needsTopicSeparator(index)) topicVisible = false;
    }
    if (_floatingDateUnix == unix &&
        _floatingDateVisible == visible &&
        _floatingTopicId == topicId &&
        _floatingTopicVisible == topicVisible) {
      return;
    }
    _updateTranscriptOverlay(() {
      _floatingDateUnix = unix;
      _floatingDateVisible = visible;
      _floatingTopicId = topicId;
      _floatingTopicVisible = topicVisible;
    });
  }

  void _triggerOlderHistoryPull() {
    if (!_initialTranscriptReady ||
        _vm.messages.isEmpty ||
        !_vm.hasOlderHistory) {
      return;
    }
    _revealLoadedOlderPage = true;
    _loadedOlderRevealGestureGeneration = _transcriptGestureGeneration;
    _cancelBottomFollow();
    if (!_vm.isLoadingOlder && !_isFillingShortTranscript) {
      unawaited(_loadOlderFromScroll());
    }
  }

  void _scheduleLoadedOlderReveal() {
    if (!_loadedOlderRevealPending || _loadedOlderRevealScheduled) return;
    _loadedOlderRevealScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadedOlderRevealScheduled = false;
      final supersededByUser =
          _transcriptGestureGeneration != _loadedOlderRevealGestureGeneration;
      final blockedByNavigation =
          _scrollTargetId != null ||
          _maintainSessionScrollAnchor ||
          _maintainRestoredBottom;
      if (!mounted ||
          !_loadedOlderRevealPending ||
          !_scroll.hasClients ||
          _hasTranscriptPointerDown ||
          _isUserScrolling ||
          supersededByUser ||
          blockedByNavigation) {
        if (_loadedOlderRevealPending &&
            (supersededByUser || blockedByNavigation)) {
          _loadedOlderRevealPending = false;
        }
        return;
      }
      _loadedOlderRevealPending = false;
      final target = _scroll.position.minScrollExtent;
      if ((_scroll.position.pixels - target).abs() > 0.5) {
        _scroll.jumpTo(target);
      }
      _saveSessionScrollSnapshot();
    });
  }

  void _onTranscriptPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    _transcriptPointerScrollInProgress = true;
    scheduleMicrotask(() => _transcriptPointerScrollInProgress = false);
  }

  /// The reader's own movement, like a turn of the wheel: it claims the
  /// viewport, and no correction may take it back.
  void _scrollTranscriptByKey(double delta) {
    if (!_scroll.hasClients || delta == 0) return;
    _transcriptPointerScrollInProgress = true;
    scheduleMicrotask(() => _transcriptPointerScrollInProgress = false);
    _scroll.position.pointerScroll(delta);
  }

  bool _canPickByKey(int messageId) {
    final message = _vm.messageForId(messageId);
    return message != null && !message.isService && !message.blockedByUser;
  }

  void _activateByKey(int messageId, Rect row) {
    final message = _vm.messageForId(messageId);
    if (message == null) return;
    if (_isSelecting) {
      _toggleSelection([message]);
      return;
    }
    // The menu opens where the message is, not in the middle of an empty row.
    const inset = 72.0;
    _showActionMenuForMessage(
      message,
      Rect.fromLTWH(
        message.isOutgoing ? row.right - inset : row.left + inset,
        row.center.dy,
        0,
        0,
      ),
    );
  }

  void _onTranscriptPointerDown(PointerDownEvent event) {
    _transcriptPointersDown.add(event.pointer);
    ++_transcriptGestureGeneration;
    if (!_initialTranscriptReady) {
      _initialTranscriptPositionCancelled = true;
      // Let the first real drag claim the viewport immediately, even if the
      // opening unread correction has not completed its first frame yet.
      _initialTranscriptReady = true;
      _markTranscriptStale();
    }
    // A delayed message jump must never win back the viewport after the user
    // has touched the transcript. Clear the target before any subsequent
    // history/layout await can reuse its key.
    if (_scrollTargetId != null) {
      _updateState(_invalidateScrollNavigation);
    } else {
      _invalidateScrollNavigation();
    }
    _cancelSessionReopenNavigation();
    _cancelSessionScrollAnchorMaintenance();
    _maintainRestoredBottom = false;
    // A hold cancels an in-flight driven scroll immediately. It does not claim
    // the viewport permanently unless it becomes an actual drag.
    _cancelBottomFollow();
    _stopActiveTranscriptScroll();
    ++_shortTranscriptFillGeneration;
  }

  void _onTranscriptPointerEnd(PointerEvent event) {
    _transcriptPointersDown.remove(event.pointer);
    _scheduleLoadedOlderReveal();
    _scheduleShortFirstContactReveal();
    _scheduleShortTranscriptFill();
    _scheduleSessionScrollAnchorMaintenance();
    _scheduleRestoredBottomCorrection();
    _scheduleTranscriptBottomGapCorrection();
    if (!_hasTranscriptPointerDown && _isAtLoadedBottom(1)) {
      _transcriptViewportClaimedByUser = false;
    }
    if (!_hasTranscriptPointerDown) _drainReturnToLatestIntent();
  }

  void _claimTranscriptViewport() {
    ++_transcriptGestureGeneration;
    if (_scrollTargetId != null) {
      _updateState(_invalidateScrollNavigation);
    } else {
      _invalidateScrollNavigation();
    }
    _cancelSessionReopenNavigation(userClaimedViewport: true);
    _cancelBottomFollow();
    _returnToLatestCoordinator.cancelForUserDrag();
    ++_shortTranscriptFillGeneration;
    _transcriptViewportClaimedByUser = true;
    _restedAtBottomIn = null;
    _showingFullyVisibleFirstContactHistory = false;
    _maintainSessionScrollAnchor = false;
    _maintainRestoredBottom = false;
    _pendingReturnHighlightId = null;
    // Do not freeze a thin after-center arm: that parks older history above the
    // center while the open animation / first touch is still settling.
    if (shouldFreezeTranscriptPivot(
      latestArmIsShort: _isTranscriptShort(),
      canLoadOlder: _vm.canLoadOlder,
    )) {
      _transcriptPivotFrozen = true;
    }
  }

  void _stopActiveTranscriptScroll() {
    if (!_scroll.hasClients || !_scroll.position.isScrollingNotifier.value) {
      return;
    }
    _scroll.jumpTo(_scroll.position.pixels);
  }

  void _saveSessionScrollSnapshot({bool captureAnchor = true}) {
    if (!_didInitialScroll ||
        !_initialTranscriptReady ||
        !shouldSaveChatSessionScrollSnapshot(
          sessionReopenPending: _sessionReopenPending,
          preservingSnapshotAfterFailedJump:
              _preserveSnapshotAfterFailedSessionJump,
        ) ||
        _maintainSessionScrollAnchor ||
        !_scroll.hasClients) {
      return;
    }
    final pos = _scroll.position;
    if (!pos.hasContentDimensions) return;
    final wasAtLoadedBottom = isChatSessionAtLoadedBottom(
      anchoredHistory: _vm.anchoredHistory,
      distanceToLoadedBottom: (_loadedBottomOffset - pos.pixels).abs(),
    );
    final anchor = wasAtLoadedBottom || !captureAnchor
        ? null
        : _captureSessionScrollAnchor();
    _ChatViewState._sessionScrollSnapshots[_sessionKey] = _ChatScrollSnapshot(
      pixels: clampScrollOffset(pos, pos.pixels),
      wasAtLoadedBottom: wasAtLoadedBottom,
      knownLatestMessageId: math.max(
        _vm.knownLatestMessageId,
        _latestServerMessage(_vm.messages)?.id ?? 0,
      ),
      pivotMessageId: _transcriptPivot?.cutoffMessageId,
      anchorMessageId: anchor?.messageId,
      anchorViewportOffset: anchor?.viewportOffset,
    );
  }

  void _cancelSessionReopenNavigation({bool userClaimedViewport = false}) {
    final wasPending = _sessionReopenPending;
    _sessionReopenNavigationGuard.cancel();
    _sessionReopenResolutionInFlight = false;
    _sessionReopenDispositionResolved = true;
    if (_prioritizingSessionUnread) {
      _prioritizingSessionUnread = false;
      _invalidateScrollNavigation();
    }
    if (userClaimedViewport) {
      _preserveSnapshotAfterFailedSessionJump = false;
    } else if (wasPending) {
      _preserveSnapshotAfterFailedSessionJump = true;
    }
  }

  void _prepareExitState() {
    if (_exitStatePrepared) return;
    _exitStatePrepared = true;
    _forgetJumpOrigin();
    final sessionReopenPending = _sessionReopenPending;
    _cancelSessionReopenNavigation();
    if (!sessionReopenPending && !_maintainSessionScrollAnchor) {
      _saveSessionScrollSnapshot();
    }
    _cacheCurrentTranscript(force: true);
    if (shouldMarkChatReadOnExit(
      isAtLoadedBottom: _isAtLoadedBottom(80),
      sessionReopenPending: sessionReopenPending,
      restoredPositionProtected: _restoredPositionGuard.blocksAutomaticReturn,
      preservesViewport: _autoScrollPolicy.preservesViewport,
      historyReachesLatest: _vm.historyReachesLatest,
    )) {
      unawaited(_vm.markLoadedMessagesRead());
    }
  }

  void _cacheCurrentTranscript({bool force = false}) {
    if (!_vm.initialLoaded || !_initialTranscriptReady) return;
    final olderHistoryExhausted =
        !_vm.hasOlderHistory || _olderHistoryExhaustedHint;
    if (!_sessionCacheWriteGate.shouldStore(
      messages: _vm.messages,
      anchoredHistory: _vm.anchoredHistory,
      olderHistoryExhausted: olderHistoryExhausted,
      firstContactInfo: _vm.firstContactInfo,
      force: force,
    )) {
      return;
    }
    _ChatViewState._sessionCache.store(
      accountSlot: _sessionKey.accountSlot,
      chatId: _sessionKey.chatId,
      forumTopicId: _sessionKey.forumTopicId,
      messages: _vm.messages,
      anchoredHistory: _vm.anchoredHistory,
      olderHistoryExhausted: olderHistoryExhausted,
      firstContactInfo: _vm.firstContactInfo,
    );
  }

  void _handleBack() {
    _prepareExitState();
    final onBack = widget.onBack;
    if (onBack != null) {
      onBack();
    } else {
      Navigator.of(context).pop();
    }
  }

  void _scheduleUnreadProgressUpdate() {
    if (_unreadProgressUpdateScheduled ||
        !_initialTranscriptReady ||
        !mounted) {
      return;
    }
    _unreadProgressUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _unreadProgressUpdateScheduled = false;
      if (mounted) _updateUnreadProgressFromViewport();
    });
  }

  void _updateUnreadProgressFromViewport() {
    _visibleEntryStartsThisPass.clear();
    final viewportContext = _transcriptViewportKey.currentContext;
    final viewportRenderObject = viewportContext?.findRenderObject();
    if (viewportRenderObject is! RenderBox || !viewportRenderObject.attached) {
      return;
    }
    // Measured in the viewport's own space: a root-relative localToGlobal walks
    // and multiplies the whole ancestor transform chain for every mounted row,
    // once per scroll frame.
    final viewportRect = Offset.zero & viewportRenderObject.size;
    var changed = false;
    final newlyVisible = <ChatMessage>[];
    final newlyVisiblePosts = <ChatMessage>[];
    final onScreenPostIds = <int>{};
    final onScreenMessageIds = <int>{};

    for (final entry in _mountedTranscriptEntries.entries) {
      final itemRenderObject = entry.value;
      if (!itemRenderObject.attached) {
        continue;
      }
      final itemOrigin = itemRenderObject.localToGlobal(
        Offset.zero,
        ancestor: viewportRenderObject,
      );
      final itemRect = itemOrigin & itemRenderObject.size;
      if (!itemRect.overlaps(viewportRect)) continue;

      final tracked = _trackedTranscriptEntries[entry.key];
      if (tracked != null) _visibleEntryStartsThisPass.add(tracked.startIndex);
      final entryMessages = tracked?.messages ?? const <ChatMessage>[];
      for (final message in entryMessages) {
        if (message.isService || message.id <= 0) continue;
        onScreenMessageIds.add(message.id);
      }
      for (final message in entryMessages) {
        if (message.isOutgoing || message.isService) continue;
        final observation = _unreadProgress.observeVisibleIncoming(
          messageId: message.id,
          initialUnread: _isEntryUnreadMessage(message.id),
        );
        if (observation.shouldReportViewed) {
          newlyVisible.add(message);
        }
        changed = observation.unreadCountChanged || changed;
      }
      // A channel post's counters are only as fresh as the last time TDLib was
      // asked about that post, and every client asks for the posts it shows —
      // its own posts included. Report each post once per stay in the
      // viewport; `retainVisibleChannelPosts` forgets the ones that leave so
      // scrolling back refreshes them again.
      if (_vm.isChannel) {
        for (final message in entryMessages) {
          if (message.isService || message.id <= 0) continue;
          onScreenPostIds.add(message.id);
          if (_unreadProgress.markChannelPostReported(messageId: message.id)) {
            newlyVisiblePosts.add(message);
          }
        }
      }
    }

    if (_vm.isChannel) {
      _unreadProgress.retainVisibleChannelPosts(onScreenPostIds);
    }

    if (_showEntryUnreadBanner &&
        _unreadProgress.initialRemaining(entryUnreadCount: _entryUnreadCount) ==
            0) {
      _showEntryUnreadBanner = false;
      changed = true;
    }

    _visibleEntryStarts
      ..clear()
      ..addAll(_visibleEntryStartsThisPass);

    if (!setEquals(onScreenMessageIds, _viewportMessageIds)) {
      _viewportMessageIds
        ..clear()
        ..addAll(onScreenMessageIds);
      // Scrolling changed what is on screen: messages that just came into
      // view should not wait behind the background walk.
      _scheduleAutomaticTranslations();
      // The same moment is the right one to warm the rows just outside the
      // viewport: by the time they scroll in, their photos are on disk.
      _prefetchAroundViewport();
    }

    if (newlyVisible.isNotEmpty) {
      _vm.markVisibleMessagesViewed(newlyVisible);
    }
    if (newlyVisiblePosts.isNotEmpty) {
      _vm.reportChannelPostViews(newlyVisiblePosts);
    }

    if (changed && mounted) _updateTranscriptOverlay(() {});
  }

  /// How many entries beyond each edge of the viewport stay warm.
  static const _prefetchEntryWindow = 12;

  /// Downloads the media of the rows just outside the viewport.
  ///
  /// The reference client's FileLoader starts a message's file when the row is
  /// laid out ahead of the visible area; mithka's media widgets only ask once
  /// they paint, so without this window every photo waited for the scroll to
  /// land on it. The window is symmetric (scrolling back is as common as
  /// scrolling forward) and bounded to a dozen entries on each side.
  void _prefetchAroundViewport() {
    if (_visibleEntryStarts.isEmpty) return;
    final minVisible = _visibleEntryStarts.reduce(math.min);
    final maxVisible = _visibleEntryStarts.reduce(math.max);
    if (_prefetchedRange != null &&
        _prefetchedRange!.$1 <= minVisible &&
        _prefetchedRange!.$2 >= maxVisible) {
      // Still inside the window already warmed: nothing new to fetch.
      return;
    }
    _prefetchedRange = (
      minVisible - _prefetchEntryWindow,
      maxVisible + _prefetchEntryWindow,
    );
    final wanted = <(int, ChatMessage)>[];
    for (final entry in _trackedTranscriptEntries.values) {
      if (entry.startIndex < minVisible - _prefetchEntryWindow) continue;
      if (entry.startIndex > maxVisible + _prefetchEntryWindow) continue;
      if (_visibleEntryStarts.contains(entry.startIndex)) continue;
      for (final message in entry.messages) {
        if (message.isService || message.id <= 0) continue;
        if (message.blockedByUser) continue;
        wanted.add((entry.startIndex, message));
      }
    }
    if (wanted.isEmpty) return;
    // Nearest the viewport first: that is the row the user reaches first,
    // and the service spends its per-row budget in call order.
    int distance(int index) {
      if (index < minVisible) return minVisible - index;
      if (index > maxVisible) return index - maxVisible;
      return 0;
    }

    wanted.sort((a, b) => distance(a.$1).compareTo(distance(b.$1)));
    for (final (_, message) in wanted) {
      unawaited(
        MediaPrefetch.shared.prefetchMessage(
          message,
          chatKind: _reportedChatKind,
        ),
      );
    }
  }

  bool _isNearBottom([double threshold = 160]) {
    if (!_scroll.hasClients) return true;
    final position = _scroll.position;
    if (_showingFullyVisibleFirstContactHistory &&
        (position.pixels - position.minScrollExtent).abs() <= 1) {
      return true;
    }
    return (_loadedBottomOffset - position.pixels).abs() <= threshold;
  }

  /// The offset the rows on screen were laid out at.
  ///
  /// After a jump `pixels` is ahead of it until the next layout. Measuring the
  /// rows against `pixels` then added the same correction a second time, and a
  /// chat opened with its newest message pressed against the message box.
  double get _laidOutPixels {
    final center = _newerTranscriptSliverKey.currentContext?.findRenderObject();
    final data = center?.parentData;
    if (center is! RenderSliver ||
        !center.attached ||
        center.geometry == null ||
        data is! SliverPhysicalParentData) {
      return _scroll.position.pixels;
    }
    return center.constraints.scrollOffset - data.paintOffset.dy;
  }

  /// Where a jump to the newest message has to land.
  double get _restingBottomOffset =>
      _measureLoadedBottomOffset(laidOutPixels: _laidOutPixels);

  double _measureLoadedBottomOffset({double? laidOutPixels}) {
    final position = _scroll.position;
    if (_showingFullyVisibleFirstContactHistory) {
      return position.minScrollExtent;
    }
    if (_vm.isLoadingLatest) return position.maxScrollExtent;
    final latestId = _transcriptCache?.lastOrNull?.last.id;
    final latest = _mountedTranscriptEntries[latestId];
    final viewport = _transcriptViewportKey.currentContext?.findRenderObject();
    if (latest != null &&
        latest.attached &&
        latest.hasSize &&
        viewport is RenderBox &&
        viewport.attached &&
        viewport.hasSize) {
      final bottom = latest
          .localToGlobal(Offset(0, latest.size.height), ancestor: viewport)
          .dy;
      // A center sliver clamps maxScrollExtent to zero even when its short
      // final arm ends above the viewport bottom. Its real latest edge can
      // be negative, with older messages filling the space above it.
      //
      // The floating new-topic island rides over the bottom edge in a bot
      // forum's All view; the resting dock parks the newest message above
      // the island's footprint plus a small breathing gap, not merely above
      // the viewport's own edge.
      final islandInset =
          (_vm.isBotTopicChat &&
              !_vm.isForumTopicTranscript &&
              _vm.canCreateForumTopics)
          ? _botTopicIslandInset
          : 0.0;
      // With the island live its own gap carries the breathing room; the
      // generic 8pt viewport margin would double it into a wide moat.
      final viewportBottomMargin = islandInset > 0 ? 0.0 : 8.0;
      return clampScrollOffset(
        position,
        (laidOutPixels ?? position.pixels) +
            bottom +
            viewportBottomMargin +
            islandInset -
            viewport.size.height,
      );
    }
    return position.maxScrollExtent;
  }

  Size? get _transcriptViewportSize {
    final box = _transcriptViewportKey.currentContext?.findRenderObject();
    return box is RenderBox && box.hasSize ? box.size : null;
  }

  void _scheduleTranscriptBottomGapCorrection() {
    if (_bottomGapCorrectionScheduled) return;
    _bottomGapCorrectionScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _bottomGapCorrectionScheduled = false;
      if (!mounted ||
          !_initialTranscriptReady ||
          !_scroll.hasClients ||
          !_scroll.position.hasContentDimensions ||
          _hasTranscriptPointerDown ||
          _isUserScrolling ||
          _scrollTargetId != null ||
          _maintainSessionScrollAnchor ||
          _showingFullyVisibleFirstContactHistory) {
        return;
      }
      final position = _scroll.position;
      final target = _restingBottomOffset;
      final size = _transcriptViewportSize;
      final rested = _restedAtBottomIn;
      _restedAtBottomIn = _vm.historyReachesLatest ? size : null;
      if (isDesktopTargetPlatform() &&
          rested != null &&
          rested != size &&
          target > position.pixels + 1) {
        // Another width breaks the lines anew, and longer rows had pushed the
        // newest message out of view.
        _scroll.jumpTo(target);
        _saveSessionScrollSnapshot();
        return;
      }
      if (position.pixels < target - 1) _restedAtBottomIn = null;
      if (position.pixels > target + 1) {
        // Clamp only the empty trailing area after a resize or finished drag.
        // Keep the pivot and the current history window; fetching latest here
        // would discard an unread/search destination.
        _cancelBottomFollow();
        _scroll.jumpTo(target);
        _saveSessionScrollSnapshot();
        return;
      }
      // The reader rests on the newest message, but a center sliver whose
      // after-center arm is shorter than the viewport clamps maxScrollExtent
      // ABOVE the resting bottom. The reader could still drag toward newer
      // into the empty band below the newest row. A reply-jump return parks
      // the pivot on a near-newest origin and keeps the viewport claimed, so
      // the ordinary short-arm repair never runs; heal the geometry here so
      // the scroll range itself stops at the newest message. Only fire when
      // actually resting on the newest edge, so an older scroll position is
      // never stolen.
      if (_vm.historyReachesLatest &&
          (position.pixels - target).abs() <= 2 &&
          position.maxScrollExtent > target + 1 &&
          _transcriptPivot != null &&
          _isTranscriptShort() &&
          _vm.messages.any(
            (message) =>
                _transcriptOrderId(message) < _transcriptPivot!.cutoffMessageId,
          ) &&
          _widenTranscriptPivot()) {
        final rested = position.pixels;
        final gesture = _transcriptGestureGeneration;
        _transcriptCache = null;
        _transcriptCacheMessages = null;
        _updateState(() {});
        scheduleChatPostFrame(() {
          if (!mounted || !_scroll.hasClients) return;
          if (_transcriptGestureGeneration == gesture) {
            _scrollToBottom();
            return;
          }
          // The reader moved in between; that movement has to stay.
          final moved = _scroll.position.pixels - rested;
          _scroll.jumpTo(
            clampScrollOffset(_scroll.position, _restingBottomOffset + moved),
          );
        });
      }
    });
  }

  /// Whether the reader's offset is flush with the measured loaded bottom.
  ///
  /// The page-down button follows the adapter state
  /// (`firstVisibleItem == 0 && forwardEndReached`), not the reason the window
  /// was loaded. A jump that happens to load the newest message leaves the
  /// reader at the same edge as a plain scroll to the bottom, so
  /// `anchoredHistory` only says "a jump chose this window", never "the newest
  /// message is not here".
  bool _isAtLoadedBottom([double threshold = 24]) {
    return _vm.historyReachesLatest && _isNearBottom(threshold);
  }

  /// The reader is standing on the newest message.
  ///
  /// The offset is not enough on its own: a center-keyed sliver clamps
  /// `maxScrollExtent`, so a window whose final arm is shorter than the
  /// viewport can leave the newest row flush with the bottom of the screen
  /// while `pixels` never reaches the computed offset. The row is what the
  /// reader sees, so the row decides.
  bool _isAtNewestEdge() {
    if (!_vm.historyReachesLatest) return false;
    return _isNearBottom(1);
  }

  /// A jump can anchor a window that happens to run all the way to the newest
  /// message. Once the reader stands at that edge, hand the window back to the
  /// live tail: the arrow retires and arriving messages follow again instead
  /// of the pane staying frozen on a jump that already ended.
  void _resumeLatestHistoryAtEdge() {
    if (!mounted || _scrollTargetId != null) return;
    if (!_vm.anchoredHistory || !_vm.historyReachesLatest) return;
    if (!_isAtNewestEdge()) return;
    _vm.resumeLatestHistoryIfLoaded();
  }

  void _clearBottomIndicatorsIfNeeded() {
    if (!_scroll.hasClients) return;
    _resumeLatestHistoryAtEdge();
    var changed = false;
    if (_showJumpDown && _scrollTargetId == null && _isAtNewestEdge()) {
      _showJumpDown = false;
      changed = true;
      _syncBotTopicFlight();
      // The arrow is gone, so the return target it offered goes with it —
      // The reference client clears `returnToMessageId` in the same place.
      _forgetJumpOrigin();
    }
    if (!_isAtLoadedBottom()) {
      if (changed) _updateTranscriptOverlay(() {});
      return;
    }
    if (_liveNewMessageCount > 0) {
      _unreadProgress.clearLiveMessages();
      changed = true;
    }
    // Reaching the newest message spends the range captured at chat open:
    // The reference client zeroes `newUnreadMessageCount` there, so the counter can never
    // resurface as the count the chat opened with. While that range still sits
    // ABOVE the reader (the up-pointing pill) or the opening position has not
    // been chosen yet, it is not spent.
    if (_didInitialScroll &&
        !_showEntryUnreadBanner &&
        _unreadProgress.clearEntryRemainder()) {
      changed = true;
    }
    if (!_bannerDismissed) {
      if (!_showEntryUnreadBanner) {
        _bannerDismissed = true;
        changed = true;
      }
    }
    if (changed) _updateTranscriptOverlay(() {});
  }

  Future<void> _loadOlderFromScroll() async {
    if (_loadingOlderFromScroll ||
        _isFillingShortTranscript ||
        !_scroll.hasClients ||
        !_vm.canLoadOlder) {
      return;
    }
    _loadingOlderFromScroll = true;
    try {
      final loaded = await _vm.loadOlder();
      if (loaded) {
        _olderHistoryExhaustedHint = false;
      } else if (!_vm.hasOlderHistory) {
        _olderHistoryExhaustedHint = true;
      }
    } finally {
      _loadingOlderFromScroll = false;
    }
  }

  void _syncKeyboardInset(double inset) {
    if ((_keyboardInset - inset).abs() < 0.5) return;
    final wasNearBottom = _isNearBottom(260);
    final opening = inset > _keyboardInset;
    _keyboardInset = inset;
    if ((wasNearBottom || opening) &&
        !_autoScrollPolicy.preservesViewport &&
        _scrollTargetId == null) {
      _scheduleScrollToBottom(animated: false);
    }
    // The keyboard changes the viewport height without rebuilding the shell
    // any more, so the viewport-measuring sweeps _transcript() used to schedule
    // on every keyboard frame have to be asked for here instead.
    _scheduleTranscriptPivotFreeze();
    _scheduleUnreadProgressUpdate();
    _scheduleShortFirstContactReveal();
    _scheduleTranscriptBottomGapCorrection();
  }

  void _scheduleScrollToBottom({
    bool animated = true,
    bool userInitiated = false,
  }) {
    if (userInitiated) _transcriptViewportClaimedByUser = false;
    final generation = _bottomFollow.begin();
    _scheduledBottomGeneration = generation;
    if (_bottomScrollScheduled) {
      _scheduledBottomAnimated = _scheduledBottomAnimated && animated;
      return;
    }
    _bottomScrollScheduled = true;
    _scheduledBottomAnimated = animated;
    scheduleChatPostFrame(() {
      final shouldAnimate = _scheduledBottomAnimated;
      final scheduledGeneration = _scheduledBottomGeneration;
      _bottomScrollScheduled = false;
      _scheduledBottomAnimated = true;
      if (!_bottomFollow.isCurrent(scheduledGeneration)) return;
      if (!_canFollowLoadedBottom()) {
        _autoScrollPolicy.allowViewportPreservation();
        return;
      }
      // Re-measure after this frame's layout before choosing min (fully
      // visible first-contact history) versus max (the normal latest edge).
      // This prevents a stale min correction followed by a max correction.
      _positionShortFirstContactHistoryIfItFits(requireAtLatest: false);
      unawaited(
        _moveToLoadedBottom(animated: shouldAnimate).whenComplete(() {
          _scheduleBottomGeometryFollow(scheduledGeneration);
        }),
      );
    });
  }

  Future<void> _moveToLoadedBottom({required bool animated}) async {
    if (!_canFollowLoadedBottom()) return;
    _autoScrollPolicy.requestReturnToBottom();
    final target = _restingBottomOffset;
    final delta = (target - _scroll.position.pixels).abs();
    if (delta <= 0.5) return;
    if (!animated || delta < 12) {
      _scroll.jumpTo(target);
      return;
    }
    await _scroll.animateTo(
      target,
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
    );
  }

  bool _canFollowLoadedBottom() =>
      mounted &&
      _scroll.hasClients &&
      !_hasTranscriptPointerDown &&
      !_transcriptViewportClaimedByUser &&
      !_vm.anchoredHistory &&
      !_autoScrollPolicy.preservesViewport &&
      _scrollTargetId == null;

  void _scheduleBottomGeometryFollow(
    int generation, {
    int remainingFrames = 12,
  }) {
    _bottomFollow.follow(
      generation: generation,
      remainingFrames: remainingFrames,
      schedulePostFrame: scheduleChatPostFrame,
      canFollow: _canFollowLoadedBottom,
      distanceToLatest: () =>
          (_restingBottomOffset - _scroll.position.pixels).abs(),
      latestExtent: () => _restingBottomOffset,
      correct: () => _scroll.jumpTo(_restingBottomOffset),
      settled: () {
        _autoScrollPolicy.returnToBottom();
        _markReadAtBottomIfNeeded();
        _clearBottomIndicatorsIfNeeded();
        _saveSessionScrollSnapshot();
      },
      abandoned: _autoScrollPolicy.allowViewportPreservation,
    );
  }

  void _cancelBottomFollow() {
    _bottomFollow.cancel();
    _autoScrollPolicy.allowViewportPreservation();
  }

  /// Records where the page-down arrow must return the reader before a jump.
  ///
  /// The reference client's `scrollToMessageId` ends with `returnToMessageId =
  /// fromMessageId` — it ASSIGNS, on every jump. A second jump therefore
  /// replaces the target (and a jump with no source message clears it) instead
  /// of keeping the place the first jump left; and the target is the message
  /// the reader actually tapped, not whatever row happened to sit at the top of
  /// the viewport. Both differences are visible: a stale target took the arrow
  /// back to an older jump's message, and a row anchor landed the reader next
  /// to the tapped message rather than on it.
  void _captureJumpOrigin({int? sourceMessageId}) {
    if (sourceMessageId == null) {
      _forgetJumpOrigin();
      return;
    }
    // `_initialTranscriptReady` is deliberately NOT required: the reader can
    // tap a reply marker while the opening position is still settling, and
    // dropping the origin there is invisible until they press the arrow — by
    // which time the jump has already landed and the target is gone. Only the
    // measurement needs a laid-out row, and `_transcriptRowTop` already
    // answers null when there is none (the return then centres the row).
    if (!mounted || !_scroll.hasClients) {
      return;
    }
    final entryKey = _transcriptEntryKeyFor(sourceMessageId);
    _jumpOrigin = _ChatJumpOrigin(
      messageId: sourceMessageId,
      entryKey: entryKey,
      viewportOffset: _transcriptRowTop(entryKey),
      atBottom: _isAtNewestEdge(),
    );
  }

  /// The transcript entry that holds [messageId], keyed by its last message id
  /// — the key the mounted-entry and visibility maps use. An album's reply
  /// marker carries the album's FIRST message id (its interaction owner),
  /// while the entry is keyed by its last one; looking the raw id up in those
  /// maps found nothing, so the return fell through to the newest message.
  int _transcriptEntryKeyFor(int messageId) {
    final entries = _transcriptCache;
    if (entries != null) {
      for (final entry in entries) {
        if (entry.messages.any((message) => message.id == messageId)) {
          return entry.last.id;
        }
      }
    }
    return messageId;
  }

  /// The row's top in viewport-local pixels, when the row is mounted. Null
  /// means "let the jump centre it" — the row can be the very one a page load
  /// is about to replace.
  double? _transcriptRowTop(int messageId) {
    final itemRenderObject = _mountedTranscriptEntries[messageId];
    final viewportRenderObject = _transcriptViewportKey.currentContext
        ?.findRenderObject();
    if (itemRenderObject == null ||
        !itemRenderObject.attached ||
        viewportRenderObject is! RenderBox ||
        !viewportRenderObject.attached) {
      return null;
    }
    return itemRenderObject
        .localToGlobal(Offset.zero, ancestor: viewportRenderObject)
        .dy;
  }

  /// The reference client refreshes the page-down button the moment a jump lands
  /// (`canShowPagedownButton = true; updatePagedownButtonVisibility(true)` in
  /// `scrollToMessageId`), so the arrow is on screen while the reader is away
  /// from the newest edge — not only after their next scroll tick.
  ///
  /// `landed`: the caller is a jump reporting its own landing. The button is
  /// then shown unconditionally; the `distanceToLatest` gate belongs to the
  /// scroll path only, where it keeps a one-row wobble from flashing the
  /// arrow. Requiring it after a jump hid the arrow for a landing next to the
  /// tail, and the `!show` branch below then dropped the return target that
  /// jump had just recorded — the reader scrolled, the arrow appeared, and the
  /// tap fell through to the newest message.
  ///
  /// The target itself is never cleared here: it is tied to
  /// `updatePagedownButtonVisibility`, which only zeroes it when the button is
  /// hidden for good reasons (a menu, a selection), and `_clearBottomIndicators`
  /// already handles reaching the newest edge.
  void _refreshJumpDownVisibility({bool landed = false}) {
    if (!mounted || !_scroll.hasClients) return;
    _resumeLatestHistoryAtEdge();
    // A jump ALWAYS leaves the arrow up (`canShowPagedownButton = true` inside
    // `scrollToMessageId`, then `updatePagedownButtonVisibility`). The edge
    // test must not veto it: a landing one row above the tail can still report
    // "at the newest edge" through the sliver's clamped extent, and the
    // `!show` branch below then dropped the return target the jump had just
    // recorded — exactly why the FIRST reply jump after opening a chat could
    // not get back, while later ones could.
    final show =
        landed ||
        (!_isAtNewestEdge() &&
            (_vm.anchoredHistory || distanceToLatest(_scroll.position) > 120));
    if (show == _showJumpDown) return;
    _updateTranscriptOverlay(() => _showJumpDown = show);
    _syncBotTopicFlight();
  }

  /// The return target lives as long as the arrow is up: only
  /// `updatePagedownButtonVisibility` clears it, and a scroll never does. This
  /// used to forget the origin as soon as a drag travelled past a threshold,
  /// measured from a baseline captured on the first user-scroll notification —
  /// which a programmatic jump also dispatches. The jump therefore discarded
  /// the very target it had just recorded, one frame after landing, and the
  /// arrow fell through to the newest message.
  void _forgetJumpOrigin() {
    _jumpOrigin = null;
  }

  void _onReturnToLatestTapped() {
    // The reference client's `onPageDownClicked`: the recorded return target wins over
    // the newest message, but only while the arrow that offered it is on
    // screen.
    final target = chatPageDownTarget(
      buttonVisible: _showJumpDown,
      hasReturnTarget: _jumpOrigin != null,
    );
    final origin = _jumpOrigin;
    if (target == ChatPageDownTarget.returnTarget && origin != null) {
      // A tap always consumes the origin, even when its row can no longer be
      // reached: a stale origin must never outlive the tap that asked for it.
      _jumpOrigin = null;
      unawaited(_returnToJumpOrigin(origin));
      return;
    }
    _requestReturnToLatest(userInitiated: true);
  }

  void _onRevealLatestRequested() {
    if (!mounted) return;
    if (!_scroll.hasClients) {
      // The pane is still laying out (a fresh selection being built), so there
      // is no viewport to move yet. Re-ask once the frame is done instead of
      // leaving a pending intent that would fire on some later scroll.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _requestReturnToLatest(userInitiated: true);
      });
      return;
    }
    _requestReturnToLatest(userInitiated: true);
  }

  void _onReturnToLatestCoordinatorChanged() {
    if (!mounted) return;
    final failure = _returnToLatestCoordinator.takeFailure();
    if (failure != null) {
      _autoScrollPolicy.allowViewportPreservation();
      if (failure.userInitiated) {
        showToast(context, AppStringKeys.topicPostContentActionFailed);
      }
    }
    _updateTranscriptOverlay(() {});
  }

  void _drainReturnToLatestIntent() {
    if (!mounted || !_scroll.hasClients) return;
    final intent = _returnToLatestCoordinator.takeReady(
      pointerDown: _hasTranscriptPointerDown,
    );
    if (intent == null) return;
    _cancelSessionScrollAnchorMaintenance();
    _stopActiveTranscriptScroll();
    _autoScrollPolicy.requestReturnToBottom();
    _setScrollTarget(null);
    if (intent.userInitiated || _liveNewMessageCount > 0) {
      _updateState(() {
        _unreadProgress.clearLiveMessages();
        _bannerDismissed = _vm.unreadCount <= 0;
      });
    }
    _transcriptViewportClaimedByUser = false;
    _scheduleScrollToBottom();
    _markReadAtBottomIfNeeded();
    final highlightId = _pendingReturnHighlightId;
    _pendingReturnHighlightId = null;
    if (highlightId != null) _flashLinkedMessageHighlight(highlightId);
  }

  Future<void> _returnToJumpOrigin(_ChatJumpOrigin origin) async {
    // The return is the reader's own navigation, so it claims the viewport like
    // every other jump: a re-pivot reports `pixels == max == 0` for a frame,
    // and the bottom-follow would read that as "at the newest edge" and cancel
    // the return before it lands.
    _claimTranscriptViewport();
    // The reader left from the newest edge: the return is a return to the
    // bottom, not a restore of the row's old offset. Hand the window back to
    // the live tail directly — restoring the row first and then re-anchoring
    // was two motions (a visible flicker), and the re-anchor dropped the
    // landing mark.
    if (origin.atBottom) {
      _returnToLatestEdgeFromJump(origin.messageId);
      return;
    }
    final originKey = origin.entryKey;
    await _restoreJumpOrigin(origin, originKey);
    if (!mounted) return;
    // Judge the landing by what is on screen, not by which navigation guard
    // survived: a page load or a composer re-layout can retire the target while
    // the row ends up exactly where it was asked to go.
    if (!_isMessageRowVisible(originKey)) {
      _requestReturnToLatest(userInitiated: true);
      return;
    }
    // Returning to the newest message is returning to the latest edge. The
    // restore re-pivots the window onto the origin row; when that row is the
    // newest one, the newer arm is empty and its maxScrollExtent sits ABOVE the
    // resting bottom, leaving a gap the reader can still drag down into. Hand
    // the window back to the live tail so the bottom is flush and the arrow
    // retires, exactly like a plain return to the newest message.
    final originIsNewest =
        _vm.historyReachesLatest &&
        !_vm.messages.any((message) => message.id > originKey);
    if (originIsNewest) {
      _returnToLatestEdgeFromJump(origin.messageId);
      return;
    }
    // The reference client returns with `select = true`: the row the reader came from is
    // marked on arrival, so a return never leaves them guessing which message
    // the arrow picked.
    _flashLinkedMessageHighlight(origin.messageId);
    _refreshJumpDownVisibility(landed: true);
  }

  /// Drops the pivot and hands the window back to the live tail, marking
  /// [messageId] once the latest page has loaded and the tail is on screen.
  void _returnToLatestEdgeFromJump(int messageId) {
    _resetTranscriptPivot();
    _transcriptCache = null;
    _transcriptCacheMessages = null;
    _pendingReturnHighlightId = messageId;
    _requestReturnToLatest(userInitiated: true);
  }

  Future<bool> _restoreJumpOrigin(_ChatJumpOrigin origin, int originKey) async {
    if (!mounted || !_scroll.hasClients) return false;
    // The jump that recorded this origin may have replaced the whole loaded
    // window (moving from a reply near the newest message to a quote far
    // behind it drops the source row from memory). Bailing out here sent the
    // arrow to the newest message instead of back to the row that carried the
    // marker; `_scrollToMessageAndReport` already knows how to load around a
    // message that is no longer in the window, so the return takes that path.
    _cancelSessionScrollAnchorMaintenance();
    _maintainRestoredBottom = false;
    _restoredPositionGuard.cancel();
    _cancelBottomFollow();
    _stopActiveTranscriptScroll();
    // A re-pivot makes raw pixels meaningless, so approach the origin with the
    // alignment fraction it had and then correct by measurement.
    final viewport = _transcriptViewportKey.currentContext?.findRenderObject();
    final viewportHeight = viewport is RenderBox && viewport.attached
        ? viewport.size.height
        : null;
    final offset = origin.viewportOffset;
    final alignment =
        offset == null || viewportHeight == null || viewportHeight <= 0
        ? null
        : (offset / viewportHeight).clamp(0.0, 1.0);
    // A short jump inside one window can leave the source row exactly where
    // the reader left it. Forcing an alignment and then correcting it was
    // motion for nothing.
    if (offset != null) {
      final alreadyThere = _messageViewportOffsetDelta(originKey, offset);
      if (alreadyThere != null && alreadyThere.abs() <= 2) {
        _saveSessionScrollSnapshot();
        return true;
      }
    }
    await _scrollToMessageAndReport(
      origin.messageId,
      alignment: alignment,
      forceAlignment: alignment != null,
    );
    if (!mounted) return false;
    if (offset != null) {
      // The requested top is the reader's own frame, so put the row back there
      // rather than wherever the alignment fraction landed it. The correction
      // is a measurement snap, not a second animation: a row can still grow
      // after the landing (sender, media, preview hydration), and an animated
      // correction chased that growth instead of pinning the frame.
      _restoreMessageViewportOffset(originKey, offset);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return false;
      _restoreMessageViewportOffset(originKey, offset);
    }
    _saveSessionScrollSnapshot();
    return _isMessageRowVisible(originKey);
  }

  /// How far the row sits from the viewport offset the reader left it at, or
  /// null when either the row or the viewport is not laid out.
  double? _messageViewportOffsetDelta(int messageId, double desiredOffset) {
    if (!_scroll.hasClients) return null;
    final viewportRenderObject = _transcriptViewportKey.currentContext
        ?.findRenderObject();
    final itemRenderObject = _entryVisibilityKeys[messageId]?.currentContext
        ?.findRenderObject();
    if (viewportRenderObject is! RenderBox ||
        !viewportRenderObject.attached ||
        itemRenderObject is! RenderBox ||
        !itemRenderObject.attached) {
      return null;
    }
    final viewportTop = viewportRenderObject.localToGlobal(Offset.zero).dy;
    final itemTop = itemRenderObject.localToGlobal(Offset.zero).dy;
    final position = _scroll.position;
    final target = correctedChatSessionScrollOffset(
      currentPixels: position.pixels,
      currentAnchorViewportOffset: itemTop - viewportTop,
      savedAnchorViewportOffset: desiredOffset,
      minScrollExtent: position.minScrollExtent,
      maxScrollExtent: position.maxScrollExtent,
    );
    return target - position.pixels;
  }

  /// Whether the row is mounted and at least half of it lies inside the
  /// viewport — the only honest test that a jump actually landed.
  bool _isMessageRowVisible(int messageId) {
    final row = _mountedTranscriptEntries[messageId];
    final viewport = _transcriptViewportKey.currentContext?.findRenderObject();
    if (row == null ||
        !row.attached ||
        viewport is! RenderBox ||
        !viewport.attached) {
      return false;
    }
    final top = row.localToGlobal(Offset.zero, ancestor: viewport).dy;
    final bottom = top + row.size.height;
    final visible = math.min(bottom, viewport.size.height) - math.max(top, 0.0);
    // A row taller than the viewport can never show half of itself; judge it
    // against the viewport instead, or a long message's return fell through
    // to the newest message.
    final half = math.min(row.size.height, viewport.size.height) * 0.5;
    return visible > 0 && visible >= half;
  }

  void _requestReturnToLatest({bool userInitiated = false}) {
    if (!userInitiated && _hasTranscriptPointerDown) return;
    if (userInitiated) {
      // Returning to the newest message abandons the jump origin by design.
      _forgetJumpOrigin();
      _transcriptViewportClaimedByUser = false;
      _cancelSessionReopenNavigation(userClaimedViewport: true);
      _restoredPositionGuard.cancel();
      _cancelSessionScrollAnchorMaintenance();
      _cancelBottomFollow();
      _stopActiveTranscriptScroll();
      _autoScrollPolicy.requestReturnToBottom();
    }
    _returnToLatestCoordinator.request(
      userInitiated
          ? ChatReturnToLatestSource.user
          : ChatReturnToLatestSource.automatic,
    );
  }

  Future<void> _continueHistoryIfNearLatest() async {
    if (!shouldContinueAnchoredHistory(
      anchoredHistory: _vm.anchoredHistory || !_vm.historyReachesLatest,
      restoredPositionProtected: _restoredPositionGuard.blocksAutomaticReturn,
      pointerDown: _hasTranscriptPointerDown,
      hasScrollTarget: _scrollTargetId != null,
      hasScrollClients: _scroll.hasClients,
      isNearLatestEdge:
          _scroll.hasClients && isNearLatest(_scroll.position, threshold: 36),
    )) {
      return;
    }
    if (!_vm.historyReachesLatest) {
      await _vm.loadNewer();
      return;
    }
    _vm.resumeLatestHistoryIfLoaded();
    _onScroll();
  }

  void _markReadAtBottomIfNeeded() {
    if (!shouldAllowAutomaticChatRead(
          sessionReopenPending: _sessionReopenPending,
          restoredPositionProtected:
              _restoredPositionGuard.blocksAutomaticReturn,
          preservesViewport: _autoScrollPolicy.preservesViewport,
          historyReachesLatest: _vm.historyReachesLatest,
        ) ||
        !_vm.initialLoaded ||
        _vm.messages.isEmpty ||
        _vm.anchoredHistory) {
      return;
    }
    unawaited(_vm.markLoadedMessagesRead());
  }

  void _onComposerMessageSent() {
    _cancelSessionScrollAnchorMaintenance();
    _maintainRestoredBottom = false;
    _autoScrollPolicy.noteMessageSent();
    _setScrollTarget(null);
    _unreadProgress.clearLiveMessages();
    _bannerDismissed = true;
    if (_vm.anchoredHistory) {
      _requestReturnToLatest(userInitiated: true);
      return;
    }
    _scheduleScrollToBottom(userInitiated: true);
  }

  void _onComposerPanelGeometryChanged() {
    // A jump owns the viewport until it lands: following the panel here used to
    // clear the in-flight target (the composer settles a frame after the jump
    // starts), and the jump was cancelled before its row was aligned.
    if (_scrollTargetId != null) return;
    final wasNearBottom = _isNearBottom(260);
    if (!_autoScrollPolicy.shouldFollowComposerPanelChange(
      wasNearBottom: wasNearBottom,
    )) {
      return;
    }
    _setScrollTarget(null);
    _scheduleScrollToBottom(animated: false);
  }

  void _onComposerInputHeightChanged() {
    if (_scrollTargetId != null ||
        !_autoScrollPolicy.shouldFollowComposerPanelChange(
          wasNearBottom: _isNearBottom(260),
        )) {
      return;
    }
    _scheduleScrollToBottom(animated: false);
  }

  void _onComposerMediaSendTapped() {
    _cancelSessionScrollAnchorMaintenance();
    _maintainRestoredBottom = false;
    _autoScrollPolicy.requestReturnToBottom();
    _setScrollTarget(null);
    if (_vm.anchoredHistory) {
      _requestReturnToLatest(userInitiated: true);
      return;
    }
    _scheduleScrollToBottom(animated: false, userInitiated: true);
  }

  void _playMusicMessage(ChatMessage message) {
    unawaited(
      MusicPlayerController.shared.playChat(
        message,
        widget.chatId,
        title: widget.title,
      ),
    );
  }

  void _sendCommand(String command) {
    if (!_vm.sendCommand(command)) return;
    _onComposerMessageSent();
  }

  void _sendBotStart() {
    if (!_vm.sendBotStart()) return;
    _onComposerMessageSent();
  }

  void _captureEntryUnreadState() {
    _entryUnreadCount = _vm.unreadCount;
    _entryLastReadInboxId = _vm.lastReadInboxId;
    _entryLatestMessageId = resolveCapturedEntryLatestMessageId(
      knownLatestMessageId: _vm.knownLatestMessageId,
      loadedLatestMessageId: _latestServerMessage(_vm.messages)?.id ?? 0,
    );
    _markTranscriptStale();
  }

  bool _isEntryUnreadMessage(int messageId) => isCapturedEntryUnreadMessage(
    messageId: messageId,
    lastReadInboxId: _entryLastReadInboxId,
    latestMessageId: _entryLatestMessageId,
  );

  int? _firstLoadedEntryUnreadMessageId() => firstUnreadMessageIdAfterBoundary(
    incomingMessageIds: _vm.messages
        .where(
          (message) =>
              !message.isOutgoing &&
              !message.isService &&
              _isEntryUnreadMessage(message.id),
        )
        .map((message) => message.id),
    lastReadInboxId: _entryLastReadInboxId,
  );

  Future<void> _jumpToFirstUnread() async {
    // Choosing a different destination drops the recorded jump origin.
    _forgetJumpOrigin();
    _claimTranscriptViewport();
    await _jumpToFirstUnreadImpl();
  }

  Future<bool> _jumpToFirstUnreadForSession(int generation) =>
      _jumpToFirstUnreadImpl(sessionReopenGeneration: generation);

  Future<bool> _jumpToFirstUnreadImpl({int? sessionReopenGeneration}) async {
    final gestureGeneration = _transcriptGestureGeneration;

    bool isCancelled() =>
        _transcriptGestureGeneration != gestureGeneration ||
        (sessionReopenGeneration != null &&
            !_sessionReopenNavigationGuard.isCurrent(sessionReopenGeneration));

    if (isCancelled()) return false;
    var targetMessageId = _entryFirstUnreadMessageId;
    final entryBoundaryId = _entryLastReadInboxId;
    _cancelSessionScrollAnchorMaintenance();
    _cancelBottomFollow();
    _autoScrollPolicy.noteUserScroll(
      towardOlderMessages: true,
      isAtBottom: false,
    );
    _updateState(() {
      _unreadProgress.clearLiveMessages();
      _showEntryUnreadBanner = false;
      _bannerDismissed = true;
    });

    if (targetMessageId == null && entryBoundaryId > 0) {
      _updateState(() => _setScrollTarget(entryBoundaryId));
      await _vm.loadAroundMessage(
        entryBoundaryId,
        scrollToTarget: false,
        isCancelled: isCancelled,
      );
      if (!mounted || isCancelled()) return false;
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || isCancelled()) return false;
      targetMessageId = _firstLoadedEntryUnreadMessageId();
      if (targetMessageId == null &&
          _vm.messages.any((message) => message.id == entryBoundaryId)) {
        targetMessageId = entryBoundaryId;
      }
    }

    // With a zero boundary (for example, a never-opened channel), TDLib has no
    // concrete message to page around. Moving to the oldest loaded unread
    // message still gives the control a useful, deterministic upward action.
    targetMessageId ??= _firstLoadedEntryUnreadMessageId();
    if (targetMessageId == null) {
      if (_scrollTargetId != null) _updateState(() => _setScrollTarget(null));
      return false;
    }
    _entryFirstUnreadMessageId = targetMessageId;
    _markTranscriptStale();
    final didReachTarget = await _scrollToMessageAndReport(
      targetMessageId,
      alignment: _ChatViewState._initialUnreadAlignment,
      forceAlignment: true,
      alignUnreadDivider: _isEntryUnreadMessage(targetMessageId),
      isCancelled: isCancelled,
    );
    return didReachTarget && !isCancelled();
  }

  void _scheduleSendFailureDialog(ChatSendFailure failure) {
    _sendFailureDialogVisible = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        _sendFailureDialogVisible = false;
        return;
      }
      unawaited(_showSendFailureDialog(failure));
    });
  }

  Future<void> _showSendFailureDialog(ChatSendFailure failure) async {
    final message = switch (failure.kind) {
      ChatSendFailureKind.paidMessageRequired
          when failure.paidMessageStarCount > 0 =>
        AppStrings.t(AppStringKeys.chatSendFailedPaidCount, {
          'value1': failure.paidMessageStarCount,
        }),
      ChatSendFailureKind.paidMessageRequired => AppStrings.t(
        AppStringKeys.chatSendFailedPaid,
      ),
      ChatSendFailureKind.insufficientStars => AppStrings.t(
        AppStringKeys.chatSendFailedInsufficientStars,
      ),
      ChatSendFailureKind.premiumRequired => AppStrings.t(
        AppStringKeys.chatSendFailedPremium,
      ),
      ChatSendFailureKind.mutualContactRequired => AppStrings.t(
        AppStringKeys.chatSendFailedMutualContact,
      ),
      ChatSendFailureKind.privacyRestricted => AppStrings.t(
        AppStringKeys.chatSendFailedPrivacy,
      ),
      ChatSendFailureKind.blocked => AppStrings.t(
        AppStringKeys.chatSendFailedBlocked,
      ),
      ChatSendFailureKind.chatPermissionDenied => AppStrings.t(
        AppStringKeys.chatSendFailedPermission,
      ),
      ChatSendFailureKind.recipientUnavailable => AppStrings.t(
        AppStringKeys.chatSendFailedUnavailable,
      ),
      ChatSendFailureKind.rateLimited => AppStrings.t(
        AppStringKeys.chatSendFailedRateLimited,
      ),
      ChatSendFailureKind.generic => AppStrings.t(
        AppStringKeys.chatSendFailedGeneric,
        {'value1': failure.technicalMessage},
      ),
    };
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: AppStrings.t(AppStringKeys.confirmOk),
      barrierColor: Colors.black.withValues(alpha: 0.52),
      transitionDuration: AppMotion.duration(context, AppMotion.responsive),
      transitionBuilder: AppMotion.dialogTransition,
      pageBuilder: (dialogContext, _, _) => AppDialogSurface(
        title: AppStrings.t(AppStringKeys.chatSendFailedTitle),
        content: Text(
          message,
          textAlign: TextAlign.center,
          style: AppTextStyle.body(
            dialogContext.colors.textSecondary,
          ).copyWith(height: 1.4),
        ),
        actions: [
          AppDialogAction(
            label: AppStrings.t(AppStringKeys.confirmOk),
            primary: true,
            onTap: () => Navigator.of(dialogContext).pop(),
          ),
        ],
      ),
    );
    if (!mounted) return;
    _sendFailureDialogVisible = false;
    final nextFailure = _vm.consumeSendFailure();
    if (nextFailure != null) _scheduleSendFailureDialog(nextFailure);
  }

  void _resolveRestoredSessionEntry() {
    if (_sessionReopenDispositionResolved ||
        _sessionReopenResolutionInFlight ||
        !_vm.chatReadStateLoaded) {
      return;
    }
    final snapshot = _sessionScrollSnapshot;
    if (snapshot == null) {
      _sessionReopenDispositionResolved = true;
      return;
    }
    _sessionReopenResolutionInFlight = true;
    final generation = _sessionReopenNavigationGuard.begin();
    final readStateRevision = _vm.chatReadStateRevision;
    unawaited(
      _resolveRestoredSessionEntryAsync(
        snapshot: snapshot,
        generation: generation,
        readStateRevision: readStateRevision,
      ),
    );
  }

  Future<void> _resolveRestoredSessionEntryAsync({
    required _ChatScrollSnapshot snapshot,
    required int generation,
    required int readStateRevision,
  }) async {
    // TDLib can deliver updateNewMessage and the paired unread-count update as
    // separate events. Let the current event batch settle, then retry whenever
    // either boundary changes during the read-only confirmation probe.
    await Future<void>.delayed(Duration.zero);
    if (!mounted || !_sessionReopenNavigationGuard.isCurrent(generation)) {
      return;
    }
    if (_vm.chatReadStateRevision != readStateRevision) {
      _sessionReopenResolutionInFlight = false;
      _resolveRestoredSessionEntry();
      return;
    }
    final confirmedUnreadMessageId = await _vm
        .confirmedNewIncomingUnreadSinceSession(
          savedKnownLatestMessageId: snapshot.knownLatestMessageId,
          expectedReadStateRevision: readStateRevision,
        );
    if (!mounted || !_sessionReopenNavigationGuard.isCurrent(generation)) {
      return;
    }
    if (_vm.chatReadStateRevision != readStateRevision) {
      _sessionReopenResolutionInFlight = false;
      _resolveRestoredSessionEntry();
      return;
    }

    _sessionReopenResolutionInFlight = false;
    _sessionReopenDispositionResolved = true;
    final prioritizeUnread = shouldPrioritizeUnreadOnChatReopen(
      currentUnreadCount: _vm.unreadCount,
      currentLastReadInboxId: _vm.lastReadInboxId,
      savedAnchorMessageId: snapshot.anchorMessageId,
      hasConfirmedNewUnread: confirmedUnreadMessageId != null,
    );
    final disposition = resolveChatReopenDisposition(
      hasExplicitTarget: widget.initialMessageId != null,
      hasSavedPosition: true,
      prioritizeUnread: prioritizeUnread,
    );
    if (disposition != ChatReopenDisposition.firstUnread) return;

    _prioritizingSessionUnread = true;
    _maintainRestoredBottom = false;
    _restoredPositionGuard.cancel();
    _cancelSessionScrollAnchorMaintenance();
    _cancelBottomFollow();
    _stopActiveTranscriptScroll();
    _resetTranscriptPivot();
    _captureEntryUnreadState();
    _entryFirstUnreadMessageId = _entryLastReadInboxId == 0
        ? confirmedUnreadMessageId
        : _firstLoadedEntryUnreadMessageId();
    var jumped = false;
    try {
      jumped = await _jumpToFirstUnreadForSession(generation);
    } catch (_) {
      jumped = false;
    }
    if (!mounted || !_sessionReopenNavigationGuard.isCurrent(generation)) {
      return;
    }
    _prioritizingSessionUnread = false;
    if (jumped) {
      _preserveSnapshotAfterFailedSessionJump = false;
      _ChatViewState._sessionScrollSnapshots.remove(_sessionKey);
      _saveSessionScrollSnapshot();
    } else {
      _preserveSnapshotAfterFailedSessionJump = true;
    }
  }

  void _onModel() {
    if (!mounted) return;
    _maybeOpenCreatedBotTopic();
    final nextFullViewRevision = _vm.fullViewRevision;
    final requiresFullViewSync = chatViewRequiresFullSync(
      previousRevision: _fullViewRevision,
      nextRevision: nextFullViewRevision,
    );
    if (!chatViewSyncsModelNotification(
      viewTickerEnabled: _viewTickerEnabled,
      exitStatePrepared: _exitStatePrepared,
    )) {
      // A covered transcript still owes the sync once it is visible again; one
      // that is on its way out never does.
      if (!_viewTickerEnabled && requiresFullViewSync) {
        _modelDirtyWhileInactive = true;
      }
      return;
    }
    if (!requiresFullViewSync) return;
    _fullViewRevision = nextFullViewRevision;
    _syncProtectedContentSelectionState();
    _reportChatKindIfReady();
    _modelDirtyWhileInactive = false;
    _scheduleHandoffRefresh();
    if (!_sendFailureDialogVisible) {
      final failure = _vm.consumeSendFailure();
      if (failure != null) _scheduleSendFailureDialog(failure);
    }
    _resolveRestoredSessionEntry();
    final olderLoadFinished = _wasLoadingOlder && !_vm.isLoadingOlder;
    _wasLoadingOlder = _vm.isLoadingOlder;
    final oldest = _oldestServerMessage(_vm.messages);
    final previousOldestId = _lastOldestMessageId;
    final prependedOlder =
        oldest != null &&
        previousOldestId != null &&
        oldest.id < previousOldestId;
    // _isTranscriptShort walks every cached entry; nothing below moves the
    // scroll position or the pivot, so one measurement serves all three tests.
    final latestArmIsShort = _isTranscriptShort();
    final hasPendingMessageTarget =
        _scrollTargetId != null ||
        widget.initialMessageId != null ||
        (_didInitialScroll && !_initialTranscriptReady);
    final hydratedShortTranscript = shouldRebaseForHydratedOlderPage(
      prependedOlder: prependedOlder,
      latestArmWasShort: latestArmIsShort,
      historyFillInFlight: _isFillingShortTranscript || _loadingOlderFromScroll,
      revealRequested: _revealLoadedOlderPage,
      hasPendingMessageTarget: hasPendingMessageTarget,
    );
    final followingLatest = transcriptFollowsLatestEdge(
      preservesViewport: _autoScrollPolicy.preservesViewport,
      maintainsSessionAnchor: _maintainSessionScrollAnchor,
      viewportClaimedByUser: _transcriptViewportClaimedByUser,
      hasPendingMessageTarget: hasPendingMessageTarget,
    );
    final hasMessageOlderThanPivot =
        _transcriptPivot != null &&
        _vm.messages.any(
          (message) =>
              _transcriptOrderId(message) < _transcriptPivot!.cutoffMessageId,
        );
    final expandedInitialWindow = shouldRebaseForExpandedInitialWindow(
      transcriptChanged: !identical(_transcriptCacheMessages, _vm.messages),
      latestArmIsShort: latestArmIsShort,
      hasMessageOlderThanPivot: hasMessageOlderThanPivot,
      followingLatest: followingLatest,
      viewportClaimedByUser: _transcriptViewportClaimedByUser,
    );
    final parkedShortArm = shouldRebaseParkedShortTranscriptPivot(
      pivotCutoffMessageId: _transcriptPivot?.cutoffMessageId,
      latestArmIsShort: latestArmIsShort,
      hasMessageOlderThanPivot: hasMessageOlderThanPivot,
      followingLatest: followingLatest,
      viewportClaimedByUser: _transcriptViewportClaimedByUser,
    );
    final wasPinnedToLoadedBottom =
        _initialTranscriptReady &&
        !_hasTranscriptPointerDown &&
        !_isUserScrolling &&
        !_transcriptViewportClaimedByUser &&
        !_autoScrollPolicy.preservesViewport &&
        _scrollTargetId == null &&
        _isAtLoadedBottom(2);
    final historyWindowInvalidated =
        _historyWindowInvalidationRevision !=
        _vm.historyWindowInvalidationRevision;
    _historyWindowInvalidationRevision = _vm.historyWindowInvalidationRevision;
    if (_historyWindowRevision != _vm.historyWindowRevision) {
      _historyWindowRevision = _vm.historyWindowRevision;
      final preservesSavedCoordinate =
          shouldPreserveChatSessionAnchorAcrossWindowChange(
            anchorMaintenanceActive: _maintainSessionScrollAnchor,
            hasSavedPivot: _sessionScrollSnapshot?.pivotMessageId != null,
            historyWindowInvalidated: historyWindowInvalidated,
          );
      // A jump in flight owns the viewport: it stages the target itself once
      // the window lands. Resetting the pivot here as well flashed the whole
      // transcript and stopped the driven scroll mid-jump.
      if (!preservesSavedCoordinate && _scrollTargetId == null) {
        _cancelSessionScrollAnchorMaintenance();
        _cancelBottomFollow();
        _stopActiveTranscriptScroll();
        _resetTranscriptPivot();
      }
      if (historyWindowInvalidated) {
        _maintainRestoredBottom = false;
        _olderHistoryExhaustedHint = true;
        _transcriptViewportClaimedByUser = false;
        _showingFullyVisibleFirstContactHistory = false;
        _autoScrollPolicy.returnToBottom();
        _ChatViewState._sessionScrollSnapshots.remove(_sessionKey);
      } else if (!preservesSavedCoordinate) {
        _olderHistoryExhaustedHint = false;
      }
    }
    // The server-message scan only matters for a pending cutoff; as an argument
    // it ran on every notification.
    if (_transcriptPivot?.cutoffMessageId ==
            _ChatViewState._pendingTranscriptOrderId &&
        shouldRebasePendingTranscriptPivot(
          pivot: _transcriptPivot,
          pendingOrderId: _ChatViewState._pendingTranscriptOrderId,
          hasServerMessage: _vm.messages.any(
            (message) => !isPendingChatMessage(message) && message.id > 0,
          ),
        )) {
      _resetTranscriptPivot();
    }
    final shouldResetParkedPivot =
        parkedShortArm ||
        expandedInitialWindow ||
        hydratedShortTranscript ||
        (!_transcriptPivotFrozen &&
            !hasPendingMessageTarget &&
            _vm.initialLoaded &&
            !identical(_transcriptCacheMessages, _vm.messages));
    if (_vm.messages.isEmpty && _transcriptPivot != null) {
      _resetTranscriptPivot();
    }
    if (shouldResetParkedPivot) {
      // Cold local pages may be followed by a larger remote hydration. Until
      // the latest arm fills a viewport (or the user scrolls), let that fuller
      // initial window establish the fixed cutoff. Also unpark a frozen newest
      // pivot that already has older messages sitting in before-center.
      _resetTranscriptPivot();
    }
    final rebasedParkedShortArm = parkedShortArm || expandedInitialWindow;
    final liveIncomingMessageIds = _vm.consumeLiveIncomingMessageIds();
    final liveOutgoingMessageIds = _vm.consumeLiveOutgoingMessageIds();
    final newest = _latestServerMessage(_vm.messages);
    final transcriptBoundaryChanged = chatTranscriptBoundaryChanged(
      previousCount: _lastCount,
      currentCount: _vm.messages.length,
      previousNewestMessageId: _lastNewestMessageId,
      currentNewestMessageId: newest?.id,
      previousOldestMessageId: _lastOldestMessageId,
      currentOldestMessageId: oldest?.id,
      hasBufferedLiveMessages:
          liveIncomingMessageIds.isNotEmpty ||
          liveOutgoingMessageIds.isNotEmpty,
    );
    if (transcriptBoundaryChanged) {
      final wasNearBottom = _isNearBottom(72);
      final previousNewestId = _lastNewestMessageId;
      final appendedNewest =
          newest != null &&
          newest.id != previousNewestId &&
          (newest.isOutgoing ||
              previousNewestId == null ||
              newest.id > previousNewestId);
      final appendedIncomingIds = appendedLiveIncomingMessageIds(
        previousNewestMessageId: previousNewestId,
        liveIncomingMessageIds: liveIncomingMessageIds,
        currentMessageIds: _vm.messages.map((message) => message.id),
      );
      final appendedOutgoingIds = appendedLiveOutgoingMessageIds(
        liveOutgoingMessageIds: liveOutgoingMessageIds,
        currentMessageIds: _vm.messages.map((message) => message.id),
      );
      // Live arrivals get the entrance animation — incoming ones and own
      // sends alike. The initial page and every history page-in stay still:
      // only ids TDLib pushed while this transcript was already on screen are
      // queued. The moment is recorded rather than a bare id, so a row that
      // is rebuilt under a new key while the entrance runs (a pending send
      // settling onto its server id) picks the entrance up where it was.
      if (_initialTranscriptReady) {
        _queueArrivalAnimations([
          ...appendedIncomingIds,
          ...appendedOutgoingIds,
        ]);
      }
      if (prependedOlder && _revealLoadedOlderPage) {
        _revealLoadedOlderPage = false;
        if (_transcriptGestureGeneration ==
            _loadedOlderRevealGestureGeneration) {
          _loadedOlderRevealPending = true;
          _scheduleLoadedOlderReveal();
        }
      }
      _lastCount = _vm.messages.length;
      _lastNewestMessageId = newest?.id ?? _lastNewestMessageId;
      _lastOldestMessageId = oldest?.id ?? _lastOldestMessageId;
      final shouldAutoScroll =
          _initialTranscriptReady &&
          _scrollTargetId == null &&
          !_vm.anchoredHistory &&
          appendedNewest &&
          !_hasTranscriptPointerDown &&
          !_transcriptViewportClaimedByUser &&
          !_isUserScrolling &&
          _autoScrollPolicy.shouldFollowAppendedMessage(
            wasNearBottom: wasNearBottom,
          );
      if (shouldAutoScroll) {
        _unreadProgress.clearLiveMessages();
        // Both directions slide the follow in: jumping one whole row height in
        // a single frame read as the transcript flickering when a message
        // arrived while the reader was at the bottom.
        _scheduleScrollToBottom();
      } else if (_didInitialScroll &&
          appendedNewest &&
          appendedIncomingIds.isNotEmpty &&
          (_hasTranscriptPointerDown ||
              _isUserScrolling ||
              _autoScrollPolicy.preservesViewport ||
              !wasNearBottom ||
              !_isAtLoadedBottom(1))) {
        _unreadProgress.addLiveMessages(appendedIncomingIds);
        _bannerDismissed = false;
        _bannerTimer?.cancel();
        _bannerTimer = null;
      }
    }
    if (olderLoadFinished && _revealLoadedOlderPage) {
      _revealLoadedOlderPage = false;
    }
    final target = _vm.consumePendingScrollToId();
    if (target != null) {
      _setScrollTarget(target, forceNavigation: true);
      final navigationGeneration = _scrollTargetGeneration;
      if (_initialTranscriptReady) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted ||
              !_isCurrentScrollTarget(target, navigationGeneration)) {
            return;
          }
          unawaited(
            _ensureMessageVisible(
              target,
              navigationGeneration: navigationGeneration,
            ),
          );
        });
      }
    }
    // Telegram-style entry: once the initial history (incl. the unread
    // boundary) is loaded, jump to the first unread message — or stay at the
    // bottom when caught up. Runs exactly once per chat open.
    if (!_didInitialScroll && _vm.initialLoaded) {
      _captureEntryUnreadState();
      final firstEntryUnreadMessageId = _firstLoadedEntryUnreadMessageId();
      final loadedIncomingUnreadCount = _vm.messages
          .where(
            (message) =>
                !message.isOutgoing &&
                !message.isService &&
                _isEntryUnreadMessage(message.id),
          )
          .length;
      final entryBoundaryIsLoaded =
          _entryLastReadInboxId > 0 &&
          _vm.messages.isNotEmpty &&
          _vm.messages.first.id <= _entryLastReadInboxId;
      final entireUnreadRangeIsLoaded =
          _entryUnreadCount > 0 &&
          loadedIncomingUnreadCount >= _entryUnreadCount;
      _entryFirstUnreadMessageId =
          entryBoundaryIsLoaded || entireUnreadRangeIsLoaded
          ? firstEntryUnreadMessageId
          : null;
      _showEntryUnreadBanner = _openAtLatest && _entryUnreadCount > 0;
      _didInitialScroll = true;
      if (_vm.messages.isEmpty) {
        _initialTranscriptReady = true;
        // A restored session whose every cached message is now filtered has
        // no anchor row left to hold; keeping the anchor lock would stop the
        // short-transcript fill from paging back to visible history.
        _cancelSessionScrollAnchorMaintenance();
        if (_vm.canLoadOlder) _scheduleShortTranscriptFill();
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          unawaited(_completeInitialScroll());
        });
      }
    } else if (_vm.initialLoaded &&
        (_vm.messages.isNotEmpty || _vm.canLoadOlder)) {
      _scheduleShortTranscriptFill();
    }
    // The new-messages pill stays until the reader reaches the bottom or taps
    // it. It used to auto-hide after six seconds, which read as the count
    // suddenly vanishing into the plain scroll-to-bottom arrow while the
    // unread messages were still above; the reference client keeps it up.
    if ((wasPinnedToLoadedBottom || rebasedParkedShortArm) &&
        !_transcriptViewportClaimedByUser &&
        !_bottomScrollScheduled) {
      _scheduleScrollToBottom(animated: false);
    }
    _scheduleChatLanguageDetection();
    _scheduleAutomaticTranslations();
    final transcriptRevision = _vm.transcriptRevision;
    if (transcriptRevision == _transcriptRevision) {
      _updateShell();
    } else if (transcriptRevision == _transcriptRevision + 1 &&
        _vm.transcriptChangeWasAppend) {
      _updateAppendedTranscript();
    } else {
      _updateState(() {});
    }
    _transcriptRevision = transcriptRevision;
    _cacheCurrentTranscript();
    _scheduleSessionScrollAnchorMaintenance();
    _scheduleRestoredBottomCorrection();
    _scheduleParkedShortTranscriptRepair();
  }

  /// Queues live arrivals for the rebuild and records the frame-clock moment
  /// of that first frame, so a row rebuilt under a new key later on (a pending
  /// send settling onto its server id) can pick the entrance up at the share
  /// already played instead of restarting or cutting. The bare ids are
  /// forgotten a frame after the rebuild, exactly as before; the moments age
  /// out after the entrance window.
  void _queueArrivalAnimations(Iterable<int> ids) {
    final queued = ids.toList(growable: false);
    if (queued.isEmpty) return;
    _arrivalAnimationIds.addAll(queued);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final startedAt = SchedulerBinding.instance.currentFrameTimeStamp;
      _arrivalAnimationStartedAt.removeWhere(
        (_, moment) =>
            startedAt - moment > _ChatViewState._arrivalAnimationRetention,
      );
      for (final id in queued) {
        _arrivalAnimationStartedAt.putIfAbsent(id, () => startedAt);
      }
    });
    _scheduleArrivalAnimationDrain();
  }

  /// Forgets the queued ids one frame after the rebuild, so a row that was not
  /// laid out in that first pass can still play its entrance; a row that is
  /// already mounted ignores a stale id anyway.
  void _scheduleArrivalAnimationDrain() {
    if (_arrivalAnimationIds.isEmpty || _arrivalAnimationDrainScheduled) return;
    _arrivalAnimationDrainScheduled = true;
    scheduleChatPostFrame(() {
      scheduleChatPostFrame(() {
        _arrivalAnimationDrainScheduled = false;
        _arrivalAnimationIds.clear();
      });
    });
  }

  void _reportChatKindIfReady() {
    final kind = _vm.chatKind;
    final callback = widget.onChatKindResolved;
    if (kind == null || callback == null || kind == _reportedChatKind) return;
    _reportedChatKind = kind;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _vm.chatKind != kind) return;
      widget.onChatKindResolved?.call(kind);
    });
  }

  bool _isCurrentScrollTarget(int messageId, int navigationGeneration) =>
      _scrollTargetId == messageId &&
      _scrollTargetGeneration == navigationGeneration;

  void _invalidateScrollNavigation() {
    if (_scrollTargetId != null) {
      _setScrollTarget(null);
    } else {
      ++_scrollTargetGeneration;
    }
  }

  void _setScrollTarget(int? messageId, {bool forceNavigation = false}) {
    if (forceNavigation || _scrollTargetId != messageId) {
      if (messageId != null) _search.cancelDateLookup();
      ++_scrollTargetGeneration;
    }
    if (messageId != null) {
      _restoredPositionGuard.cancel();
      _returnToLatestCoordinator.cancel();
      _maintainRestoredBottom = false;
      _cancelSessionScrollAnchorMaintenance();
      _cancelBottomFollow();
      _stopActiveTranscriptScroll();
    }
    if (_scrollTargetId != messageId) _markTranscriptStale();
    _scrollTargetId = messageId;
  }

  /// The message nearest the top of the viewport, i.e. the place a jump leaves.
  ///
  /// Message ids order the transcript, so comparing the target with this row
  /// tells the jump which way the reader is travelling: toward newer messages
  /// (down the transcript) or toward older ones (up it).
  int? _topmostVisibleMessageId() {
    final viewport = _transcriptViewportKey.currentContext?.findRenderObject();
    if (viewport is! RenderBox || !viewport.attached) return null;
    int? best;
    double? bestTop;
    for (final entry in _mountedTranscriptEntries.entries) {
      final render = entry.value;
      if (!render.attached) continue;
      final top = render.localToGlobal(Offset.zero, ancestor: viewport).dy;
      if (top + render.size.height <= 0) continue;
      if (bestTop == null || top < bestTop) {
        bestTop = top;
        best = entry.key;
      }
    }
    return best;
  }

  /// Re-pivots the transcript onto the target row and puts it at the top.
  ///
  /// Offset 0 of the fresh pivot is the row's own leading edge, which is what
  /// guarantees Flutter builds it however far away it was. The directional
  /// pre-position happens afterwards, once the row's extent is measurable.
  bool _stageMessageAtTranscriptCenter(int messageId) {
    if (!_scroll.hasClients) return false;
    ChatMessage? target;
    for (final message in _vm.messages) {
      if (message.id == messageId) {
        target = message;
        break;
      }
    }
    if (target == null) return false;

    final cutoff = _transcriptOrderId(target);
    if (_transcriptPivot?.cutoffMessageId != cutoff ||
        !_transcriptPivotFrozen) {
      _updateState(() {
        _transcriptPivot = TranscriptPivot(cutoff);
        // Async sender, preview, and media hydration must not reset the pivot
        // before the target's final alignment passes have completed.
        _transcriptPivotFrozen = true;
      });
    }
    _scroll.jumpTo(clampScrollOffset(_scroll.position, 0));
    return true;
  }

  /// Moves a freshly staged row to the far side of its landing spot, so the
  /// animated pass sweeps the way the messages order it.
  ///
  /// The transcript is reversed: the row's viewport top is `-pixels`, and
  /// `ensureVisible(alignment: a)` rests it at `a * (viewport - row)`. A larger
  /// alignment therefore sits LOWER on screen, and the row rising during the
  /// pass is the viewport travelling down toward newer messages. Staging above
  /// the target (a larger alignment) makes a return to a newer message sweep
  /// down; staging below it makes a jump to an older one sweep up.
  void _prePositionStagedTarget(
    GlobalKey targetKey,
    double targetAlignment, {
    required bool towardNewer,
  }) {
    if (!_scroll.hasClients) return;
    final render = targetKey.currentContext?.findRenderObject();
    final viewport = _transcriptViewportKey.currentContext?.findRenderObject();
    if (render is! RenderBox ||
        !render.attached ||
        viewport is! RenderBox ||
        !viewport.attached) {
      return;
    }
    final extent = viewport.size.height - render.size.height;
    if (extent <= 0) return;
    final stage = (targetAlignment + (towardNewer ? 0.3 : -0.3)).clamp(
      0.0,
      1.0,
    );
    _scroll.jumpTo(clampScrollOffset(_scroll.position, -stage * extent));
  }

  void _cancelSessionScrollAnchorMaintenance() {
    _maintainSessionScrollAnchor = false;
  }

  void _scheduleRestoredBottomCorrection() {
    if (!_maintainRestoredBottom) return;
    if (_vm.anchoredHistory || _scrollTargetId != null) {
      _maintainRestoredBottom = false;
      return;
    }
    _restoredBottomCorrection.schedule(
      enabled: _maintainRestoredBottom,
      schedulePostFrame: (callback) {
        WidgetsBinding.instance.addPostFrameCallback((_) => callback());
      },
      canCorrect: () =>
          mounted &&
          _maintainRestoredBottom &&
          !_hasTranscriptPointerDown &&
          !_transcriptViewportClaimedByUser &&
          !_vm.anchoredHistory &&
          _scrollTargetId == null &&
          _scroll.hasClients,
      correct: _scrollToBottom,
    );
  }

  void _scheduleSessionScrollAnchorMaintenance() {
    if (!_maintainSessionScrollAnchor ||
        !_initialTranscriptReady ||
        _sessionAnchorMaintenanceScheduled) {
      return;
    }
    final snapshot = _sessionScrollSnapshot;
    if (snapshot == null) return;
    _sessionAnchorMaintenanceScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _sessionAnchorMaintenanceScheduled = false;
      if (!mounted ||
          !_maintainSessionScrollAnchor ||
          !_scroll.hasClients ||
          _transcriptViewportClaimedByUser ||
          _scrollTargetId != null) {
        return;
      }
      if (_hasTranscriptPointerDown) return;
      _restoreSessionScrollAnchor(snapshot);
    });
  }

  int _firstUnreadIndex() => _vm.messages.indexWhere(
    (m) => !m.isOutgoing && !m.isService && _isEntryUnreadMessage(m.id),
  );

  Future<void> _completeInitialScroll() async {
    // Opening (or reopening) the session establishes a fresh reading position;
    // an origin from a previous visit of this state must not survive it — but
    // this runs one post-frame later than `_didInitialScroll`, so the reader
    // can already have tapped a reply marker. Dropping the origin then erased
    // a target recorded AFTER this visit began, and the arrow went to the
    // newest message on that first tap.
    final openingOrigin = _jumpOrigin;
    _forgetJumpOrigin();
    if (_shouldRestoreSessionScroll) {
      await _restoreSessionScrollPosition();
    } else {
      await _positionInitialTranscript();
    }
    if (!mounted) return;
    if (_jumpOrigin == null && openingOrigin != null) {
      // A jump recorded while the opening position was still settling is the
      // newest intent: keep it.
      _jumpOrigin = openingOrigin;
    }
    if (_initialTranscriptPositioningAborted) {
      _updateState(() => _initialTranscriptReady = true);
      return;
    }
    final shortUnreadTail =
        _initialViewportTarget().kind ==
            ChatInitialViewportTargetKind.firstUnread &&
        _vm.historyReachesLatest &&
        _isTranscriptShort();
    if (_repairParkedShortTranscriptPivot()) {
      // Rebuild the rebased slivers before correcting their scroll coordinates.
      // Waiting for a frame alone leaves the old center layout in place.
      _updateState(() {});
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      if (_initialTranscriptPositioningAborted) {
        _updateState(() => _initialTranscriptReady = true);
        return;
      }
      if (_canFollowLoadedBottom() || shortUnreadTail) _scrollToBottom();
      if (shortUnreadTail) {
        // Finish the short unread tail's bottom alignment before revealing it.
        // Rebasing a one-row center otherwise exposes empty space, then the
        // first gesture repairs it with a sudden jump to the newest message.
        for (var pass = 0; pass < 3; pass++) {
          await WidgetsBinding.instance.endOfFrame;
          if (!mounted || _initialTranscriptPositioningAborted) return;
          _scrollToBottom();
        }
      }
    }
    if (!mounted) return;
    _updateState(() => _initialTranscriptReady = true);
    _saveSessionScrollSnapshot();
    _scheduleShortTranscriptFill();
    _settleBotTopicIslandForRestingPosition();
  }

  Future<void> _restoreSessionScrollPosition() async {
    final snapshot = _sessionScrollSnapshot;
    if (snapshot == null ||
        !_scroll.hasClients ||
        _initialTranscriptPositioningAborted) {
      return;
    }
    if (_hasSessionScrollAnchor) {
      final anchorMessageId = snapshot.anchorMessageId!;
      for (var attempt = 0; attempt < 4; attempt++) {
        if (_initialTranscriptPositioningAborted) return;
        if (_restoreSessionScrollAnchor(snapshot)) {
          await WidgetsBinding.instance.endOfFrame;
          if (mounted &&
              _scroll.hasClients &&
              !_initialTranscriptPositioningAborted) {
            _restoreSessionScrollAnchor(snapshot);
          }
          return;
        }
        final estimate = _estimateMessageOffset(anchorMessageId, 0);
        if (estimate != null) _scroll.jumpTo(estimate);
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted ||
            !_scroll.hasClients ||
            _initialTranscriptPositioningAborted) {
          return;
        }
      }
      // A transcript can be evicted before its independently stored scroll
      // anchor. Raw pixels belong to that old centered window, so never apply
      // them to a new window (or one that no longer contains the anchor).
      final hasMatchingCachedWindow = _sessionRenderState != null;
      final anchorStillLoaded = _vm.messages.any(
        (message) => message.id == anchorMessageId,
      );
      if (!hasMatchingCachedWindow || !anchorStillLoaded) {
        await _invalidateSessionSnapshotAndPositionCold();
        return;
      }
    }
    if (_sessionRenderState == null) {
      await _invalidateSessionSnapshotAndPositionCold();
      return;
    }
    if (_initialTranscriptPositioningAborted) return;
    _jumpToSessionScrollSnapshot(snapshot);
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted ||
        !_scroll.hasClients ||
        _initialTranscriptPositioningAborted) {
      return;
    }

    var guard = 0;
    while (mounted &&
        _scroll.hasClients &&
        !_initialTranscriptPositioningAborted &&
        _vm.canLoadOlder &&
        snapshot.pixels + 24 < _scroll.position.minScrollExtent &&
        guard < 6) {
      final loaded = await _vm.loadOlderLocal();
      if (!loaded) break;
      await WidgetsBinding.instance.endOfFrame;
      if (_initialTranscriptPositioningAborted) return;
      guard++;
    }

    if (!mounted ||
        !_scroll.hasClients ||
        _initialTranscriptPositioningAborted) {
      return;
    }
    _jumpToSessionScrollSnapshot(snapshot);
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted ||
        !_scroll.hasClients ||
        _initialTranscriptPositioningAborted) {
      return;
    }
    _jumpToSessionScrollSnapshot(snapshot);
    _saveSessionScrollSnapshot();
  }

  Future<void> _invalidateSessionSnapshotAndPositionCold() async {
    _ChatViewState._sessionScrollSnapshots.remove(_sessionKey);
    _sessionScrollSnapshot = null;
    _cancelSessionReopenNavigation(userClaimedViewport: true);
    _maintainSessionScrollAnchor = false;
    _restoredPositionGuard.cancel();
    if (_openAtLatest) {
      _autoScrollPolicy.returnToBottom();
    } else {
      _autoScrollPolicy.allowViewportPreservation();
    }
    _resetTranscriptPivot();
    await _positionInitialTranscript();
  }

  bool _restoreSessionScrollAnchor(_ChatScrollSnapshot snapshot) {
    final messageId = snapshot.anchorMessageId;
    final desiredOffset = snapshot.anchorViewportOffset;
    if (messageId == null || desiredOffset == null) return false;
    return _restoreMessageViewportOffset(messageId, desiredOffset);
  }

  bool _restoreMessageViewportOffset(int messageId, double desiredOffset) {
    if (!_scroll.hasClients) return false;
    final viewportContext = _transcriptViewportKey.currentContext;
    final itemContext = _entryVisibilityKeys[messageId]?.currentContext;
    final viewportRenderObject = viewportContext?.findRenderObject();
    final itemRenderObject = itemContext?.findRenderObject();
    if (viewportRenderObject is! RenderBox ||
        !viewportRenderObject.attached ||
        itemRenderObject is! RenderBox ||
        !itemRenderObject.attached) {
      return false;
    }
    final viewportTop = viewportRenderObject.localToGlobal(Offset.zero).dy;
    final itemTop = itemRenderObject.localToGlobal(Offset.zero).dy;
    final position = _scroll.position;
    final target = correctedChatSessionScrollOffset(
      currentPixels: position.pixels,
      currentAnchorViewportOffset: itemTop - viewportTop,
      savedAnchorViewportOffset: desiredOffset,
      minScrollExtent: position.minScrollExtent,
      maxScrollExtent: position.maxScrollExtent,
    );
    _scroll.jumpTo(target);
    return true;
  }

  void _jumpToSessionScrollSnapshot(_ChatScrollSnapshot snapshot) {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    final target = clampScrollOffset(pos, snapshot.pixels);
    _scroll.jumpTo(target);
  }

  Future<void> _positionInitialTranscript() async {
    if (!_scroll.hasClients || _initialTranscriptPositioningAborted) return;
    // Build the resolved unread row before aligning it. Height estimates can
    // skip it entirely in channels with long posts and mixed media.
    final decision = _initialViewportTarget();
    final initialTarget = decision.messageId;
    if (initialTarget != null &&
        (decision.kind == ChatInitialViewportTargetKind.message ||
            decision.kind == ChatInitialViewportTargetKind.readBoundary)) {
      _updateState(() => _setScrollTarget(initialTarget));
    }
    if (initialTarget == null ||
        !_stageMessageAtTranscriptCenter(initialTarget)) {
      _jumpToInitialEstimate();
    }
    var corrected = false;
    for (var i = 0; i < 3; i++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted ||
          !_scroll.hasClients ||
          _initialTranscriptPositioningAborted) {
        return;
      }
      corrected = await _correctInitialPosition() || corrected;
      if (_initialTranscriptPositioningAborted) return;
    }
    // Keep one target key through every alignment pass. Clearing it inside
    // the loop leaves later passes pointing at a key that was never built.
    // An automatic read-boundary target that never mounted (for example when
    // filtered or replaced during latest hydration) must also clear here, or
    // the lingering target blocks short-transcript fill until a user drag.
    if (mounted &&
        _scrollTargetId == initialTarget &&
        (corrected ||
            decision.kind == ChatInitialViewportTargetKind.readBoundary)) {
      _updateState(() => _setScrollTarget(null));
    }
  }

  void _jumpToInitialEstimate() {
    if (!_scroll.hasClients || _vm.messages.isEmpty) return;
    final position = _initialPositionEstimate();
    if (position == null) return;
    _scroll.jumpTo(position);
  }

  double? _initialPositionEstimate() {
    if (!_scroll.hasClients || _vm.messages.isEmpty) return null;
    final max = _scroll.position.maxScrollExtent;
    final decision = _initialViewportTarget();
    return switch (decision.kind) {
      ChatInitialViewportTargetKind.message ||
      ChatInitialViewportTargetKind.readBoundary => () {
        final target = decision.messageId!;
        _setScrollTarget(target);
        return _estimateMessageOffset(
          target,
          _ChatViewState._initialTargetAlignment,
        );
      }(),
      ChatInitialViewportTargetKind.firstUnread => _estimateMessageOffset(
        decision.messageId!,
        _ChatViewState._initialUnreadAlignment,
        beforeUnreadDivider: true,
      ),
      ChatInitialViewportTargetKind.loadedBottom => max,
      ChatInitialViewportTargetKind.preserveAnchoredHistory => null,
    };
  }

  Future<bool> _correctInitialPosition() async {
    if (!_scroll.hasClients || _initialTranscriptPositioningAborted) {
      return false;
    }
    final decision = _initialViewportTarget();
    switch (decision.kind) {
      case ChatInitialViewportTargetKind.message:
      case ChatInitialViewportTargetKind.readBoundary:
        final target = decision.messageId!;
        _setScrollTarget(target);
        final corrected = await _ensureKeyVisible(
          _targetKey,
          alignment: _ChatViewState._initialTargetAlignment,
        );
        if (_initialTranscriptPositioningAborted) return false;
        return corrected;
      case ChatInitialViewportTargetKind.firstUnread:
        return _ensureKeyVisible(
          _unreadKey,
          alignment: _ChatViewState._initialUnreadAlignment,
        );
      case ChatInitialViewportTargetKind.loadedBottom:
        _scrollToBottom();
        _markReadAtBottomIfNeeded();
        return true;
      case ChatInitialViewportTargetKind.preserveAnchoredHistory:
        return true;
    }
  }

  Future<bool> _ensureKeyVisible(
    GlobalKey key, {
    required double alignment,
  }) async {
    final ctx = key.currentContext;
    if (ctx == null || !ctx.mounted) return false;
    await Scrollable.ensureVisible(ctx, alignment: alignment);
    return true;
  }

  double? _estimateMessageOffset(
    int messageId,
    double alignment, {
    bool beforeUnreadDivider = false,
  }) {
    final entries = _transcriptEntries(
      context.read<ThemeController>().groupImageMessages,
    );
    if (entries.isEmpty || !_scroll.hasClients) return null;
    _TranscriptEntry? targetEntry;
    for (final entry in entries) {
      if (entry.messages.any((message) => message.id == messageId)) {
        targetEntry = entry;
        break;
      }
    }
    if (targetEntry == null) return null;
    // The visibility retry loop calls this up to six times in a row, so it
    // reuses the partition and key indexes _transcript() already cached rather
    // than repartitioning the whole entry list and rescanning it per attempt.
    // `older` holds beforePivot reversed, which is why it is walked forwards.
    final List<_TranscriptEntry> older;
    final List<_TranscriptEntry> newer;
    final int olderIndex;
    final int newerIndex;
    if (identical(entries, _sliverCacheEntries) &&
        identical(_transcriptPivot, _sliverCachePivot) &&
        _sliverCacheInitialLoaded == _vm.initialLoaded &&
        _sliverCacheLeadingItemCount >= 0) {
      older = _sliverCacheOlderEntries!;
      newer = _sliverCacheNewerEntries!;
      olderIndex = _sliverCacheOlderIndexByKey![targetEntry.key] ?? -1;
      // The newer map is offset by the leading first-contact card, which is not
      // an entry.
      final mapped = olderIndex >= 0
          ? null
          : _sliverCacheNewerIndexByKey![targetEntry.key];
      newerIndex = mapped == null ? -1 : mapped - _sliverCacheLeadingItemCount;
    } else {
      final partition = _partitionTranscript(entries);
      older = partition.beforePivot.reversed.toList(growable: false);
      newer = partition.pivotAndAfter;
      olderIndex = older.indexOf(targetEntry);
      newerIndex = olderIndex >= 0 ? -1 : newer.indexOf(targetEntry);
    }
    final messages = _transcriptCacheMessages ?? _vm.messages;
    final position = _scroll.position;
    final viewport = _scroll.position.viewportDimension;

    if (olderIndex >= 0) {
      var targetTop = 0.0;
      for (var i = 0; i <= olderIndex; i++) {
        targetTop -= _estimatedEntryExtent(older[i]);
      }
      if (!beforeUnreadDivider &&
          _needsUnreadDivider(targetEntry.startIndex, messages: messages)) {
        targetTop += _ChatViewState._estimatedUnreadDividerExtent;
      }
      return clampScrollOffset(position, targetTop - viewport * alignment);
    }

    var targetTop = 0.0;
    for (var i = 0; i < newerIndex; i++) {
      targetTop += _estimatedEntryExtent(newer[i]);
    }
    if (!beforeUnreadDivider &&
        _needsUnreadDivider(targetEntry.startIndex, messages: messages)) {
      targetTop += _ChatViewState._estimatedUnreadDividerExtent;
    }
    return clampScrollOffset(position, targetTop - viewport * alignment);
  }

  double _estimatedEntryExtent(_TranscriptEntry entry) {
    var extent = 0.0;
    final messages = _transcriptCacheMessages ?? _vm.messages;
    if (_needsUnreadDivider(entry.startIndex, messages: messages)) {
      extent += _ChatViewState._estimatedUnreadDividerExtent;
    }
    if (_needsSeparator(entry.startIndex, messages: messages)) {
      extent += _ChatViewState._estimatedSeparatorExtent;
    }
    final first = entry.first;
    if (first.isService) return extent + 38;
    if (entry.isBlockedRun) {
      if (!_expandedBlockedRunIds.contains(entry.last.id)) return extent + 40;
      return extent +
          entry.messages.fold<double>(
            0,
            (sum, message) => sum + _estimatedMessageExtent(message),
          );
    }
    if (entry.isImageGroup) {
      return extent + _estimatedImageGroupExtent(entry);
    }
    if (entry.isDocumentGroup) {
      final hasCaption = entry.messages.any(
        (message) => message.text.trim().isNotEmpty,
      );
      return extent + entry.messages.length * 71 + (hasCaption ? 54 : 0) + 16;
    }
    return extent + _estimatedMessageExtent(first);
  }

  double _estimatedImageGroupExtent(_TranscriptEntry entry) {
    final width = MediaQuery.sizeOf(context).width;
    final maxWidth = _messageMediaMaxWidth(width);
    final layout = buildTelegramMediaAlbumLayout(
      items: [
        for (final message in entry.messages)
          MediaAlbumItem(
            width: message.imageWidth,
            height: message.imageHeight,
          ),
      ],
      maxWidth: maxWidth - 8,
      gap: 4,
      maxSingleHeight: 300,
      minRowHeight: 82,
      maxRowHeight: 230,
    );
    final hasCaption = entry.messages.any((m) => m.text.trim().isNotEmpty);
    return layout.height + (hasCaption ? 38 : 0) + 16;
  }

  double _estimatedMessageExtent(ChatMessage message) {
    if (message.animatedSticker != null || message.videoSticker != null) {
      return 180;
    }
    if (message.image != null || message.video != null) {
      final h = message.imageHeight ?? 180;
      final w = message.imageWidth ?? 180;
      final scaled = w <= 0 ? 180.0 : _messageMediaMaxWidth() * h / w;
      return scaled.clamp(120.0, 310.0) + 16;
    }
    if (message.document != null ||
        message.music != null ||
        message.voice != null ||
        message.location != null ||
        message.isCall) {
      return 78;
    }
    if (message.diceEmoji != null || message.stickerFileId != null) {
      return 94;
    }
    final text = message.text.trim();
    final width = MediaQuery.sizeOf(context).width;
    final charsPerLine = math.max(10, (width * 0.52 / 15).floor());
    final lines = text.isEmpty
        ? 1
        : (text.length / charsPerLine).ceil().clamp(1, 8);
    final sender = _vm.isGroup && !message.isOutgoing ? 18.0 : 0.0;
    final reply = message.replyToMessageId != null ? 42.0 : 0.0;
    final buttons = message.buttonRows.isNotEmpty
        ? message.buttonRows.length * 38.0
        : 0.0;
    return 30 + sender + reply + lines * 22.0 + buttons;
  }

  void _scrollToBottom() {
    if (!_scroll.hasClients) return;
    _cancelSessionScrollAnchorMaintenance();
    _autoScrollPolicy.requestReturnToBottom();
    if (_positionShortFirstContactHistoryIfItFits(requireAtLatest: false)) {
      _autoScrollPolicy.returnToBottom();
      _markReadAtBottomIfNeeded();
      _clearBottomIndicatorsIfNeeded();
      return;
    }
    _showingFullyVisibleFirstContactHistory = false;
    final generation = _bottomFollow.begin();
    final position = _scroll.position;
    final target = _restingBottomOffset;
    if ((target - position.pixels).abs() > 0.5) _scroll.jumpTo(target);
    _markReadAtBottomIfNeeded();
    _clearBottomIndicatorsIfNeeded();
    _scheduleBottomGeometryFollow(generation);
  }

  void _scheduleShortTranscriptFill() {
    if (_shortTranscriptFillScheduled || _isFillingShortTranscript) return;
    _shortTranscriptFillScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _shortTranscriptFillScheduled = false;
      unawaited(_fillShortTranscript());
    });
  }

  void _scheduleParkedShortTranscriptRepair() {
    if (_parkedShortTranscriptRepairScheduled) return;
    _parkedShortTranscriptRepairScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _parkedShortTranscriptRepairScheduled = false;
      if (!mounted || !_initialTranscriptReady) return;
      if (!_repairParkedShortTranscriptPivot()) return;
      _updateState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _canFollowLoadedBottom()) _scrollToBottom();
      });
    });
  }

  bool _repairParkedShortTranscriptPivot() {
    if (!mounted ||
        (_vm.anchoredHistory && !_isTranscriptShort()) ||
        _maintainSessionScrollAnchor ||
        _autoScrollPolicy.preservesViewport ||
        _scrollTargetId != null ||
        _initialTranscriptPositionCancelled ||
        _transcriptViewportClaimedByUser) {
      return false;
    }
    final pivot = _transcriptPivot;
    if (pivot == null) return false;
    final hasOlder = _vm.messages.any(
      (message) => _transcriptOrderId(message) < pivot.cutoffMessageId,
    );
    if (!shouldRebaseParkedShortTranscriptPivot(
      pivotCutoffMessageId: pivot.cutoffMessageId,
      latestArmIsShort: _isTranscriptShort(),
      hasMessageOlderThanPivot: hasOlder,
      followingLatest: true,
      hasExplicitMessageTarget: widget.initialMessageId != null,
      viewportClaimedByUser: _transcriptViewportClaimedByUser,
    )) {
      return false;
    }
    _resetTranscriptPivot();
    _transcriptCache = null;
    _transcriptCacheMessages = null;
    return true;
  }

  Future<void> _fillShortTranscript() async {
    if (!mounted ||
        !_initialTranscriptReady ||
        !_scroll.hasClients ||
        !_vm.initialLoaded ||
        _initialTranscriptPositionCancelled) {
      return;
    }
    // Repair does not need another network page: history may already sit in
    // before-center under a frozen pivot.
    if (_repairParkedShortTranscriptPivot()) {
      _updateState(() {});
      await WidgetsBinding.instance.endOfFrame;
      if (mounted && _canFollowLoadedBottom()) _scrollToBottom();
    }
    if (!mounted ||
        !_scroll.hasClients ||
        (_vm.anchoredHistory && !_isTranscriptShort()) ||
        _maintainSessionScrollAnchor ||
        (_autoScrollPolicy.preservesViewport && _vm.messages.isNotEmpty) ||
        _scrollTargetId != null ||
        _initialTranscriptPositionCancelled ||
        _transcriptViewportClaimedByUser ||
        !_vm.canLoadOlder) {
      return;
    }
    if (!_isTranscriptShort()) return;
    // A restored or touch-claimed freeze on a thin arm must not block fill;
    // otherwise older pages stay in the before-center sliver forever.
    if (_transcriptPivotFrozen) {
      if (!shouldFreezeTranscriptPivot(
        latestArmIsShort: true,
        canLoadOlder: _vm.canLoadOlder,
      )) {
        _transcriptPivotFrozen = false;
      } else {
        return;
      }
    }

    final generation = ++_shortTranscriptFillGeneration;
    _isFillingShortTranscript = true;
    var loadedAny = false;
    try {
      var guard = 0;
      while (_canContinueShortTranscriptFill(generation) &&
          _vm.canLoadOlder &&
          _isTranscriptShort() &&
          guard < 8) {
        final loaded = await _vm.loadOlder();
        if (!loaded) break;
        _olderHistoryExhaustedHint = false;
        loadedAny = true;
        if (!_canContinueShortTranscriptFill(generation)) break;
        await WidgetsBinding.instance.endOfFrame;
        if (!_canContinueShortTranscriptFill(generation)) break;
        guard++;
      }
    } finally {
      _isFillingShortTranscript = false;
    }
    if (!_vm.hasOlderHistory) _olderHistoryExhaustedHint = true;
    if (_repairParkedShortTranscriptPivot()) {
      _updateState(() {});
      await WidgetsBinding.instance.endOfFrame;
      if (mounted && _canFollowLoadedBottom()) {
        _scrollToBottom();
        return;
      }
    }
    if (_canContinueShortTranscriptFill(generation)) {
      if (loadedAny) await _positionAfterShortFill(generation);
      // An empty older page flips canLoadOlder without a model notification.
      // Re-evaluate the first-contact card now that history is known complete.
      _scheduleShortFirstContactReveal();
    }
    if (_revealLoadedOlderPage && _vm.canLoadOlder) {
      unawaited(_loadOlderFromScroll());
    }
  }

  bool _canContinueShortTranscriptFill(int generation) {
    return mounted &&
        generation == _shortTranscriptFillGeneration &&
        _scroll.hasClients &&
        !_hasTranscriptPointerDown &&
        !_initialTranscriptPositionCancelled &&
        !_transcriptViewportClaimedByUser &&
        !(_vm.anchoredHistory && !_isTranscriptShort()) &&
        !_maintainSessionScrollAnchor &&
        (!_autoScrollPolicy.preservesViewport || _vm.messages.isEmpty) &&
        _scrollTargetId == null &&
        (!_transcriptPivotFrozen || _isTranscriptShort());
  }

  bool _isTranscriptShort() {
    if (!_scroll.hasClients) return true;
    // An unread/search destination can contain just one or two very tall
    // messages. A thin around-unread page may also fall back to latest history,
    // clearing anchoredHistory without changing the unread entry destination.
    // In either case, a low row count must not rebase a full-height message
    // and jump past its unread divider to the bottom.
    if (_vm.anchoredHistory ||
        (_entryUnreadCount > 0 && !_shouldOpenAtBottom)) {
      return _scroll.position.maxScrollExtent <= 24;
    }
    // With a center sliver, only the after-center arm defines the latest edge.
    // A large negative min extent says nothing about whether that arm fills
    // the viewport.
    return isLatestTranscriptArmShort(
      maxScrollExtent: _scroll.position.maxScrollExtent,
      afterCenterEntryCount: _latestArmEntryCount(),
    );
  }

  int _latestArmEntryCount() {
    final entries = _transcriptCache;
    if (entries == null || entries.isEmpty) {
      return _vm.messages.isEmpty ? 0 : _vm.messages.length;
    }
    final pivot = _transcriptPivot;
    if (pivot == null) return entries.length;
    var count = 0;
    for (final entry in entries) {
      final belongsToLatestArm = entry.messages.any(
        (message) => _transcriptOrderId(message) >= pivot.cutoffMessageId,
      );
      if (belongsToLatestArm) count++;
    }
    return count;
  }

  Future<void> _positionAfterShortFill(int generation) async {
    if (!_canContinueShortTranscriptFill(generation)) return;
    if (_shouldOpenAtBottom) {
      _scrollToBottom();
      return;
    }
    final i = _firstUnreadIndex();
    final boundaryLoaded = _isUnreadBoundaryLoaded();
    if (_entryUnreadCount > 0 && i >= 0 && boundaryLoaded) {
      final ctx = _unreadKey.currentContext;
      if (ctx != null) {
        await Scrollable.ensureVisible(ctx, alignment: 0.12);
        if (!_canContinueShortTranscriptFill(generation)) return;
        return;
      }
    }
    if (_canContinueShortTranscriptFill(generation)) _scrollToBottom();
  }

  bool _isUnreadBoundaryLoaded() {
    if (_vm.messages.isEmpty) return false;
    return _entryLastReadInboxId <= 0 ||
        _vm.messages.first.id <= _entryLastReadInboxId;
  }

  Future<void> _popFromBackSwipe() async {
    if (_backSwipePopping || !mounted) return;
    _backSwipePopping = true;
    try {
      _prepareExitState();
      final onBack = widget.onBack;
      if (onBack != null) {
        onBack();
      } else {
        await Navigator.of(context).maybePop();
      }
    } finally {
      _backSwipePopping = false;
    }
  }
}
