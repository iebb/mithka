import 'package:flutter/material.dart';
import 'package:mithka/l10n/app_localizations.dart';

import '../../components/app_dialog.dart';
import '../../components/app_interactive_surface.dart';
import '../../components/toast.dart';
import '../../components/ui_components.dart';
import '../../settings/profile_account/edit_field_view.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';
import '../../theme/app_theme.dart';

class ChatAdministratorEditView extends StatefulWidget {
  const ChatAdministratorEditView({
    super.key,
    required this.chatId,
    required this.userId,
    required this.name,
    required this.status,
    this.title = '',
    required this.canEdit,
    this.canManageTags = false,
    this.showTitleField = true,
    this.canTransferOwnership = false,
    this.isChannel = false,
    this.isBasicGroup = false,
  });

  final int chatId;
  final int userId;
  final String name;
  final Map<String, dynamic>? status;

  /// The title shown beside the name in the group; channels have none.
  final String title;
  final bool canEdit;

  /// Target-effective permission to edit the target's nameplate tag (from
  /// the list this is `_canEditNameplate(member)`, which already allows self
  /// even without raw `can_manage_tags`). [_isSelf] is also ORed in by
  /// [_canEditTitle] so self retitling works for direct callers too.
  final bool canManageTags;

  /// Whether the nameplate row is shown at all. Administrator rows always
  /// show it (editable or read-only); plain-member promotion with no tag
  /// rights omits it so the promote screen stays rights-only.
  final bool showTitleField;
  final bool canTransferOwnership;
  final bool isChannel;
  final bool isBasicGroup;

  @override
  State<ChatAdministratorEditView> createState() =>
      _ChatAdministratorEditViewState();
}

class _ChatAdministratorEditViewState extends State<ChatAdministratorEditView> {
  static const _allRightKeys = <String>[
    'can_manage_chat',
    'can_change_info',
    'can_post_messages',
    'can_edit_messages',
    'can_delete_messages',
    'can_invite_users',
    'can_restrict_members',
    'can_pin_messages',
    'can_manage_topics',
    'can_promote_members',
    'can_manage_video_chats',
    'can_post_stories',
    'can_edit_stories',
    'can_delete_stories',
    'can_manage_direct_messages',
    'can_manage_tags',
    'can_send_welcome_messages',
    'is_anonymous',
  ];

  /// Labels for admin rights. Keys ending in Group/Channel disambiguate the
  /// same right by chat type, mirroring official Telegram wording; the
  /// matching variant is resolved in [_labelFor].
  static const _labels = <String, String>{
    'can_manage_chat': AppStringKeys.chatAdminManageChat,
    'can_change_info': AppStringKeys.groupManagementPermissionEditGroupInfo,
    'can_post_messages': AppStringKeys.chatAdminPermissionPostMessages,
    'can_edit_messages': AppStringKeys.chatAdminPermissionEditMessages,
    'can_delete_messages': AppStringKeys.chatAdminDeleteMessages,
    'can_invite_users': AppStringKeys.addMembersInviteMembersTitle,
    'can_restrict_members': AppStringKeys.chatAdminRestrictMembers,
    'can_pin_messages': AppStringKeys.groupManagementPermissionPinMessages,
    'can_manage_topics': AppStringKeys.chatAdministratorManageTopics,
    'can_manage_video_chats': AppStringKeys.chatAdminManageVideoChats,
    'can_promote_members': AppStringKeys.chatAdminPromoteMembers,
    'can_post_stories': AppStringKeys.chatAdminPermissionPostStories,
    'can_edit_stories': AppStringKeys.chatAdminPermissionEditStories,
    'can_delete_stories': AppStringKeys.chatAdminPermissionDeleteStories,
    'can_manage_direct_messages':
        AppStringKeys.chatAdminPermissionManageDirectMessages,
    'can_manage_tags': AppStringKeys.chatAdminPermissionManageTags,
    'can_send_welcome_messages': AppStringKeys.chatAdminSendWelcomeMessages,
    'is_anonymous': AppStringKeys.chatAdminAnonymous,
  };

