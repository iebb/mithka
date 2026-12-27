part of 'chat_view.dart';

/// The GIF gallery around [target]: every motion message that may preview
/// beside it, in transcript order. A target outside the loaded transcript (for
/// example a rich block's synthetic message) is appended so the tap still
/// opens the picture the user pressed.
@visibleForTesting
List<ChatMessage> animationGalleryFor(
  List<ChatMessage> messages,
  ChatMessage target,
) {
  final gallery = messages
      .where(
        (m) =>
            m.contentType == 'messageAnimation' &&
            m.video != null &&
            m.image != null &&
            canPreviewMediaAlongside(m, target),
      )
      .toList();
  if (!gallery.any((m) => m.id == target.id)) gallery.add(target);
  return gallery;
}

/// Writes [music] into the profile music of [accountSlot]'s account. File ids
/// are account-scoped, so callers pass the account that supplied [fileId]
/// rather than letting the request follow whichever account is active.
@visibleForTesting
Future<void> addMusicTrackToProfileMusic({
  required MessageMusic music,
  required int fileId,
  required int accountSlot,
}) {
  return TdClient.shared.queryForSlot({
    '@type': 'addProfileAudio',
    'audio': {
      '@type': 'inputAudio',
      'audio': {'@type': 'inputFileId', 'id': fileId},
      'album_cover_thumbnail': null,
      'duration': music.duration,
      'title': music.title,
      'performer': music.performer ?? '',
    },
  }, accountSlot);
}

extension _ChatViewActions on _ChatViewState {
  void _enterSelection(ChatMessage message) {
    _updateState(() {
      _actionTarget = null;
      _actionRect = null;
      // Multi-select replaces the HUD outright; there is no exit to replay.
      _actionOverlaySnapshot = null;
      _clearMobileTextSelectionState();
      _actionSource = MessageActionSource.normal;
      _reactionExpanded = false;
      _selectionAnchorId = message.id;
      _selectedMessageIds
        ..clear()
        ..add(message.id);
      _selectionScrollingUp = false;
    });
  }

  void _exitSelection() {
    _updateState(() {
      _selectionAnchorId = null;
      _selectedMessageIds.clear();
    });
  }

  void _toggleSelection(Iterable<ChatMessage> messages) {
    final ids = messages.where((m) => !m.isService).map((m) => m.id).toList();
    if (ids.isEmpty) return;
    _updateState(() {
      final allSelected = ids.every(_selectedMessageIds.contains);
      if (allSelected) {
        _selectedMessageIds.removeAll(ids);
      } else {
        _selectedMessageIds.addAll(ids);
      }
      if (_selectedMessageIds.isEmpty) _selectionAnchorId = null;
    });
  }

  List<int> _orderedSelectedIds() => _vm.messages
      .where((m) => _selectedMessageIds.contains(m.id))
      .map((m) => m.id)
      .toList();

  int _approxVisibleMessageIndex({required bool topEdge}) {
    if (!_scroll.hasClients || _vm.messages.isEmpty) return 0;
    final pos = _scroll.position;
    final viewportContext = _transcriptViewportKey.currentContext;
    final viewportRenderObject = viewportContext?.findRenderObject();
    if (viewportRenderObject is RenderBox && viewportRenderObject.attached) {
      // Viewport-local coordinates keep the transform walk off the ancestor
      // chain above the scrollable.
      final viewportBottom = viewportRenderObject.size.height;
      var bestDistance = double.infinity;
      int? bestIndex;
      for (final trackedEntry in _mountedTranscriptEntries.entries) {
        final itemRenderObject = trackedEntry.value;
        if (!itemRenderObject.attached) {
          continue;
        }
        final itemTop = itemRenderObject
            .localToGlobal(Offset.zero, ancestor: viewportRenderObject)
            .dy;
        final itemBottom = itemTop + itemRenderObject.size.height;
        if (itemBottom <= 0 || itemTop >= viewportBottom) continue;
        final distance = topEdge
            ? (itemTop <= 0 ? 0.0 : itemTop)
            : (itemBottom >= viewportBottom
                  ? 0.0
                  : viewportBottom - itemBottom);
        if (distance >= bestDistance) continue;
        bestDistance = distance;
        final entry = _trackedTranscriptEntries[trackedEntry.key];
        if (entry == null) continue;
        bestIndex = topEdge
            ? entry.startIndex
            : entry.startIndex + entry.messages.length - 1;
      }
      if (bestIndex != null) {
        return bestIndex.clamp(0, _vm.messages.length - 1);
      }
    }

    final viewport = math.max(pos.viewportDimension, 1.0);
    final edgeOffset = topEdge ? pos.pixels : pos.pixels + viewport;
    final frac = scrollFraction(pos, offset: edgeOffset);
    return (frac * (_vm.messages.length - 1)).round().clamp(
      0,
      _vm.messages.length - 1,
    );
  }

  void _selectToVisibleEdge() {
    final anchorId = _selectionAnchorId;
    if (anchorId == null || _vm.messages.isEmpty) return;
    final anchorIndex = _vm.messages.indexWhere((m) => m.id == anchorId);
    if (anchorIndex < 0) return;
    final edgeIndex = _approxVisibleMessageIndex(
      topEdge: _selectionScrollingUp,
    );
    final start = math.min(anchorIndex, edgeIndex);
    final end = math.max(anchorIndex, edgeIndex);
    _updateState(() {
      for (final message in _vm.messages.getRange(start, end + 1)) {
        if (!message.isService) _selectedMessageIds.add(message.id);
      }
    });
  }

  ForwardMarkdownOffer _forwardMarkdownOffer(List<int> messageIds) {
    // Both gates are client-side: the re-send is a normal sendMessage, the
    // server never sees a "rich text forward" mode. The settings toggle keeps
    // detection opt-in; Premium is required by product decision, and the
    // cached AccountStore flag is authoritative enough for hiding a chip.
    final theme = context.read<ThemeController>();
    if (!theme.forwardRichMarkdown) return const ForwardMarkdownOffer.none();
    if (!(context.read<AccountStore?>()?.activeIsPremium ?? false)) {
      return const ForwardMarkdownOffer.none();
    }
    var available = false;
    final byId = {for (final message in _vm.messages) message.id: message};
    for (final id in messageIds) {
      final message = byId[id];
      if (message == null) continue;
      // Detection is heuristic and must never break forwarding: any parse or
      // match failure degrades to "no offer", leaving a regular forward.
      final offer = forwardMarkdownOfferForMessage(message);
      if (offer.suggested) return offer;
      if (offer.available) available = true;
    }
    return ForwardMarkdownOffer(available: available, suggested: false);
  }

  Future<void> _forwardSelected() async {
    final ids = _orderedSelectedIds();
    if (ids.isEmpty) return;
    if (!_vm.canForwardContent && !_protectedCopyEnabled) {
      _showForwardFailure(const ForwardBlockedException());
      return;
    }
    final byId = {for (final message in _vm.messages) message.id: message};
    final messages = [
      for (final id in ids)
        if (byId[id] != null) byId[id]!,
    ];
    await _openForwardPicker(
      messages: messages,
      protectedCopy: _protectedCopyEnabled,
    );
  }

  Future<void> _saveSelected() async {
    final ids = _orderedSelectedIds();
    if (ids.isEmpty) return;
    if (!_vm.canForwardContent) {
      _showForwardFailure(const ForwardBlockedException());
      return;
    }
    try {
      await _vm.saveToFavoritesMany(ids);
      if (!mounted) return;
      showToast(
        context,
        AppStrings.t(AppStringKeys.chatMessagesSavedCount, {
          'value1': ids.length,
        }),
      );
      _exitSelection();
    } catch (e) {
      if (!mounted) return;
      showToast(
        context,
        AppStrings.t(AppStringKeys.chatSaveFailed, {'value1': e}),
      );
    }
  }

  Future<void> _deleteSelected() async {
    final ids = _orderedSelectedIds();
    if (ids.isEmpty) return;
    final confirmed = await confirmDialog(
      context,
      title: AppStringKeys.chatDeleteMessagesQuestion,
      message: AppStrings.t(
        // This path has no per-side choice, so it says what it does.
        _vm.peerUserId == _vm.meId
            ? AppStringKeys.chatDeleteSelectedMessagesConfirmation
            : AppStringKeys.chatDeleteSelectedForEveryone,
        {'value1': ids.length},
      ),
      confirmText: AppStringKeys.chatDelete,
      destructive: true,
    );
    if (!mounted || !confirmed) return;
    try {
      await _vm.deleteMessages(ids);
      if (mounted) _exitSelection();
    } catch (e) {
      if (!mounted) return;
      showToast(
        context,
        AppStrings.t(AppStringKeys.chatDeleteActionsFailed, {'value1': e}),
      );
    }
  }

  void _onWallpaperChanged() {
    if (mounted) _updateState(() {});
  }

  MessageWidgetHost _messageWidgetHost() => MessageWidgetHost(
    accountSlot: _vm.accountSlot,
    chatId: _vm.chatId,
    chatType: messageWidgetChatType(
      chatId: _vm.chatId,
      isGroup: _vm.isGroup,
      isChannel: _vm.isChannel,
    ),
    isPrivateChatWithBot: _vm.peerIsBot && !_vm.isGroup && !_vm.isChannel,
    query: _vm.widgetQuery,
    viewer: _vm.widgetViewer,
    openExternalLink: (uri) async {
      if (mounted) await openLink(context, uri.toString());
    },
    openTelegramLink: (uri) async {
      if (mounted) await openLink(context, uri.toString());
    },
  );

