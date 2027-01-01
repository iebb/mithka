//
//  group_management_log_view.dart
//
//  群管理记录 backed by TDLib getChatEventLog.
//

import 'package:flutter/material.dart';
import 'package:mithka/l10n/app_localizations.dart';

import '../../components/app_icons.dart';
import '../../components/empty_state.dart';
import '../../components/photo_avatar.dart';
import '../../components/ui_components.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_models.dart';
import '../../theme/app_theme.dart';
import '../../theme/date_text.dart';

class GroupManagementLogView extends StatefulWidget {
  const GroupManagementLogView({
    super.key,
    required this.chatId,
    required this.title,
    this.isChannel = false,
  });

  final int chatId;
  final String title;
  final bool isChannel;

  @override
  State<GroupManagementLogView> createState() => _GroupManagementLogViewState();
}

class _GroupManagementLogViewState extends State<GroupManagementLogView> {
  final TdClient _client = TdClient.shared;
  final Map<int, _UserSummary> _users = {};
  bool _loading = true;
  bool _failed = false;
  List<Map<String, dynamic>> _events = [];
  bool _hasMore = false;
  bool _loadingMore = false;

  /// Bumped by every full reload so an in-flight older page can never
  /// append to a list a refresh already replaced.
  int _loadGeneration = 0;

