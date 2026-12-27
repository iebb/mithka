//  chat_view_header_menu.dart
//
//  The header menu button and the chat command column it opens.
//  One menu button carries every chat command; the header keeps no
//  per-action buttons of its own.
//

part of 'chat_view.dart';

/// The chat's menu button — the header's `☰`, the reference client's `headerItem`.
///
/// It used to be the details page's door; the title took that job so this one
/// could carry every chat command in one predictable place. The glyph is the
/// three-bar action-bar menu, exactly the control the reference client puts at the far
/// right of a chat header.
class _ChatHeaderMenuButton extends StatelessWidget {
  const _ChatHeaderMenuButton({required this.onPressed});

  /// Receives the button's global rect so the menu hangs off it.
  final ValueChanged<Rect> onPressed;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return DesktopTooltip(
      message: AppStringKeys.chatMenu.l10n(context),
      child: AppInteractiveSurface(
        key: const ValueKey('chatHeaderMenu'),
        semanticLabel: AppStringKeys.chatMenu.l10n(context),
        onTap: () {
          final box = context.findRenderObject() as RenderBox?;
          if (box == null || !box.hasSize) return;
          onPressed(box.localToGlobal(Offset.zero) & box.size);
        },
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: SizedBox(
          width: math.max(44, AppMetric.hitTarget),
          height: math.max(44, AppMetric.hitTarget),
          child: Center(
            child: AppIcon(
              HeroAppIcons.bars,
              size: AppIconSize.nav,
              color: c.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}

extension _ChatViewHeaderMenu on _ChatViewState {
  /// The chat's overflow button — the reference client's `⋮` action-bar item — and the
  /// column it opens.
  ///
  /// The column mirrors the reference client's `chat_menu_options` block for block:
  /// search and the pinned-message browser on top, then the chat commands
  /// (mute with its duration chooser, translation, linked chat, direct
  /// messages, calls, auto-delete), then management for an admin, then the
  /// transcript jumps (to the beginning, to a typed message id), and finally
  /// the destructive tail. Search leads because it used to hold its own
  /// header glyph; a menu that pushes the most-used command to the bottom
  /// reads backwards. Theme and wallpaper stay in the details page — the
  /// header column keeps to what acts on the conversation itself.

  /// The menu exists only when the chat offers at least one command: a join
  /// screen with nothing to act on shows no button.
  bool get _showsChatMenu => _chatHeaderMenuActions().isNotEmpty;

  /// Where the header's details control used to go: the side panel on a phone
  /// layout, the full info page on a wide one. The title tap uses the same
  /// path, so both platforms keep their own presentation.
  void _openChatDetails() {
    if (widget.onOpenFullInfo != null) {
      _handleFullInfoPressed();
      return;
    }
    _handleInfoPressed();
  }

  Future<void> _openSavedTags() async {
    final owner = _vm;
    final messageId = await showSavedTagsDialog(
      context,
      query: forwardQueryForOwner(
        TdClient.shared,
        accountSlot: owner.accountSlot,
        clientId: owner.accountClientIdForForwarding,
      ),
    );
    if (!mounted || owner != _vm || messageId == null) return;
    await _scrollToMessage(messageId, alignment: 0.38, forceAlignment: true);
  }

  /// Opens the topic list the way the chat title's chevron promises: a
  /// sidebar-placement shell whose list the user dismissed gets it back;
  /// every other shell picks from the sheet.
  void _openTopicList() {
    final host = _topicListOverlaid ? _shellTopicListHost : null;
    if (host != null && host.listHidden) {
      host.showList();
      return;
    }
    unawaited(_showTopicSelector());
  }

  /// The reference client offers the chat-level translate command only where the
  /// classifier found the chat worth translating; a chat already in the
  /// target language, or one whose language is still unknown, carries no
  /// Translate entry (turning an active translation off always stays
  /// reachable). The entry also stays after the suggestion bar is dismissed —
  /// The reference client moves the command into the ⋮ menu when its bar is hidden, so
  /// hiding the bar never removes the only way back.
  bool get _canToggleChatTranslation =>
      _hasAvailableTranslationOption &&
      _chatTranslationSupported &&
      _translation.translateChats &&
      _hasIncomingTranslatableMessages &&
      (_automaticTranslationEnabled || _chatNeedsTranslation);

  String get _chatDisplayTitle =>
      _vm.peerTitle.isEmpty ? widget.title : _vm.peerTitle;

  Future<void> _showChatHeaderMenu(Rect anchor) async {
    final actions = _chatHeaderMenuActions();
    if (actions.isEmpty) return;
    await showAppAnchoredMenu(
      context: context,
      anchor: anchor,
      actions: actions,
      // The column belongs to the button it hangs from, the way the reference client
      // anchors an action-bar submenu.
      gap: AppSpacing.xs,
      style: AppAnchoredMenuStyle.header,
    );
  }

  /// The commands this chat offers from its header menu, in the order the
  /// column draws them.
  List<AppMenuAction> _chatHeaderMenuActions() {
    final topic = _topicById(widget.forumTopicId);
    final canCallPeer =
        callsAvailableIn(context) &&
        !_vm.isGroup &&
        !_vm.peerIsBot &&
        !_vm.isSavedMessages &&
        !_vm.isSecretChat &&
        _vm.canCallPeer;
    final canVideoCallPeer = canCallPeer && _vm.canVideoCallPeer;
    final canChangeAutoDelete = !_vm.isGroup && !_vm.isSavedMessages;
    // A secret chat's timer is its encrypted message lifetime (seconds to a
    // week, the reference client's MessageLifetime); a cloud chat keeps the days-long
    // auto-delete presets.
    final autoDeleteOptions = _vm.isSecretChat
        ? [
            for (final seconds in kSecretChatTtlOptions)
              (TDParse.formatDuration(seconds), seconds),
          ]
        : [
            (AppStrings.t(AppStringKeys.chatInfoAutoDeleteOff), 0),
            (AppStrings.t(AppStringKeys.chatInfoAutoDeleteOneDay), 86400),
            (AppStrings.t(AppStringKeys.chatInfoAutoDeleteSevenDays), 604800),
            (AppStrings.t(AppStringKeys.chatInfoAutoDeleteOneMonth), 2592000),
          ];
    final canManageGroup = _vm.isGroup && _vm.canManageGroup;
    final canLeave =
        _vm.isGroup &&
        _vm.isMember &&
        !_vm.isChatCreator &&
        !_vm.isSavedMessages;
    final canDeleteChat = !_vm.isGroup && !_vm.isSavedMessages;
    final canCloseTopic =
        topic != null && !topic.isClosed && _vm.canCloseTopic(topic);
    // A chat the user has not joined has no appearance of its own to set and
    // no history to clear: its menu carries only the commands that read the
    // chat (search, pinned, translation), never the ones that change it.
    final inChat = _vm.isMember || !_vm.isGroup;
    return [
      if (_canSearchMessages)
        AppMenuAction(
          key: 'search',
          label: AppStrings.t(AppStringKeys.chatSearchInThisChat),
          icon: HeroAppIcons.magnifyingGlass,
          onSelected: _openSearch,
        ),
      if (_vm.isSavedMessages && _vm.meIsPremium)
        AppMenuAction(
          key: 'saved-tags',
          label: AppStrings.t(AppStringKeys.savedTags),
          icon: HeroAppIcons.hashtag,
          onSelected: () => unawaited(_openSavedTags()),
        ),
      if (_vm.pinnedMessage != null)
        AppMenuAction(
          key: 'pinned-messages',
          label: AppStrings.t(AppStringKeys.chatInfoPinnedHighlights),
          icon: HeroAppIcons.pin,
          onSelected: () => unawaited(_openPinnedMessages()),
        ),
      // Saved messages and a secret chat have nothing to silence; a chat the
      // user has not joined has no subscription to mute either.
      if (_vm.isMember && !_vm.isSecretChat && !_vm.isSavedMessages)
        AppMenuAction(
          key: 'mute',
          label: AppStrings.t(
            _vm.isMuted ? AppStringKeys.chatUnmute : AppStringKeys.chatMute,
          ),
          icon: _vm.isMuted ? HeroAppIcons.bell : HeroAppIcons.bellSlash,
          sectionStart: true,
          // A muted chat unmutes on the tap, like the reference client; a live one opens
          // the durations as a submenu of this same card, so the command and
          // its lengths stay one control instead of a sheet on top of a menu.
          onSelected: _vm.isMuted ? () => unawaited(_vm.setMuteFor(0)) : null,
          children: _vm.isMuted
              ? null
              : [
                  for (final option in const [
                    (AppStringKeys.chatMuteFor1Hour, 60 * 60),
                    (AppStringKeys.chatMuteFor8Hours, 8 * 60 * 60),
                    (AppStringKeys.chatMuteFor2Days, 2 * 24 * 60 * 60),
                    (AppStringKeys.chatMuteForever, 2147483647),
                  ])
                    AppMenuAction(
                      key: 'mute-${option.$2}',
                      label: AppStrings.t(option.$1),
                      onSelected: () => unawaited(_vm.setMuteFor(option.$2)),
                    ),
                  AppMenuAction(
                    key: 'mute-until',
                    label: AppStrings.t(
                      AppStringKeys.messageSendOptionsChooseDate,
                    ),
                    onSelected: () => unawaited(_muteUntil()),
                  ),
                ],
        ),
      if (_vm.isMember && !_vm.isSecretChat && !_vm.isSavedMessages)
        AppMenuAction(
          key: 'chat-sound',
          icon: HeroAppIcons.volumeHigh,
          label: AppStrings.t(AppStringKeys.notificationSound),
          onSelected: () => unawaited(_chooseTone()),
        ),
      if (_canToggleChatTranslation)
        AppMenuAction(
          key: 'translate',
          label: _automaticTranslationEnabled
              ? AppStrings.t(AppStringKeys.chatTranslationShowOriginal)
              : AppStrings.t(AppStringKeys.chatTranslationTranslateTo, {
                  'value1': _translation.targetLanguageLabel.l10n(context),
                }),
          icon: HeroAppIcons.language,
          onSelected: _toggleAutomaticTranslation,
        ),
      if (_vm.linkedDiscussionChatId != 0)
        AppMenuAction(
          key: 'linked-chat',
          label: AppStrings.t(
            _vm.isChannel
                ? AppStringKeys.groupAdminDiscussionGroup
                : AppStringKeys.chatLinkedChannel,
          ),
          icon: HeroAppIcons.users,
          onSelected: () =>
              unawaited(_openChannelLinkedChat(_vm.linkedDiscussionChatId)),
        ),
      if (_vm.hasDirectMessagesGroup && !_vm.isDirectMessagesGroup)
        AppMenuAction(
          key: 'direct-messages',
          label: AppStrings.t(AppStringKeys.channelDirectMessages),
          icon: HeroAppIcons.message,
          onSelected: () =>
              unawaited(_openChannelLinkedChat(_vm.directMessagesChatId)),
        ),
      if (canCallPeer)
        AppMenuAction(
          key: 'call',
          label: AppStrings.t(AppStringKeys.composerVoiceCall),
          icon: HeroAppIcons.phone,
          onSelected: () => unawaited(_startCall(false)),
        ),
      if (canVideoCallPeer)
        AppMenuAction(
          key: 'video-call',
          label: AppStrings.t(AppStringKeys.composerVideoCall),
          icon: HeroAppIcons.video,
          onSelected: () => unawaited(_startCall(true)),
        ),
      if (canCallPeer && remoteAssistAvailableIn(context))
        AppMenuAction(
          key: 'remote-assist',
          label: AppStrings.t(AppStringKeys.remoteAssistTitle),
          icon: HeroAppIcons.computer,
          children: [
            AppMenuAction(
              key: 'remote-assist-request',
              label: AppStrings.t(AppStringKeys.remoteAssistRequestControl),
              onSelected: () =>
                  unawaited(_startRemoteAssist(RemoteAssistMode.control)),
            ),
            AppMenuAction(
              key: 'remote-assist-invite',
              label: AppStrings.t(AppStringKeys.remoteAssistInvite),
              onSelected: () =>
                  unawaited(_startRemoteAssist(RemoteAssistMode.invite)),
            ),
          ],
        ),
      if (canChangeAutoDelete)
        AppMenuAction(
          key: 'auto-delete',
          label: AppStrings.t(
            _vm.isSecretChat
                ? AppStringKeys.secretChatSelfDestructTitle
                : AppStringKeys.chatInfoAutoDeleteMessages,
          ),
          icon: _vm.isSecretChat ? HeroAppIcons.lock : HeroAppIcons.clock,
          // Same split as mute: the lengths are a page of this card, not a
          // sheet over it.
          children: [
            for (final option in autoDeleteOptions)
              AppMenuAction(
                key: 'auto-delete-${option.$2}',
                label: option.$1,
                onSelected: () =>
                    unawaited(_vm.setMessageAutoDeleteTime(option.$2)),
              ),
          ],
        ),
      if (canManageGroup)
        AppMenuAction(
          key: 'manage',
          label: AppStrings.t(AppStringKeys.chatInfoManageGroup),
          icon: HeroAppIcons.users,
          sectionStart: true,
          onSelected: _openGroupManagement,
        ),
      if (_vm.hasOlderHistory)
        AppMenuAction(
          key: 'to-beginning',
          label: AppStrings.t(AppStringKeys.chatToBeginning),
          icon: HeroAppIcons.arrowUp,
          sectionStart: true,
          onSelected: () => unawaited(_jumpToBeginning()),
        ),
      if (inChat)
        AppMenuAction(
          key: 'go-to-message',
          label: AppStrings.t(AppStringKeys.chatGoToMessage),
          icon: HeroAppIcons.arrowRight,
          onSelected: () => unawaited(_goToMessageFromMenu()),
        ),
      // The viewer is an entry point to shipped data, so it follows the
      // master switch: with recording off there is nothing to browse and the
      // row is not shown at all (a build without the compile-time gate never
      // reaches it either — [enableAll] folds that in).
      if (inChat &&
          allowTelegramTosViolations &&
          MessageHistorySettings.shared.enableAll)
        AppMenuAction(
          key: 'kept-messages',
          label: AppStrings.t(AppStringKeys.historyTitle),
          icon: HeroAppIcons.archiveBox,
          onSelected: _openKeptMessages,
        ),
      if (inChat && _vm.canClearHistory)
        AppMenuAction(
          key: 'clear-history',
          label: AppStrings.t(AppStringKeys.chatInfoClearHistory),
          icon: HeroAppIcons.circleMinus,
          destructive: true,
          sectionStart: true,
          onSelected: () => unawaited(_clearHistoryFromMenu()),
        ),
      if (canLeave)
        AppMenuAction(
          key: 'leave',
          label: AppStrings.t(
            _vm.isChannel
                ? AppStringKeys.topicChatLeaveChannel
                : AppStringKeys.chatInfoLeaveGroup,
          ),
          icon: HeroAppIcons.rightFromBracket,
          destructive: true,
          onSelected: () => unawaited(_leaveFromMenu()),
        ),
      if (canDeleteChat)
        AppMenuAction(
          key: 'delete-chat',
          label: AppStrings.t(AppStringKeys.chatDeleteChat),
          icon: HeroAppIcons.trash,
          destructive: true,
          onSelected: () => unawaited(_deleteChatFromMenu()),
        ),
      if (canCloseTopic)
        AppMenuAction(
          key: 'close-topic',
          label: AppStrings.t(AppStringKeys.topicChatCloseTopic),
          icon: HeroAppIcons.lock,
          sectionStart: true,
          onSelected: () => unawaited(_toggleTopicClosed(topic)),
        ),
    ];
  }

  Future<void> _muteUntil() async {
    final owner = _vm;
    final now = DateTime.now();
    final end = await showOwnedSchedulePicker(
      context: context,
      initial: now.add(const Duration(hours: 1)),
      firstDate: now,
      lastDate: now.add(const Duration(days: 366)),
    );
    if (!mounted || end == null || !identical(owner, _vm)) return;
    final seconds = end.difference(DateTime.now()).inSeconds;
    if (seconds > 0) await owner.setMuteFor(seconds);
  }

  Future<void> _chooseTone() async {
    final owner = _vm;
    try {
      final tones = await owner.notificationTones();
      if (!mounted || !identical(owner, _vm)) return;
      final choice = await showGeneralDialog<({int? id, bool upload})>(
        context: context,
        barrierDismissible: true,
        barrierLabel: AppStringKeys.confirmCancel.l10n(context),
        pageBuilder: (dialog, _, _) => AppDialogSurface(
          title: AppStringKeys.notificationSound.l10n(dialog),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final entry in <int?, String>{
                null: AppStringKeys.editProfileDefault.l10n(dialog),
                0: AppStringKeys.notificationExceptionSoundOff.l10n(dialog),
                ...tones.tones,
              }.entries)
                AppInteractiveSurface(
                  semanticLabel: entry.value,
                  selected: tones.selected == entry.key,
                  onTap: () =>
                      Navigator.of(dialog).pop((id: entry.key, upload: false)),
                  child: SizedBox(
                    height: 44,
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            entry.value,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (tones.selected == entry.key)
                          AppIcon(
                            HeroAppIcons.check,
                            size: 18,
                            color: AppTheme.brand,
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          actions: [
            AppDialogAction(
              label: AppStringKeys.confirmCancel.l10n(dialog),
              onTap: () => Navigator.of(dialog).pop(),
            ),
            AppDialogAction(
              label: AppStringKeys.uploadTone.l10n(dialog),
              onTap: () =>
                  Navigator.of(dialog).pop((id: null as int?, upload: true)),
            ),
          ],
        ),
      );
      if (!mounted || choice == null || !identical(owner, _vm)) return;
      if (!choice.upload) {
        await owner.changeTone(id: choice.id);
        return;
      }
      final picked = await FilePicker.platform.pickFiles(type: FileType.audio);
      final path = picked?.files.singleOrNull?.path;
      if (path != null && mounted && identical(owner, _vm)) {
        await owner.changeTone(uploadPath: path);
      }
    } catch (_) {
      if (mounted) showToast(context, AppStringKeys.archiveSettingsSaveFailed);
    }
  }

  void _openGroupManagement() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GroupManagementView(
          chatId: _vm.chatId,
          title: _chatDisplayTitle,
          isChannel: _vm.isChannel,
        ),
      ),
    );
  }

  void _openKeptMessages() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MessageHistoryView(chatId: _vm.chatId),
      ),
    );
  }

  /// Opens the chat's pinned-message browser — the same page the details view
  /// links to.
  Future<void> _openPinnedMessages() async {
    // The reference client opens MODE_PINNED inside the chat: a tap on a
    // pinned bubble closes the list and scrolls the open transcript there.
    // The page returns the message id, or [PinnedMessagesExit.hide] when the
    // bottom bar's "Hide pinned messages" was used.
    final result = await Navigator.of(context).push<Object>(
      AppPageRoute<Object>(
        pageBuilder: (_, _, _) => PinnedMessagesView(
          chatId: _vm.chatId,
          title: _chatDisplayTitle,
          onReply: _beginSwipeReply,
          onForward: (message) => unawaited(_forwardMessage(message)),
        ),
      ),
    );
    if (!mounted || result == null) return;
    if (result is int) {
      await _scrollToMessage(result, forceAlignment: true);
      return;
    }
    if (result == PinnedMessagesExit.hide) _vm.dismissPinned();
  }

  /// The reference client's "to the beginning": the chat's very first message. TDLib
  /// keeps message ids positive per chat, so id 1 is the oldest one, and the
  /// transcript loads the page around it if it is not in memory.
  ///
  /// Inside a topic the transcript only holds that topic's messages, so the
  /// chat's id 1 is not reachable from it — a topic's id *is* its first
  /// message's id (1 for the General topic), which is the oldest row the
  /// topic's history can return.
  Future<void> _jumpToBeginning() {
    final topicId = widget.forumTopicId;
    final target = topicId == null || topicId <= 0 ? 1 : topicId;
    return _scrollToMessage(target, forceAlignment: true);
  }

  /// The reference client's "Go To": prompt for a message id and land on it. The
  /// transcript pages around the id, so it works for messages it has not
  /// loaded yet; an id that does not exist simply navigates nowhere.
  Future<void> _goToMessageFromMenu() async {
    final input = await showAppTextEntryDialog(
      context,
      title: AppStrings.t(AppStringKeys.chatGoToMessage),
      actionLabel: AppStrings.t(AppStringKeys.confirmOk),
      hint: AppStrings.t(AppStringKeys.chatGoToMessageHint),
      keyboardType: TextInputType.number,
      allowEmpty: false,
    );
    if (!mounted || input == null) return;
    final messageId = int.tryParse(input.trim());
    if (messageId == null || messageId <= 0) return;
    await _scrollToMessage(messageId, forceAlignment: true);
  }

  /// Clears this chat's history for this account and leaves the chat on
  /// screen, emptied — the details page's flow, reachable from the menu.
  Future<void> _clearHistoryFromMenu() async {
    final confirmed = await showTwoStepClearHistoryDialog(
      context,
      chatTitle: _chatDisplayTitle,
    );
    if (!mounted || !confirmed) return;
    try {
      await clearChatHistoryForSelf(
        chatId: _vm.chatId,
        query: TdClient.shared.query,
      );
      TdClient.shared.emitLocalUpdate({
        '@type': 'mithkaChatHistoryCleared',
        'chat_id': _vm.chatId,
      });
    } catch (error) {
      if (!mounted) return;
      showToast(context, _chatRemovalErrorText(error));
    }
  }

  /// Leaves a group or channel through the same two-stage gate and helpers the
  /// details page uses, then closes the transcript like the reference client does.
  Future<void> _leaveFromMenu() async {
    final action = _vm.isChannel
        ? AppStringKeys.topicChatLeaveChannel
        : AppStringKeys.chatInfoLeaveGroup;
    final impact = AppStrings.t(AppStringKeys.chatLeaveAndDeleteDescription, {
      'value1': _chatDisplayTitle,
    });
    final confirmed = await showTwoStepDestructiveConfirmation(
      context,
      firstTitle: AppStrings.t(action),
      firstMessage: impact,
      firstConfirmText: AppStringKeys.confirmContinue,
      finalTitle: AppStrings.t(AppStringKeys.chatLeaveFinalQuestion, {
        'value1': _chatDisplayTitle,
      }),
      finalMessage:
          '$impact\n\n${AppStringKeys.chatDeleteFinalWarning.l10n(context)}',
      finalConfirmText: AppStrings.t(action),
    );
    if (!mounted || !confirmed) return;
    try {
      await leaveChatAndRemoveFromList(
        chatId: _vm.chatId,
        query: TdClient.shared.query,
        onLeft: () =>
            TdClient.shared.emitLocalUpdate(chatLeftLocalUpdate(_vm.chatId)),
      );
      if (mounted) _handleBack();
    } catch (error) {
      if (!mounted) return;
      showToast(context, _chatRemovalErrorText(error));
    }
  }

  /// Deletes a private chat: the same scope dialog and requests the chat list
  /// uses, then closes the transcript.
  Future<void> _deleteChatFromMenu() async {
    ChatDeleteCapabilities capabilities;
    try {
      final chat = await TdClient.shared.query({
        '@type': 'getChat',
        'chat_id': _vm.chatId,
      });
      capabilities = chatDeleteCapabilities(chat);
    } catch (_) {
      capabilities = const ChatDeleteCapabilities.none();
    }
    if (!mounted) return;
    if (!capabilities.canDelete) {
      showToast(context, AppStringKeys.chatDeleteUnavailable);
      return;
    }
    final ChatDeleteScope? scope;
    if (_vm.isSecretChat) {
      final confirmed = await confirmSecretChatDeletion(
        context,
        chatTitle: _chatDisplayTitle,
      );
      scope = confirmed ? ChatDeleteScope.self : null;
    } else {
      scope = await showTwoStepChatDeleteDialog(
        context,
        title: AppStringKeys.chatListDeleteChatQuestion,
        selfOnlyDescription: AppStringKeys.chatDeleteForMeDescription.l10n(
          context,
        ),
        capabilities: capabilities,
        isGroupOrChannel: false,
        isSavedMessages: false,
        chatTitle: _chatDisplayTitle,
        selfConfirmText: AppStringKeys.chatDelete,
      );
    }
    if (!mounted || scope == null) return;
    try {
      if (scope == ChatDeleteScope.self) {
        await TdClient.shared.query(
          deleteChatHistoryRequest(
            chatId: _vm.chatId,
            scope: ChatDeleteScope.self,
          ),
        );
      } else {
        await TdClient.shared.query({
          '@type': 'deleteChat',
          'chat_id': _vm.chatId,
        });
      }
      TdClient.shared.emitLocalUpdate(chatLeftLocalUpdate(_vm.chatId));
      if (mounted) _handleBack();
    } catch (error) {
      if (!mounted) return;
      showToast(context, _chatRemovalErrorText(error));
    }
  }

  String _chatRemovalErrorText(Object error) => switch (error) {
    ChatRemovalUnavailable() => AppStrings.t(
      AppStringKeys.chatDeleteUnavailable,
    ),
    ChatLeaveHistoryCleanupFailed() => AppStrings.t(
      _vm.isChannel
          ? AppStringKeys.chatLeaveHistoryCleanupFailedChannel
          : AppStringKeys.chatLeaveHistoryCleanupFailed,
    ),
    _ => friendlyErrorText(error),
  };
}
