//
//  chat_info_view.dart
//
//  Chat info / settings page for a private chat or group (reached by tapping the
//  conversation header's menu). Grouped white cards on the gray canvas: identity,
//  member grid (groups), quick rows, pin/mute toggles, destructive actions.
//  Port of the Swift `ChatInfoView` / `ChatInfoViewModel`.
//

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/notifications/scope_notification_settings.dart';
import 'package:provider/provider.dart';
import '../../app/primary_chat_launcher.dart';
import '../../chats/chat_delete_dialog.dart';
import '../../chats/chat_delete_policy.dart';
import '../../chats/chat_removal_actions.dart';
import '../../components/app_confirm_dialog.dart';
import '../../components/app_icons.dart';
import '../../components/app_interactive_surface.dart';
import '../../components/icon_grid.dart';
import '../../components/photo_avatar.dart';
import '../../components/toast.dart';
import '../../components/ui_components.dart';
import '../../config/build_flags.dart';
import '../../history/message_history_settings.dart';
import '../../history/message_history_store.dart';
import '../../history/message_history_view.dart';
import '../../moments/story_management_view.dart';
import '../../notifications/notification_settings_payload.dart';
import '../../profile/profile_detail_view.dart';
import '../../profile/qr_code_view.dart';
import '../../settings/chat_folder_service.dart';
import '../../settings/privacy_security/hidden_sender_store.dart';
import '../../settings/privacy_security/hidden_senders_view.dart';
import '../../settings/profile_account/edit_field_view.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_models.dart';
import '../../tdlib/td_user_index.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_theme.dart';
import '../../theme/theme_controller.dart';
import '../appearance/chat_theme_view.dart';
import '../appearance/chat_wallpaper_view.dart';
import '../links_search/chat_search_view.dart';
import '../media/shared_media_view.dart';
import '../messages/telegram_rich_text.dart';
import '../pinned_messages_view.dart';
import '../secret_chat_service.dart';
import '../stickers/chat_sticker_packs_view.dart';
import 'add_members_view.dart';
import 'chat_members_cache.dart';
import 'chat_members_view.dart';
import 'group_management_view.dart';
import 'group_remark_controller.dart';

class ChatMember {
  ChatMember(this.id, this.name, this.photo, {this.role, this.roleTitle});

  final int id;
  final String name;
  final TdFileRef? photo;
  final MemberRole? role;
  final String? roleTitle;
}

@visibleForTesting
class ChatInfoGroupDetailsCard extends StatelessWidget {
  const ChatInfoGroupDetailsCard({
    super.key,
    required this.groupName,
    required this.remark,
    required this.announcement,
    required this.canEditRemark,
    required this.onEditRemark,
    required this.onOpenAnnouncement,
    this.isChannel = false,
  });

  final String groupName;
  final String remark;
  final String announcement;
  final bool canEditRemark;
  final VoidCallback onEditRemark;
  final VoidCallback onOpenAnnouncement;
  final bool isChannel;

  @override
  Widget build(BuildContext context) => SettingsCard(
    children: [
      _GroupDetailRow(
        key: const ValueKey('chatInfoGroupNameRow'),
        title: isChannel
            ? AppStringKeys.groupManagementChannelName
            : AppStringKeys.groupManagementGroupName,
        value: groupName,
      ),
      const InsetDivider(leadingInset: AppSpacing.xxl),
      _GroupDetailRow(
        key: const ValueKey('chatInfoGroupRemarkRow'),
        title: isChannel
            ? AppStringKeys.chatInfoChannelRemark
            : AppStringKeys.chatInfoGroupRemark,
        subtitle: AppStringKeys.chatInfoGroupRemarkLocalOnly,
        value: remark.isEmpty
            ? AppStringKeys.chatInfoGroupRemarkEmpty.l10n(context)
            : remark,
        onTap: canEditRemark ? onEditRemark : null,
      ),
      const InsetDivider(leadingInset: AppSpacing.xxl),
      _GroupAnnouncementRow(
        announcement: announcement,
        onTap: onOpenAnnouncement,
        isChannel: isChannel,
      ),
    ],
  );
}

class _GroupDetailRow extends StatelessWidget {
  const _GroupDetailRow({
    super.key,
    required this.title,
    required this.value,
    this.subtitle,
    this.onTap,
  });