  static const _pageSize = 50;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    setState(() {
      _loading = true;
      _loadingMore = false;
      _failed = false;
      _hasMore = false;
    });
    try {
      final res = await _client.query({
        '@type': 'getChatEventLog',
        'chat_id': widget.chatId,
        'query': '',
        'from_event_id': 0,
        'limit': _pageSize,
        'filters': null,
        'user_ids': <int>[],
      });
      final events = res.objects('events') ?? const <Map<String, dynamic>>[];
      for (final event in events) {
        final userId = chatEventActorUserId(event);
        if (userId != null) await _resolveUser(userId);
      }
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _events = events;
        _hasMore = events.length >= _pageSize;
        _loading = false;
      });
    } catch (_) {
      if (mounted && generation == _loadGeneration) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  /// Loads the next older page. getChatEventLog pages backwards from the
  /// oldest event on screen; without this the log stopped at 50 entries.
  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore || _events.isEmpty) return;
    final generation = _loadGeneration;
    final fromEventId = _events.last.integer('id') ?? 0;
    setState(() => _loadingMore = true);
    try {
      final res = await _client.query({
        '@type': 'getChatEventLog',
        'chat_id': widget.chatId,
        'query': '',
        'from_event_id': fromEventId,
        'limit': _pageSize,
        'filters': null,
        'user_ids': <int>[],
      });
      final events = res.objects('events') ?? const <Map<String, dynamic>>[];
      for (final event in events) {
        final userId = chatEventActorUserId(event);
        if (userId != null) await _resolveUser(userId);
      }
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _events = [..._events, ...events];
        _hasMore = events.length >= _pageSize;
        _loadingMore = false;
      });
    } catch (_) {
      // Keep _hasMore: scrolling again retries the older page.
      if (mounted && generation == _loadGeneration) {
        setState(() => _loadingMore = false);
      }
    }
  }

  Future<void> _resolveUser(int userId) async {
    if (_users.containsKey(userId)) return;
    try {
      final user = await _client.query({'@type': 'getUser', 'user_id': userId});
      _users[userId] = _UserSummary(
        name: _userName(user, userId),
        photo: TDParse.smallPhoto(user.obj('profile_photo')),
      );
    } catch (_) {
      _users[userId] = _UserSummary(
        name: AppStrings.t(AppStringKeys.chatUserFallbackName, {
          'value1': userId,
        }),
        photo: null,
      );
    }
  }

  String _userName(Map<String, dynamic> user, int userId) {
    final first = user.str('first_name') ?? '';
    final last = user.str('last_name') ?? '';
    final full = [first, last].where((s) => s.isNotEmpty).join(' ');
    return full.isEmpty
        ? (user.str('username') ??
              AppStrings.t(AppStringKeys.chatUserFallbackName, {
                'value1': userId,
              }))
        : full;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: c.groupedBackground,
      body: Column(
        children: [
          _header(),
          Expanded(child: _body()),
        ],
      ),
    );
  }

  Widget _header() => NavHeader(
    title: widget.isChannel
        ? AppStringKeys.groupManagementLogTitleChannel
        : AppStringKeys.groupManagementLogTitle,
    onBack: () => Navigator.of(context).pop(),
  );

  Widget _body() {
    if (_loading) {
      return const Center(child: AppActivityIndicator(size: 24));
    }
    if (_failed) {
      return AppEmptyState(
        icon: HeroAppIcons.lock,
        title: widget.isChannel
            ? AppStringKeys.groupManagementLogNoPermissionChannel
            : AppStringKeys.groupManagementLogNoPermission,
      );
    }
    if (_events.isEmpty) {
      return const AppEmptyState(
        icon: HeroAppIcons.clock,
        title: AppStringKeys.groupManagementLogEmpty,
      );
    }
    return RefreshIndicator.adaptive(
      onRefresh: _load,
      child: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification.metrics.extentAfter < 600) {
            _loadMore();
          }
          return false;
        },
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 20),
          itemCount: _events.length + (_loadingMore ? 1 : 0),
          itemBuilder: (context, i) {
            if (i >= _events.length) {
              return const SizedBox(
                height: 52,
                child: Center(child: AppActivityIndicator(size: 18)),
              );
            }
            return _eventRow(_events[i]);
          },
        ),
      ),
    );
  }

  Widget _eventRow(Map<String, dynamic> event) {
    final c = context.colors;
    final userId = chatEventActorUserId(event);
    final user = userId == null ? null : _users[userId];
    final action = event.obj('action');
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(AppRadius.control),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PhotoAvatar(
            title:
                user?.name ??
                AppStrings.t(AppStringKeys.groupManagementLogUnknownActor),
            photo: user?.photo,
            size: 38,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        user?.name ??
                            AppStrings.t(
                              AppStringKeys.groupManagementLogUnknownActor,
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
                    Text(
                      DateText.listLabel(event.integer('date') ?? 0),
                      style: TextStyle(fontSize: 12, color: c.textTertiary),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  _actionLabel(action),
                  style: TextStyle(fontSize: 14, color: c.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// A change to one of the chat's settings, by the name the setting has.
  String? _settingLabel(Map<String, dynamic>? action) {
    final (field, setting) = switch (action?.type) {
      'chatEventMemberTagChanged' => ('', AppStringKeys.chatMembersMemberTag),
      'chatEventAvailableReactionsChanged' => (
        '',
        AppStringKeys.groupAdminAvailableReactions,
      ),
      'chatEventBackgroundChanged' => ('', AppStringKeys.chatWallpaperTitle),
      'chatEventEmojiStatusChanged' => (
        '',
        AppStringKeys.editProfileEmojiStatus,
      ),
      'chatEventLocationChanged' => ('', AppStringKeys.composerLocation),
      'chatEventMessageAutoDeleteTimeChanged' => (
        '',
        AppStringKeys.chatInfoAutoDeleteMessages,
      ),
      'chatEventStickerSetChanged' => ('', AppStringKeys.composerStickers),
      'chatEventCustomEmojiStickerSetChanged' => (
        '',
        AppStringKeys.composerEmoji,
      ),
      'chatEventAccentColorChanged' => ('', AppStringKeys.editProfileNameColor),
      'chatEventProfileAccentColorChanged' => (
        '',
        AppStringKeys.editProfileNameColor,
      ),
      'chatEventHasProtectedContentToggled' => (
        'has_protected_content',
        AppStringKeys.groupAdminProtectContent,
      ),
      'chatEventInvitesToggled' => (
        'can_invite_users',
        AppStringKeys.addMembersInviteMembersTitle,
      ),
      'chatEventHasAggressiveAntiSpamEnabledToggled' => (
        'has_aggressive_anti_spam_enabled',
        AppStringKeys.groupAdminAggressiveAntiSpam,
      ),
      'chatEventSignMessagesToggled' => (
        'sign_messages',
        AppStringKeys.groupAdminSignMessages,
      ),
      'chatEventShowMessageSenderToggled' => (
        'show_message_sender',
        AppStringKeys.groupAdminShowSenderProfiles,
      ),
      'chatEventAutomaticTranslationToggled' => (
        'has_automatic_translation',
        AppStringKeys.groupAdminAutomaticTranslation,
      ),
      'chatEventIsAllHistoryAvailableToggled' => (
        'is_all_history_available',
        AppStringKeys.groupAdminHistoryForNewMembers,
      ),
      'chatEventIsForumToggled' => ('is_forum', AppStringKeys.groupAdminTopics),
      _ => ('', ''),
    };
    if (setting.isEmpty) return null;
    return AppStrings.t(
      field.isEmpty
          ? AppStringKeys.groupManagementLogChangedSetting
          : action?.boolean(field) == true
          ? AppStringKeys.groupManagementLogTurnedOn
          : AppStringKeys.groupManagementLogTurnedOff,
      {'value1': AppStrings.t(setting)},
    );
  }

  String _actionLabel(Map<String, dynamic>? action) {
    switch (action?.type) {
      case 'chatEventMessageEdited':
        return AppStrings.t(AppStringKeys.groupManagementLogEditedMessage);
      case 'chatEventMessageDeleted':
        return AppStrings.t(AppStringKeys.groupManagementLogDeletedMessage);
      case 'chatEventMessagePinned':
        return AppStrings.t(AppStringKeys.groupManagementLogPinnedMessage);
      case 'chatEventMessageUnpinned':
        return AppStrings.t(AppStringKeys.groupManagementLogUnpinnedMessage);
      case 'chatEventMemberJoined':
        return AppStrings.t(
          widget.isChannel
              ? AppStringKeys.tdMessageJoinedChannel
              : AppStringKeys.groupManagementLogJoinedGroup,
        );
      case 'chatEventMemberJoinedByInviteLink':
        return AppStrings.t(AppStringKeys.groupManagementLogJoinedByInviteLink);
      case 'chatEventMemberJoinedByRequest':
        return AppStrings.t(
          widget.isChannel
              ? AppStringKeys.groupManagementLogApprovedJoinRequestChannel
              : AppStringKeys.groupManagementLogApprovedJoinRequest,
        );
      case 'chatEventMemberLeft':
        return AppStrings.t(
          widget.isChannel
              ? AppStringKeys.groupManagementLogLeftChannel
              : AppStringKeys.groupManagementLogLeftGroup,
        );
      case 'chatEventMemberInvited':
        return AppStrings.t(AppStringKeys.groupManagementLogInvitedMember);
      case 'chatEventMemberPromoted':
        return AppStrings.t(AppStringKeys.groupManagementLogChangedAdmin);
      case 'chatEventMemberRestricted':
        return AppStrings.t(
          AppStringKeys.groupManagementLogChangedMemberPermissions,
        );
      case 'chatEventTitleChanged':
        return AppStrings.t(
          widget.isChannel
              ? AppStringKeys.groupManagementLogChangedChannelName
              : AppStringKeys.groupManagementLogChangedGroupName,
        );
      case 'chatEventPhotoChanged':
        return AppStrings.t(
          widget.isChannel
              ? AppStringKeys.groupManagementLogChangedChannelPhoto
              : AppStringKeys.groupManagementLogChangedGroupPhoto,
        );
      case 'chatEventDescriptionChanged':
        return AppStrings.t(
          widget.isChannel
              ? AppStringKeys.groupManagementLogChangedChannelDescription
              : AppStringKeys.groupManagementLogChangedGroupDescription,
        );
      case 'chatEventUsernameChanged':
        return AppStrings.t(
          AppStringKeys.groupManagementLogChangedPublicUsername,
        );
      case 'chatEventPermissionsChanged':
        return AppStrings.t(
          AppStringKeys.groupManagementLogChangedPostingPermissions,
        );
      case 'chatEventSlowModeDelayChanged':
        return AppStrings.t(AppStringKeys.groupManagementLogChangedSlowMode);
      case 'chatEventLinkedChatChanged':
        return AppStrings.t(AppStringKeys.groupManagementLogChangedLinkedChat);
      case 'chatEventInviteLinkEdited':
        return AppStrings.t(AppStringKeys.groupManagementLogEditedInviteLink);
      case 'chatEventInviteLinkRevoked':
        return AppStrings.t(AppStringKeys.groupManagementLogRevokedInviteLink);
      case 'chatEventInviteLinkDeleted':
        return AppStrings.t(AppStringKeys.groupManagementLogDeletedInviteLink);
      case 'chatEventVideoChatCreated':
        return AppStrings.t(
          widget.isChannel
              ? AppStringKeys.groupManagementLogStartedLiveStream
              : AppStringKeys.groupManagementLogStartedVideoChat,
        );
      case 'chatEventVideoChatEnded':
        return AppStrings.t(
          widget.isChannel
              ? AppStringKeys.groupManagementLogEndedLiveStream
              : AppStringKeys.groupManagementLogEndedVideoChat,
        );
      case 'chatEventForumTopicCreated':
        return AppStrings.t(AppStringKeys.groupManagementLogCreatedTopic);
      case 'chatEventForumTopicEdited':
        return AppStrings.t(AppStringKeys.groupManagementLogEditedTopic);
      case 'chatEventForumTopicDeleted':
        return AppStrings.t(AppStringKeys.groupManagementLogDeletedTopic);
      case 'chatEventActiveUsernamesChanged':
        return AppStrings.t(
          AppStringKeys.groupManagementLogChangedPublicUsername,
        );
      case 'chatEventPollStopped':
        return AppStrings.t(AppStringKeys.groupManagementLogStoppedPoll);
      case 'chatEventForumTopicToggleIsClosed':
        return AppStrings.t(
          action?.obj('topic_info')?.boolean('is_closed') == true
              ? AppStringKeys.groupManagementLogClosedTopic
              : AppStringKeys.groupManagementLogReopenedTopic,
        );
      case 'chatEventForumTopicToggleIsHidden':
        return AppStrings.t(
          action?.obj('topic_info')?.boolean('is_hidden') == true
              ? AppStringKeys.tdMessageGeneralTopicHidden
              : AppStringKeys.tdMessageGeneralTopicShown,
        );
      default:
        return _settingLabel(action) ??
            AppStrings.t(AppStringKeys.groupManagementLogGenericAdminAction);
    }
  }
}

int? chatEventActorUserId(Map<String, dynamic> event) {
  final sender = event.obj('member_id');
  if (sender?.type == 'messageSenderUser') return sender?.int64('user_id');
  return event.int64('user_id');
}

class _UserSummary {
  const _UserSummary({required this.name, required this.photo});
  final String name;
  final TdFileRef? photo;
}