  String _labelFor(String key) => switch (key) {
    'can_manage_chat' => AppStrings.t(
      widget.isChannel
          ? AppStringKeys.chatAdminManageChannel
          : AppStringKeys.chatAdminManageChat,
    ),
    'can_manage_video_chats' => AppStrings.t(
      widget.isChannel
          ? AppStringKeys.chatAdminManageLiveStreams
          : AppStringKeys.chatAdminManageVideoChats,
    ),
    'can_change_info' => AppStrings.t(
      widget.isChannel
          ? AppStringKeys.chatAdminPermissionChangeInfoChannel
          : AppStringKeys.chatAdminPermissionChangeInfoGroup,
    ),
    'can_edit_messages' => AppStrings.t(
      widget.isChannel
          ? AppStringKeys.chatAdminPermissionEditMessagesOfOthers
          : AppStringKeys.chatAdminPermissionEditMessages,
    ),
    'can_delete_messages' => AppStrings.t(
      widget.isChannel
          ? AppStringKeys.chatAdminPermissionDeleteMessagesOfOthers
          : AppStringKeys.chatAdminDeleteMessages,
    ),
    _ => AppStrings.t(_labels[key] ?? key),
  };

  /// Rights Telegram gives a meaning in this kind of chat. The others would be
  /// switches without an effect.
  bool _applies(String key) => switch (key) {
    'can_post_messages' ||
    'can_edit_messages' ||
    'can_manage_direct_messages' => widget.isChannel,
    'can_pin_messages' || 'can_manage_tags' => !widget.isChannel,
    'can_manage_topics' ||
    'is_anonymous' => !widget.isChannel && !widget.isBasicGroup,
    'can_manage_chat' ||
    'can_promote_members' ||
    'can_post_stories' ||
    'can_edit_stories' ||
    'can_delete_stories' => !widget.isBasicGroup,
    _ => true,
  };

  late final Map<String, bool> _rights;
  late String _customTitle;
  String _initialTitle = '';
  bool _titleEdited = false;
  bool _saving = false;
  bool _isSelf = false;

  /// Pins every query to the account that was active when the editor opened,
  /// mirroring the member list: a foreground account switch while the editor
  /// (or its ownership-password dialog) is open must never retarget the
  /// promotion or ownership transfer to another client.
  TdAccountLease? _accountLease;
  bool _disposed = false;

  Future<Map<String, dynamic>> _query(Map<String, dynamic> request) {
    final lease = _accountLease;
    if (_disposed || lease == null || lease.isReleased) {
      return Future.error(
        StateError(AppStrings.t(AppStringKeys.memberListOwnershipUnavailable)),
      );
    }
    return lease.query(request);
  }

  /// The custom title is a member tag in the pinned TDLib 1.8.71
  /// (setChatMemberTag): editing another user's tag needs can_manage_tags,
  /// while retitling oneself is always allowed. This is independent of
  /// [widget.canEdit] (can_promote_members), which gates the rights switches.
  bool get _canEditTitle => _isSelf || widget.canManageTags;

  /// The save affordance shows whenever the actor can persist anything:
  /// rights (canEdit), their own title, or another member's tag.
  bool get _canSave => widget.canEdit || _canEditTitle;

  @override
  void initState() {
    super.initState();
    _accountLease = TdClient.shared.retainAccountSlot(
      TdClient.shared.activeSlot,
    );
    final existing = widget.status?.obj('rights');
    final isAdmin = widget.status?.type == 'chatMemberStatusAdministrator';
    _rights = {
      for (final key in _allRightKeys)
        key: existing?.boolean(key) ?? (isAdmin ? false : _defaultRight(key)),
    };
    _customTitle = widget.title.trim();
    if (_customTitle.isEmpty) {
      _customTitle = widget.status?.str('custom_title')?.trim() ?? '';
    }
    _initialTitle = _customTitle;
    _loadSelf();
    _loadExistingTitle();
  }

  @override
  void dispose() {
    _disposed = true;
    _accountLease?.release();
    _accountLease = null;
    super.dispose();
  }

  Future<void> _loadSelf() async {
    try {
      final me = await _query({'@type': 'getMe'});
      if (mounted) {
        setState(() => _isSelf = me.int64('id') == widget.userId);
      }
    } catch (_) {}
  }