  final String title;
  final String value;
  final String? subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return AppInteractiveSurface(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: subtitle == null
              ? AppMetric.settingsRowHeight
              : AppMetric.listRowHeight,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.xxl,
            AppSpacing.md,
            AppSpacing.xl,
            AppSpacing.md,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title.l10n(context),
                      style: AppTextStyle.body(c.textPrimary),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.lg),
                  Expanded(
                    child: Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.right,
                      style: AppTextStyle.footnote(c.textTertiary),
                    ),
                  ),
                  if (onTap != null) ...[
                    const SizedBox(width: AppSpacing.md),
                    AppIcon(
                      HeroAppIcons.chevronRight,
                      size: AppIconSize.chevron,
                      color: c.textTertiary,
                    ),
                  ],
                ],
              ),
              if (subtitle != null) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(
                  subtitle!.l10n(context),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.caption(c.textTertiary),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _GroupAnnouncementRow extends StatelessWidget {
  const _GroupAnnouncementRow({
    required this.announcement,
    required this.onTap,
    this.isChannel = false,
  });

  final String announcement;
  final VoidCallback onTap;
  final bool isChannel;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final empty = announcement.trim().isEmpty;
    return AppInteractiveSurface(
      key: const ValueKey('chatInfoGroupAnnouncementRow'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 72),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.xxl,
            AppSpacing.lg,
            AppSpacing.xl,
            AppSpacing.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      (isChannel
                              ? AppStringKeys.chatInfoChannelAnnouncement
                              : AppStringKeys.chatInfoGroupAnnouncement)
                          .l10n(context),
                      style: AppTextStyle.body(c.textPrimary),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  AppIcon(
                    HeroAppIcons.chevronRight,
                    size: AppIconSize.chevron,
                    color: c.textTertiary,
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                empty
                    ? (isChannel
                              ? AppStringKeys.chatInfoChannelAnnouncementEmpty
                              : AppStringKeys.chatInfoGroupAnnouncementEmpty)
                          .l10n(context)
                    : announcement,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.35,
                  color: empty ? c.textTertiary : c.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

@visibleForTesting
class GroupAnnouncementView extends StatelessWidget {
  const GroupAnnouncementView({
    super.key,
    required this.announcement,
    required this.entities,
    this.isChannel = false,
  });

  final String announcement;
  final List<MessageTextEntity> entities;
  final bool isChannel;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final empty = announcement.trim().isEmpty;
    return Scaffold(
      backgroundColor: c.groupedBackground,
      body: Column(
        children: [
          NavHeader(
            title: isChannel
                ? AppStringKeys.chatInfoChannelAnnouncement
                : AppStringKeys.chatInfoGroupAnnouncement,
            onBack: () => Navigator.of(context).pop(),
          ),
          Expanded(
            child: ListView(
              padding: AppInsets.screen,
              children: [
                Container(
                  width: double.infinity,
                  padding: AppInsets.card,
                  decoration: BoxDecoration(
                    color: c.card,
                    borderRadius: BorderRadius.circular(AppRadius.card),
                  ),
                  child: empty
                      ? Text(
                          (isChannel
                                  ? AppStringKeys
                                        .chatInfoChannelAnnouncementEmpty
                                  : AppStringKeys
                                        .chatInfoGroupAnnouncementEmpty)
                              .l10n(context),
                          style: AppTextStyle.body(c.textTertiary),
                        )
                      : TelegramRichText(
                          text: announcement,
                          entities: entities,
                          style: TextStyle(
                            fontSize: 15,
                            height: 1.45,
                            color: c.textPrimary,
                          ),
                        ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

typedef ChatInfoSearchChatLauncher =
    Future<void> Function({
      required int chatId,
      required String title,
      required int initialMessageId,
    });

class ChatInfoView extends StatefulWidget {
  const ChatInfoView({
    super.key,
    required this.chatId,
    required this.title,
    this.showBackButton = true,
    this.accountUserId,
    @visibleForTesting this.searchChatLauncher,
  });
  final int chatId;
  final String title;
  final bool showBackButton;

  /// The account whose mirror the §1.4 rows act on (Telegram §1.4 feature,
  /// compile-gated). Null — the common mobile/main-window case — follows the
  /// store's active account; a desktop utility window passes its pinned
  /// account so the primary window's account switch cannot redirect the
  /// exclude/include actions onto the wrong account's mirror.
  final int? accountUserId;
  @visibleForTesting
  final ChatInfoSearchChatLauncher? searchChatLauncher;

  @override
  State<ChatInfoView> createState() => _ChatInfoViewState();
}

class _ChatInfoViewState extends State<ChatInfoView> {
  late final ChatInfoViewModel _vm = ChatInfoViewModel(
    chatId: widget.chatId,
    title: widget.title,
  );

  @override
  void initState() {
    super.initState();
    _vm.addListener(() {
      final notice = _vm.takeNotice();
      if (notice != null && mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) showToast(context, notice);
        });
      }
      if (mounted) setState(() {});
    });
    _vm.load();
  }

  @override
  void dispose() {
    _vm.dispose();
    super.dispose();
  }

  /// Opens the peer's own profile from this chat's settings.
  ///
  /// A private chat's settings screen describes a person, so the identity row
  /// carries the same "open the user's profile" action the avatar has
  /// everywhere else: the screen describes a person, so the way to that person
  /// is on it. The row used to be inert for a private chat (only a group's had
  /// an action, the QR page), which left 资料页 as the only route.
  void _openPeerProfile() {
    final uid = _vm.peerUserId;
    if (uid <= 0 || _vm.isGroup) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ProfileDetailView(userId: uid, name: _vm.title),
      ),
    );
  }

  void _openMemberProfile(ChatMember member) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ProfileDetailView(userId: member.id, name: member.name),
      ),
    );
  }

  void _openMembers() {
    if (!_vm.isGroup) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            ChatMembersView(chatId: widget.chatId, title: _vm.title),
      ),
    );
  }

  void _openChatFolders() {
    Navigator.of(context).push(
      AppPageRoute<void>(
        pageBuilder: (_, _, _) =>
            ChatFolderMembershipView(chatId: widget.chatId, title: _vm.title),
      ),
    );
  }

  void _openWallpaper() {
    Navigator.of(context).push(
      AppPageRoute<void>(
        pageBuilder: (_, _, _) =>
            ChatWallpaperView(chatId: widget.chatId, chatTitle: _vm.title),
      ),
    );
  }

  void _openTheme() {
    Navigator.of(context).push(
      AppPageRoute<void>(
        pageBuilder: (_, _, _) =>
            ChatThemeView(chatId: widget.chatId, chatTitle: _vm.title),
      ),
    );
  }

  Future<void> _openDirectMessages() async {
    final chatId = _vm.directMessagesChatId;
    if (chatId == 0) return;
    await openChatFromCurrentWindow(context, chatId: chatId, title: _vm.title);
  }

  Future<void> _openSearchHistory() async {
    final messageId = await Navigator.of(context).push<int>(
      MaterialPageRoute<int>(
        builder: (_) =>
            ChatSearchView(chatId: widget.chatId, title: widget.title),
      ),
    );
    if (!mounted || messageId == null) return;
    if (!widget.showBackButton) {
      final launcher = widget.searchChatLauncher;
      if (launcher != null) {
        await launcher(
          chatId: widget.chatId,
          title: widget.title,
          initialMessageId: messageId,
        );
      } else {
        await openChatFromCurrentWindow(
          context,
          chatId: widget.chatId,
          title: widget.title,
          initialMessageId: messageId,
        );
      }
      return;
    }
    Navigator.of(context).pop(messageId);
  }

  Future<void> _editGroupRemark() async {
    final controller = context.read<GroupRemarkController?>();
    if (controller == null || !controller.canPersist) return;
    final current = controller.remarkFor(widget.chatId) ?? '';
    final value = await Navigator.of(context).push<String>(
      AppPageRoute<String>(
        pageBuilder: (_, _, _) => EditFieldView(
          title: _vm.isChannel
              ? AppStringKeys.chatInfoChannelRemark
              : AppStringKeys.chatInfoGroupRemark,
          initial: current,
          hint: AppStringKeys.chatInfoGroupRemarkHint,
          maxLength: 128,
        ),
      ),
    );
    if (!mounted || value == null || value.trim() == current) return;
    await controller.setRemark(widget.chatId, value);
  }

  void _openGroupAnnouncement() {
    Navigator.of(context).push(
      AppPageRoute<void>(
        pageBuilder: (_, _, _) => GroupAnnouncementView(
          announcement: _vm.description,
          entities: _vm.descriptionEntities,
          isChannel: _vm.isChannel,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final remarkController = context.watch<GroupRemarkController?>();
    return Scaffold(
      backgroundColor: c.groupedBackground,
      body: Column(
        children: [
          NavHeader(
            title: AppStrings.t(AppStringKeys.chatInfoTitle),
            onBack: widget.showBackButton
                ? () => Navigator.of(context).pop()
                : null,
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
              children: [
                _topCard(),
                // Telegram keeps a secret chat's lifetime in the chat profile,
                // right below the peer card, not buried in the ⋮ overflow:
                // put it where the user looks first.
                if (_vm.isSecretChat) ...[
                  const SizedBox(height: 14),
                  _secretChatTimerCard(),
                ],
                if (_vm.isGroup && !_vm.isChannel) ...[
                  const SizedBox(height: 14),
                  ChatInfoGroupDetailsCard(
                    groupName: _vm.title,
                    remark: remarkController?.remarkFor(widget.chatId) ?? '',
                    announcement: _vm.description,
                    canEditRemark: remarkController?.canPersist ?? false,
                    onEditRemark: () => unawaited(_editGroupRemark()),
                    onOpenAnnouncement: _openGroupAnnouncement,
                    isChannel: _vm.isChannel,
                  ),
                ],
                if (_vm.isChannel && _vm.description.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  _descriptionCard(),
                ],
                if (_vm.isGroup) ...[
                  const SizedBox(height: 14),
                  _memberGridCard(),
                ],
                const SizedBox(height: 14),
                _rowsCard(),
                if (_vm.isGroup) ...[
                  const SizedBox(height: 14),
                  _groupAppsCard(),
                ],
                const SizedBox(height: 14),
                _togglesCard(),
                const SizedBox(height: 14),
                _destructiveCard(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  BoxDecoration get _card => BoxDecoration(
    color: context.colors.card,
    borderRadius: BorderRadius.circular(AppRadius.card),
  );

  void _openQR() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            QRCodeView(name: _vm.title, chatId: widget.chatId, isGroup: true),
      ),
    );
  }

  /// custom identity row: avatar + name/subtitle inline & left-aligned, with a
  /// QR icon + chevron on the right (groups → tap opens the 群二维码 page).
  Widget _topCard() {
    final c = context.colors;
    final circleGroups = context.watch<ThemeController>().circularGroupAvatars;
    return Container(
      decoration: _card,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _vm.isGroup ? _openQR : _openPeerProfile,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 14, 16),
          child: Row(
            children: [
              PhotoAvatar(
                title: _vm.title,
                photo: _vm.photo,
                size: 56,
                square: _vm.isGroup && !circleGroups,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _vm.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        color: c.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 5),
                    _subtitle(),
                  ],
                ),
              ),
              if (_vm.isGroup) ...[
                const SizedBox(width: 8),
                AppIcon(HeroAppIcons.qrcode, size: 22, color: c.textSecondary),
                const SizedBox(width: 6),
                AppIcon(
                  HeroAppIcons.chevronRight,
                  size: 15,
                  color: c.textTertiary,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// Group / channel description with clickable links and mentions.
  Widget _descriptionCard() {
    final c = context.colors;
    return Container(
      decoration: _card,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: TelegramRichText(
          text: _vm.description,
          entities: _vm.descriptionEntities,
          style: TextStyle(fontSize: 15, height: 1.4, color: c.textPrimary),
        ),
      ),
    );
  }

  Widget _subtitle() {
    final c = context.colors;
    if (!_vm.isGroup) {
      final sub = (_vm.username?.isNotEmpty ?? false) ? '@${_vm.username}' : '';
      return sub.isEmpty
          ? const SizedBox.shrink()
          : Text(
              sub,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: c.textSecondary),
            );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _vm.groupNumber.isEmpty
              ? AppStrings.t(
                  _vm.isChannel
                      ? AppStringKeys.chatInfoChannelChat
                      : AppStringKeys.chatInfoGroupChat,
                )
              : AppStrings.t(
                  _vm.isChannel
                      ? AppStringKeys.topicChatChannelNumber
                      : AppStringKeys.chatInfoGroupId,
                  {'value1': _vm.groupNumber},
                ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 13, color: c.textSecondary),
        ),
        const SizedBox(height: 4),
        if (_vm.isPublic && (_vm.username?.isNotEmpty ?? false))
          Text(
            '@${_vm.username}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, color: AppTheme.brand),
          )
        else
          _lockBadge(AppStrings.t(AppStringKeys.chatInfoNotSearchable)),
      ],
    );
  }

  Widget _lockBadge(String text) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: c.searchFill,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppIcon(HeroAppIcons.lock, size: 10, color: c.textTertiary),
          const SizedBox(width: 3),
          Text(text, style: TextStyle(fontSize: 11, color: c.textTertiary)),
        ],
      ),
    );
  }

  Widget _memberGridCard() {
    final c = context.colors;
    return Container(
      decoration: _card,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _openMembers,
            child: Row(
              children: [
                // The label flexes: with a subtitle count beside it, a long
                // localized label ("Subscribers") overflowed the card on a
                // phone-width page instead of ellipsizing.
                Expanded(
                  child: Text(
                    AppStrings.t(
                      _vm.isChannel
                          ? AppStringKeys.topicChatChannelMembers
                          : AppStringKeys.chatInfoGroupMembers,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: c.textPrimary,
                    ),
                  ),
                ),
                if (_vm.memberCount > 0)
                  Text(
                    AppStrings.plural(
                      AppStringKeys.topicChatMemberCount,
                      _vm.memberCount,
                    ),
                    style: TextStyle(fontSize: 14, color: c.textSecondary),
                  ),
                const SizedBox(width: 6),
                AppIcon(
                  HeroAppIcons.chevronRight,
                  size: 14,
                  color: c.textTertiary,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final perRow = _gridColumnsForWidth(constraints.maxWidth);
              final actionTiles =
                  (_vm.canInvite ? 1 : 0) + (_vm.canRemove ? 1 : 0);
              final maxTiles = perRow * 3;
              final memberSlots = (maxTiles - actionTiles).clamp(0, maxTiles);
              final shown = _vm.members.take(memberSlots).toList();
              return IconGrid(
                perRow: perRow,
                children: [
                  for (final m in shown)
                    GestureDetector(
                      onTap: () => _openMemberProfile(m),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          PhotoAvatar(title: m.name, photo: m.photo, size: 48),
                          const SizedBox(height: 6),
                          Text(
                            m.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: c.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (_vm.canInvite)
                    _actionTile(
                      HeroAppIcons.plus.data,
                      AppStrings.t(AppStringKeys.topicChatInvite),
                      () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => AddMembersView(chatId: widget.chatId),
                        ),
                      ),
                    ),
                  if (_vm.canRemove)
                    _actionTile(
                      HeroAppIcons.minus.data,
                      AppStrings.t(AppStringKeys.chatInfoRemove),
                      _openMembers,
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  /// Circular +/− action tile sized like a member avatar (邀请 / 移除).
  Widget _actionTile(IconData icon, String label, VoidCallback onTap) {
    final c = context.colors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 48,
            height: 48,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: c.searchFill,
            ),
            child: Icon(icon, size: 22, color: c.textSecondary),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: c.textSecondary),
          ),
        ],
      ),
    );
  }

  Widget _rowsCard() {
    return Container(
      decoration: _card,
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          _infoRow(
            AppStrings.t(AppStringKeys.chatInfoSearchHistory),
            () => unawaited(_openSearchHistory()),
          ),
          const InsetDivider(leadingInset: 14),
          _infoRow(AppStrings.t(AppStringKeys.chatThemeTitle), _openTheme),
          const InsetDivider(leadingInset: 14),
          _infoRow(
            AppStrings.t(AppStringKeys.chatWallpaperTitle),
            _openWallpaper,
          ),
          const InsetDivider(leadingInset: 14),
          _infoRow(
            AppStrings.t(AppStringKeys.chatInfoChatFolders),
            _openChatFolders,
          ),
          if (_vm.isGroup && !_vm.isChannel)
            ListenableBuilder(
              listenable: HiddenSenderStore.shared,
              builder: (context, _) {
                final hidden = HiddenSenderStore.shared
                    .entriesFor(widget.chatId)
                    .length;
                if (hidden == 0) return const SizedBox.shrink();
                return Column(
                  children: [
                    const InsetDivider(leadingInset: 14),
                    _infoRow(
                      '${AppStrings.t(AppStringKeys.hiddenSendersTitle)} ($hidden)',
                      () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) =>
                              HiddenSendersView(chatId: widget.chatId),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          const InsetDivider(leadingInset: 14),
          _infoRow(
            AppStrings.t(AppStringKeys.chatStickerPacksTitle),
            () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => ChatStickerPacksView(chatId: widget.chatId),
              ),
            ),
          ),
          if (_vm.canOpenDirectMessages) ...[
            const InsetDivider(leadingInset: 14),
            _infoRow(
              AppStrings.t(AppStringKeys.channelDirectMessages),
              _openDirectMessages,
            ),
          ],
          if (_vm.isGroup && _vm.canManageGroup) ...[
            const InsetDivider(leadingInset: 14),
            _infoRow(
              AppStrings.t(AppStringKeys.chatInfoStories),
              () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => StoryManagementView(
                    chatId: widget.chatId,
                    title: AppStrings.t(AppStringKeys.chatInfoValue1Stories, {
                      'value1': _vm.title,
                    }),
                  ),
                ),
              ),
            ),
          ],
          if (!_vm.isGroup) ...[
            const InsetDivider(leadingInset: 14),
            _infoRow(
              AppStrings.t(AppStringKeys.topicPostContentFile),
              () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => SharedMediaView(
                    chatId: widget.chatId,
                    title: widget.title,
                    initialTab: 1,
                    displayTitle: AppStringKeys.topicPostContentFile,
                    lockedTab: true,
                  ),
                ),
              ),
            ),
            const InsetDivider(leadingInset: 14),
            _infoRow(
              AppStrings.t(AppStringKeys.chatInfoGroupVideos),
              () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => SharedMediaView(
                    chatId: widget.chatId,
                    title: widget.title,
                    initialTab: 4,
                    displayTitle: AppStringKeys.chatInfoGroupVideos,
                    lockedTab: true,
                  ),
                ),
              ),
            ),
          ],
          if (_vm.isGroup && _vm.canManageGroup) ...[
            const InsetDivider(leadingInset: 14),
            _infoRow(
              AppStrings.t(
                _vm.isChannel
                    ? AppStringKeys.chatInfoManageChannel
                    : AppStringKeys.chatInfoManageGroup,
              ),
              () async {
                final upgradedChatId = await Navigator.of(context).push<int>(
                  MaterialPageRoute(
                    builder: (_) => GroupManagementView(
                      chatId: widget.chatId,
                      title: _vm.title,
                      isChannel: _vm.isChannel,
                    ),
                  ),
                );
                // A basic group upgraded to a supergroup pops the new
                // chat id: TDLib has already deactivated the old chat,
                // so the shell must open the new one or it would sit on
                // a dead conversation.
                if (upgradedChatId != null && mounted) {
                  await openChatFromCurrentWindow(
                    context,
                    chatId: upgradedChatId,
                    title: _vm.title,
                    replaceCurrent: true,
                  );
                }
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _infoRow(String title, VoidCallback onTap) {
    final c = context.colors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        height: 52,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              Text(title, style: TextStyle(fontSize: 15, color: c.textPrimary)),
              const Spacer(),
              AppIcon(
                HeroAppIcons.chevronRight,
                size: 14,
                color: c.textTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _groupAppsCard() {
    final c = context.colors;
    return Container(
      decoration: _card,
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  AppStrings.t(
                    _vm.isChannel
                        ? AppStringKeys.chatInfoChannelApps
                        : AppStringKeys.chatInfoGroupApps,
                  ),
                  style: TextStyle(fontSize: 15, color: c.textPrimary),
                ),
                const Spacer(),
                AppIcon(
                  HeroAppIcons.chevronRight,
                  size: 14,
                  color: c.textTertiary,
                ),
              ],
            ),
            const SizedBox(height: 16),
            LayoutBuilder(
              builder: (context, constraints) => IconGrid(
                perRow: _gridColumnsForWidth(constraints.maxWidth),
                children: [
                  _groupAppItem(
                    icon: HeroAppIcons.folder.data,
                    color: const Color(0xFFFFB300),
                    label: AppStrings.t(AppStringKeys.topicPostContentFile),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => SharedMediaView(
                          chatId: widget.chatId,
                          title: widget.title,
                          initialTab: 1,
                          displayTitle: _vm.isChannel
                              ? AppStringKeys.chatInfoChannelFiles
                              : AppStringKeys.chatInfoGroupFiles,
                          lockedTab: true,
                        ),
                      ),
                    ),
                  ),
                  _groupAppItem(
                    icon: HeroAppIcons.image.data,
                    color: const Color(0xFF15A7F7),
                    label: AppStrings.t(AppStringKeys.chatInfoAlbum),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => SharedMediaView(
                          chatId: widget.chatId,
                          title: widget.title,
                          displayTitle: _vm.isChannel
                              ? AppStringKeys.chatInfoChannelAlbum
                              : AppStringKeys.chatInfoGroupAlbum,
                          lockedTab: true,
                        ),
                      ),
                    ),
                  ),
                  _groupAppItem(
                    icon: HeroAppIcons.video.data,
                    color: const Color(0xFF7B61FF),
                    label: AppStrings.t(
                      _vm.isChannel
                          ? AppStringKeys.chatInfoChannelVideos
                          : AppStringKeys.chatInfoGroupVideos,
                    ),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => SharedMediaView(
                          chatId: widget.chatId,
                          title: widget.title,
                          initialTab: 4,
                          displayTitle: _vm.isChannel
                              ? AppStringKeys.chatInfoChannelVideos
                              : AppStringKeys.chatInfoGroupVideos,
                          lockedTab: true,
                        ),
                      ),
                    ),
                  ),
                  _groupAppItem(
                    icon: HeroAppIcons.star.data,
                    color: const Color(0xFF18C26E),
                    label: AppStrings.t(AppStringKeys.chatInfoPinnedHighlights),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => PinnedMessagesView(
                          chatId: widget.chatId,
                          title: widget.title,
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
    );
  }

  Widget _groupAppItem({
    required IconData icon,
    required Color color,
    required String label,
    required VoidCallback onTap,
  }) {
    final c = context.colors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 22, color: color),
          ),
          const SizedBox(height: 7),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, color: c.textSecondary),
          ),
        ],
      ),
    );
  }

  int _gridColumnsForWidth(double width) =>
      (width / 70).floor().clamp(5, 12).toInt();

  /// The secret-chat counterpart of Telegram's profile "Self-Destruct Timer"
  /// row. The value is the encrypted message lifetime, so it uses the
  /// seconds-to-a-week presets instead of the cloud chats' day presets.
  Widget _secretChatTimerCard() {
    return SettingsCard(
      children: [
        SettingsRow(
          key: const ValueKey('chatInfoSecretSelfDestruct'),
          title: AppStrings.t(AppStringKeys.secretChatSelfDestructTitle),
          value: TDParse.formatDuration(_vm.autoDeleteTime),
          leading: const SettingsLeadingIcon(icon: HeroAppIcons.clock),
          onTap: _vm.canChangeAutoDelete ? _chooseAutoDelete : null,
          showChevron: _vm.canChangeAutoDelete,
          height: 52,
          leadingInset: 14,
        ),
      ],
    );
  }

  Widget _togglesCard() {
    return SettingsCard(
      children: [
        SettingsSwitchRow(
          title: AppStrings.t(AppStringKeys.chatInfoPinChat),
          value: _vm.isPinned,
          onChanged: _vm.setPinned,
          height: 52,
          leadingInset: 14,
        ),
        const InsetDivider(leadingInset: 14),
        SettingsSwitchRow(
          title: AppStrings.t(AppStringKeys.topicChatMuteMessagesToggle),
          value: _vm.isMuted,
          onChanged: _vm.setMuted,
          height: 52,
          leadingInset: 14,
        ),
        const InsetDivider(leadingInset: 14),
        SettingsSwitchRow(
          title: AppStrings.t(AppStringKeys.chatInfoMoveToGroupAssistant),
          value: _vm.isArchived,
          onChanged: _vm.setArchived,
          height: 52,
          leadingInset: 14,
        ),
        // A secret chat carries its own dedicated timer card above the
        // profile rows; the cloud auto-delete row must not duplicate it.
        if (!_vm.isSecretChat) ...[
          const InsetDivider(leadingInset: 14),
          SettingsRow(
            title: AppStrings.t(AppStringKeys.chatInfoAutoDeleteMessages),
            value: TDParse.formatDuration(_vm.autoDeleteTime),
            onTap: _vm.canChangeAutoDelete ? _chooseAutoDelete : null,
            showChevron: _vm.canChangeAutoDelete,
            height: 52,
            leadingInset: 14,
          ),
        ],
        // Telegram §1.4 feature: the kept-message mirror ships only in
        // opted-in self-builds, and only while the master switch is on — with
        // recording off there is nothing to browse, so the entry and its
        // per-chat switch stay hidden.
        if (allowTelegramTosViolations &&
            MessageHistorySettings.shared.enableAll) ...[
          const InsetDivider(leadingInset: 14),
          SettingsRow(
            key: const ValueKey('chatInfoKeptMessages'),
            title: AppStrings.t(AppStringKeys.historyTitle),
            onTap: () => Navigator.of(context).push(
              AppPageRoute<void>(
                pageBuilder: (_, _, _) =>
                    MessageHistoryView(chatId: widget.chatId),
              ),
            ),
            height: 52,
            leadingInset: 14,
          ),
          // Per-chat recording switch (exclude/re-include without a
          // unified viewer): off stops recording AND drops this chat's
          // kept copies, exactly like the viewer's exclude action.
          const InsetDivider(leadingInset: 14),
          ListenableBuilder(
            listenable: MessageHistoryStore.shared,
            builder: (context, _) {
              final store = MessageHistoryStore.shared;
              final accountUserId = widget.accountUserId;
              final excluded = accountUserId != null
                  ? store.isChatExcludedFor(accountUserId, widget.chatId)
                  : store.isChatExcluded(widget.chatId);
              return SettingsSwitchRow(
                key: const ValueKey('chatInfoKeepRecording'),
                title: AppStrings.t(AppStringKeys.chatInfoKeepRecording),
                value: !excluded,
                onChanged: (value) => value
                    ? (accountUserId != null
                          ? store.includeChatFor(accountUserId, widget.chatId)
                          : store.includeChat(widget.chatId))
                    : _confirmStopRecording(),
                height: 52,
                leadingInset: 14,
              );
            },
          ),
        ],
      ],
    );
  }

  /// Turning recording off deletes this chat's kept copies — confirm first,
  /// exactly like the viewer's exclude action.
  Future<void> _confirmStopRecording() async {
    final confirmed = await showAppConfirmDialog(
      context,
      title: AppStrings.t(AppStringKeys.chatInfoStopRecordingConfirmTitle),
      message: AppStrings.t(AppStringKeys.chatInfoStopRecordingConfirmMessage),
      confirmText: AppStrings.t(AppStringKeys.historyClearAction),
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    final accountUserId = widget.accountUserId;
    if (accountUserId != null) {
      MessageHistoryStore.shared.excludeChatFor(accountUserId, widget.chatId);
    } else {
      MessageHistoryStore.shared.excludeChat(widget.chatId);
    }
  }

  Future<void> _chooseAutoDelete() async {
    if (!_vm.canChangeAutoDelete) return;
    // A secret chat's timer is its encrypted message lifetime: seconds up to
    // a week, not the cloud chats' days-long auto-delete presets.
    final options = _vm.isSecretChat
        ? <(String, int)>[
            for (final seconds in kSecretChatTtlOptions)
              (TDParse.formatDuration(seconds), seconds),
          ]
        : <(String, int)>[
            (AppStrings.t(AppStringKeys.chatInfoAutoDeleteOff), 0),
            (AppStrings.t(AppStringKeys.chatInfoAutoDeleteOneDay), 86400),
            (AppStrings.t(AppStringKeys.chatInfoAutoDeleteSevenDays), 604800),
            (AppStrings.t(AppStringKeys.chatInfoAutoDeleteOneMonth), 2592000),
          ];
    final selected = await showAppModalSheet<int>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: SettingsPanel(
          key: const ValueKey('chatInfoAutoDeleteSheet'),
          margin: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            0,
            AppSpacing.lg,
            AppSpacing.lg,
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.xxl,
                  AppSpacing.lg,
                  AppSpacing.xxl,
                  AppSpacing.md,
                ),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    AppStrings.t(
                      _vm.isSecretChat
                          ? AppStringKeys.secretChatSelfDestructTitle
                          : AppStringKeys.chatInfoAutoDeleteMessages,
                    ),
                    style: AppTextStyle.callout(
                      context.colors.textSecondary,
                    ).copyWith(fontWeight: AppTextWeight.semibold),
                  ),
                ),
              ),
              const SettingsDivider(),
              // Nine lifetimes do not fit every phone (and the sheet is also
              // used on short desktop windows): scroll the rows instead of
              // letting the panel overflow below the screen.
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final option in options)
                        SettingsRow(
                          key: ValueKey(
                            'chatInfoAutoDeleteOption-${option.$2}',
                          ),
                          title: option.$1,
                          showChevron: false,
                          trailing: _vm.autoDeleteTime == option.$2
                              ? AppIcon(
                                  HeroAppIcons.check,
                                  size: AppIconSize.lg,
                                  color: AppTheme.brand,
                                )
                              : null,
                          onTap: () =>
                              Navigator.of(sheetContext).pop(option.$2),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (selected == null) return;
    try {
      await _vm.setAutoDeleteTime(selected);
    } catch (error) {
      if (mounted) showToast(context, '$error');
    }
  }

  Widget _destructiveCard() {
    final canLeave = _vm.isGroup && _vm.isMember;
    if (!_vm.canClearHistory && !canLeave) return const SizedBox.shrink();
    return Container(
      decoration: _card,
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          if (_vm.canClearHistory)
            _destructiveRow(
              AppStrings.t(AppStringKeys.chatInfoClearHistory),
              _clearHistory,
            ),
          // Only a confirmed member can quit — hide 退出 for non-joined groups/channels.
          if (canLeave) ...[
            if (_vm.canClearHistory) const InsetDivider(leadingInset: 0),
            _destructiveRow(
              AppStrings.t(
                _vm.isChannel
                    ? AppStringKeys.topicChatLeaveChannel
                    : AppStringKeys.chatInfoLeaveGroup,
              ),
              _leaveChat,
            ),
          ],
        ],
      ),
    );
  }

  Widget _destructiveRow(String title, VoidCallback onTap) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        height: 52,
        child: Center(
          child: Text(
            title,
            style: TextStyle(fontSize: 15, color: AppTheme.tagRed),
          ),
        ),
      ),
    );
  }

  Future<void> _clearHistory() async {
    final confirmed = await showTwoStepClearHistoryDialog(
      context,
      chatTitle: widget.title,
    );
    if (!mounted || !confirmed) return;
    try {
      await _vm.clearHistory();
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) showToast(context, _vm.actionErrorNotice(error));
    }
  }

  Future<void> _leaveChat() async {
    final action = _vm.isChannel
        ? AppStringKeys.topicChatLeaveChannel
        : AppStringKeys.chatInfoLeaveGroup;
    final impact = AppStrings.t(AppStringKeys.chatLeaveAndDeleteDescription, {
      'value1': widget.title,
    });
    final confirmed = await showTwoStepDestructiveConfirmation(
      context,
      firstTitle: action,
      firstMessage: impact,
      firstConfirmText: AppStringKeys.confirmContinue,
      finalTitle: AppStrings.t(AppStringKeys.chatDeleteFinalQuestion, {
        'value1': widget.title,
      }),
      finalMessage:
          '$impact\n\n${AppStringKeys.chatDeleteFinalWarning.l10n(context)}',
      finalConfirmText: action,
    );
    if (!mounted || !confirmed) return;
    try {
      await _vm.leaveChat();
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) showToast(context, _vm.actionErrorNotice(error));
    }
  }
}

