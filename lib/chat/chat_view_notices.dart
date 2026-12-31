part of 'chat_view.dart';

/// The bars above the messages that come from the chat itself: what to do about
/// a stranger, people waiting to be let in, a video chat that is running.
extension _ChatViewNotices on _ChatViewState {
  List<Widget> _noticeBars() {
    if (_vm.forumTopicId != null || _vm.isPeerRestricted) return const [];
    final notices = _vm.notices;
    return [
      if (_showsVideoChatBar(notices))
        ChatNoticeBar(
          key: const ValueKey('chat-notice-video-chat'),
          icon: HeroAppIcons.video,
          text: AppStrings.t(
            _vm.isChannel
                ? AppStringKeys.chatNoticeLiveStream
                : AppStringKeys.chatNoticeVideoChat,
          ),
          actions: [
            ChatNoticeAction(
              AppStrings.t(AppStringKeys.linkHandlerJoin),
              () => unawaited(_startCall(false)),
            ),
          ],
        ),
      if (notices.joinRequestCount > 0)
        ChatNoticeBar(
          key: const ValueKey('chat-notice-join-requests'),
          icon: HeroAppIcons.userPlus,
          text: AppStrings.plural(
            AppStringKeys.chatNoticeJoinRequests,
            notices.joinRequestCount,
          ),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  ChatJoinRequestsAdministrationView(chatId: widget.chatId),
            ),
          ),
        ),
      if (notices.isBlocked && _vm.peerUserId != null)
        ChatNoticeBar(
          key: const ValueKey('chat-notice-blocked'),
          icon: HeroAppIcons.ban,
          text: AppStrings.t(AppStringKeys.chatNoticeBlocked),
          actions: [
            ChatNoticeAction(
              AppStrings.t(AppStringKeys.privacyUnblock),
              () => unawaited(_unblockPeer()),
            ),
          ],
        )
      else
        ?_actionBar(notices),
    ];
  }

  bool _showsVideoChatBar(ChatNotices notices) =>
      notices.videoChatId != 0 &&
      _vm.isMember &&
      callsAvailableIn(context) &&
      context.watch<CallManager?>()?.groups.session?.chatId != widget.chatId;

  Widget? _actionBar(ChatNotices notices) {
    final bar = notices.actionBar;
    String t(String key) => AppStrings.t(key);
    final unarchive = ChatNoticeAction(
      t(AppStringKeys.chatListUnarchive),
      () => unawaited(_unarchiveFromNotice()),
    );
    final report = ChatNoticeAction(
      t(AppStringKeys.chatDeleteOptionReportSpam),
      () => unawaited(_reportChat()),
      destructive: true,
    );
    final block = ChatNoticeAction(
      t(AppStringKeys.chatBlockUserConfirm),
      () => unawaited(_blockPeer()),
      destructive: true,
    );
    final add = ChatNoticeAction(
      t(AppStringKeys.profileContactManagementAddContact),
      () => unawaited(_addPeerContact()),
    );
    final (String? text, List<ChatNoticeAction> actions) = switch (bar?.type) {
      'chatActionBarReportAddBlock' => (null, [add, block, report]),
      'chatActionBarReportSpam' => (null, [report]),
      'chatActionBarAddContact' => (null, [add]),
      'chatActionBarSharePhoneNumber' => (
        null,
        [
          ChatNoticeAction(
            t(AppStringKeys.profileContactManagementSharePhone),
            () => unawaited(_sharePhoneWithPeer()),
          ),
        ],
      ),
      'chatActionBarInviteMembers' => (
        null,
        [
          ChatNoticeAction(
            t(AppStringKeys.addMembersInviteMembersTitle),
            () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => AddMembersView(chatId: widget.chatId),
              ),
            ),
          ),
        ],
      ),
      'chatActionBarJoinRequest' => (
        AppStrings.t(AppStringKeys.chatNoticeJoinRequestAdmin, {
          'value1': _vm.peerTitle,
          'value2': bar?.str('title') ?? '',
        }),
        const <ChatNoticeAction>[],
      ),
      'chatActionBarBotInvite' => (
        t(AppStringKeys.chatNoticeBotInvite),
        [block],
      ),
      _ => (null, const <ChatNoticeAction>[]),
    };
    if (text == null && actions.isEmpty) return null;
    return ChatNoticeBar(
      key: ValueKey('chat-notice-${bar!.type}'),
      text: text,
      actions: [if (notices.canUnarchive) unarchive, ...actions],
      onDismiss: _vm.dismissActionBar,
    );
  }

  /// Runs [change] and says when it did not work.
  Future<bool> _tryNotice(Future<void> Function() change) async {
    try {
      await change();
      return true;
    } catch (error) {
      if (mounted) showErrorToast(context, error);
      return false;
    }
  }

  Future<void> _blockPeer() async {
    final userId = _vm.peerUserId;
    if (userId == null) return;
    final ok = await confirmDialog(
      context,
      title: AppStrings.t(AppStringKeys.chatNoticeBlockQuestion, {
        'value1': _vm.peerTitle,
      }),
      message: AppStringKeys.chatListBlockUserDescription,
      confirmText: AppStringKeys.chatBlockUserConfirm,
      destructive: true,
    );
    if (!ok || !mounted) return;
    if (await _tryNotice(() => BlockedUserService.shared.blockUser(userId)) &&
        mounted) {
      showToast(context, AppStringKeys.chatListBlockUserDone);
    }
  }

  Future<void> _unblockPeer() async {
    final userId = _vm.peerUserId;
    if (userId == null) return;
    await _tryNotice(() => BlockedUserService.shared.unblockUser(userId));
  }

  Future<void> _addPeerContact() async {
    final userId = _vm.peerUserId;
    if (userId == null) return;
    final added = await _tryNotice(() async {
      final user = await TdClient.shared.query({
        '@type': 'getUser',
        'user_id': userId,
      });
      final first = user.str('first_name')?.trim() ?? '';
      await const ProfileContactService().addOrEdit(
        userId: userId,
        phoneNumber: user.str('phone_number') ?? '',
        firstName: first.isEmpty ? _vm.peerTitle : first,
        lastName: user.str('last_name') ?? '',
      );
    });
    if (added && mounted) showToast(context, AppStringKeys.sharedContactAdded);
  }

  Future<void> _sharePhoneWithPeer() async {
    final userId = _vm.peerUserId;
    if (userId == null) return;
    final ok = await confirmDialog(
      context,
      title: AppStringKeys.profileContactManagementShareYourPhoneNumber,
      message: AppStringKeys.profileContactManagementSharePhoneMessage,
      confirmText: AppStringKeys.contactShareConfirmAction,
    );
    if (!ok || !mounted) return;
    if (await _tryNotice(
          () => const ProfileContactService().sharePhone(userId),
        ) &&
        mounted) {
      showToast(context, AppStringKeys.profileContactManagementPhoneShared);
    }
  }

  Future<void> _reportChat() async {
    try {
      final sent = await runReportFlow(
        context,
        (optionId, text) => _vm.reportChat(optionId: optionId, text: text),
      );
      if (sent && mounted) showToast(context, AppStringKeys.chatReportSent);
    } catch (error) {
      if (mounted) showErrorToast(context, error);
    }
  }

  /// Telegram archived the chat by itself because the sender is a stranger.
  Future<void> _unarchiveFromNotice() async {
    if (await _tryNotice(_vm.unarchive)) _vm.dismissActionBar();
  }
}