  /// Prefills the existing custom title from the authoritative member object.
  /// The pinned TDLib (1.8.71) keeps an administrator's custom title in
  /// `chatMember.tag` — `chatMemberStatusAdministrator` carries no
  /// `custom_title` field — so the status handed over by the member list
  /// usually lacks it and the row would otherwise always read "Not set".
  /// Fetch through the pinned lease so an account switch mid-open cannot
  /// prefill another account's member.
  Future<void> _loadExistingTitle() async {
    if (_customTitle.isNotEmpty) return;
    try {
      final member = await _query({
        '@type': 'getChatMember',
        'chat_id': widget.chatId,
        'member_id': {'@type': 'messageSenderUser', 'user_id': widget.userId},
      });
      if (!mounted) return;
      final title =
          (member.str('tag') ?? member.obj('status')?.str('custom_title') ?? '')
              .trim();
      if (title.isNotEmpty) {
        setState(() {
          if (!_titleEdited) _customTitle = title;
          _initialTitle = title;
        });
      }
    } catch (_) {}
  }

  bool _defaultRight(String key) => switch (key) {
    'can_manage_chat' ||
    'can_change_info' ||
    'can_delete_messages' ||
    'can_invite_users' ||
    'can_restrict_members' ||
    'can_pin_messages' ||
    'can_manage_topics' ||
    'can_manage_video_chats' ||
    'can_manage_tags' => true,
    'can_post_messages' ||
    'can_edit_messages' ||
    'can_post_stories' ||
    'can_edit_stories' ||
    'can_delete_stories' ||
    'can_manage_direct_messages' => true,
    _ => false,
  };