  Future<void> _votePoll(ChatMessage message, int optionIndex) async {
    try {
      await _vm.votePoll(message, optionIndex);
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.topicPostContentActionFailed);
      }
    }
  }

  Future<void> _transcribeVoice(ChatMessage message) async {
    try {
      await _vm.recognizeSpeech(message);
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.topicPostContentActionFailed);
      }
    }
  }

  Future<void> _summarizeMessage(ChatMessage message) async {
    try {
      await _vm.summarizeMessage(message);
    } catch (error) {
      if (mounted) showErrorToast(context, error);
    }
  }

  Future<void> _stopPoll(ChatMessage message) async {
    final confirmed = await confirmDialog(
      context,
      title: AppStringKeys.messagePollStop,
      message: AppStringKeys.messagePollStopConfirm,
      confirmText: AppStringKeys.messagePollStop,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    try {
      await _vm.stopPoll(message);
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.topicPostContentActionFailed);
      }
    }
  }

  Future<void> _addPollOption(ChatMessage message) async {
    final value = await _promptChecklistTask(
      title: AppStrings.t(AppStringKeys.chatAddPollOption),
      hint: AppStrings.t(AppStringKeys.chatAddPollOptionHint),
    );
    if (value == null || value.trim().isEmpty || !mounted) return;
    try {
      await _vm.addPollOption(message, value);
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.topicPostContentActionFailed);
      }
    }
  }

  void _showPollResults(ChatMessage message) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PollResultsView(chatId: _vm.chatId, message: message),
      ),
    );
  }

  Future<void> _toggleChecklistTask(
    ChatMessage message,
    MessageChecklistTask task,
  ) async {
    try {
      await _vm.toggleChecklistTask(message, task);
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.topicPostContentActionFailed);
      }
    }
  }

  Future<void> _addChecklistTask(ChatMessage message) async {
    final value = await _promptChecklistTask();
    if (value == null || value.trim().isEmpty || !mounted) return;
    try {
      await _vm.addChecklistTask(message, value);
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.topicPostContentActionFailed);
      }
    }
  }

  Future<String?> _promptChecklistTask({String? title, String? hint}) async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final c = context.colors;
          final canSubmit = controller.text.trim().isNotEmpty;
          return Dialog(
            backgroundColor: Colors.transparent,
            insetPadding: const EdgeInsets.symmetric(horizontal: 28),
            child: Container(
              width: 360,
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
              decoration: BoxDecoration(
                color: c.card,
                borderRadius: BorderRadius.circular(AppRadius.lg),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x33000000),
                    blurRadius: 24,
                    offset: Offset(0, 10),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title ??
                        AppStringKeys.messageChecklistNewTask.l10n(context),
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: c.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 13),
                  TextField(
                    controller: controller,
                    autofocus: true,
                    maxLength: 128,
                    onChanged: (_) => setDialogState(() {}),
                    decoration: InputDecoration(
                      hintText:
                          hint ??
                          AppStringKeys.messageChecklistTaskHint.l10n(context),
                      filled: true,
                      fillColor: c.insetFill,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.control),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      _ChecklistDialogButton(
                        label: AppStringKeys.countryPickerCancel,
                        foreground: c.textSecondary,
                        onTap: () => Navigator.of(dialogContext).pop(),
                      ),
                      const SizedBox(width: 8),
                      _ChecklistDialogButton(
                        label: AppStringKeys.messageChecklistAdd,
                        foreground: c.onAccent,
                        fill: canSubmit ? AppTheme.brand : c.divider,
                        onTap: canSubmit
                            ? () => Navigator.of(
                                dialogContext,
                              ).pop(controller.text.trim())
                            : null,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    controller.dispose();
    return result;
  }

  Future<void> _openSharedContact(ChatMessage message) async {
    final contact = message.contact;
    if (contact == null) return;
    final action = await showSharedContactActions(
      context,
      contact,
      showCallAction:
          !isOhosTarget && Theme.of(context).platform != TargetPlatform.macOS,
    );
    if (action == null || !mounted) return;
    switch (action) {
      case SharedContactAction.viewProfile:
        if (contact.userId > 0) {
          _openUserProfile(contact.userId, contact.displayName);
        }
      case SharedContactAction.message:
        if (contact.userId <= 0) return;
        try {
          final chat = await TdClient.shared.query({
            '@type': 'createPrivateChat',
            'user_id': contact.userId,
            'force': false,
          });
          final chatId = chat.int64('id');
          if (!mounted || chatId == null) return;
          await openChatFromCurrentWindow(
            context,
            chatId: chatId,
            title: contact.displayName,
          );
        } catch (_) {
          if (mounted) {
            showToast(context, AppStringKeys.topicPostContentActionFailed);
          }
        }
      case SharedContactAction.call:
        if (!isOhosTarget && contact.userId > 0) {
          final started = context.read<CallManager>().startCall(
            contact.userId,
            false,
          );
          if (started != CallStartResult.started && mounted) {
            showToast(
              context,
              started == CallStartResult.unsupported
                  ? AppStringKeys.callsUnavailableOnDesktop
                  : AppStringKeys.callAlreadyInProgress,
            );
          }
        }
      case SharedContactAction.copyNumber:
        await Clipboard.setData(ClipboardData(text: contact.phoneNumber));
        if (mounted) showToast(context, AppStringKeys.topicPostContentCopied);
      case SharedContactAction.addContact:
        try {
          await TdClient.shared.query({
            '@type': 'addContact',
            'contact': {
              '@type': 'contact',
              'phone_number': contact.phoneNumber,
              'first_name': contact.firstName,
              'last_name': contact.lastName,
              'vcard': contact.vcard,
              'user_id': contact.userId,
            },
            'share_phone_number': false,
          });
          if (mounted) showToast(context, AppStringKeys.sharedContactAdded);
        } catch (_) {
          if (mounted) showToast(context, AppStringKeys.sharedContactAddFailed);
        }
    }
  }

  void _openSharedStory(ChatMessage message) {
    final story = message.story;
    if (story == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => StoryViewerView(
          chatId: story.posterChatId,
          storyIds: [story.storyId],
        ),
      ),
    );
  }

  bool _needsSeparator(int index, {List<ChatMessage>? messages}) {
    messages ??= _vm.messages;
    if (index < 0 || index >= messages.length) return false;
    if (index == 0) return true;
    return messages[index].date - messages[index - 1].date >
        _ChatViewState._separatorGap;
  }

  int? _topicSectionId(ChatMessage message) =>
      message.forumTopicId ?? (_vm.isForum ? generalForumTopicId : null);

  /// the message attributable either way.
  ({String name, int iconCustomEmojiId, int iconColor, bool isGeneral})
  _topicSectionDisplay(int topicId) {
    final isGeneral = topicId == generalForumTopicId;
    final topic = _topicById(topicId);
    if (topic != null) {
      return (
        name: topic.name,
        iconCustomEmojiId: topic.iconCustomEmojiId,
        iconColor: topic.iconColor,
        isGeneral: isGeneral,
      );
    }
    final indexed = ForumTopicIndex.shared.entryFor(
      _sessionKey.accountSlot,
      widget.chatId,
      topicId,
    );
    if (indexed != null) {
      return (
        name: indexed.name,
        iconCustomEmojiId: indexed.iconCustomEmojiId,
        iconColor: indexed.iconColor,
        isGeneral: isGeneral,
      );
    }
    return (
      name: isGeneral
          ? AppStringKeys.generalTitle.l10n(context)
          : AppStringKeys.topicChatTopicTitle.l10n(context),
      iconCustomEmojiId: 0,
      iconColor: 0,
      isGeneral: isGeneral,
    );
  }

  bool _needsTopicSeparator(int index, {List<ChatMessage>? messages}) {
    if (!_showsForumTopicSections) return false;
    messages ??= _vm.messages;
    if (index < 0 || index >= messages.length) return false;
    final message = messages[index];
    if (message.isService) return false;
    final sectionId = _topicSectionId(message);
    if (sectionId == null) return false;
    var previous = index - 1;
    while (previous >= 0 &&
        (messages[previous].isService ||
            _topicSectionId(messages[previous]) == null)) {
      previous--;
    }
    if (previous < 0) return true;
    return sectionId != _topicSectionId(messages[previous]);
  }

  bool _isRepeatTail(int index) {
    final messages = _vm.messages;
    if (index != messages.length - 1 || index == 0) return false;
    final a = messages[index], b = messages[index - 1];
    if (a.isService || b.isService) return false;
    // 复读 (+1) only echoes identical plain-text OR identical photos. Audio,
    // voice, location, stickers, polls, files, videos, contacts and call logs
    // are never repeatable — even when their placeholder text happens to match.
    if (a.isPlainText && b.isPlainText) {
      final ta = a.text.trim(), tb = b.text.trim();
      return ta.isNotEmpty && ta == tb;
    }
    if (a.isPhoto && b.isPhoto) {
      return a.image != null && b.image != null && a.image!.id == b.image!.id;
    }
    return false;
  }

  void _playVideo(
    ChatMessage message, {
    bool muted = false,
    bool forcePlayer = false,
  }) {
    if (message.video == null) return;
    // A video that is part of the chat's media stream opens in the gallery, on
    // its own page, so the reader can keep swiping through the neighbouring
    // pictures instead of being dropped into a video-only queue. That page IS
    // the player — there is no second one to hand over to. Clips that are not
    // gallery pages (GIFs, video notes, rich-message blocks) open the same
    // player on its own route.
    if (!forcePlayer && !muted && _videoOpensInGallery(message)) {
      _openImage(message);
      return;
    }
    final session = _videoSession(message);
    if (supportsDesktopVideoWindows) {
      unawaited(_openDesktopVideoWindow(session, message, muted: muted));
      return;
    }
    if (VideoSplitController.instance.isOpen) {
      VideoSplitController.instance.play(session);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (routeContext) => VideoOnDemandPlayerView(
          queue: session.queue,
          initialMuted: muted,
          onSwitchMode: (queue, mode) =>
              _switchVideoMode(routeContext, queue, mode),
        ),
      ),
    );
  }

  Future<void> _openDesktopVideoWindow(
    VideoSplitSession session,
    ChatMessage message, {
    required bool muted,
  }) async {
    final opened = await DesktopVideoWindowService.instance.open(
      session,
      muted: muted,
      // The window's Share forwards this message from this chat, which must
      // still be open to show the picker.
      onShare: () async {
        if (!mounted) return false;
        await _forwardMessage(message);
        return true;
      },
    );
    if (!opened && mounted) {
      showToast(context, AppStringKeys.videoPlayerLoadFailed);
    }
  }

  /// Whether [message] opens as a page of the chat's media gallery.
  bool _videoOpensInGallery(ChatMessage message) => videoOpensInGallery(
    message: message,
    gallery: _viewerGalleryFor(message).messages,
    desktopWindow: supportsDesktopVideoWindows,
    splitOpen: VideoSplitController.instance.isOpen,
  );

  VideoSplitSession _videoSession(ChatMessage message) {
    final videoMessages = _vm.messages
        .where(
          (candidate) =>
              candidate.video != null &&
              canPreviewMediaAlongside(candidate, message),
        )
        .toList();
    if (!videoMessages.any((candidate) => candidate.id == message.id)) {
      videoMessages.add(message);
    }
    final items = [
      for (final candidate in videoMessages)
        VideoPlaybackItem(
          video: candidate.video!,
          accountSlot: _sessionKey.accountSlot,
          thumb: candidate.image,
          width: candidate.imageWidth,
          height: candidate.imageHeight,
          durationSeconds: candidate.videoDuration,
          sourceChatId: widget.chatId,
          messageId: candidate.id,
          title: _videoPlaybackTitle(candidate),
        ),
    ];
    final index = videoMessages.indexWhere(
      (candidate) => candidate.id == message.id,
    );
    return VideoSplitSession.fromQueue(
      VideoPlaybackQueue(items: items, index: index < 0 ? 0 : index),
    );
  }

  String _videoPlaybackTitle(ChatMessage message) {
    final text = message.text.trim().replaceAll('\n', ' ');
    if (text.isEmpty || (text.startsWith('[') && text.endsWith(']'))) {
      return widget.title;
    }
    return text;
  }

  void _switchVideoMode(
    BuildContext routeContext,
    VideoPlaybackQueue queue,
    VideoDisplayMode mode,
  ) {
    final session = VideoSplitSession.fromQueue(queue);
    switch (mode) {
      case VideoDisplayMode.fullscreen:
        break;
      case VideoDisplayMode.pictureInPicture:
        // iOS has already handed the player to AVPictureInPictureController.
        // There is no app-level PiP overlay fallback.
        Navigator.of(routeContext).maybePop();
      case VideoDisplayMode.split:
        VideoSplitController.instance.play(session);
        Navigator.of(routeContext).maybePop();
    }
  }

  ImageViewerMessageActions? _imageMessageActions(
    List<ChatMessage> pairs, {
    Map<int, List<int>> albumMemberIds = const {},
  }) {
    return ImageViewerMessageActions(
      chatId: widget.chatId,
      messageIds: [for (final m in pairs) m.id],
      albumMemberIds: albumMemberIds,
      onViewInChat: (messageId) async => _jumpToMessage(messageId),
      onReply: (messageId) async => _jumpToMessage(messageId, reply: true),
    );
  }

  /// The album each gallery item belongs to, keyed by its gallery index.
  ///
  /// Only real media albums (a non-zero `media_album_id` with more than one
  /// visual member in the transcript) are listed: a standalone photo is its
  /// own save, and there is nothing to ask about.
  Map<int, List<int>> _albumMembersByGalleryIndex(List<ChatMessage> pairs) {
    final byAlbum = <int, List<int>>{};
    for (final pair in pairs) {
      if (pair.mediaAlbumId == 0) continue;
      (byAlbum[pair.mediaAlbumId] ??= <int>[]).add(pair.id);
    }
    final result = <int, List<int>>{};
    for (var i = 0; i < pairs.length; i++) {
      final albumId = pairs[i].mediaAlbumId;
      if (albumId == 0) continue;
      final members = byAlbum[albumId];
      if (members != null && members.length > 1) {
        result[i] = List<int>.unmodifiable(members);
      }
    }
    return result;
  }

  Future<void> _jumpToMessage(int messageId, {bool reply = false}) async {
    if (!mounted) return;
    // The media viewer names a destination, not a row the reader was reading,
    // so there is no return target — the reference client passes `fromMessageId = 0`
    // there, and 0 clears the arrow's target.
    _captureJumpOrigin();
    _updateState(() => _setScrollTarget(messageId, forceNavigation: true));
    if (!reply) return;
    final target = _vm.messages.where((m) => m.id == messageId).firstOrNull;
    if (target != null) _vm.setReply(target);
  }

  /// The chat's media, in transcript order, one page per message.
  ///
  /// Every visual message contributes exactly its own picture — a video's
  /// still is its thumbnail page — so a swipe never repeats a message and
  /// never skips one. An album is NOT a fence: Telegram/Nagram keep paging
  /// past an album's first or last picture into the neighbouring messages,
  /// and readers expect the same here.
  _ViewerGallery _viewerGalleryFor(ChatMessage message) {
    final stream = _vm.messages
        .where(
          (candidate) =>
              candidate.isAlbumVisualMedia &&
              candidate.image != null &&
              canPreviewMediaAlongside(candidate, message),
        )
        .toList();
    return _ViewerGallery(
      messages: stream,
      animations: <TdFileRef?>[
        for (final member in stream) member.isPhoto ? null : member.video,
      ],
    );
  }

  void _openImage(ChatMessage message) {
    final selected = message.image;
    final gallery = _viewerGalleryFor(message);
    final streamItems = [for (final m in gallery.messages) m.image!];
    var streamStart = gallery.messages.indexWhere((m) => m.id == message.id);
    if (streamStart < 0 && selected != null) {
      // The tapped picture is not a transcript photo/video message — e.g. a
      // lone photo block inside a rich message hands over a synthetic message
      // whose id matches the rich message instead. Insert it at its id
      // position so the gallery order still reads as chronology, and open on
      // it.
      final insertion = gallery.messages.indexWhere((m) => m.id > message.id);
      streamStart = insertion < 0 ? gallery.messages.length : insertion;
      gallery.messages.insert(streamStart, message);
      streamItems.insert(streamStart, selected);
      gallery.animations.insert(streamStart, null);
    }
    if (streamStart < 0) streamStart = 0;
    unawaited(
      openImagePreview(
        context,
        items: streamItems,
        startIndex: streamStart,
        animations: [
          if (gallery.animations.any((a) => a != null))
            for (var i = 0; i < streamItems.length; i++)
              i < gallery.animations.length ? gallery.animations[i] : null,
        ],
        // A video message is a page the reader can play, pause, seek and
        // listen to. A looping clip (animated avatar, GIF) is not.
        videoPages: [
          for (final m in gallery.messages) m.contentType == 'messageVideo',
        ],
        messageActions: _imageMessageActions(
          gallery.messages,
          albumMemberIds: _albumMembersByGalleryIndex(gallery.messages),
        ),
        metadata: MediaMetadata.listFor(
          gallery.messages,
          enabled: context.read<ThemeController>().mediaMetadataEnabled,
        ),
        // The video pages wear the player route's own title and account, so
        // the gallery player is 1:1 with the route the expand key opens.
        accountSlot: _sessionKey.accountSlot,
        videoTitles: [for (final m in gallery.messages) _videoPlaybackTitle(m)],
        onOpenPlayer: (index) async {
          if (index < 0 || index >= gallery.messages.length) return;
          _playVideo(gallery.messages[index], forcePlayer: true);
        },
      ),
    );
  }

  void _openImageGallery({
    required List<TdFileRef> items,
    required int startIndex,
  }) {
    // The bubble gallery hands over a collage/slideshow's photo list without
    // message ids; those items came from a single message, so anchoring the
    // jump on any of them is meaningless. View in Chat stays hidden.
    unawaited(openImagePreview(context, items: items, startIndex: startIndex));
  }

  /// A motion message opens in the player, not the picture viewer.
  ///
  /// TDLib files a silent MP4 as an animation, which is still a video the
  /// reader will want to pause, scrub or mute — the viewer's looping page has
  /// no transport at all, which reads as a broken player.
  void _openAnimation(ChatMessage message) {
    _playVideo(message);
  }

  void _openSticker(ChatMessage message) {
    final desktop = isDesktopTargetPlatform(Theme.of(context).platform);
    Navigator.of(context).push(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => StickerViewer(
          message: message,
          onOpenSet: desktop ? _openStickerSet : null,
        ),
      ),
    );
  }

  void _openStickerSet(int setId) {
    if (isDesktopTargetPlatform(Theme.of(context).platform)) {
      _updateState(() => _desktopStickerSetId = setId);
      return;
    }
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => StickerSetDetailView(setId: setId)),
      ),
    );
  }

  Future<void> _openMessageComments(ChatMessage message) async {
    await showMessageRepliesSheet(
      context: context,
      chatId: widget.chatId,
      message: message,
      peerTitle: _vm.peerTitle,
      onAvatarTap: _openSenderProfile,
      onOpenReply: _openReplyMessage,
      onOpenImage: _openImage,
      onOpenSticker: _openSticker,
      onOpenAnimation: _openAnimation,
      onPlayVideo: _playVideo,
      onPlayMusic: _playMusicMessage,
      onButtonTap: _pressMessageButton,
      onBotCommandTap: _sendCommand,
      onHashtagTap: _openHashtagSearch,
      onViewInChat: _viewMessageRepliesInChat,
    );
  }

  Future<void> _openForwardedMessage(ChatMessage message) async {
    final chatId = message.forwardFromChatId;
    final messageId = message.forwardFromMessageId;
    if (chatId == null || chatId == 0 || messageId == null || messageId <= 0) {
      return;
    }
    if (chatId == widget.chatId) {
      await _scrollToMessage(messageId);
      return;
    }
    if (!mounted) return;
    await openChatFromCurrentWindow(
      context,
      chatId: chatId,
      title: message.forwardDisplayName,
      initialMessageId: messageId,
    );
  }

  /// Opens a quoted message that lives in another chat. A reply header can
  /// name a message number that ALSO exists in the open chat; scrolling there
  /// showed an unrelated row, so the origin chat wins whenever TDLib names it.
  Future<void> _openReplyInOtherChat(
    int chatId,
    int messageId,
    String? title,
  ) async {
    if (chatId == widget.chatId) {
      await _openReplyMessage(messageId);
      return;
    }
    if (!mounted) return;
    await openChatFromCurrentWindow(
      context,
      chatId: chatId,
      title: title?.trim().isNotEmpty == true ? title! : _vm.peerTitle,
      initialMessageId: messageId,
    );
  }

  Future<void> _viewMessageRepliesInChat(
    MessageRepliesViewTarget target,
  ) async {
    if (target.chatId == widget.chatId) {
      _captureJumpOrigin(sourceMessageId: target.sourceMessageId);
      await _scrollToMessage(target.messageId);
      return;
    }
    if (!mounted) return;
    await openChatFromCurrentWindow(
      context,
      chatId: target.chatId,
      title: target.title,
      initialMessageId: target.messageId,
    );
  }

  Future<void> _openBotMenuApp(BotMenuInfo menu) async {
    final botUserId = _vm.peerUserId;
    if (botUserId == null) {
      if (!menu.isLegacyMenuUrl && menu.webAppUrl.isNotEmpty) {
        await openLink(context, menu.webAppUrl);
      }
      return;
    }
    final opened = await openTelegramMiniApp(
      context,
      chatId: _vm.chatId,
      botUserId: botUserId,
      url: menu.url,
      title: menu.actionTitle,
      menuWebApp: true,
    );
    if (!opened && mounted) {
      showToast(context, AppStrings.t(AppStringKeys.miniAppCannotStart));
    }
  }

  Future<void> _openLinkFromTranscript(BuildContext context, String url) =>
      openLink(context, url, sourceChat: _internalLinkTarget);

  /// Saves a music message's track to the account's profile music
  /// (`addProfileAudio`). The first saved track is the one the profile shows.
  Future<void> _addToProfileMusic(ChatMessage message) async {
    final music = message.music;
    final fileId = music?.file?.id;
    if (music == null || fileId == null) return;
    try {
      // A chat pane opened under account A can still be on screen after the
      // active account switches to B, and file ids are account-scoped. Pin the
      // write to the account that supplied the id.
      await addMusicTrackToProfileMusic(
        music: music,
        fileId: fileId,
        accountSlot: _vm.accountSlot,
      );
      if (!mounted) return;
      showToast(
        context,
        AppStrings.t(AppStringKeys.messageActionAddedToProfileMusic),
      );
    } catch (e) {
      if (!mounted) return;
      showToast(
        context,
        AppStrings.t(AppStringKeys.messageActionAddToProfileMusicFailed, {
          'value1': e,
        }),
      );
    }
  }

  Future<void> _pressMessageButton(
    ChatMessage message,
    MessageButton button,
  ) async {
    final url = button.url;
    if (url != null && url.isNotEmpty) {
      if (button.isWebApp) {
        final botUserId = await _vm.webAppBotUserId(message);
        if (!mounted) return;
        if (botUserId != null) {
          final opened = await openTelegramMiniApp(
            context,
            chatId: _vm.chatId,
            botUserId: botUserId,
            url: url,
            title: button.text,
            keyboardButtonText: button.isReplyKeyboard ? button.text : null,
          );
          if (opened) return;
        }
        if (!mounted) return;
        showToast(context, AppStrings.t(AppStringKeys.miniAppCannotStart));
        return;
      }
      await _openLinkFromTranscript(context, url);
      return;
    }
    final userId = button.userId;
    if (userId != null && userId > 0) {
      await _openLinkFromTranscript(context, 'tg://user?id=$userId');
      return;
    }
    final copyText = button.copyText;
    if (copyText != null && copyText.isNotEmpty) {
      await Clipboard.setData(ClipboardData(text: copyText));
      if (mounted) {
        showToast(context, AppStringKeys.topicPostContentCopied);
      }
      return;
    }
    if (button.isCallback) {
      try {
        final answer = await _vm.answerCallbackButton(message.id, button);
        if (!mounted) return;
        final answerUrl = answer.str('url');
        if (answerUrl != null && answerUrl.isNotEmpty) {
          await _openLinkFromTranscript(context, answerUrl);
          return;
        }
        final text = answer.str('text');
        if (text != null && text.isNotEmpty) {
          showToast(context, text);
        }
      } catch (e) {
        if (!mounted) return;
        showToast(context, AppStringKeys.topicPostContentActionFailed);
      }
      return;
    }
    if (button.isReplyKeyboard && button.type == 'keyboardButtonTypeText') {
      _sendKeyboardButtonText(button.text);
      return;
    }
    if (button.isSwitchInline) {
      await _activateSwitchInlineButton(message, button);
      return;
    }
    showToast(context, AppStringKeys.chatButtonUnsupported);
  }

  Future<void> _activateMessageViaBot(ChatMessage message) async {
    final username = await _vm.resolveInlineBotUsername(message);
    if (!mounted) return;
    if (username == null || username.isEmpty) return;
    if (_vm.canSendMessages) {
      _vm.activateInlineQuery(username);
      return;
    }
    await _openLinkFromTranscript(context, 'https://t.me/$username');
  }

  Future<void> _activateSwitchInlineButton(
    ChatMessage message,
    MessageButton button,
  ) async {
    final query = button.switchInlineQuery ?? '';
    final target =
        button.switchInlineTarget ?? const SwitchInlineTarget.chooseChat();
    if (target.kind == SwitchInlineTargetKind.internalLink &&
        target.internalLink != null) {
      final resolvedUsername = await _vm.resolveInlineBotUsername(message);
      if (!mounted) return;
      final link = Map<String, dynamic>.from(target.internalLink!);
      if (resolvedUsername != null &&
          resolvedUsername.isNotEmpty &&
          link.type == 'internalLinkTypePublicChat' &&
          (link.str('draft_text') ?? '').trim().isEmpty) {
        link['draft_text'] = '@$resolvedUsername $query';
      }
      await openInternalLinkType(context, link);
      return;
    }
    final username = await _vm.resolveInlineBotUsername(message);
    if (!mounted) return;
    if (username == null || username.isEmpty) {
      showToast(context, AppStringKeys.topicPostContentActionFailed);
      return;
    }
    if (target.isCurrentChat && _vm.canSendMessages) {
      _vm.activateInlineQuery(username, query);
      return;
    }
    final allowedKinds = target.isCurrentChat
        ? const {
            ChatKind.privateChat,
            ChatKind.bot,
            ChatKind.group,
            ChatKind.channel,
          }
        : target.allowedChatKinds;
    final picked = await Navigator.of(context).push<ChatSummary>(
      MaterialPageRoute(
        builder: (_) => ChatPickerView(
          allowedKinds: allowedKinds,
          allowChannels: allowedKinds.contains(ChatKind.channel),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    if (picked.id == _vm.chatId && _vm.canSendMessages) {
      _vm.activateInlineQuery(username, query);
      return;
    }
    try {
      await TdClient.shared.query(
        setTextChatDraftRequest(
          chatId: picked.id,
          date: DateTime.now().millisecondsSinceEpoch ~/ 1000,
          formattedText: {
            '@type': 'formattedText',
            'text': '@$username $query',
            'entities': const <Map<String, dynamic>>[],
          },
        ),
      );
    } catch (_) {}
    if (!mounted) return;
    await openChatFromCurrentWindow(
      context,
      chatId: picked.id,
      title: picked.title,
    );
  }

  Future<void> _perform(MessageAction action, ChatMessage message) async {
    final selectedQuote = _actionQuote;
    final canReplyInCurrentChat =
        _vm.canSendMessages && _actionCanReply == true;
    _updateState(() {
      _actionTarget = null;
      _actionQuote = null;
      _actionRect = null;
      _clearMobileTextSelectionState();
      _actionSource = MessageActionSource.normal;
    });
    switch (action) {
      case MessageAction.viewEdits:
        await _openMessageEdits(message);
      case MessageAction.removeMirror:
        _removeMirrorEntry(message);
      case MessageAction.copy:
        MessageTextClipboard.remember(_vm.accountSlot, message.text, [
          for (final entity in message.textEntities) entity.toTdJson(),
        ]);
        unawaited(Clipboard.setData(ClipboardData(text: message.text)));
      case MessageAction.copyImage:
        await _copyMessageImage(message);
      case MessageAction.copyMessageLink:
        await _copyMessageLink(message);
      case MessageAction.edit:
        unawaited(_editMessage(message));
      case MessageAction.suggestOffer:
        unawaited(_offerSuggestedPost(message));
      case MessageAction.translate:
        unawaited(_translateMessage(message));
      case MessageAction.displayOriginal:
        _updateState(() => _showOriginalTranslationMessageIds.add(message.id));
      case MessageAction.displayTranslation:
        _updateState(
          () => _showOriginalTranslationMessageIds.remove(message.id),
        );
      case MessageAction.reply:
        if (_vm.isChannel &&
            _vm.hasLinkedDiscussion &&
            !canReplyInCurrentChat) {
          // A channel composer does not override the message's same-chat
          // reply permission. When either is unavailable, answer in the
          // linked group instead; its sheet applies that group's permissions.
          await _openMessageComments(message);
        } else if (selectedQuote != null && _vm.canQuoteText) {
          await _quoteMessageText(message, selectedQuote: selectedQuote);
        } else {
          _vm.setReply(message);
        }
      case MessageAction.quote:
        await _quoteMessageText(message, selectedQuote: selectedQuote);
      case MessageAction.replies:
        await _openMessageComments(message);
      case MessageAction.forward:
        unawaited(_forwardMessage(message));
      case MessageAction.repeat:
        try {
          // In a protected chat this rides the copy-forward route: a
          // no-quote re-send of the message into the CURRENT chat.
          final preserveSender = context
              .read<ThemeController>()
              .preserveSenderWhenRepeating;
          await _vm.forward(
            message.id,
            _vm.chatId,
            options: ForwardOptions(removeSender: !preserveSender),
          );
          if (!mounted) return;
          _scrollToBottom();
          _showProtectedCopyResult(_vm.protectedForwardLastPlan);
        } catch (e) {
          if (!mounted) return;
          _showForwardFailure(e);
        }
      case MessageAction.report:
        final confirmed = await confirmDialog(
          context,
          title: AppStringKeys.chatReportTitle,
          message: AppStringKeys.chatReportMessage,
          confirmText: AppStringKeys.chatReportConfirm,
          destructive: true,
        );
        if (!mounted || !confirmed) return;
        try {
          await _vm.reportMessage(message);
          if (!mounted) return;
          showToast(context, AppStringKeys.chatReportSent);
        } catch (e) {
          if (!mounted) return;
          showToast(
            context,
            AppStrings.t(AppStringKeys.chatReportFailed, {'value1': e}),
          );
        }
      case MessageAction.hideSender:
        await _hideSender(message);
      case MessageAction.block:
        final confirmed = await confirmDialog(
          context,
          title: AppStringKeys.chatBlockUserTitle,
          message: AppStringKeys.chatBlockUserMessage,
          confirmText: AppStringKeys.chatBlockUserConfirm,
          destructive: true,
        );
        if (!mounted || !confirmed) return;
        try {
          await _vm.blockAndReportSender(message);
          if (!mounted) return;
          showToast(context, AppStringKeys.chatBlockUserDone);
        } catch (e) {
          if (!mounted) return;
          showToast(
            context,
            AppStrings.t(AppStringKeys.chatBlockUserFailed, {'value1': e}),
          );
        }
      case MessageAction.playMuted:
        _playVideo(message, muted: true);
      case MessageAction.addToPlaylist:
        unawaited(showMusicPlaylists(context, addMessage: message));
      case MessageAction.addToProfileMusic:
        await _addToProfileMusic(message);
      case MessageAction.saveAs:
        if (message.contentType == 'messageDocument') {
          await _saveDocumentAs(message);
        } else {
          await _saveMediaToFolder(message);
        }
      case MessageAction.saveToPhotos:
        DateTime? progressShownAt;
        final progressTimer = Timer(const Duration(milliseconds: 500), () {
          if (!mounted) return;
          progressShownAt = DateTime.now();
          showToast(
            context,
            AppStringKeys.chatSavingToPhotos,
            visibleFor: const Duration(milliseconds: 900),
          );
        });
        final result = await MediaLibrarySaver.save(message);
        progressTimer.cancel();
        if (!mounted) return;
        if (progressShownAt case final shownAt?) {
          final remaining =
              const Duration(milliseconds: 1400) -
              DateTime.now().difference(shownAt);
          if (remaining > Duration.zero) await Future<void>.delayed(remaining);
          if (!mounted) return;
        }
        showToast(context, switch (result) {
          MediaLibrarySaveResult.saved => AppStringKeys.chatSavedToPhotos,
          MediaLibrarySaveResult.permissionDenied =>
            AppStringKeys.chatSaveToPhotosPermissionDenied,
          MediaLibrarySaveResult.failed || MediaLibrarySaveResult.unsupported =>
            AppStringKeys.chatSaveToPhotosFailed,
        }, visibleFor: const Duration(seconds: 2));
      case MessageAction.multiSelect:
        _enterSelection(message);
      case MessageAction.pinTodo:
        final pinOptions = await _askPinOptions();
        if (!mounted || pinOptions == null) return;
        try {
          await _vm.pinTodo(
            message,
            notify: pinOptions.notify,
            onlyForSelf: pinOptions.onlyForSelf,
          );
          if (!mounted) return;
          showToastOverlay(
            Overlay.of(context),
            AppStrings.t(AppStringKeys.chatTodoSetSuccess),
          );
        } catch (e) {
          if (!mounted) return;
          showToast(
            context,
            AppStrings.t(AppStringKeys.chatTodoSetFailed, {'value1': e}),
          );
        }
      case MessageAction.unpinTodo:
        try {
          await _vm.unpinTodo(message);
          if (!mounted) return;
          showToastOverlay(
            Overlay.of(context),
            AppStrings.t(AppStringKeys.chatTodoUnsetSuccess),
          );
        } catch (e) {
          if (!mounted) return;
          showToast(
            context,
            AppStrings.t(AppStringKeys.chatTodoUnsetFailed, {'value1': e}),
          );
        }
      case MessageAction.remind:
        final owner = _vm;
        final now = DateTime.now();
        final when = await showOwnedSchedulePicker(
          context: context,
          initial: now.add(const Duration(hours: 1)),
          firstDate: now,
          lastDate: now.add(const Duration(days: 366)),
        );
        if (when == null || !mounted || !identical(owner, _vm)) return;
        try {
          await owner.scheduleReminder(message.id, when);
          if (mounted) {
            showToast(context, AppStringKeys.messageReminderScheduled);
          }
        } catch (error) {
          if (mounted) {
            showToast(
              context,
              AppStrings.t(AppStringKeys.chatSaveFailed, {'value1': error}),
            );
          }
        }
      case MessageAction.save:
        try {
          await _vm.saveToFavorites(message.id);
          if (!mounted) return;
          showToast(context, AppStringKeys.chatSavedToSavedMessages);
        } catch (e) {
          if (!mounted) return;
          showToast(
            context,
            AppStrings.t(AppStringKeys.chatSaveFailed, {'value1': e}),
          );
        }
      case MessageAction.saveSticker:
        final id = message.stickerFileId ?? message.animatedSticker?.id;
        if (id != null) {
          _vm.saveFavoriteSticker(id);
          showToast(context, AppStringKeys.chatStickerAddSuccess);
        }
      case MessageAction.viewStickerSet:
        final sid = message.stickerSetId;
        if (sid != null) _openStickerSet(sid);
      case MessageAction.resend:
        await _resendMessage(message);
      case MessageAction.delete:
        await _performDeleteAction(message);
    }
  }

  Future<void> _saveDocumentAs(ChatMessage message) async {
    final target = _actionSavableDocument;
    if (!_canSaveDocuments ||
        target == null ||
        target != documentSaveTarget(message)) {
      return;
    }
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    final outcome = await DesktopDocumentDownload.saveAs(
      accountSlot: _sessionKey.accountSlot,
      chatId: target.chatId,
      messageId: target.messageId,
      fileId: target.fileId,
      name: target.name,
    );
    final feedback = DesktopDocumentDownload.feedbackFor(outcome);
    if (feedback != null && overlay != null && overlay.mounted) {
      showToastOverlay(
        overlay,
        feedback,
        visibleFor: const Duration(seconds: 2),
      );
    }
  }

  Future<void> _saveMediaToFolder(ChatMessage message) async {
    final progressTimer = Timer(const Duration(milliseconds: 500), () {
      if (!mounted) return;
      showToast(
        context,
        AppStringKeys.chatSavingToPhotos,
        visibleFor: const Duration(milliseconds: 900),
      );
    });
    final outcome = await MediaDownloadService.saveMessageMedia(message);
    progressTimer.cancel();
    if (!mounted) return;
    final feedback = MediaDownloadService.feedbackFor(outcome);
    if (feedback != null) {
      showToast(context, feedback, visibleFor: const Duration(seconds: 2));
    }
  }

  Future<void> _copyMessageImage(ChatMessage message) async {
    final image = message.isPhoto ? message.image : null;
    if (image == null) return;
    try {
      final path = await TdFileCenter.shared.pathFor(
        image,
        accountSlot: _sessionKey.accountSlot,
      );
      final copied =
          path != null &&
          await DesktopClipboardImageService.copyImageFile(File(path));
      if (!copied && mounted) {
        showToast(context, AppStringKeys.messageActionCopyImageFailed);
      }
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.messageActionCopyImageFailed);
      }
    }
  }

  Future<void> _copyMessageLink(ChatMessage message) async {
    try {
      final link = await _vm.messageLink(message.id);
      if (!mounted) return;
      if (link.isEmpty) {
        showToast(context, AppStringKeys.messageActionCopyLinkFailed);
        return;
      }
      await Clipboard.setData(ClipboardData(text: link));
      if (mounted) showToast(context, AppStringKeys.messageLinkCopied);
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.messageActionCopyLinkFailed);
      }
    }
  }

  Future<void> _offerSuggestedPost(ChatMessage message) async {
    final loader = ChannelDirectMessageTopicController(
      chatId: _vm.chatId,
      topicId: 0,
    );
    try {
      final properties = await TdClient.shared.query({
        '@type': 'getMessageProperties',
        'chat_id': _vm.chatId,
        'message_id': message.id,
      });
      if (properties.boolean('can_add_offer') != true &&
          properties.boolean('can_edit_suggested_post_info') != true) {
        if (mounted) {
          showToast(context, AppStringKeys.suggestedPostOfferUnavailable);
        }
        return;
      }
      final limits = await loader.loadLimits();
      if (!mounted) return;
      final draft = await showAppModalSheet<SuggestedPostDraft>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => SuggestedPostComposerSheet(
          limits: limits,
          offerOnly: true,
          initialInfo: message.suggestedPostInfo,
        ),
      );
      if (draft == null || !mounted) return;
      await _vm.addSuggestedPostOffer(
        message.id,
        price: draft.price,
        sendDate: draft.sendDate,
      );
    } catch (error) {
      if (mounted) showErrorToast(context, error);
    } finally {
      loader.dispose();
    }
  }

  Future<void> _hideSender(ChatMessage message) async {
    final senderId = message.senderId;
    if (senderId == null) return;
    final name = _deleteSenderName(message);
    final scope = await showHideSenderDialog(context, name: name);
    if (!mounted || scope == null) return;
    final thisGroup = scope == HideSenderScope.thisGroup;
    HiddenSenderStore.shared.hide(
      HiddenSender(
        senderId: senderId,
        name: name,
        chatId: thisGroup ? _vm.chatId : null,
        chatTitle: thisGroup ? _vm.peerTitle : null,
        hiddenAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      ),
    );
    showToast(
      context,
      AppStrings.t(AppStringKeys.hideSenderDone, {'value1': name}),
    );
  }

  Future<void> _resendMessage(ChatMessage message) async {
    try {
      if (_vm.requiresPaidMessage) {
        final confirmed = await confirmDialog(
          context,
          title: AppStringKeys.composerSendPaidMessageQuestion,
          message: AppStrings.t(AppStringKeys.composerPaidMessageCost, {
            'value1': _vm.paidMessageStarCount,
          }),
          confirmText: AppStringKeys.composerSend,
        );
        if (!confirmed || !mounted) return;
      }
      await _vm.resendMessage(message);
    } catch (error) {
      if (mounted) showErrorToast(context, error);
    }
  }

  Future<void> _performDeleteAction(ChatMessage message) async {
    final options = await _confirmMessageDeleteOptions(message);
    if (!mounted || options == null) return;
    try {
      if (options.reportSpam && !options.blockSender) {
        await _vm.reportMessage(message);
      }
      if (options.blockSender) {
        await _vm.blockAndReportSender(message);
      }
      if (options.deleteAllFromSender) {
        await _vm.deleteMessagesFromSender(message);
      } else if (options.deleteMessage) {
        await _vm.deleteMessage(message.id, forEveryone: options.forEveryone);
      }
      if (!mounted) return;
      showToast(context, AppStringKeys.chatDeleteActionsDone);
    } catch (e) {
      if (!mounted) return;
      showToast(
        context,
        AppStrings.t(AppStringKeys.chatDeleteActionsFailed, {'value1': e}),
      );
    }
  }

  Future<_MessageDeleteOptions?> _confirmMessageDeleteOptions(
    ChatMessage message,
  ) {
    final senderName = _deleteSenderName(message);
    return showGeneralDialog<_MessageDeleteOptions>(
      context: context,
      barrierDismissible: true,
      barrierLabel: AppStrings.t(AppStringKeys.countryPickerCancel),
      barrierColor: Colors.black.withValues(alpha: 0.42),
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (dialogContext, _, _) => _MessageDeleteOptionsDialog(
        canActOnSender: !message.isOutgoing && message.senderId != null,
        canDeleteAllFromSender:
            !message.isOutgoing &&
            message.senderId != null &&
            _vm.canDeleteMessagesBySender,
        senderName: senderName,
        // A message that was never sent is only here.
        peerName: message.isSendFailed ? null : _vm.deletionPeerName,
        deletesForEveryone:
            !message.isSendFailed &&
            (_vm.isGroup || _vm.isChannel || _vm.isSecretChat),
      ),
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return AppMotion.fadeWith(
          context,
          curved,
          move: (child) => ScaleTransition(
            scale: Tween<double>(begin: 0.98, end: 1).animate(curved),
            child: child,
          ),
          child: child,
        );
      },
    );
  }

  bool _canHideSender(ChatMessage message) {
    final senderId = message.senderId;
    return _vm.isGroup &&
        !_vm.isChannel &&
        !message.isOutgoing &&
        !message.isService &&
        senderId != null &&
        senderId != 0 &&
        senderId != _vm.chatId;
  }

  String _deleteSenderName(ChatMessage message) {
    final name = (message.senderName ?? message.senderTitle ?? '').trim();
    if (name.isNotEmpty) return name;
    return AppStrings.t(AppStringKeys.topicChatUsers);
  }

  bool _isEditableMediaMessage(ChatMessage message) =>
      message.contentType == 'messagePhoto' ||
      message.contentType == 'messageVideo' ||
      message.contentType == 'messageAnimation' ||
      message.contentType == 'messageAudio' ||
      message.contentType == 'messageDocument';

  Future<void> _editMessage(ChatMessage message) async {
    if (message.checklist case final checklist?) {
      final result = await Navigator.of(context).push<ChecklistComposerResult>(
        MaterialPageRoute(
          builder: (_) => ChecklistComposerView(
            initialTitle: checklist.title,
            initialTasks: [for (final task in checklist.tasks) task.text],
            initialOthersCanAddTasks: checklist.othersCanAddTasks,
            initialOthersCanMarkTasksAsDone: checklist.othersCanMarkTasksAsDone,
          ),
        ),
      );
      if (!mounted || result == null) return;
      try {
        await _vm.editChecklist(message, result);
      } catch (error) {
        if (mounted) showErrorToast(context, error);
      }
      return;
    }
    if (_isEditableMediaMessage(message)) {
      final action = await showGeneralDialog<_MediaEditAction>(
        context: context,
        barrierDismissible: true,
        barrierLabel: AppStringKeys.countryPickerCancel.l10n(context),
        barrierColor: Colors.black.withValues(alpha: 0.38),
        transitionDuration: const Duration(milliseconds: 170),
        pageBuilder: (_, _, _) =>
            _MediaEditActionDialog(mediaLabel: _mediaLabel(message)),
      );
      if (!mounted || action == null) return;
      switch (action) {
        case _MediaEditAction.edit:
          await _editMessageText(message);
        case _MediaEditAction.replace:
          await _replaceMessageMedia(message);
        case _MediaEditAction.delete:
          await _deleteMessageMedia(message);
      }
      return;
    }
    await _editMessageText(message);
  }

  Future<void> _editMessageText(ChatMessage message) {
    _vm.beginMessageEdit(message);
    return Future.value();
  }

  Future<void> _replaceMessageMedia(ChatMessage message) async {
    OutgoingAttachment? replacement;
    if (message.contentType == 'messagePhoto' ||
        message.contentType == 'messageVideo' ||
        message.contentType == 'messageAnimation') {
      final selection = await AppAssetPicker.pickDetailed(
        context,
        type: AppAssetPickerType.imageAndVideo,
        maxAssets: 1,
      );
      if (!mounted || selection.assets.isEmpty) return;
      final asset = selection.assets.first;
      final file = asset.file;
      final kind = isPickedAssetVideo(file)
          ? OutgoingAttachmentKind.video
          : isPickedAssetGif(file)
          ? OutgoingAttachmentKind.animation
          : OutgoingAttachmentKind.photo;
      replacement = OutgoingAttachment(
        path: file.path,
        kind: kind,
        previewBytes: asset.thumbnailBytes,
        width: asset.width,
        height: asset.height,
      );
    } else {
      final picked = await FilePicker.platform.pickFiles(
        type: message.contentType == 'messageAudio'
            ? FileType.audio
            : FileType.any,
      );
      final path = picked?.files.single.path;
      if (!mounted || path == null) return;
      replacement = OutgoingAttachment(
        path: path,
        kind: message.contentType == 'messageAudio'
            ? OutgoingAttachmentKind.audio
            : OutgoingAttachmentKind.document,
      );
    }
    try {
      await _vm.editMessageMedia(
        message.id,
        replacement,
        caption: _editableMessageText(message),
        entities: [
          for (final entity in message.textEntities) entity.toTdJson(),
        ],
      );
    } catch (e) {
      if (mounted) showErrorToast(context, e);
    }
  }

  Future<void> _deleteMessageMedia(ChatMessage message) async {
    final confirmed = await confirmDialog(
      context,
      title: AppStringKeys.chatDeleteSingleMessageQuestion,
      confirmText: AppStringKeys.chatDelete,
      destructive: true,
    );
    if (!mounted || !confirmed) return;
    try {
      await _vm.deleteMessage(message.id);
    } catch (e) {
      if (mounted) showErrorToast(context, e);
    }
  }

  String _editableMessageText(ChatMessage message) {
    return message.text.trim().isEmpty ? '' : message.text;
  }

  String _mediaLabel(ChatMessage message) => switch (message.contentType) {
    'messagePhoto' => AppStrings.t(AppStringKeys.composerImagePreview),
    'messageVideo' => AppStrings.t(AppStringKeys.chatVideoPlaceholder),
    'messageAnimation' => AppStrings.t(AppStringKeys.tdMessageGif),
    'messageAudio' => AppStrings.t(AppStringKeys.tdMessageMusic),
    _ => AppStrings.t(AppStringKeys.topicPostContentFile),
  };

  void _handleAvatarLongPressAt(ChatMessage message, Rect bounds) {
    final enabled = context.read<ThemeController>().avatarPreviewMenuEnabled;
    if (!enabled || !_vm.isGroup || _vm.isChannel) {
      if (_vm.isGroup && (message.senderName?.isNotEmpty ?? false)) {
        _vm.insertMention(message);
      }
      return;
    }
    unawaited(_showAvatarPreview(message, bounds, secondary: false));
  }

  void _handleAvatarSecondaryTap(ChatMessage message, Rect bounds) {
    if (!isDesktopTargetPlatform(Theme.of(context).platform)) return;
    final enabled = context.read<ThemeController>().avatarPreviewMenuEnabled;
    if (!enabled || !_vm.isGroup || _vm.isChannel) return;
    unawaited(_showAvatarPreview(message, bounds, secondary: true));
  }

  Future<void> _showAvatarPreview(
    ChatMessage message,
    Rect bounds, {
    required bool secondary,
  }) async {
    final accountSlot = _vm.accountSlot;
    final activeSlot = TdClient.shared.activeSlot;
    final senderId = message.senderId;
    final isChat = message.senderIsChat;
    final rawTitle =
        (message.senderName ?? message.senderTitle ?? _vm.peerTitle).trim();
    final title = rawTitle.isEmpty ? _vm.peerTitle : rawTitle;
    final desktop =
        secondary || isDesktopTargetPlatform(Theme.of(context).platform);
    TdFileRef? photo;
    if (!desktop) {
      photo = await _avatarPreviewPhoto(message, senderId, isChat, accountSlot);
      if (!mounted ||
          _vm.accountSlot != accountSlot ||
          TdClient.shared.activeSlot != activeSlot) {
        return;
      }
    }
    var senderChatIsChannel = false;
    if (isChat &&
        senderId != null &&
        senderId != 0 &&
        senderId != widget.chatId) {
      senderChatIsChannel = await _senderChatIsChannel(senderId, accountSlot);
      if (!mounted || _vm.accountSlot != accountSlot) return;
    }
    bool current() => mounted && TdClient.shared.activeSlot == accountSlot;
    final actions = <AvatarPreviewMenuAction>[
      AvatarPreviewMenuAction(
        id: 'profile',
        label: AppStrings.t(AppStringKeys.avatarPreviewOpenProfile),
        icon: HeroAppIcons.circleUser,
        onSelected: () {
          if (!current()) return;
          if (isChat && senderId != null && senderId != widget.chatId) {
            unawaited(
              _openChatInfo(
                chatId: senderId,
                title: title,
                useAppPageRoute: true,
              ),
            );
          } else {
            _openSenderProfile(message);
          }
        },
      ),
    ];
    if (!isChat &&
        senderId != null &&
        senderId > 0 &&
        !message.senderIsDeleted) {
      actions.add(
        AvatarPreviewMenuAction(
          id: 'message',
          label: AppStrings.t(AppStringKeys.profileDetailSendMessage),
          icon: HeroAppIcons.comment,
          onSelected: () {
            if (!current()) return;
            unawaited(
              openChatFromCurrentWindow(
                context,
                chatId: senderId,
                title: title,
              ),
            );
          },
        ),
      );
    }
    if (isChat &&
        senderId != null &&
        senderId != 0 &&
        senderId != widget.chatId) {
      actions.add(
        AvatarPreviewMenuAction(
          id: 'open-chat',
          label: AppStrings.t(
            senderChatIsChannel
                ? AppStringKeys.avatarPreviewOpenChannel
                : AppStringKeys.avatarPreviewOpenGroup,
          ),
          icon: HeroAppIcons.newspaper,
          onSelected: () {
            if (!current()) return;
            unawaited(
              openChatFromCurrentWindow(
                context,
                chatId: senderId,
                title: title,
              ),
            );
          },
        ),
      );
    }
    if (!isChat &&
        _vm.isGroup &&
        (message.senderName?.trim().isNotEmpty ?? false) &&
        senderId != null &&
        senderId > 0) {
      actions.add(
        AvatarPreviewMenuAction(
          id: 'mention',
          label: AppStrings.t(AppStringKeys.avatarPreviewMention),
          icon: HeroAppIcons.at,
          onSelected: () {
            if (!current()) return;
            _vm.insertMention(message);
          },
        ),
      );
    }
    if (senderId != null && senderId != 0) {
      actions.add(
        AvatarPreviewMenuAction(
          id: 'search',
          label: AppStrings.t(AppStringKeys.avatarPreviewSearchMessages),
          icon: HeroAppIcons.magnifyingGlass,
          onSelected: () {
            if (!current()) return;
            if (_isSelecting) _exitSelection();
            _search.openFromSender(
              senderId: senderId,
              name: title,
              isChat: isChat,
            );
          },
        ),
      );
    }
    if (!current()) return;
    if (desktop || photo == null) {
      await showAppAnchoredMenu(
        context: context,
        anchor: bounds,
        actions: [
          for (final action in actions)
            AppMenuAction(
              key: action.id,
              label: action.label,
              icon: action.icon,
              onSelected: action.onSelected,
            ),
        ],
        style: AppAnchoredMenuStyle.header,
      );
      return;
    }
    await showAvatarPreviewOverlay(
      context,
      data: AvatarPreviewData(
        title: title,
        photo: photo,
        isDeleted: message.senderIsDeleted,
        actions: actions,
        accountSlot: accountSlot,
      ),
    );
  }

  Future<TdFileRef?> _avatarPreviewPhoto(
    ChatMessage message,
    int? senderId,
    bool isChat,
    int accountSlot,
  ) async {
    if (isChat && senderId != null && senderId != 0) {
      try {
        final chat = await TdClient.shared.queryForSlot({
          '@type': 'getChat',
          'chat_id': senderId,
        }, accountSlot);
        if (chat.type == 'chat') {
          return TDParse.previewPhoto(chat.obj('photo'));
        }
      } catch (_) {}
      return message.senderPhoto;
    }
    if (!isChat && senderId != null && senderId > 0) {
      try {
        final user = await TdClient.shared.queryForSlot({
          '@type': 'getUser',
          'user_id': senderId,
        }, accountSlot);
        if (user.type == 'user') {
          final photo = TDParse.previewPhoto(user.obj('profile_photo'));
          if (photo != null) return photo;
          try {
            final full = await TdClient.shared.queryForSlot({
              '@type': 'getUserFullInfo',
              'user_id': senderId,
            }, accountSlot);
            for (final key in const [
              'personal_photo',
              'photo',
              'public_photo',
            ]) {
              final fallback = TDParse.previewPhoto(full.obj(key));
              if (fallback != null) return fallback;
            }
          } catch (_) {}
          return null;
        }
      } catch (_) {}
      return message.senderPhoto;
    }
    return message.senderPhoto;
  }

  Future<bool> _senderChatIsChannel(int senderChatId, int accountSlot) async {
    try {
      final chat = await TdClient.shared.queryForSlot({
        '@type': 'getChat',
        'chat_id': senderChatId,
      }, accountSlot);
      final type = chat.obj('type');
      if (type?.type != 'chatTypeSupergroup') return false;
      final inline = type?.boolean('is_channel');
      if (inline != null) return inline;
      final supergroupId = type?.int64('supergroup_id');
      if (supergroupId == null) return false;
      final supergroup = await TdClient.shared.queryForSlot({
        '@type': 'getSupergroup',
        'supergroup_id': supergroupId,
      }, accountSlot);
      return supergroup.boolean('is_channel') ?? false;
    } catch (_) {
      return false;
    }
  }

  void _openSenderProfile(ChatMessage m) {
    if (m.senderIsChat) {
      final senderChatId = m.senderId;
      if (senderChatId == null) return;
      final senderTitle = (m.senderName ?? m.senderTitle ?? _vm.peerTitle)
          .trim();
      final title = senderTitle.isEmpty ? _vm.peerTitle : senderTitle;
      if (senderChatId == widget.chatId) {
        unawaited(_openChatInfo(title: title, useAppPageRoute: true));
        return;
      }
      unawaited(
        openChatFromCurrentWindow(context, chatId: senderChatId, title: title),
      );
      return;
    }
    final uid = m.isOutgoing
        ? _vm.meId
        : (_vm.isGroup ? m.senderId : _vm.peerUserId);
    if (uid == null || uid <= 0) return;
    _openUserProfile(
      uid,
      m.isOutgoing ? _vm.meName : (m.senderName ?? _vm.peerTitle),
    );
  }

  Future<void> _openChatInfo({
    String? title,
    bool useAppPageRoute = false,
    int? chatId,
  }) async {
    final targetChatId = chatId ?? widget.chatId;
    final chatTitle = title ?? _vm.peerTitle;
    // The §1.4 mirror rows act on the OWNING transcript's account, not the
    // store's active one: a stale pane after an account switch must never
    // exclude the other account's chat.
    final accountUserId = allowTelegramTosViolations
        ? _vm.mirrorAccountUserId
        : null;
    final Route<int> route = useAppPageRoute
        ? AppPageRoute<int>(
            pageBuilder: (_, _, _) => ChatInfoView(
              chatId: targetChatId,
              title: chatTitle,
              accountUserId: accountUserId,
            ),
          )
        : MaterialPageRoute<int>(
            builder: (_) => ChatInfoView(
              chatId: targetChatId,
              title: chatTitle,
              accountUserId: accountUserId,
            ),
          );
    final messageId = await Navigator.of(context).push<int>(route);
    if (!mounted || messageId == null) return;
    if (targetChatId != widget.chatId) return;
    await _scrollToMessage(messageId);
  }

  void _handleInfoPressed() {
    final onInfoPressed = widget.onInfoPressed;
    if (onInfoPressed != null) {
      onInfoPressed();
      return;
    }
    unawaited(_openChatInfo());
  }

  void _handleFullInfoPressed() {
    final onOpenFullInfo = widget.onOpenFullInfo;
    if (onOpenFullInfo != null) {
      onOpenFullInfo();
      return;
    }
    unawaited(_openChatInfo());
  }

  void _openPeerProfile() {
    final uid = _vm.peerUserId;
    if (uid == null || uid <= 0) return;
    _openUserProfile(uid, _vm.peerTitle);
  }

  void _openUserProfile(int userId, String name) {
    final onOpenUserProfile = widget.onOpenUserProfile;
    if (onOpenUserProfile != null) {
      onOpenUserProfile(userId, name);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ProfileDetailView(userId: userId, name: name),
      ),
    );
  }

  Future<void> _startRemoteAssist(RemoteAssistMode mode) async {
    final userId = _vm.peerUserId;
    if (userId == null) return;
    await startRemoteAssist(
      context,
      userId: userId,
      name: _vm.peerTitle,
      mode: mode,
    );
  }

  Future<void> _startCall(bool isVideo) async {
    if (isOhosTarget) return;
    if (_vm.isGroup) {
      try {
        await context.read<CallManager>().startGroupCall(
          chatId: _vm.chatId,
          title: _vm.peerTitle,
          isVideo: isVideo,
        );
      } catch (error) {
        if (!mounted) return;
        showErrorToast(context, error);
      }
      return;
    }
    final uid = _vm.peerUserId;
    if (uid == null) {
      showToast(context, AppStringKeys.chatContactCallsOnly);
      return;
    }
    final started = context.read<CallManager>().startCall(uid, isVideo);
    if (started != CallStartResult.started && mounted) {
      showToast(
        context,
        started == CallStartResult.unsupported
            ? AppStringKeys.callsUnavailableOnDesktop
            : AppStringKeys.callAlreadyInProgress,
      );
    }
  }

  List<ChatMessage> _messagesForForward(ChatMessage message) {
    if (message.mediaAlbumId == 0 ||
        !context.read<ThemeController>().groupImageMessages) {
      return [message];
    }
    for (final entry in _transcriptEntries(true)) {
      if (entry.isImageGroup &&
          entry.messages.any((candidate) => candidate.id == message.id)) {
        return entry.messages;
      }
    }
    return [message];
  }

  Future<void> _forwardMessage(ChatMessage message) async {
    if (!_vm.canForwardContent && !_protectedCopyEnabled) {
      _showForwardFailure(const ForwardBlockedException());
      return;
    }
    final messages = _messagesForForward(message);
    await _openForwardPicker(
      messages: messages,
      protectedCopy: _protectedCopyEnabled,
    );
  }

  void _showForwardFailure(Object error) {
    showToast(
      context,
      isForwardProtectedError(error)
          ? AppStringKeys.chatForwardProtected
          : AppStrings.t(AppStringKeys.chatForwardFailed, {'value1': error}),
    );
  }

  ChatWallpaper? _effectiveWallpaper() {
    if (!_themingEnabled) return null;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final chatWallpaper = _wallpaperController.wallpaperFor(
      widget.chatId,
      dark: dark,
    );
    if (chatWallpaper != null) return chatWallpaper;
    final defaultWallpaper = _wallpaperController.defaultWallpaper(dark: dark);
    if (defaultWallpaper != null) {
      return _wallpaperController.resolvedWallpaper(defaultWallpaper);
    }
    final globalChatWallpaper = _wallpaperController.globalThemeWallpaperFor(
      dark: dark,
    );
    final cloudWallpaper = _resolvedCloudTheme?.wallpaper;
    if (cloudWallpaper != null) {
      return _wallpaperController.resolvedWallpaper(cloudWallpaper);
    }
    return globalChatWallpaper == null
        ? null
        : _wallpaperController.resolvedWallpaper(globalChatWallpaper);
  }

  /// Markdown detection over the messages about to be forwarded: the picker

  /// offers the render option when any message carries convertible markers and

  /// pre-checks it when at least one looks like authored Markdown.

  /// Protected-source forwarding entry. When the kept-messages toggle is on,

  /// the regular flow runs and ChatViewModel.forwardMany internally re-sends

  /// as a copy; the UI only swaps the failure toast for the migration toast.

  bool get _protectedCopyEnabled =>
      _vm.hasProtectedContent &&
      MessageHistorySettings.shared.forwardProtectedAsCopy;
  void _showProtectedCopyResult(ProtectedForwardPlan? plan) {
    if (!mounted || plan == null) return;
    if (plan.skippedIds.isNotEmpty) {
      showToast(
        context,
        AppStrings.t(AppStringKeys.keptForwardCopyPartToast, {
          'value1': plan.copiedCount,
          'value2': plan.skippedIds.length,
        }),
      );
    }
  }

  /// The topic [message] belongs to, or null when it is attributable to

  /// none. TDLib omits `topic_id` on General messages of a forum supergroup,

  /// which is why the fallback is the General topic id there. A bot topic

  /// chat has no General topic, so an unattributed message (topics traffic

  /// predating the bot's toggle, say) belongs to no section rather than to a

  /// bucket that cannot exist.

  /// The display data for a topic section header.

  ///

  /// The loaded topic page carries the name and icon; a topic outside that

  /// page still resolves through the shared index, which live topic traffic

  /// keeps current. Both can miss for a topic this session never listed, so

  /// the label falls back to a generic one — the icon and the tap target keep

  /// Whether a topic section header belongs above [index].

  ///

  /// Mirrors Telegram iOS: the header marks the boundary where the topic

  /// changes, so a run of same-topic messages carries exactly one header.

  /// Service messages never carry one — a join/pin event is not attributable

  /// to a topic — and they do not break a run either: the comparison skips

  /// back over them, because TDLib reports them without a topic and a naive

  /// read would file them under General and repeat the header after them.

  /// A bot chat's unattributed messages are the same: no header, no run

  /// break. The very first attributable message starts a section, since

  /// nothing above it can carry one.

  /// Header-bar launcher for a bot's menu mini app (mirrors the composer's

  /// former pill action).

  /// Opens a link as this transcript, even though the State's context is above

  /// its [InternalChatLinkScope]: the scope's target is re-supplied so the

  /// navigation request carries the owning chat and account.

  /// Whether the mirror holds an edit trail for this message (compile-time

  /// gated): the long-press menu then offers the revision sheet.

  bool _actionTargetHasEdits(ChatMessage message) {
    if (!allowTelegramTosViolations) return false;
    final entry = _vm.mirrorEntryForMessage(message);
    return entry != null && entry.events.isNotEmpty;
  }

  Future<void> _openMessageEdits(ChatMessage message) async {
    final entry = message.mirrorEntry ?? _vm.mirrorEntryForMessage(message);
    if (entry == null || entry.events.isEmpty) return;
    await Navigator.of(context).push(
      AppPageRoute<void>(
        pageBuilder: (_, _, _) => MessageHistoryRevisionView(entry: entry),
      ),
    );
  }

  /// Drops a ghost bubble's kept copy (Telegram §1.4 mirror action).

  void _removeMirrorEntry(ChatMessage message) {
    final entry = message.mirrorEntry;
    if (entry == null) return;
    MessageHistoryStore.shared.deleteEntry(entry);
    showToast(
      context,
      AppStringKeys.historyRemovedFromMirrorToast.l10n(context),
    );
  }

  /// The reference client asks before a message is pinned (ChatActivity `OPTION_PIN`):
  /// a centred dialog whose checkbox decides whether everyone is notified.
  ///
  /// Groups and supergroups default to notifying all members. A broadcast
  /// channel pins silently and has no choice to make. A private chat pins
  /// only on this account unless "also pin for the peer" is ticked, which is
  /// The reference client's `PinAlsoFor` checkbox mapped to TDLib `only_for_self`.
  Future<({bool notify, bool onlyForSelf})?> _askPinOptions() async {
    final groupPin = _vm.isGroup;
    final privatePin = !_vm.isGroup && !_vm.isChannel;
    final peerTitle = _vm.displayTitle.trim();
    var notify = groupPin;
    var alsoForPeer = false;
    final confirmed = await showAppConfirmDialog(
      context,
      title: AppStrings.t(AppStringKeys.chatPinDialogTitle),
      message: AppStrings.t(AppStringKeys.chatPinDialogMessage),
      confirmText: AppStrings.t(AppStringKeys.messageActionSetTodo),
      content: groupPin || (privatePin && peerTitle.isNotEmpty)
          ? _PinDialogChoices(
              notify: notify,
              showNotify: groupPin,
              alsoForLabel: privatePin && peerTitle.isNotEmpty
                  ? AppStrings.t(AppStringKeys.chatPinAlsoFor, {
                      'value1': peerTitle,
                    })
                  : null,
              alsoForPeer: alsoForPeer,
              onNotifyChanged: (value) => notify = value,
              onAlsoForChanged: (value) => alsoForPeer = value,
            )
          : null,
    );
    if (!confirmed) return null;
    return (notify: notify, onlyForSelf: privatePin && !alsoForPeer);
  }
}