class ChatFolderMembershipView extends StatefulWidget {
  const ChatFolderMembershipView({
    super.key,
    required this.chatId,
    required this.title,
    this.query,
    this.folderUpdate,
    this.updates,
  });

  final int chatId;
  final String title;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>)? query;
  final Map<String, dynamic>? Function()? folderUpdate;
  final Stream<Map<String, dynamic>>? updates;

  @override
  State<ChatFolderMembershipView> createState() =>
      _ChatFolderMembershipViewState();
}

class _FolderMembership {
  _FolderMembership({
    required this.id,
    required this.title,
    required this.folder,
    required this.selected,
    required this.autoSelected,
    this.editable = true,
  });

  final int id;
  final String title;
  Map<String, dynamic> folder;
  bool selected;
  bool autoSelected;
  final bool editable;
  bool saving = false;
}

class _ChatFolderMembershipViewState extends State<ChatFolderMembershipView> {
  final List<_FolderMembership> _folders = [];
  late final Future<Map<String, dynamic>> Function(Map<String, dynamic>)
  _query = widget.query ?? TdClient.shared.query;
  late final Map<String, dynamic>? Function() _folderUpdate =
      widget.folderUpdate ?? (() => TdClient.shared.latestChatFoldersUpdate);
  StreamSubscription<Map<String, dynamic>>? _folderSubscription;
  bool _loading = true;
  bool _showCreatePrompt = false;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _folderSubscription = (widget.updates ?? TdClient.shared.subscribe())
        .listen((update) {
          if (update.type == 'updateChatFolders') {
            _load(folderSnapshot: update);
          }
        });
    _load();
  }

  @override
  void dispose() {
    _folderSubscription?.cancel();
    super.dispose();
  }

  Future<void> _load({Map<String, dynamic>? folderSnapshot}) async {
    final generation = ++_loadGeneration;
    if (_folders.isEmpty && mounted) setState(() => _loading = true);

    final activeFolderIds = <int>{};
    try {
      final chat = await _query({'@type': 'getChat', 'chat_id': widget.chatId});
      for (final pos
          in chat.objects('positions') ?? const <Map<String, dynamic>>[]) {
        final list = pos.obj('list');
        if (list?.type == 'chatListFolder' && (pos.int64('order') ?? 0) > 0) {
          final id = list?.integer('chat_folder_id');
          if (id != null) activeFolderIds.add(id);
        }
      }
    } catch (error) {
      debugPrint('Unable to read chat folder positions: $error');
    }

    final infos = folderSnapshot ?? _folderUpdate();
    if (infos == null) {
      if (mounted && generation == _loadGeneration) {
        setState(() => _loading = false);
      }
      return;
    }

    try {
      final raw =
          infos.objects('chat_folders') ??
          infos.objects('chat_folder_infos') ??
          const <Map<String, dynamic>>[];
      final loaded = <_FolderMembership>[];
      for (final info in raw) {
        final id = info.integer('id') ?? info.integer('chat_folder_id');
        if (id == null) continue;
        Map<String, dynamic>? folder;
        try {
          folder = await _query({
            '@type': 'getChatFolder',
            'chat_folder_id': id,
          });
        } catch (error) {
          debugPrint('Unable to read chat folder $id: $error');
        }
        if (folder == null) {
          loaded.add(
            _FolderMembership(
              id: id,
              title: _folderTitle(const <String, dynamic>{}, info, id),
              folder: const <String, dynamic>{},
              selected: activeFolderIds.contains(id),
              autoSelected: activeFolderIds.contains(id),
              editable: false,
            ),
          );
          continue;
        }
        final included = _ids(folder, 'included_chat_ids');
        final excluded = _ids(folder, 'excluded_chat_ids');
        final autoSelected =
            activeFolderIds.contains(id) &&
            !included.contains(widget.chatId) &&
            !excluded.contains(widget.chatId);
        loaded.add(
          _FolderMembership(
            id: id,
            title: _folderTitle(folder, info, id),
            folder: folder,
            selected: included.contains(widget.chatId) || autoSelected,
            autoSelected: autoSelected,
          ),
        );
      }
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _folders
          ..clear()
          ..addAll(loaded);
        _loading = false;
      });
    } catch (error) {
      debugPrint('Unable to refresh chat folders: $error');
      if (!mounted || generation != _loadGeneration) return;
      setState(() => _loading = false);
    }
  }

  static Set<int> _ids(Map<String, dynamic> folder, String key) =>
      (folder.int64Array(key) ?? const <int>[]).toSet();

  static String _folderTitle(
    Map<String, dynamic> folder,
    Map<String, dynamic> info,
    int id,
  ) {
    final title =
        folder.str('title') ??
        folder.obj('title')?.str('text') ??
        folder.obj('name')?.obj('text')?.str('text') ??
        info.obj('name')?.obj('text')?.str('text') ??
        info.obj('title')?.str('text') ??
        info.str('title') ??
        info.str('name');
    return (title == null || title.isEmpty)
        ? AppStrings.t(AppStringKeys.chatInfoFolderName, {'value1': id})
        : title;
  }

  Future<void> _toggle(_FolderMembership item, bool value) async {
    if (!item.editable || item.saving || item.selected == value) return;
    setState(() {
      item.selected = value;
      item.saving = true;
    });

    final previous = Map<String, dynamic>.from(item.folder);
    final wasAutoSelected = item.autoSelected;
    final updated = _folderWithMembership(item, value);
    try {
      await _query({
        '@type': 'editChatFolder',
        'chat_folder_id': item.id,
        'folder': updated,
      });
      if (!mounted) return;
      setState(() {
        item.folder = updated;
        item.autoSelected = value ? false : wasAutoSelected;
        item.saving = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        item.folder = previous;
        item.selected = !value;
        item.saving = false;
      });
    }
  }

  Map<String, dynamic> _folderWithMembership(
    _FolderMembership item,
    bool include,
  ) {
    final folder = item.folder;
    final included = _ids(folder, 'included_chat_ids');
    final excluded = _ids(folder, 'excluded_chat_ids');
    if (include) {
      included.add(widget.chatId);
      excluded.remove(widget.chatId);
    } else {
      included.remove(widget.chatId);
      if (item.autoSelected) {
        excluded.add(widget.chatId);
      } else {
        excluded.remove(widget.chatId);
      }
    }

    return _chatFolderPayload(
      folder,
      includedChatIds: included,
      excludedChatIds: excluded,
    );
  }

  static Map<String, dynamic> _chatFolderPayload(
    Map<String, dynamic> folder, {
    required Set<int> includedChatIds,
    required Set<int> excludedChatIds,
  }) => ChatFolderDraft.fromRaw(folder)
      .copyWith(
        includedChatIds: includedChatIds,
        excludedChatIds: excludedChatIds,
      )
      .toRequest();

  void _openCreateFolderPrompt() {
    if (_showCreatePrompt) return;
    setState(() => _showCreatePrompt = true);
  }

  Future<void> _createFolder(String title) async {
    final normalizedTitle = title.trim();
    if (normalizedTitle.isEmpty) return;
    setState(() {
      _showCreatePrompt = false;
      _loading = true;
    });
    final folder = _chatFolderPayload(
      {'@type': 'chatFolder', 'title': normalizedTitle},
      includedChatIds: {widget.chatId},
      excludedChatIds: const <int>{},
    );
    try {
      final info = await _query({
        '@type': 'createChatFolder',
        'folder': folder,
      });
      if (!mounted) return;
      final id = info.integer('id') ?? info.integer('chat_folder_id');
      setState(() {
        if (id != null && !_folders.any((item) => item.id == id)) {
          _folders.add(
            _FolderMembership(
              id: id,
              title: normalizedTitle,
              folder: folder,
              selected: true,
              autoSelected: false,
            ),
          );
        }
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
      showToast(context, AppStringKeys.chatInfoCreateFolderFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return ColoredBox(
      color: c.groupedBackground,
      child: Stack(
        children: [
          Column(
            children: [
              NavHeader(
                title: AppStrings.t(AppStringKeys.chatInfoChatFolders),
                onBack: () => Navigator.of(context).pop(),
                trailing: GestureDetector(
                  key: const ValueKey('chat-folder-add'),
                  behavior: HitTestBehavior.opaque,
                  onTap: _loading ? null : _openCreateFolderPrompt,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: AppIcon(
                      HeroAppIcons.plus,
                      size: 24,
                      color: _loading ? c.textTertiary : c.textPrimary,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: _loading && _folders.isEmpty
                    ? const Center(child: _ChatFolderSpinner())
                    : _body(),
              ),
            ],
          ),
          if (_showCreatePrompt)
            Positioned.fill(
              child: _CreateChatFolderPrompt(
                onCancel: () => setState(() => _showCreatePrompt = false),
                onCreate: _createFolder,
              ),
            ),
        ],
      ),
    );
  }

  Widget _body() {
    final c = context.colors;
    if (_folders.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(HeroAppIcons.folder, size: 42, color: c.textTertiary),
            const SizedBox(height: 12),
            Text(
              AppStrings.t(AppStringKeys.chatInfoNoFolders),
              style: TextStyle(color: c.textSecondary, fontSize: 15),
            ),
            const SizedBox(height: 18),
            _ChatFolderAction(
              key: const ValueKey('chat-folder-empty-create'),
              label: AppStrings.t(AppStringKeys.chatInfoNewFolder),
              onTap: _openCreateFolderPrompt,
            ),
          ],
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 24),
      children: [
        Container(
          decoration: BoxDecoration(
            color: c.card,
            borderRadius: BorderRadius.circular(AppRadius.card),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < _folders.length; i++) ...[
                _folderRow(_folders[i]),
                if (i < _folders.length - 1)
                  const InsetDivider(leadingInset: 50),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Text(
            AppStrings.t(AppStringKeys.chatInfoDisableExplicitFolderWarning),
            style: TextStyle(fontSize: 13, color: c.textTertiary),
          ),
        ),
      ],
    );
  }

  Widget _folderRow(_FolderMembership item) {
    final c = context.colors;
    return SizedBox(
      height: 56,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(
          children: [
            AppIcon(HeroAppIcons.folder, size: 22, color: AppTheme.brand),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 16, color: c.textPrimary),
              ),
            ),
            if (item.saving)
              const SizedBox(width: 28, child: _ChatFolderSpinner(size: 18))
            else
              Opacity(
                opacity: item.editable ? 1 : 0.45,
                child: _ChatFolderToggle(
                  key: ValueKey('chat-folder-toggle-${item.id}'),
                  value: item.selected,
                  onChanged: item.editable
                      ? (value) => _toggle(item, value)
                      : null,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ChatFolderAction extends StatelessWidget {
  const _ChatFolderAction({
    super.key,
    required this.label,
    required this.onTap,
  });

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 42,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 24),
          decoration: BoxDecoration(
            color: AppTheme.brand,
            borderRadius: BorderRadius.circular(21),
          ),
          child: Text(
            label,
            style: const TextStyle(
              color: Color(0xFFFFFFFF),
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

class _ChatFolderToggle extends StatelessWidget {
  const _ChatFolderToggle({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      toggled: value,
      enabled: onChanged != null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onChanged == null ? null : () => onChanged!(!value),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          width: 50,
          height: 30,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: value ? AppTheme.brand : context.colors.textTertiary,
            borderRadius: BorderRadius.circular(15),
          ),
          child: AnimatedAlign(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOut,
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              width: 26,
              height: 26,
              decoration: const BoxDecoration(
                color: Color(0xFFFFFFFF),
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: Color(0x30000000),
                    blurRadius: 3,
                    offset: Offset(0, 1),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ChatFolderSpinner extends StatefulWidget {
  const _ChatFolderSpinner({this.size = 26});

  final double size;

  @override
  State<_ChatFolderSpinner> createState() => _ChatFolderSpinnerState();
}

class _ChatFolderSpinnerState extends State<_ChatFolderSpinner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 850),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RotationTransition(
      turns: _controller,
      child: AppIcon(
        HeroAppIcons.circleNotch,
        size: widget.size,
        color: AppTheme.brand,
      ),
    );
  }
}

class _CreateChatFolderPrompt extends StatefulWidget {
  const _CreateChatFolderPrompt({
    required this.onCancel,
    required this.onCreate,
  });

  final VoidCallback onCancel;
  final ValueChanged<String> onCreate;

  @override
  State<_CreateChatFolderPrompt> createState() =>
      _CreateChatFolderPromptState();
}

class _CreateChatFolderPromptState extends State<_CreateChatFolderPrompt> {
  late final TextEditingController _controller = TextEditingController()
    ..addListener(_handleChanged);
  final FocusNode _focusNode = FocusNode();

  bool get _canCreate => _controller.text.trim().isNotEmpty;

  void _handleChanged() => setState(() {});

  void _submit() {
    if (_canCreate) widget.onCreate(_controller.text);
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_handleChanged)
      ..dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    return GestureDetector(
      key: const ValueKey('chat-folder-create-prompt'),
      behavior: HitTestBehavior.opaque,
      onTap: widget.onCancel,
      child: ColoredBox(
        color: const Color(0x99000000),
        child: AnimatedPadding(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + keyboardInset),
          child: Center(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {},
              child: Container(
                width: 360,
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
                decoration: BoxDecoration(
                  color: c.card,
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x30000000),
                      blurRadius: 28,
                      offset: Offset(0, 12),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      AppStrings.t(AppStringKeys.chatInfoCreateFolderTitle),
                      style: TextStyle(
                        color: c.textPrimary,
                        fontSize: 19,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Container(
                      height: 46,
                      alignment: Alignment.centerLeft,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        color: c.searchFill,
                        borderRadius: BorderRadius.circular(AppRadius.card),
                      ),
                      child: Stack(
                        alignment: Alignment.centerLeft,
                        children: [
                          if (_controller.text.isEmpty)
                            IgnorePointer(
                              child: Text(
                                AppStrings.t(
                                  AppStringKeys.chatInfoFolderNameLabel,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: c.textTertiary,
                                  fontSize: 15,
                                ),
                              ),
                            ),
                          EditableText(
                            key: const ValueKey('chat-folder-name-input'),
                            controller: _controller,
                            focusNode: _focusNode,
                            autofocus: true,
                            textInputAction: TextInputAction.done,
                            onSubmitted: (_) => _submit(),
                            style: TextStyle(
                              color: c.textPrimary,
                              fontSize: 15,
                            ),
                            cursorColor: AppTheme.brand,
                            backgroundCursorColor: c.textTertiary,
                            selectionColor: AppTheme.brand.withValues(
                              alpha: 0.2,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        _ChatFolderPromptAction(
                          label: AppStrings.t(
                            AppStringKeys.countryPickerCancel,
                          ),
                          color: c.textSecondary,
                          onTap: widget.onCancel,
                        ),
                        const SizedBox(width: 8),
                        _ChatFolderPromptAction(
                          key: const ValueKey('chat-folder-create-submit'),
                          label: AppStrings.t(AppStringKeys.chatInfoCreate),
                          color: const Color(0xFFFFFFFF),
                          fillColor: AppTheme.brand,
                          enabled: _canCreate,
                          onTap: _submit,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ChatFolderPromptAction extends StatelessWidget {
  const _ChatFolderPromptAction({
    super.key,
    required this.label,
    required this.color,
    required this.onTap,
    this.fillColor,
    this.enabled = true,
  });

  final String label;
  final Color color;
  final Color? fillColor;
  final VoidCallback onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? onTap : null,
        child: Opacity(
          opacity: enabled ? 1 : 0.38,
          child: Container(
            height: 38,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 17),
            decoration: BoxDecoration(
              color: fillColor,
              borderRadius: BorderRadius.circular(19),
            ),
            child: Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ChatInfoViewModel extends ChangeNotifier {
  ChatInfoViewModel({required this.chatId, required this.title});

  final int chatId;
  String title;
  TdFileRef? photo;
  bool isGroup = false;
  bool isChannel = false;
  int memberCount = 0;
  String groupNumber = ''; // supergroup / basic-group id, shown as 群号
  String? username; // public @username (supergroups only)
  bool isPublic = false; // has a public username → searchable
  bool isPinned = false;
  bool isMuted = false;
  bool isArchived = false;
  int autoDeleteTime = 0;
  List<ChatMember> members = [];
  // Suppresses progressive streaming during a refresh: the strip is already
  // showing a full cached list, so filling it one member at a time would
  // shrink it back to one and regrow.
  bool _paintedFromCache = false;
  bool canInvite = false;
  bool canRemove = false;
  bool canManageGroup = false;
  bool canManageDirectMessages = false;
  bool isDirectMessagesGroup = false;
  bool isAdministeredDirectMessagesGroup = false;
  int directMessagesChatId = 0;

  /// The peer of a private / secret chat; 0 for groups and channels. Parsed
  /// from `chatTypePrivate` / `chatTypeSecret` on load, so the identity row can
  /// open their profile.
  int peerUserId = 0;
  bool get canOpenDirectMessages =>
      directMessagesChatId != 0 && !isDirectMessagesGroup;
  bool get opensDirectMessagesAsTopics =>
      isAdministeredDirectMessagesGroup || canManageDirectMessages;
  bool canChangeAutoDelete = false;
  bool isSecretChat = false;
  bool isMember = false; // confirmed member → may quit; false hides 退出
  bool canClearHistory = false;
  bool _loaded = false;
  String? _notice;
  // Group / channel description (plain text) with link entities parsed
  String description = '';
  List<MessageTextEntity> descriptionEntities = const [];

  String? takeNotice() {
    final value = _notice;
    _notice = null;
    return value;
  }

  /// Parse plain-text description into entities for URLs, @mentions, and emails.
  void _setDescription(String text) {
    description = text;
    if (text.isEmpty) {
      descriptionEntities = const [];
      return;
    }
    final entities = <MessageTextEntity>[];
    // URL pattern (http/https)
    final urlPattern = RegExp(r'https?://[^\s]+');
    // Email pattern
    final emailPattern = RegExp(
      r'[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}',
    );
    // @username pattern
    final mentionPattern = RegExp(r'@[a-zA-Z0-9_]{5,}');

    void addMatches(
      RegExp pattern,
      String entityType, {
      String? url,
      int? userId,
    }) {
      for (final match in pattern.allMatches(text)) {
        // Avoid overlapping entities
        if (entities.any((e) => match.start < e.end && match.end > e.offset)) {
          continue;
        }
        entities.add(
          MessageTextEntity(
            offset: match.start,
            length: match.end - match.start,
            type: entityType,
            url: url,
            userId: userId,
          ),
        );
      }
    }

    addMatches(urlPattern, 'textEntityTypeUrl');
    addMatches(emailPattern, 'textEntityTypeEmailAddress');
    addMatches(mentionPattern, 'textEntityTypeMention');

    entities.sort((a, b) => a.offset.compareTo(b.offset));
    descriptionEntities = entities;
  }

  void load() {
    if (_loaded) return;
    _loaded = true;
    _seedMembersFromCache();
    _loadAsync();
  }

  /// Paints a previously resolved member strip before the network pass starts,
  /// so switching back to a chat does not replay the whole resolve. The strip
  /// stays live: [_loadMembers] still refreshes and overwrites it.
  void _seedMembersFromCache() {
    final cached = ChatMembersCache.shared.read(
      accountSlot: TdClient.shared.activeSlot,
      chatId: chatId,
    );
    if (cached == null) return;
    members = cached.members;
    memberCount = cached.memberCount;
    _paintedFromCache = true;
  }

  Future<void> _loadAsync() async {
    Map<String, dynamic> chat;
    try {
      chat = await TdClient.shared.query({
        '@type': 'getChat',
        'chat_id': chatId,
      });
    } catch (_) {
      _loaded = false;
      return;
    }
    final t = chat.str('title');
    if (t != null && t.isNotEmpty) title = t;
    photo = TDParse.smallPhoto(chat.obj('photo'));
    final kind = TDParse.chatKind(chat);
    isChannel = kind == ChatKind.channel;
    isGroup = kind == ChatKind.group || kind == ChatKind.channel;
    isSecretChat = kind == ChatKind.secret;
    canClearHistory = chatDeleteCapabilities(chat).canDeleteForSelf;
    canChangeAutoDelete = !isGroup;
    isMuted = ScopeNotificationSettings.shared.isMuted(chat);
    autoDeleteTime =
        chat.obj('message_auto_delete_time')?.integer('time') ??
        chat.integer('message_auto_delete_time') ??
        chat.integer('auto_delete_time') ??
        0;
    final type = chat.obj('type');
    if (type?.type == 'chatTypePrivate' || type?.type == 'chatTypeSecret') {
      peerUserId = type?.int64('user_id') ?? 0;
    }
    if (type?.type == 'chatTypeSupergroup') {
      groupNumber = type?.int64('supergroup_id')?.toString() ?? '';
    } else if (type?.type == 'chatTypeBasicGroup') {
      groupNumber = type?.int64('basic_group_id')?.toString() ?? '';
    }
    for (final pos
        in chat.objects('positions') ?? const <Map<String, dynamic>>[]) {
      switch (pos.obj('list')?.type) {
        case 'chatListMain':
          isPinned = pos.boolean('is_pinned') ?? false;
        case 'chatListArchive':
          isArchived = (pos.int64('order') ?? 0) > 0;
      }
    }
    notifyListeners();
    if (isGroup) {
      await _loadGroupMeta(chat);
      await _loadSelfPermissions(chat);
    }
    await _loadMembers(chat);
  }

  /// Public @username (supergroups) → determines searchability + the 群号 line's
  /// trailing chip (@handle when public, 不允许被搜索 lock when private).
  Future<void> _loadGroupMeta(Map<String, dynamic> chat) async {
    final type = chat.obj('type');
    try {
      if (type?.type == 'chatTypeSupergroup') {
        final sgid = type?.int64('supergroup_id');
        final sg = await TdClient.shared.query({
          '@type': 'getSupergroup',
          'supergroup_id': sgid,
        });
        final uname = sg.obj('usernames')?.str('editable_username') ?? '';
        username = uname.isEmpty ? null : uname;
        isPublic = uname.isNotEmpty;
        isDirectMessagesGroup = sg.boolean('is_direct_messages_group') ?? false;
        isAdministeredDirectMessagesGroup =
            sg.boolean('is_administered_direct_messages_group') ?? false;
        if (isAdministeredDirectMessagesGroup) {
          directMessagesChatId = chatId;
          canManageDirectMessages = true;
        }
        _applySelfStatus(sg.obj('status'), defaultInvite: false);
        // Fetch supergroupFullInfo for the description.
        try {
          final info = await TdClient.shared.query({
            '@type': 'getSupergroupFullInfo',
            'supergroup_id': sgid,
          });
          final desc = info.str('description') ?? '';
          _setDescription(desc);
          memberCount = info.integer('member_count') ?? memberCount;
          final linkedDirectMessagesChatId =
              info.int64('direct_messages_chat_id') ?? 0;
          if (linkedDirectMessagesChatId != 0 &&
              !isAdministeredDirectMessagesGroup) {
            directMessagesChatId = linkedDirectMessagesChatId;
          }
        } catch (_) {}
      }
    } catch (_) {}
    notifyListeners();
  }

  /// Whether the current user can invite / remove members — gates the 邀请/移除
  /// action tiles. Creator = both; admin = per rights; member = default invite.
  Future<void> _loadSelfPermissions(Map<String, dynamic> chat) async {
    final defaultInvite =
        chat.obj('permissions')?.boolean('can_invite_users') ?? false;
    try {
      final me = await TdClient.shared.query({'@type': 'getMe'});
      final uid = me.int64('id');
      final member = await TdClient.shared.query({
        '@type': 'getChatMember',
        'chat_id': chatId,
        'member_id': {'@type': 'messageSenderUser', 'user_id': uid},
      });
      _applySelfStatus(member.obj('status'), defaultInvite: defaultInvite);
    } catch (_) {
      canInvite = defaultInvite;
      canRemove = false;
      canManageGroup = false;
      canChangeAutoDelete = !isGroup;
      isMember = isMember && isChannel;
    }
    notifyListeners();
  }

  void _applySelfStatus(
    Map<String, dynamic>? status, {
    required bool defaultInvite,
  }) {
    switch (status?.type) {
      case 'chatMemberStatusCreator':
        isMember = true;
        canInvite = true;
        canRemove = true;
        canManageGroup = true;
        canManageDirectMessages = true;
        canChangeAutoDelete = true;
      case 'chatMemberStatusAdministrator':
        final rights = status?.obj('rights');
        isMember = true;
        canInvite = rights?.boolean('can_invite_users') ?? false;
        canRemove = rights?.boolean('can_restrict_members') ?? false;
        canManageGroup = true;
        canManageDirectMessages =
            rights?.boolean('can_manage_direct_messages') ?? false;
        canChangeAutoDelete = rights?.boolean('can_change_info') ?? false;
      case 'chatMemberStatusMember':
        isMember = true;
        canInvite = defaultInvite;
        canRemove = false;
        canManageGroup = false;
        canManageDirectMessages = false;
        canChangeAutoDelete = false;
      case 'chatMemberStatusRestricted':
        isMember = status?.boolean('is_member') ?? false;
        canInvite = defaultInvite;
        canRemove = false;
        canManageGroup = false;
        canManageDirectMessages = false;
        canChangeAutoDelete = false;
      case 'chatMemberStatusLeft':
      case 'chatMemberStatusBanned':
        isMember = false;
        canInvite = false;
        canRemove = false;
        canManageGroup = false;
        canManageDirectMessages = false;
        canChangeAutoDelete = false;
      default:
        isMember = false;
        canInvite = defaultInvite;
        canRemove = false;
        canManageGroup = false;
        canManageDirectMessages = false;
        canChangeAutoDelete = !isGroup;
    }
  }

  Future<void> _loadMembers(Map<String, dynamic> chat) async {
    final type = chat.obj('type');
    try {
      if (type?.type == 'chatTypeBasicGroup') {
        final gid = type?.int64('basic_group_id');
        if (gid == null) return;
        final full = await TdClient.shared.query({
          '@type': 'getBasicGroupFullInfo',
          'basic_group_id': gid,
        });
        final raw = full.objects('members') ?? const <Map<String, dynamic>>[];
        memberCount = raw.length;
        await _resolveMembers(raw);
        // Extract description from basic group full info.
        final desc = full.str('description') ?? '';
        _setDescription(desc);
      } else if (type?.type == 'chatTypeSupergroup') {
        final sgid = type?.int64('supergroup_id');
        if (sgid == null) return;
        final result = await TdClient.shared.query({
          '@type': 'getSupergroupMembers',
          'supergroup_id': sgid,
          'filter': {'@type': 'supergroupMembersFilterRecent'},
          'offset': 0,
          'limit': 30,
        });
        final raw = result.objects('members') ?? const <Map<String, dynamic>>[];
        // _loadGroupMeta already set memberCount from the accurate
        // getSupergroupFullInfo response; only fall back here when that
        // was unavailable.
        if (memberCount == 0) {
          memberCount =
              result.integer('member_count') ??
              result.integer('total_count') ??
              raw.length;
        }
        await _resolveMembers(raw);
      }
    } catch (_) {}
  }

  Future<void> _resolveMembers(List<Map<String, dynamic>> raw) async {
    final result = <ChatMember>[];
    for (final entry in raw.take(20)) {
      final memberId = entry.obj('member_id');
      if (memberId?.type != 'messageSenderUser') continue;
      final uid = memberId?.int64('user_id');
      if (uid == null) continue;
      try {
        // TDLib guarantees updateUser lands before the id is handed to us, so
        // the index usually already holds this user and the round-trip is
        // pure latency — the resolve is sequential, so it costs the strip a
        // full RTT per member.
        final user =
            TdUserIndex.shared.userFor(TdClient.shared.activeSlot, uid) ??
            await TdClient.shared.query({'@type': 'getUser', 'user_id': uid});
        final status = entry.obj('status');
        final roleTitle = _memberTitle(entry, status);
        var role = switch (status?.type) {
          'chatMemberStatusCreator' => MemberRole.owner,
          'chatMemberStatusAdministrator' => MemberRole.admin,
          _ => null,
        };
        if (role == null && roleTitle != null) role = MemberRole.member;
        result.add(
          ChatMember(
            uid,
            TDParse.userName(user),
            TDParse.smallPhoto(user.obj('profile_photo')),
            role: role,
            roleTitle: roleTitle,
          ),
        );
        // Stream after each resolve so the grid fills progressively and a slow
        // or failing lookup can't keep the whole list empty. Skipped once a
        // cached strip is on screen — there is nothing to fill in, and the
        // partial lists would only flicker.
        if (!_paintedFromCache) {
          members = List.of(result);
          notifyListeners();
        }
      } catch (_) {}
    }
    if (result.isNotEmpty) {
      if (_paintedFromCache) {
        // Swap in one step. An empty result here means the refresh failed
        // rather than that the group emptied, so the cached strip stands.
        members = List.of(result);
        notifyListeners();
      }
      ChatMembersCache.shared.store(
        accountSlot: TdClient.shared.activeSlot,
        chatId: chatId,
        members: result,
        memberCount: memberCount,
      );
    }
  }

  String? _memberTitle(
    Map<String, dynamic> member,
    Map<String, dynamic>? status,
  ) {
    final raw =
        status?.str('custom_title') ??
        member.str('custom_title') ??
        member.str('tag') ??
        status?.str('title') ??
        member.str('title');
    final title = raw?.trim();
    return title == null || title.isEmpty ? null : title;
  }

  void setPinned(bool value) {
    isPinned = value;
    notifyListeners();
    unawaited(_setPinned(value));
  }

  Future<void> _setPinned(bool value) async {
    try {
      await TdClient.shared.query({
        '@type': 'toggleChatIsPinned',
        'chat_list': {'@type': 'chatListMain'},
        'chat_id': chatId,
        'is_pinned': value,
      });
    } catch (e) {
      isPinned = !value;
      _notice = _pinErrorNotice(e);
      notifyListeners();
    }
  }

  void setMuted(bool value) {
    isMuted = value;
    notifyListeners();
    final client = TdClient.shared;
    final id = client.activeClientId;
    patchChatNotifications(
      (request) => client.queryTo(request, id),
      chatId,
      muteFor: value ? 2147483647 : 0,
    ).catchError((Object _) {
      isMuted = !value;
      if (hasListeners) notifyListeners();
      return <String, dynamic>{};
    });
  }

  void setArchived(bool value) {
    isArchived = value;
    notifyListeners();
    TdClient.shared
        .query({
          '@type': 'addChatToList',
          'chat_id': chatId,
          'chat_list': {'@type': value ? 'chatListArchive' : 'chatListMain'},
        })
        .catchError((_) {
          isArchived = !value;
          notifyListeners();
          return <String, dynamic>{};
        });
  }

  Future<void> setAutoDeleteTime(int seconds) async {
    if (!canChangeAutoDelete) return;
    final previous = autoDeleteTime;
    autoDeleteTime = seconds;
    notifyListeners();
    try {
      await TdClient.shared.query({
        '@type': 'setChatMessageAutoDeleteTime',
        'chat_id': chatId,
        // TDLib's per-chat field is a plain int32; only the account-wide
        // default uses the messageAutoDeleteTime object.
        'message_auto_delete_time': seconds,
      });
    } catch (_) {
      autoDeleteTime = previous;
      notifyListeners();
      rethrow;
    }
  }

  Future<void> clearHistory() async {
    try {
      await clearChatHistoryForSelf(
        chatId: chatId,
        query: TdClient.shared.query,
      );
    } on ChatRemovalUnavailable {
      canClearHistory = false;
      notifyListeners();
      rethrow;
    }
    TdClient.shared.emitLocalUpdate({
      '@type': 'mithkaChatHistoryCleared',
      'chat_id': chatId,
    });
  }

  Future<void> leaveChat() async {
    await leaveChatAndRemoveFromList(
      chatId: chatId,
      query: TdClient.shared.query,
      onLeft: () {
        isMember = false;
        canClearHistory = false;
        notifyListeners();
        TdClient.shared.emitLocalUpdate(chatLeftLocalUpdate(chatId));
      },
    );
  }

  String actionErrorNotice(Object error) {
    if (error is ChatRemovalUnavailable) {
      return AppStrings.t(AppStringKeys.chatDeleteUnavailable);
    }
    if (error is ChatLeaveHistoryCleanupFailed) {
      return AppStrings.t(
        isChannel
            ? AppStringKeys.chatLeaveHistoryCleanupFailedChannel
            : AppStringKeys.chatLeaveHistoryCleanupFailed,
      );
    }
    final message = error is TdError ? error.message : error.toString();
    final text = message.trim();
    return text.isEmpty
        ? AppStrings.t(AppStringKeys.topicPostContentActionFailed)
        : '${AppStrings.t(AppStringKeys.topicPostContentActionFailed)}: $text';
  }

  String _pinErrorNotice(Object error) {
    final message = error is TdError ? error.message : error.toString();
    final text = message.trim();
    final normalized = text.toLowerCase().replaceAll('_', ' ');
    final hitPinned =
        normalized.contains('pin') ||
        normalized.contains('pinned') ||
        normalized.contains(AppStrings.t(AppStringKeys.chatInfoPin));
    final hitLimit =
        normalized.contains('limit') ||
        normalized.contains('too many') ||
        normalized.contains('too much') ||
        normalized.contains('many') ||
        normalized.contains('much') ||
        normalized.contains(AppStrings.t(AppStringKeys.chatInfoPinLimit));
    if (hitPinned && hitLimit) {
      return AppStrings.t(AppStringKeys.chatInfoPinLimitReachedError);
    }
    return text.isEmpty
        ? AppStrings.t(AppStringKeys.chatInfoPinFailed)
        : AppStrings.t(AppStringKeys.chatInfoPinFailedWithReason, {
            'value1': text,
          });
  }
}