  Future<void> _editTitle() async {
    if (!_canEditTitle) return;
    final value = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => EditFieldView(
          title: AppStringKeys.chatMembersSetTitle,
          initial: _customTitle,
          maxLength: 16,
        ),
      ),
    );
    if (!mounted || value == null) return;
    setState(() {
      _titleEdited = true;
      _customTitle = value.trim();
    });
  }

  Future<void> _save() async {
    if (!_canSave || _saving) return;
    setState(() => _saving = true);
    try {
      // Rights are persisted through setChatMemberStatus (can_promote_members
      // / canEdit). The pinned TDLib 1.8.71 ignores custom_title on that
      // status, so the title is saved separately through setChatMemberTag.
      if (widget.canEdit) {
        await _query({
          '@type': 'setChatMemberStatus',
          'chat_id': widget.chatId,
          'member_id': {'@type': 'messageSenderUser', 'user_id': widget.userId},
          'status': {
            '@type': 'chatMemberStatusAdministrator',
            'can_be_edited': true,
            'rights': {'@type': 'chatAdministratorRights', ..._rights},
          },
        });
        if (!mounted) return;
      }
      // The custom title is a member tag: setChatMemberTag needs
      // can_manage_tags for other users; a self retitle is always allowed and
      // sends only this, leaving the member's rights untouched.
      if (_customTitle != _initialTitle) {
        if (!_canEditTitle) {
          // Defense-in-depth: editing another user's tag requires
          // can_manage_tags (a self retitle needs no right). Refuse with a
          // clear message rather than leaking a raw TDLib error or silently
          // dropping the change. This cannot be reached through the UI when
          // the title row is read-only or hidden, but it guards direct calls.
          if (mounted) {
            setState(() => _saving = false);
            showToast(context, AppStringKeys.chatMembersUpdateFailed);
          }
          return;
        }
        await _query({
          '@type': 'setChatMemberTag',
          'chat_id': widget.chatId,
          'user_id': widget.userId,
          'tag': _customTitle,
        });
        if (!mounted) return;
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        showToast(context, AppStringKeys.chatMembersUpdateFailed);
      }
    }
  }

  Future<String?> _requestOwnershipPassword() async {
    final password = await showAppTextEntryDialog(
      context,
      title: AppStrings.t(AppStringKeys.chatAdministratorEditTransferOwnership),
      description: AppStrings.t(
        AppStringKeys.chatAdministratorEditTransferPasswordPromptValue1,
        {'value1': widget.name},
      ),
      label: AppStrings.t(AppStringKeys.proxyPassword),
      actionLabel: AppStrings.t(
        AppStringKeys.chatAdministratorEditTransferAction,
      ),
      obscureText: true,
      allowEmpty: false,
    );
    return password?.isEmpty == true ? null : password;
  }

  Future<void> _transferOwnership() async {
    if (!widget.canTransferOwnership || _saving) return;
    try {
      final availability = await _query({'@type': 'canTransferOwnership'});
      if (!mounted) return;
      if (availability.type != 'canTransferOwnershipResultOk') {
        final retryAfter = availability.integer('retry_after');
        final retry = retryAfter == null
            ? ''
            : AppStrings.t(
                AppStringKeys.chatAdministratorEditTryAgainInValue1Seconds,
                {'value1': retryAfter},
              );
        final reason = switch (availability.type) {
          'canTransferOwnershipResultPasswordNeeded' => AppStrings.t(
            AppStringKeys.chatAdministratorEditSetUpTwoStepFirst,
          ),
          'canTransferOwnershipResultPasswordTooFresh' =>
            '${AppStrings.t(AppStringKeys.chatAdministratorEditPasswordTooFresh)}$retry',
          'canTransferOwnershipResultSessionTooFresh' =>
            '${AppStrings.t(AppStringKeys.chatAdministratorEditSessionTooFresh)}$retry',
          _ => AppStrings.t(AppStringKeys.chatAdministratorEditTransferBlocked),
        };
        showToast(context, reason);
        return;
      }
      final password = await _requestOwnershipPassword();
      if (!mounted || password == null) return;
      setState(() => _saving = true);
      await _query({
        '@type': 'transferChatOwnership',
        'chat_id': widget.chatId,
        'user_id': widget.userId,
        'password': password,
      });
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        showToast(
          context,
          AppStrings.t(
            AppStringKeys
                .chatAdministratorEditCouldnTTransferOwnershipCheckThePassword,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: c.groupedBackground,
      body: Column(
        children: [
          NavHeader(
            title: widget.name,
            onBack: () => Navigator.of(context).pop(),
            trailing: _canSave
                ? AppInteractiveSurface(
                    onTap: _save,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Text(
                        AppStrings.t(AppStringKeys.chatMembersAdminSave),
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: _saving ? c.textTertiary : AppTheme.brand,
                        ),
                      ),
                    ),
                  )
                : null,
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 16, 12, 24),
              children: [
                if (widget.showTitleField && !widget.isChannel) ...[
                  // The nameplate row stays visible on administrator screens
                  // so read-only viewers can inspect the current title; it is
                  // tappable only for a self retitle or an editable target.
                  _section([
                    SettingsRow(
                      title: AppStringKeys.chatMembersSetTitle,
                      value: _customTitle.isEmpty
                          ? AppStringKeys.groupManagementNotSet
                          : _customTitle,
                      enabled: _canEditTitle,
                      showChevron: _canEditTitle,
                      onTap: _canEditTitle ? _editTitle : null,
                    ),
                  ]),
                  const SizedBox(height: 22),
                ],
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                  child: Text(
                    AppStrings.t(AppStringKeys.chatMembersAdminPermissions),
                    style: TextStyle(fontSize: 13, color: c.textTertiary),
                  ),
                ),
                _section([
                  for (final (index, key)
                      in _labels.keys.where(_applies).indexed) ...[
                    if (index > 0) const InsetDivider(leadingInset: 14),
                    SettingsSwitchRow(
                      title: _labelFor(key),
                      value: _rights[key] ?? false,
                      // Without edit rights the switches must read as
                      // disabled, not accept taps that silently do nothing.
                      enabled: widget.canEdit,
                      onChanged: (value) =>
                          setState(() => _rights[key] = value),
                    ),
                  ],
                ]),
                if (widget.canTransferOwnership) ...[
                  const SizedBox(height: 22),
                  _section([
                    SettingsRow(
                      title: AppStrings.t(
                        AppStringKeys.chatAdministratorEditTransferOwnership,
                      ),
                      value: widget.name,
                      onTap: _transferOwnership,
                    ),
                  ]),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _section(List<Widget> children) => Container(
    decoration: BoxDecoration(
      color: context.colors.card,
      borderRadius: BorderRadius.circular(AppRadius.control),
    ),
    clipBehavior: Clip.antiAlias,
    child: Column(children: children),
  );
}