/// The two checkboxes the reference client puts inside its pin dialog. A StatefulWidget
/// rather than a rebuild-free builder: the dialog lives in its own route, so
/// the toggles must repaint themselves.
class _PinDialogChoices extends StatefulWidget {
  const _PinDialogChoices({
    required this.notify,
    required this.showNotify,
    required this.alsoForPeer,
    required this.onNotifyChanged,
    required this.onAlsoForChanged,
    this.alsoForLabel,
  });

  final bool notify;
  final bool showNotify;
  final bool alsoForPeer;
  final ValueChanged<bool> onNotifyChanged;
  final ValueChanged<bool> onAlsoForChanged;
  final String? alsoForLabel;

  @override
  State<_PinDialogChoices> createState() => _PinDialogChoicesState();
}

class _PinDialogChoicesState extends State<_PinDialogChoices> {
  late bool _notify = widget.notify;
  late bool _alsoForPeer = widget.alsoForPeer;

  void _setNotify(bool value) {
    setState(() => _notify = value);
    widget.onNotifyChanged(value);
  }

  void _setAlsoForPeer(bool value) {
    setState(() => _alsoForPeer = value);
    widget.onAlsoForChanged(value);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final alsoForLabel = widget.alsoForLabel;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.showNotify)
          _choiceRow(
            context,
            key: const ValueKey('pin-dialog-notify'),
            label: AppStrings.t(AppStringKeys.chatPinNotifyMembers),
            value: _notify,
            color: c.textPrimary,
            onChanged: _setNotify,
          ),
        if (alsoForLabel != null)
          _choiceRow(
            context,
            key: const ValueKey('pin-dialog-also-for'),
            label: alsoForLabel,
            value: _alsoForPeer,
            color: c.textPrimary,
            onChanged: _setAlsoForPeer,
          ),
      ],
    );
  }

  Widget _choiceRow(
    BuildContext context, {
    required Key key,
    required String label,
    required bool value,
    required Color color,
    required ValueChanged<bool> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        key: key,
        children: [
          AppCheckbox(value: value, onChanged: onChanged),
          const SizedBox(width: 10),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onChanged(!value),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  label,
                  style: AppTextStyle.body(color).copyWith(height: 1.3),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Double-tap on a message: the incoming/outgoing choice from the chat-view
/// settings, ported from the reference client `ChatActivity.hasDoubleTap` /
/// `onDoubleTap`.
extension _ChatViewDoubleTap on _ChatViewState {
  /// The recognizer's callback for [message], or null when the double tap is
  /// off (or this message cannot run the chosen action). Null keeps the single
  /// tap immediate — Flutter only waits out the double-tap timeout when a
  /// recognizer exists.
  VoidCallback? _doubleTapCallback(ChatMessage message) {
    final theme = context.read<ThemeController>();
    final action = message.isOutgoing
        ? theme.doubleTapOutgoing
        : theme.doubleTapIncoming;
    if (action == MessageDoubleTapAction.none) return null;
    if (!_doubleTapActionAvailable(action, message)) return null;
    return () => unawaited(_runDoubleTap(action, message));
  }

  bool _doubleTapActionAvailable(
    MessageDoubleTapAction action,
    ChatMessage message,
  ) {
    final canForward =
        _vm.canForwardContent || (_protectedCopyEnabled && !message.isService);
    // The reference client refuses a double tap on service traffic except the delete
    // path, which is the only menu item a call log offers.
    if (message.isService || message.isCall) {
      return action == MessageDoubleTapAction.delete;
    }
    return switch (action) {
      MessageDoubleTapAction.none => false,
      MessageDoubleTapAction.sendReaction => !message.isContentRestricted,
      MessageDoubleTapAction.translate =>
        _hasAvailableTranslationOption &&
            _translationSourceText(message).trim().isNotEmpty,
      MessageDoubleTapAction.reply =>
        _vm.canSendMessages || (_vm.isChannel && _vm.hasLinkedDiscussion),
      MessageDoubleTapAction.save => true,
      MessageDoubleTapAction.repeat => canForward,
      MessageDoubleTapAction.edit =>
        message.isOutgoing && _doubleTapMessageIsEditable(message),
      MessageDoubleTapAction.delete => true,
      MessageDoubleTapAction.forward => canForward,
      MessageDoubleTapAction.saveToPhotos =>
        message.isPhoto || message.video != null,
    };
  }

  bool _doubleTapMessageIsEditable(ChatMessage message) =>
      message.contentType == 'messageText' ||
      message.contentType == 'messageRichMessage' ||
      message.contentType == 'messageChecklist' ||
      _isEditableMediaMessage(message);

  Future<void> _runDoubleTap(
    MessageDoubleTapAction action,
    ChatMessage message,
  ) async {
    switch (action) {
      case MessageDoubleTapAction.none:
        return;
      case MessageDoubleTapAction.sendReaction:
        // The first configured quick reaction, the same slot the reference client sends
        // from `getDoubleTapReaction()`.
        final configured = effectiveQuickReactions(
          context.read<ThemeController>().quickReactions,
          allowCustomEmoji: true,
        );
        final choice = configured.isEmpty
            ? defaultQuickReactions.first
            : configured.first;
        unawaited(
          _sendReaction(
            () => choice.isCustom
                ? _vm.addCustomReaction(message.id, choice.customEmojiId)
                : _vm.addReaction(message.id, choice.emoji),
          ),
        );
      case MessageDoubleTapAction.translate:
        unawaited(_perform(MessageAction.translate, message));
      case MessageDoubleTapAction.reply:
        unawaited(_perform(MessageAction.reply, message));
      case MessageDoubleTapAction.save:
        unawaited(_perform(MessageAction.save, message));
      case MessageDoubleTapAction.repeat:
        unawaited(_perform(MessageAction.repeat, message));
      case MessageDoubleTapAction.edit:
        unawaited(_perform(MessageAction.edit, message));
      case MessageDoubleTapAction.delete:
        unawaited(_perform(MessageAction.delete, message));
      case MessageDoubleTapAction.forward:
        unawaited(_perform(MessageAction.forward, message));
      case MessageDoubleTapAction.saveToPhotos:
        unawaited(_perform(MessageAction.saveToPhotos, message));
    }
    await AppHaptics.tap();
  }
}

/// A gallery's media and, per item, its motion variant (a video's own file).
class _ViewerGallery {
  _ViewerGallery({required this.messages, required this.animations});

  final List<ChatMessage> messages;
  final List<TdFileRef?> animations;
}
