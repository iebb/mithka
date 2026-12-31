import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../components/app_confirm_dialog.dart';
import '../../components/app_dialog.dart';
import '../../components/app_icons.dart';
import '../../components/app_interactive_surface.dart';
import '../../components/confirm_dialog.dart';
import '../../components/empty_state.dart';
import '../../components/labeled_tap.dart';
import '../../components/toast.dart';
import '../../components/ui_components.dart';
import '../../l10n/app_localizations.dart';
import '../../media/app_asset_picker.dart';
import '../../profile/profile_icon_picker_view.dart';
import '../../settings/profile_account/edit_field_view.dart';
import '../../tdlib/json_helpers.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_theme.dart';
import '../../theme/date_text.dart';
import '../media/image_edit_view.dart';
import '../stickers/custom_emoji.dart';
import 'group_administration_service.dart';

class GroupAdvancedAdministrationView extends StatefulWidget {
  const GroupAdvancedAdministrationView({
    super.key,
    required this.chatId,
    required this.supergroupId,
    @visibleForTesting this.fullInfoQuery,
  });

  final int chatId;
  final int supergroupId;

  /// Test-only seam over the full-info query, so widget tests can hold,
  /// fail or delay it without a real TdClient proxy. Production loads use
  /// [GroupAdministrationService].
  @visibleForTesting
  final Future<Map<String, dynamic>> Function(int supergroupId)? fullInfoQuery;

  @override
  State<GroupAdvancedAdministrationView> createState() =>
      _GroupAdvancedAdministrationViewState();
}

class _GroupAdvancedAdministrationViewState
    extends State<GroupAdvancedAdministrationView> {
  final _service = GroupAdministrationService();
  bool _loading = true;
  bool _loadFailed = false;
  String? _failure;
  bool _isChannel = false;
  bool _protectedContent = false;
  bool _hiddenMembers = false;
  bool _canHideMembers = false;
  bool _antiSpam = false;
  bool _canToggleAntiSpam = false;
  bool _automaticTranslation = false;
  bool _signMessages = false;
  bool _showMessageSender = false;
  bool _allHistoryAvailable = false;
  bool _isForum = false;
  bool _hasForumTabs = false;
  bool _isPublic = false;
  bool _hasPhoto = false;
  String _description = '';
  int _slowMode = 0;
  int _linkedChatId = 0;

  /// The account's own administrator rights, loaded progressively like the
  /// management hub does. Every mutation on this page needs a specific
  /// right; until the probe lands (or when it fails) the controls stay
  /// disabled so a tap can never dispatch a change TDLib would reject.
  bool _canChangeInfo = false;
  bool _canRestrictMembers = false;
  bool _canDeleteMessages = false;
  bool _canPostMessages = false;

  /// Lifecycle of the full-info-backed values. The page renders from the
  /// local database immediately, but description, slow mode, the linked
  /// discussion group, the new-member history toggle and the photo flag
  /// are only known once getSupergroupFullInfo lands; their editors stay
  /// disabled until then so a save can never overwrite real configuration
  /// with an unloaded default.
  int _fullInfoEpoch = 0;
  bool _fullInfoLoading = true;
  bool _fullInfoFailed = false;

  bool get _fullInfoKnown => !_fullInfoLoading && !_fullInfoFailed;
  Map<String, dynamic> _availableReactions = const {
    '@type': 'chatAvailableReactionsAll',
    'max_reaction_count': 11,
  };

  bool get _historyToggleApplies =>
      !_isChannel && !_isForum && _linkedChatId == 0 && !_isPublic;
  bool get _forumToggleApplies =>
      !_isChannel && (_isForum || _linkedChatId == 0);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    try {
      // getChat and getSupergroup are local database reads, so the page
      // renders as soon as they land. getSupergroupFullInfo refetches from the
      // network when the cached copy is stale; Telegram flood-limits that
      // method and TDLib silently queues flood-waited queries for 30 seconds
      // or more, so it fills in later instead of gating the page.
      final values = await Future.wait([
        _service.getChat(widget.chatId),
        _service.getSupergroup(widget.supergroupId),
      ]);
      if (!mounted) return;
      final chat = values[0];
      final supergroup = values[1];
      setState(() {
        _isChannel = supergroup.boolean('is_channel') ?? false;
        _signMessages = supergroup.boolean('sign_messages') ?? false;
        _showMessageSender = supergroup.boolean('show_message_sender') ?? false;
        _isForum = supergroup.boolean('is_forum') ?? false;
        _hasForumTabs = supergroup.boolean('has_forum_tabs') ?? false;
        _protectedContent = chat.boolean('has_protected_content') ?? false;
        _availableReactions =
            chat.obj('available_reactions') ?? _availableReactions;
        _automaticTranslation =
            supergroup.boolean('has_automatic_translation') ?? false;
        final activeUsernames = supergroup.obj(
          'usernames',
        )?['active_usernames'];
        _isPublic = activeUsernames is List && activeUsernames.isNotEmpty;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadFailed = true;
        _failure = context.l10n.t(AppStringKeys.groupAdminErrorLoad, {
          'value1': error,
        });
      });
      return;
    }
    unawaited(_loadFullInfo());
    unawaited(_loadSelfRights());
  }

  Future<void> _loadSelfRights() async {
    try {
      final me = await _service.myId();
      final member = await _service.getChatMember(widget.chatId, me);
      if (!mounted) return;
      final status = member.obj('status');
      setState(() {
        if (status?.type == 'chatMemberStatusCreator') {
          _canChangeInfo = true;
          _canRestrictMembers = true;
          _canDeleteMessages = true;
          _canPostMessages = true;
        } else if (status?.type == 'chatMemberStatusAdministrator') {
          final rights = status?.obj('rights');
          _canChangeInfo = rights?.boolean('can_change_info') ?? false;
          _canRestrictMembers =
              rights?.boolean('can_restrict_members') ?? false;
          _canDeleteMessages = rights?.boolean('can_delete_messages') ?? false;
          _canPostMessages = rights?.boolean('can_post_messages') ?? false;
        }
      });
    } catch (_) {
      // Rights unknown: the controls stay disabled (fail closed).
    }
  }

  Future<void> _loadFullInfo() async {
    final epoch = ++_fullInfoEpoch;
    setState(() {
      _fullInfoLoading = true;
      _fullInfoFailed = false;
    });
    try {
      final full =
          await (widget.fullInfoQuery ?? _service.getSupergroupFullInfo)(
            widget.supergroupId,
          ).timeout(const Duration(seconds: 15));
      if (!mounted || epoch != _fullInfoEpoch) return;
      setState(() {
        _slowMode = full.integer('slow_mode_delay') ?? 0;
        _linkedChatId = full.int64('linked_chat_id') ?? 0;
        _hiddenMembers = full.boolean('has_hidden_members') ?? false;
        _canHideMembers = full.boolean('can_hide_members') ?? false;
        _antiSpam = full.boolean('has_aggressive_anti_spam_enabled') ?? false;
        _canToggleAntiSpam =
            full.boolean('can_toggle_aggressive_anti_spam') ?? false;
        _allHistoryAvailable =
            full.boolean('is_all_history_available') ?? false;
        _description = full.str('description') ?? '';
        _hasPhoto = full.obj('photo') != null;
        _fullInfoLoading = false;
      });
    } catch (_) {
      if (!mounted || epoch != _fullInfoEpoch) return;
      // The full-info-backed editors stay disabled and a retry card is
      // offered; everything else on the page keeps working.
      setState(() => _fullInfoFailed = true);
    }
  }

  Future<void> _retryFullInfo() => _loadFullInfo();

  Future<void> _setProtected(bool value) async {
    final previous = _protectedContent;
    setState(() => _protectedContent = value);
    try {
      await _service.setProtectedContent(widget.chatId, value);
    } catch (error) {
      if (!mounted) return;
      setState(() => _protectedContent = previous);
      showToast(
        context,
        context.l10n.t(AppStringKeys.groupAdminErrorProtection, {
          'value1': error,
        }),
      );
    }
  }

  Future<void> _setHidden(bool value) async {
    final previous = _hiddenMembers;
    setState(() => _hiddenMembers = value);
    try {
      await _service.setHiddenMembers(widget.supergroupId, value);
    } catch (error) {
      if (!mounted) return;
      setState(() => _hiddenMembers = previous);
      showToast(
        context,
        context.l10n.t(AppStringKeys.groupAdminErrorMemberVisibility, {
          'value1': error,
        }),
      );
    }
  }

  Future<void> _setAntiSpam(bool value) async {
    final previous = _antiSpam;
    setState(() => _antiSpam = value);
    try {
      await _service.setAggressiveAntiSpam(widget.supergroupId, value);
    } catch (error) {
      if (!mounted) return;
      setState(() => _antiSpam = previous);
      showToast(
        context,
        context.l10n.t(AppStringKeys.groupAdminErrorAntiSpam, {
          'value1': error,
        }),
      );
    }
  }

  Future<void> _setTranslation(bool value) async {
    final previous = _automaticTranslation;
    setState(() => _automaticTranslation = value);
    try {
      await _service.setAutomaticTranslation(widget.supergroupId, value);
    } catch (error) {
      if (!mounted) return;
      setState(() => _automaticTranslation = previous);
      showToast(
        context,
        context.l10n.t(AppStringKeys.groupAdminErrorTranslation, {
          'value1': error,
        }),
      );
    }
  }

  Future<void> _editDescription() async {
    final value = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => EditFieldView(
          title: AppStringKeys.groupAdminDescription.l10n(context),
          initial: _description,
          hint: AppStringKeys.groupAdminDescriptionHint.l10n(context),
          multiline: true,
          maxLength: 255,
        ),
      ),
    );
    if (value == null || value == _description) return;
    try {
      await _service.setDescription(widget.chatId, value);
      if (mounted) setState(() => _description = value.trim());
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          context.l10n.t(AppStringKeys.groupAdminErrorDescription, {
            'value1': error,
          }),
        );
      }
    }
  }

  Future<void> _changePhoto() async {
    final emptyPhotoError = AppStringKeys.groupAdminErrorPhotoEmpty.l10n(
      context,
    );
    try {
      final selection = await AppAssetPicker.pickDetailed(
        context,
        type: AppAssetPickerType.image,
        maxAssets: 1,
      );
      if (selection.assets.isEmpty || !mounted) return;
      final edited = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => ImageEditView(
            sourcePath: selection.assets.first.file.path,
            avatar: true,
          ),
        ),
      );
      if (edited == null) return;
      final file = File(edited);
      if (!await file.exists() || await file.length() == 0) {
        throw StateError(emptyPhotoError);
      }
      await _service.setPhoto(widget.chatId, edited);
      if (mounted) setState(() => _hasPhoto = true);
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          context.l10n.t(AppStringKeys.groupAdminErrorPhoto, {'value1': error}),
        );
      }
    }
  }

  Future<void> _removePhoto() async {
    final confirmed = await showAppConfirmDialog(
      context,
      title: AppStringKeys.groupAdminRemovePhotoConfirm.l10n(context),
      confirmText: AppStringKeys.stickerStudioRemove.l10n(context),
      destructive: true,
    );
    if (!confirmed) return;
    try {
      await _service.removePhoto(widget.chatId);
      if (mounted) setState(() => _hasPhoto = false);
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          context.l10n.t(AppStringKeys.groupAdminErrorPhotoRemove, {
            'value1': error,
          }),
        );
      }
    }
  }

  Future<void> _setSignMessages(bool value) async {
    final previousSign = _signMessages;
    final previousSender = _showMessageSender;
    final nextSender = value ? _showMessageSender : false;
    setState(() {
      _signMessages = value;
      _showMessageSender = nextSender;
    });
    try {
      await _service.setSignedMessages(
        supergroupId: widget.supergroupId,
        signMessages: value,
        showMessageSender: nextSender,
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _signMessages = previousSign;
        _showMessageSender = previousSender;
      });
      showToast(
        context,
        context.l10n.t(AppStringKeys.groupAdminErrorSignatures, {
          'value1': error,
        }),
      );
    }
  }

  Future<void> _setShowMessageSender(bool value) async {
    final previousSign = _signMessages;
    final previousSender = _showMessageSender;
    final nextSign = value || _signMessages;
    setState(() {
      _signMessages = nextSign;
      _showMessageSender = value;
    });
    try {
      await _service.setSignedMessages(
        supergroupId: widget.supergroupId,
        signMessages: nextSign,
        showMessageSender: value,
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _signMessages = previousSign;
        _showMessageSender = previousSender;
      });
      showToast(
        context,
        context.l10n.t(AppStringKeys.groupAdminErrorSenderProfiles, {
          'value1': error,
        }),
      );
    }
  }

  Future<void> _setHistory(bool value) async {
    final previous = _allHistoryAvailable;
    setState(() => _allHistoryAvailable = value);
    try {
      await _service.setAllHistoryAvailable(widget.supergroupId, value);
    } catch (error) {
      if (!mounted) return;
      setState(() => _allHistoryAvailable = previous);
      showToast(
        context,
        context.l10n.t(AppStringKeys.groupAdminErrorHistory, {'value1': error}),
      );
    }
  }

  Future<void> _setForum(bool value) async {
    final previousForum = _isForum;
    final previousTabs = _hasForumTabs;
    final tabs = value && _hasForumTabs;
    setState(() {
      _isForum = value;
      _hasForumTabs = tabs;
    });
    try {
      await _service.setForumMode(
        supergroupId: widget.supergroupId,
        isForum: value,
        hasForumTabs: tabs,
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isForum = previousForum;
        _hasForumTabs = previousTabs;
      });
      showToast(
        context,
        context.l10n.t(AppStringKeys.groupAdminErrorForum, {'value1': error}),
      );
    }
  }

  Future<void> _setForumTabs(bool value) async {
    final previous = _hasForumTabs;
    setState(() => _hasForumTabs = value);
    try {
      await _service.setForumMode(
        supergroupId: widget.supergroupId,
        isForum: true,
        hasForumTabs: value,
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _hasForumTabs = previous);
      showToast(
        context,
        context.l10n.t(AppStringKeys.groupAdminErrorTopicLayout, {
          'value1': error,
        }),
      );
    }
  }

  Future<void> _pickSlowMode() async {
    const values = [0, 5, 10, 30, 60, 300, 900, 3600];
    final selected = await showAppModalSheet<int>(
      context: context,
      backgroundColor: context.colors.card,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final value in values)
              _AdminNavRow(
                title: _slowModeLabel(sheetContext, value),
                trailing: value == _slowMode
                    ? AppIcon(
                        HeroAppIcons.check,
                        size: 20,
                        color: AppTheme.brand,
                      )
                    : null,
                onTap: () => Navigator.of(sheetContext).pop(value),
              ),
          ],
        ),
      ),
    );
    if (selected == null || selected == _slowMode) return;
    try {
      await _service.setSlowMode(widget.chatId, selected);
      if (mounted) setState(() => _slowMode = selected);
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          context.l10n.t(AppStringKeys.groupAdminErrorSlowMode, {
            'value1': error,
          }),
        );
      }
    }
  }

  Future<void> _openReactions() async {
    final value = await Navigator.of(context).push<Map<String, dynamic>>(
      MaterialPageRoute(
        builder: (_) => ReactionConfigurationView(
          chatId: widget.chatId,
          initial: _availableReactions,
          service: _service,
        ),
      ),
    );
    if (value != null && mounted) setState(() => _availableReactions = value);
  }

  Future<void> _openDiscussion() async {
    final value = await Navigator.of(context).push<int>(
      MaterialPageRoute(
        builder: (_) => DiscussionGroupPickerView(
          chatId: widget.chatId,
          selectedChatId: _linkedChatId,
          service: _service,
        ),
      ),
    );
    if (value != null && mounted) setState(() => _linkedChatId = value);
  }

  @override
  Widget build(BuildContext context) => _AdminPage(
    title: AppStringKeys.groupAdminAdvancedTitle.l10n(context),
    child: _loading
        ? const Center(child: AppActivityIndicator())
        : _loadFailed
        ? _AdminLoadError(onRetry: _load, message: _failure)
        : SettingsListView(
            children: [
              _AdminSection(
                title: AppStringKeys.groupAdminProfileSection.l10n(context),
                children: [
                  _AdminNavRow(
                    title: AppStringKeys.groupAdminDescription.l10n(context),
                    value: _description.isEmpty
                        ? AppStringKeys.groupAdminNotSet.l10n(context)
                        : _description,
                    leading: const SettingsLeadingIcon(icon: HeroAppIcons.font),
                    // The current description is only known from full
                    // info; editing before it arrives would save a blank
                    // value over the real one. Editing also needs the
                    // can_change_info right.
                    onTap: _fullInfoKnown && _canChangeInfo
                        ? _editDescription
                        : null,
                  ),
                  // Actions, not information: nobody without the right needs
                  // to see them.
                  if (_canChangeInfo)
                    _AdminNavRow(
                      title: _hasPhoto
                          ? AppStringKeys.groupAdminChangePhoto.l10n(context)
                          : AppStringKeys.groupAdminAddPhoto.l10n(context),
                      leading: const SettingsLeadingIcon(
                        icon: HeroAppIcons.camera,
                      ),
                      // Whether a photo exists at all comes from full info;
                      // the remove action would misfire without it.
                      onTap: _fullInfoKnown ? _changePhoto : null,
                    ),
                  if (_hasPhoto && _canChangeInfo)
                    SettingsRow(
                      title: AppStringKeys.groupAdminRemovePhoto,
                      showChevron: false,
                      titleColor: AppTheme.tagRed,
                      leading: SettingsLeadingIcon(
                        icon: HeroAppIcons.trash,
                        color: AppTheme.tagRed,
                      ),
                      onTap: _removePhoto,
                    ),
                ],
              ),
              _AdminSection(
                title: AppStringKeys.groupAdminMessagesSection.l10n(context),
                children: [
                  if (!_isChannel)
                    _AdminNavRow(
                      title: AppStringKeys.groupAdminSlowMode.l10n(context),
                      value: _slowModeLabel(context, _slowMode),
                      // The current delay is only known from full info;
                      // changing it needs can_restrict_members.
                      onTap: _fullInfoKnown && _canRestrictMembers
                          ? _pickSlowMode
                          : null,
                    ),
                  _AdminSwitchRow(
                    title: AppStringKeys.groupAdminProtectContent.l10n(context),
                    value: _protectedContent,
                    // TDLib requires can_change_info AND can_delete_messages.
                    onChanged: _canChangeInfo && _canDeleteMessages
                        ? _setProtected
                        : null,
                  ),
                  _AdminNavRow(
                    title: AppStringKeys.groupAdminAvailableReactions.l10n(
                      context,
                    ),
                    value: _reactionSummary(context, _availableReactions),
                    onTap: _canChangeInfo ? _openReactions : null,
                  ),
                  if (_isChannel)
                    _AdminSwitchRow(
                      title: AppStringKeys.groupAdminSignMessages.l10n(context),
                      value: _signMessages,
                      onChanged: _canPostMessages ? _setSignMessages : null,
                    ),
                  if (_isChannel && _signMessages)
                    _AdminSwitchRow(
                      title: AppStringKeys.groupAdminShowSenderProfiles.l10n(
                        context,
                      ),
                      value: _showMessageSender,
                      onChanged: _canPostMessages
                          ? _setShowMessageSender
                          : null,
                    ),
                ],
              ),
              _AdminSection(
                title: AppStringKeys.groupAdminCommunitySection.l10n(context),
                children: [
                  if (_isChannel)
                    _AdminNavRow(
                      title: AppStringKeys.groupAdminDiscussionGroup.l10n(
                        context,
                      ),
                      value: _linkedChatId == 0
                          ? AppStringKeys.groupAdminNotLinked.l10n(context)
                          : AppStringKeys.groupAdminLinked.l10n(context),
                      // Which group is linked is only known from full
                      // info; relinking needs can_change_info.
                      onTap: _fullInfoKnown && _canChangeInfo
                          ? _openDiscussion
                          : null,
                    ),
                  if (_canHideMembers)
                    _AdminSwitchRow(
                      title: AppStringKeys.groupAdminHideMembers.l10n(context),
                      value: _hiddenMembers,
                      onChanged: _setHidden,
                    ),
                  if (_canToggleAntiSpam)
                    _AdminSwitchRow(
                      title: AppStringKeys.groupAdminAggressiveAntiSpam.l10n(
                        context,
                      ),
                      value: _antiSpam,
                      onChanged: _setAntiSpam,
                    ),
                  if (_isChannel)
                    _AdminSwitchRow(
                      title: AppStringKeys.groupAdminAutomaticTranslation.l10n(
                        context,
                      ),
                      value: _automaticTranslation,
                      onChanged: _canChangeInfo ? _setTranslation : null,
                    ),
                  if (_historyToggleApplies)
                    _AdminSwitchRow(
                      title: AppStringKeys.groupAdminHistoryForNewMembers.l10n(
                        context,
                      ),
                      value: _allHistoryAvailable,
                      // The current availability is only known from full
                      // info; flipping it blind would rewrite the group's
                      // history setting. Changing it needs can_change_info.
                      onChanged: _fullInfoKnown && _canChangeInfo
                          ? _setHistory
                          : null,
                    ),
                  if (_forumToggleApplies)
                    _AdminSwitchRow(
                      title: AppStringKeys.groupAdminTopics.l10n(context),
                      value: _isForum,
                      onChanged: _canChangeInfo ? _setForum : null,
                    ),
                  if (_forumToggleApplies && _isForum)
                    _AdminSwitchRow(
                      title: AppStringKeys.groupAdminTopicTabs.l10n(context),
                      value: _hasForumTabs,
                      onChanged: _canChangeInfo ? _setForumTabs : null,
                    ),
                  if (_fullInfoFailed)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              AppStrings.t(
                                _isChannel
                                    ? AppStringKeys
                                          .groupManagementLoadFailedChannel
                                    : AppStringKeys.groupManagementLoadFailed,
                              ),
                              style: AppTextStyle.footnote(
                                context.colors.textSecondary,
                              ),
                            ),
                          ),
                          AppInteractiveSurface(
                            key: const ValueKey('group-admin-full-info-retry'),
                            onTap: _retryFullInfo,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 6,
                              ),
                              child: Text(
                                AppStrings.t(
                                  AppStringKeys.groupManagementRetry,
                                ),
                                style: AppTextStyle.footnote(AppTheme.brand),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
  );
}

String _slowModeLabel(BuildContext context, int seconds) => switch (seconds) {
  0 => AppStringKeys.groupAdminOff.l10n(context),
  5 ||
  10 ||
  30 => context.l10n.t(AppStringKeys.groupAdminSeconds, {'value1': seconds}),
  60 => AppStringKeys.groupAdminMinute.l10n(context),
  300 => context.l10n.t(AppStringKeys.groupAdminMinutes, {'value1': 5}),
  900 => context.l10n.t(AppStringKeys.groupAdminMinutes, {'value1': 15}),
  3600 => AppStringKeys.groupAdminHour.l10n(context),
  _ => context.l10n.t(AppStringKeys.groupAdminSeconds, {'value1': seconds}),
};

String _reactionSummary(BuildContext context, Map<String, dynamic> reactions) =>
    reactions.type == 'chatAvailableReactionsAll'
    ? AppStringKeys.groupAdminAllReactions.l10n(context)
    : context.l10n.t(AppStringKeys.groupAdminReactionCount, {
        'value1': reactions.objects('reactions')?.length ?? 0,
      });

class ReactionConfigurationView extends StatefulWidget {
  const ReactionConfigurationView({
    super.key,
    required this.chatId,
    required this.initial,
    required this.service,
  });

  final int chatId;
  final Map<String, dynamic> initial;
  final GroupAdministrationService service;

  @override
  State<ReactionConfigurationView> createState() =>
      _ReactionConfigurationViewState();
}

class _ReactionConfigurationViewState extends State<ReactionConfigurationView> {
  static const _emoji = ['👍', '❤️', '🔥', '🎉', '😂', '😮', '😢', '👏'];
  late bool _all = widget.initial.type == 'chatAvailableReactionsAll';
  late final Set<String> _selected = {
    for (final value
        in widget.initial.objects('reactions') ??
            const <Map<String, dynamic>>[])
      if (value.type == 'reactionTypeEmoji') value.str('emoji') ?? '',
  }..remove('');
  late final Set<int> _customSelected = {
    for (final value
        in widget.initial.objects('reactions') ??
            const <Map<String, dynamic>>[])
      if (value.type == 'reactionTypeCustomEmoji')
        if (value.int64('custom_emoji_id') case final int id) id,
  };
  late int _maxReactionCount =
      widget.initial.integer('max_reaction_count')?.clamp(1, 11) ?? 11;
  bool _saving = false;

  Future<void> _addCustomReaction() async {
    final id = await Navigator.of(context).push<int>(
      MaterialPageRoute(
        builder: (_) => ProfileIconPickerView(
          selectedId: 0,
          title: AppStrings.t(
            AppStringKeys.groupAdministrationAddCustomReaction,
          ),
          source: ProfileIconSource.status,
        ),
      ),
    );
    if (mounted && id != null && id != 0) {
      setState(() => _customSelected.add(id));
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final value = _all
        ? <String, dynamic>{
            '@type': 'chatAvailableReactionsAll',
            'max_reaction_count': _maxReactionCount,
          }
        : <String, dynamic>{
            '@type': 'chatAvailableReactionsSome',
            'reactions': [
              for (final emoji in _selected)
                {'@type': 'reactionTypeEmoji', 'emoji': emoji},
              for (final id in _customSelected)
                {'@type': 'reactionTypeCustomEmoji', 'custom_emoji_id': id},
            ],
            'max_reaction_count': _maxReactionCount,
          };
    setState(() => _saving = true);
    try {
      await widget.service.setAvailableReactions(widget.chatId, value);
      if (mounted) Navigator.of(context).pop(value);
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      showToast(
        context,
        AppStrings.t(
          AppStringKeys.groupAdministrationCouldnTSaveReactionsValue1,
          {'value1': error},
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => _AdminPage(
    title: AppStrings.t(AppStringKeys.groupAdminAvailableReactions),
    trailing: _AdminSaveButton(onTap: _save, saving: _saving),
    child: SettingsListView(
      children: [
        _AdminSection(
          title: AppStrings.t(AppStringKeys.appearanceMode),
          children: [
            _AdminSwitchRow(
              title: AppStrings.t(
                AppStringKeys.groupAdministrationAllowAllReactions,
              ),
              value: _all,
              onChanged: (value) => setState(() => _all = value),
            ),
          ],
        ),
        _AdminSection(
          title: AppStrings.t(AppStringKeys.groupAdministrationPerMessageLimit),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
              child: Column(
                children: [
                  Text(
                    AppStrings.t(
                      AppStringKeys
                          .groupAdministrationPeopleCanAddUpToValue1DifferentReactions,
                      {'value1': _maxReactionCount},
                    ),
                    style: AppTextStyle.body(context.colors.textSecondary),
                  ),
                  _AdminDiscreteSlider(
                    value: _maxReactionCount.toDouble(),
                    min: 1,
                    max: 11,
                    onChanged: (value) =>
                        setState(() => _maxReactionCount = value.round()),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (!_all) ...[
          _AdminSection(
            title: AppStrings.t(AppStringKeys.groupAdministrationAllowedEmoji),
            children: [
              Padding(
                padding: const EdgeInsets.all(14),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      for (final emoji in _emoji)
                        LabeledTap(
                          label: emoji,
                          explainOnHover: false,
                          borderRadius: BorderRadius.circular(AppRadius.card),
                          onTap: () => setState(() {
                            if (!_selected.remove(emoji)) _selected.add(emoji);
                          }),
                          child: Container(
                            width: 48,
                            height: 48,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: _selected.contains(emoji)
                                  ? AppTheme.brand.withValues(alpha: 0.16)
                                  : context.colors.insetFill,
                              border: Border.all(
                                color: _selected.contains(emoji)
                                    ? AppTheme.brand
                                    : context.colors.divider,
                              ),
                              borderRadius: BorderRadius.circular(
                                AppRadius.card,
                              ),
                            ),
                            child: Text(
                              emoji,
                              style: const TextStyle(fontSize: 25),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          _AdminSection(
            title: AppStrings.t(
              AppStringKeys.groupAdministrationCustomReactions,
            ),
            children: [
              Padding(
                padding: const EdgeInsets.all(14),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      for (final id in _customSelected)
                        LabeledTap(
                          label: AppStrings.t(AppStringKeys.chatInfoRemove),
                          borderRadius: BorderRadius.circular(AppRadius.card),
                          onTap: () =>
                              setState(() => _customSelected.remove(id)),
                          child: Container(
                            width: 48,
                            height: 48,
                            padding: const EdgeInsets.all(9),
                            decoration: BoxDecoration(
                              color: AppTheme.brand.withValues(alpha: 0.14),
                              border: Border.all(color: AppTheme.brand),
                              borderRadius: BorderRadius.circular(
                                AppRadius.card,
                              ),
                            ),
                            child: CustomEmojiView(
                              id: id,
                              size: 30,
                              color: context.colors.textPrimary,
                            ),
                          ),
                        ),
                      LabeledTap(
                        label: AppStrings.t(
                          AppStringKeys.groupAdministrationAddCustomReaction,
                        ),
                        borderRadius: BorderRadius.circular(AppRadius.card),
                        onTap: _addCustomReaction,
                        child: Container(
                          width: 48,
                          height: 48,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: context.colors.insetFill,
                            border: Border.all(color: context.colors.divider),
                            borderRadius: BorderRadius.circular(AppRadius.card),
                          ),
                          child: AppIcon(
                            HeroAppIcons.plus,
                            size: 20,
                            color: AppTheme.brand,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    ),
  );
}

class DiscussionGroupPickerView extends StatefulWidget {
  const DiscussionGroupPickerView({
    super.key,
    required this.chatId,
    required this.selectedChatId,
    required this.service,
  });

  final int chatId;
  final int selectedChatId;
  final GroupAdministrationService service;

  @override
  State<DiscussionGroupPickerView> createState() =>
      _DiscussionGroupPickerViewState();
}

class _DiscussionGroupPickerViewState extends State<DiscussionGroupPickerView> {
  final Map<int, String> _titles = {};
  List<int> _ids = const [];
  bool _loading = true;
  bool _failed = false;
  String? _failure;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final ids = await widget.service.suitableDiscussionChats();
      await Future.wait([
        for (final id in ids)
          widget.service
              .getChat(id)
              .then(
                (chat) => _titles[id] =
                    chat.str('title') ??
                    AppStrings.t(AppStringKeys.groupAdministrationChatValue1, {
                      'value1': id,
                    }),
              ),
      ]);
      if (mounted) {
        setState(() {
          _ids = ids;
          _loading = false;
        });
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
        _failure = AppStrings.t(
          AppStringKeys.groupAdministrationCouldnTLoadDiscussionGroupsValue1,
          {'value1': error},
        );
      });
    }
  }

  Future<void> _select(int id) async {
    try {
      await widget.service.setDiscussionGroup(widget.chatId, id);
      if (mounted) Navigator.of(context).pop(id);
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(
            AppStringKeys.groupAdministrationCouldnTLinkDiscussionGroupValue1,
            {'value1': error},
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => _AdminPage(
    title: AppStrings.t(AppStringKeys.groupAdminDiscussionGroup),
    child: _loading
        ? const Center(child: AppActivityIndicator())
        : _failed
        ? _AdminLoadError(onRetry: _load, message: _failure)
        : SettingsListView(
            children: [
              _AdminSection(
                title: AppStrings.t(
                  AppStringKeys.groupAdministrationLinkedGroup,
                ),
                children: [
                  _AdminChoiceRow(
                    title: AppStrings.t(AppStringKeys.groupAppearanceNone),
                    selected: widget.selectedChatId == 0,
                    onTap: () => _select(0),
                  ),
                  for (final id in _ids)
                    _AdminChoiceRow(
                      title:
                          _titles[id] ??
                          AppStrings.t(
                            AppStringKeys.groupAdministrationChatValue1,
                            {'value1': id},
                          ),
                      selected: widget.selectedChatId == id,
                      onTap: () => _select(id),
                    ),
                ],
              ),
            ],
          ),
  );
}

class ChatInviteLinksAdministrationView extends StatefulWidget {
  const ChatInviteLinksAdministrationView({super.key, required this.chatId});

  final int chatId;

  @override
  State<ChatInviteLinksAdministrationView> createState() =>
      _ChatInviteLinksAdministrationViewState();
}

class _ChatInviteLinksAdministrationViewState
    extends State<ChatInviteLinksAdministrationView> {
  final _service = GroupAdministrationService();
  List<Map<String, dynamic>> _active = const [];
  List<Map<String, dynamic>> _revoked = const [];
  bool _loading = true;
  bool _loadFailed = false;
  bool _everLoaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final me = await _service.myId();
      var creatorIds = <int>{me};
      try {
        final counts = await _service.inviteLinkCreatorCounts(widget.chatId);
        creatorIds = {
          ...creatorIds,
          for (final count in counts)
            if (count.int64('user_id') case final int id) id,
        };
      } catch (_) {
        // Only owners may enumerate links created by other administrators.
      }
      final activeSets = await Future.wait([
        for (final creatorId in creatorIds)
          _service.inviteLinks(chatId: widget.chatId, creatorUserId: creatorId),
      ]);
      final revokedSets = await Future.wait([
        for (final creatorId in creatorIds)
          _service.inviteLinks(
            chatId: widget.chatId,
            creatorUserId: creatorId,
            revoked: true,
          ),
      ]);
      if (!mounted) return;
      setState(() {
        _active = [for (final links in activeSets) ...links]
          ..sort(
            (a, b) =>
                (b.integer('date') ?? 0).compareTo(a.integer('date') ?? 0),
          );
        _revoked = [for (final links in revokedSets) ...links]
          ..sort(
            (a, b) =>
                (b.integer('date') ?? 0).compareTo(a.integer('date') ?? 0),
          );
        _loading = false;
      });
      _everLoaded = true;
    } catch (error) {
      if (!mounted) return;
      setState(() => _loading = false);
      if (!_everLoaded) {
        setState(() => _loadFailed = true);
        return;
      }
      showToast(
        context,
        AppStrings.t(
          AppStringKeys.groupAdministrationCouldnTLoadInviteLinksValue1,
          {'value1': error},
        ),
      );
    }
  }

  void _retryLoad() {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    unawaited(_load());
  }

  Future<void> _create() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            ChatInviteLinkEditorView(chatId: widget.chatId, service: _service),
      ),
    );
    if (changed ?? false) await _load();
  }

  Future<void> _edit(Map<String, dynamic> link) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ChatInviteLinkEditorView(
          chatId: widget.chatId,
          service: _service,
          existing: link,
        ),
      ),
    );
    if (changed ?? false) await _load();
  }

  Future<void> _revoke(Map<String, dynamic> link) async {
    final value = link.str('invite_link');
    if (value == null) return;
    final ok = await showAppConfirmDialog(
      context,
      title: AppStrings.t(
        AppStringKeys.groupAdministrationRevokeThisInviteLink,
      ),
      confirmText: AppStrings.t(AppStringKeys.groupAdministrationRevoke),
      destructive: true,
    );
    if (!ok) return;
    try {
      await _service.revokeInviteLink(widget.chatId, value);
      await _load();
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(
            AppStringKeys.groupAdministrationCouldnTRevokeInviteLinkValue1,
            {'value1': error},
          ),
        );
      }
    }
  }

  Future<void> _deleteRevoked(Map<String, dynamic> link) async {
    final value = link.str('invite_link');
    if (value == null) return;
    final ok = await showAppConfirmDialog(
      context,
      title: AppStrings.t(
        AppStringKeys.chatFolderManagementDeleteThisInviteLink,
      ),
      confirmText: AppStrings.t(AppStringKeys.chatDelete),
      destructive: true,
    );
    if (!ok) return;
    try {
      await _service.deleteRevokedInviteLink(widget.chatId, value);
      await _load();
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(
            AppStringKeys.chatFolderManagementCouldnTDeleteInviteLinkValue1,
            {'value1': error},
          ),
        );
      }
    }
  }

  Future<void> _analytics(Map<String, dynamic> link) async {
    final value = link.str('invite_link');
    if (value == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => InviteLinkAnalyticsView(
          chatId: widget.chatId,
          inviteLink: value,
          service: _service,
        ),
      ),
    );
  }

  Future<void> _copy(String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (mounted) {
      showToast(
        context,
        AppStrings.t(AppStringKeys.groupAdministrationInviteLinkCopied),
      );
    }
  }

  @override
  Widget build(BuildContext context) => _AdminPage(
    title: AppStrings.t(AppStringKeys.groupAdministrationInviteLinks),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        HeaderIconAction(
          icon: HeroAppIcons.arrowsRotate,
          label: AppStringKeys.groupAdminRefresh,
          onTap: _loading ? null : _load,
        ),
        HeaderIconAction(
          icon: HeroAppIcons.plus,
          label: AppStringKeys.groupAdministrationNewInviteLink,
          onTap: _loading ? null : _create,
        ),
      ],
    ),
    child: _loading
        ? const Center(child: AppActivityIndicator())
        : _loadFailed
        ? AppEmptyState.failed(onRetry: _retryLoad)
        : SettingsListView(
            children: [
              _AdminSection(
                title: AppStrings.t(AppStringKeys.storyManagementActive),
                children: _active.isEmpty
                    ? [
                        _AdminEmptyRow(
                          AppStrings.t(
                            AppStringKeys
                                .groupAdministrationNoActiveInviteLinks,
                          ),
                        ),
                      ]
                    : [for (final link in _active) _inviteRow(link)],
              ),
              if (_revoked.isNotEmpty) ...[
                _AdminSection(
                  title: AppStrings.t(AppStringKeys.groupAdministrationRevoked),
                  children: [
                    for (final link in _revoked)
                      _inviteRow(link, revoked: true),
                  ],
                ),
              ],
            ],
          ),
  );

  Widget _inviteRow(Map<String, dynamic> link, {bool revoked = false}) {
    final value = link.str('invite_link') ?? '';
    final name = link.str('name') ?? '';
    final count = link.integer('member_count') ?? 0;
    final pending = link.integer('pending_join_request_count') ?? 0;
    return _AdminNavRow(
      title: name.isEmpty ? value : name,
      value: pending > 0
          ? AppStrings.t(AppStringKeys.groupAdministrationJoinedAndPending, {
              'value1': count,
              'value2': pending,
            })
          : AppStrings.t(AppStringKeys.groupAdministrationJoinedCount, {
              'value1': count,
            }),
      // Telegram lets nobody change an administrator's main link.
      onTap: revoked || link.boolean('is_primary') == true
          ? () => _copy(value)
          : () => _edit(link),
      leading: LabeledTap(
        label: AppStrings.t(AppStringKeys.profileDetailCopyLink),
        borderRadius: BorderRadius.circular(AppRadius.md),
        onTap: () => _copy(value),
        child: AppIcon(HeroAppIcons.link, size: 20, color: AppTheme.brand),
      ),
      trailing: revoked
          ? LabeledTap(
              label: AppStrings.t(AppStringKeys.chatDelete),
              borderRadius: BorderRadius.circular(AppRadius.md),
              onTap: () => _deleteRevoked(link),
              child: const Padding(
                padding: EdgeInsets.all(6),
                child: AppIcon(
                  HeroAppIcons.trash,
                  size: 18,
                  color: Color(0xFFFF3B30),
                ),
              ),
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                LabeledTap(
                  label: AppStrings.t(
                    AppStringKeys.groupAdministrationInviteLinkAnalytics,
                  ),
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  onTap: () => _analytics(link),
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: AppIcon(
                      HeroAppIcons.chartBar,
                      size: 18,
                      color: context.colors.textSecondary,
                    ),
                  ),
                ),
                LabeledTap(
                  label: AppStrings.t(AppStringKeys.groupAdministrationRevoke),
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  onTap: () => _revoke(link),
                  child: const Padding(
                    padding: EdgeInsets.all(6),
                    child: AppIcon(
                      HeroAppIcons.ban,
                      size: 18,
                      color: Color(0xFFFF3B30),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

class ChatInviteLinkEditorView extends StatefulWidget {
  const ChatInviteLinkEditorView({
    super.key,
    required this.chatId,
    required this.service,
    this.existing,
  });

  final int chatId;
  final GroupAdministrationService service;
  final Map<String, dynamic>? existing;

  @override
  State<ChatInviteLinkEditorView> createState() =>
      _ChatInviteLinkEditorViewState();
}

class _ChatInviteLinkEditorViewState extends State<ChatInviteLinkEditorView> {
  late final _name = TextEditingController(
    text: widget.existing?.str('name') ?? '',
  );
  late final _limit = TextEditingController(
    text: '${widget.existing?.integer('member_limit') ?? 0}',
  );
  late int _expiration = widget.existing?.integer('expiration_date') ?? 0;
  late bool _approval =
      widget.existing?.boolean('creates_join_request') ?? false;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _limit.dispose();
    super.dispose();
  }

  Future<void> _pickExpiration() async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final selected = await showAppModalSheet<int>(
      context: context,
      backgroundColor: context.colors.card,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _AdminNavRow(
              title: AppStrings.t(
                AppStringKeys.groupAdministrationNeverExpires,
              ),
              onTap: () => Navigator.of(sheetContext).pop(0),
            ),
            for (final option in [
              (86400, AppStringKeys.autoDeleteAfterOneDay),
              (604800, AppStringKeys.autoDeleteAfterOneWeek),
              (2592000, AppStringKeys.autoDeleteAfterOneMonth),
            ])
              _AdminNavRow(
                title: option.$2.l10n(sheetContext),
                onTap: () => Navigator.of(sheetContext).pop(now + option.$1),
              ),
          ],
        ),
      ),
    );
    if (selected != null) setState(() => _expiration = selected);
  }

  Future<void> _save() async {
    if (_saving || _name.text.characters.length > 32) return;
    final limit = int.tryParse(_limit.text) ?? 0;
    if (limit < 0 || limit > 99999) {
      showToast(
        context,
        AppStrings.t(
          AppStringKeys.groupAdministrationMemberLimitMustBeBetween0And99999,
        ),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final existing = widget.existing;
      if (existing == null) {
        await widget.service.createInviteLink(
          chatId: widget.chatId,
          name: _name.text,
          expirationDate: _expiration,
          memberLimit: limit,
          createsJoinRequest: _approval,
        );
      } else {
        await widget.service.editInviteLink(
          chatId: widget.chatId,
          inviteLink: existing.str('invite_link') ?? '',
          name: _name.text,
          expirationDate: _expiration,
          memberLimit: limit,
          createsJoinRequest: _approval,
        );
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      showToast(
        context,
        AppStrings.t(
          AppStringKeys.groupAdministrationCouldnTSaveInviteLinkValue1,
          {'value1': error},
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => _AdminPage(
    title: AppStrings.t(
      widget.existing == null
          ? AppStringKeys.groupAdministrationNewInviteLink
          : AppStringKeys.groupAdministrationEditInviteLink,
    ),
    trailing: _AdminSaveButton(onTap: _save, saving: _saving),
    child: SettingsListView(
      children: [
        _AdminSection(
          title: AppStrings.t(AppStringKeys.groupAdministrationLinkSettings),
          children: [
            SettingsFieldRow(
              label: AppStringKeys.groupAdministrationName,
              field: TextField(
                controller: _name,
                maxLength: 32,
                textAlign: TextAlign.right,
                style: SettingsMetrics.title(context.colors.textPrimary),
                cursorColor: AppTheme.brand,
                decoration: const InputDecoration(
                  isCollapsed: true,
                  border: InputBorder.none,
                  counterText: '',
                ),
              ),
            ),
            _AdminNavRow(
              title: AppStrings.t(AppStringKeys.groupAdministrationExpiration),
              value: _expiration == 0
                  ? AppStrings.t(
                      AppStringKeys.groupAdministrationExpirationNever,
                    )
                  : DateTime.fromMillisecondsSinceEpoch(
                      _expiration * 1000,
                    ).toLocal().toString().substring(0, 16),
              onTap: _pickExpiration,
            ),
            SettingsFieldRow(
              label: AppStringKeys.groupAdministrationMemberLimit0IsUnlimited,
              field: TextField(
                controller: _limit,
                enabled: !_approval,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                textAlign: TextAlign.right,
                style: SettingsMetrics.title(context.colors.textPrimary),
                cursorColor: AppTheme.brand,
                decoration: const InputDecoration(
                  isCollapsed: true,
                  border: InputBorder.none,
                  counterText: '',
                ),
              ),
            ),
            _AdminSwitchRow(
              title: AppStrings.t(
                AppStringKeys.groupAdministrationRequestAdministratorApproval,
              ),
              value: _approval,
              onChanged: (value) => setState(() => _approval = value),
            ),
          ],
        ),
      ],
    ),
  );
}

class InviteLinkAnalyticsView extends StatefulWidget {
  const InviteLinkAnalyticsView({
    super.key,
    required this.chatId,
    required this.inviteLink,
    required this.service,
  });

  final int chatId;
  final String inviteLink;
  final GroupAdministrationService service;

  @override
  State<InviteLinkAnalyticsView> createState() =>
      _InviteLinkAnalyticsViewState();
}

class _InviteLinkAnalyticsViewState extends State<InviteLinkAnalyticsView> {
  List<Map<String, dynamic>> _members = const [];
  final Map<int, String> _names = {};
  bool _loading = true;
  bool _failed = false;
  String? _failure;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final members = await widget.service.inviteLinkMembers(
        widget.chatId,
        widget.inviteLink,
      );
      await Future.wait([
        for (final member in members)
          if (member.int64('user_id') case final int id)
            widget.service
                .getUser(id)
                .then(
                  (user) => _names[id] = _userName(user, id),
                  onError: (_) => _names[id] = AppStrings.t(
                    AppStringKeys.groupAdministrationUserValue1,
                    {'value1': id},
                  ),
                ),
      ]);
      if (mounted) {
        setState(() {
          _members = members;
          _loading = false;
        });
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
        _failure = AppStrings.t(
          AppStringKeys.groupAdministrationCouldnTLoadInviteAnalyticsValue1,
          {'value1': error},
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) => _AdminPage(
    title: AppStrings.t(AppStringKeys.groupAdministrationInviteLinkAnalytics),
    child: _loading
        ? const Center(child: AppActivityIndicator())
        : _failed
        ? _AdminLoadError(onRetry: _load, message: _failure)
        : CustomScrollView(
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.all(14),
                sliver: _members.isEmpty
                    ? SliverToBoxAdapter(
                        child: _AdminSection(
                          title: _membersTitle,
                          children: [
                            _AdminEmptyRow(
                              AppStrings.t(
                                AppStringKeys
                                    .groupAdministrationNoMembersJoinedThroughLink,
                              ),
                            ),
                          ],
                        ),
                      )
                    // The member list is whatever the link produced — the old
                    // Column inflated every row of it.
                    : _AdminSectionSliver(
                        title: _membersTitle,
                        itemCount: _members.length,
                        itemBuilder: (context, index) {
                          final member = _members[index];
                          return _AdminNavRow(
                            title:
                                _names[member.int64('user_id')] ??
                                AppStrings.t(
                                  AppStringKeys.groupAdministrationUserValue1,
                                  {'value1': member.int64('user_id') ?? 0},
                                ),
                            value:
                                member.boolean('via_chat_folder_invite_link') ==
                                    true
                                ? AppStrings.t(
                                    AppStringKeys
                                        .groupAdministrationViaSharedFolder,
                                  )
                                : _dateLabel(
                                    member.integer('joined_chat_date') ?? 0,
                                  ),
                          );
                        },
                      ),
              ),
            ],
          ),
  );

  String get _membersTitle => AppStrings.t(
    AppStringKeys.groupAdministrationValue1JoinedMembers,
    {'value1': _members.length},
  );
}

class ChatJoinRequestsAdministrationView extends StatefulWidget {
  const ChatJoinRequestsAdministrationView({super.key, required this.chatId});

  final int chatId;

  @override
  State<ChatJoinRequestsAdministrationView> createState() =>
      _ChatJoinRequestsAdministrationViewState();
}

class _ChatJoinRequestsAdministrationViewState
    extends State<ChatJoinRequestsAdministrationView> {
  final _service = GroupAdministrationService();
  final Map<int, String> _names = {};
  List<Map<String, dynamic>> _requests = const [];
  bool _loading = true;
  bool _failed = false;
  String? _failure;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final requests = await _service.joinRequests(widget.chatId);
      await Future.wait([
        for (final request in requests)
          if (request.int64('user_id') case final int id)
            _service
                .getUser(id)
                .then(
                  (user) => _names[id] = _userName(user, id),
                  onError: (_) => _names[id] = AppStrings.t(
                    AppStringKeys.groupAdministrationUserValue1,
                    {'value1': id},
                  ),
                ),
      ]);
      if (mounted) {
        setState(() {
          _requests = requests;
          _loading = false;
        });
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
        _failure = AppStrings.t(
          AppStringKeys.groupAdministrationCouldnTLoadJoinRequestsValue1,
          {'value1': error},
        );
      });
    }
  }

  Future<void> _process(int userId, bool approve) async {
    try {
      await _service.processJoinRequest(
        widget.chatId,
        userId,
        approve: approve,
      );
      if (mounted) {
        setState(
          () => _requests.removeWhere((r) => r.int64('user_id') == userId),
        );
      }
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(
            AppStringKeys.groupAdministrationCouldnTProcessJoinRequestValue1,
            {'value1': error},
          ),
        );
      }
    }
  }

  bool _processingAll = false;

  /// The two buttons sit side by side and act on everyone waiting, so both ask
  /// first, and neither can be pressed again while a request is under way.
  Future<void> _processAll(bool approve) async {
    if (_requests.isEmpty || _processingAll) return;
    final title = approve
        ? AppStringKeys.groupAdministrationApproveAll
        : AppStringKeys.groupAdministrationDeclineAll;
    final confirmed = await confirmDialog(
      context,
      title: title,
      message: AppStrings.t(
        approve
            ? AppStringKeys.confirmApproveAllMessage
            : AppStringKeys.confirmDeclineAllMessage,
        {'value1': _requests.length},
      ),
      confirmText: title,
      destructive: !approve,
    );
    if (!confirmed || !mounted) return;
    _processingAll = true;
    try {
      await _service.processAllJoinRequests(widget.chatId, approve: approve);
      if (mounted) setState(() => _requests = const []);
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(
            AppStringKeys.groupAdministrationCouldnTProcessJoinRequestsValue1,
            {'value1': error},
          ),
        );
      }
    } finally {
      _processingAll = false;
    }
  }

  @override
  Widget build(BuildContext context) => _AdminPage(
    title: AppStrings.t(AppStringKeys.groupAdministrationJoinRequests),
    child: _loading
        ? const Center(child: AppActivityIndicator())
        : _failed
        ? _AdminLoadError(onRetry: _load, message: _failure)
        : CustomScrollView(
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.all(14),
                sliver: SliverMainAxisGroup(
                  slivers: [
                    if (_requests.isNotEmpty)
                      SliverToBoxAdapter(
                        child: Column(
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: _AdminActionButton(
                                    label: AppStrings.t(
                                      AppStringKeys
                                          .groupAdministrationApproveAll,
                                    ),
                                    onTap: () => _processAll(true),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: _AdminActionButton(
                                    label: AppStrings.t(
                                      AppStringKeys
                                          .groupAdministrationDeclineAll,
                                    ),
                                    destructive: true,
                                    onTap: () => _processAll(false),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),
                          ],
                        ),
                      ),
                    if (_requests.isEmpty)
                      SliverToBoxAdapter(
                        child: _AdminSection(
                          title: _pendingTitle,
                          children: [
                            _AdminEmptyRow(
                              AppStrings.t(
                                AppStringKeys
                                    .groupAdministrationNoPendingJoinRequests,
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      // A channel can hold thousands of pending requests; the
                      // old Column inflated a row for every one of them.
                      _AdminSectionSliver(
                        title: _pendingTitle,
                        itemCount: _requests.length,
                        itemBuilder: (context, index) =>
                            _joinRequestRow(_requests[index]),
                      ),
                  ],
                ),
              ),
            ],
          ),
  );

  String get _pendingTitle => AppStrings.t(
    AppStringKeys.groupAdministrationValue1Pending,
    {'value1': _requests.length},
  );

  Widget _joinRequestRow(Map<String, dynamic> request) {
    final id = request.int64('user_id') ?? 0;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _names[id] ??
                      AppStrings.t(
                        AppStringKeys.groupAdministrationUserValue1,
                        {'value1': id},
                      ),
                  style: AppTextStyle.bodyLarge(context.colors.textPrimary),
                ),
                if ((request.str('bio') ?? '').isNotEmpty)
                  Text(
                    request.str('bio')!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.footnote(context.colors.textSecondary),
                  ),
              ],
            ),
          ),
          LabeledTap(
            label: AppStrings.t(AppStringKeys.suggestedPostApprove),
            borderRadius: BorderRadius.circular(AppRadius.md),
            onTap: () => _process(id, true),
            child: Padding(
              padding: const EdgeInsets.all(7),
              child: AppIcon(
                HeroAppIcons.circleCheck,
                size: 24,
                color: AppTheme.brand,
              ),
            ),
          ),
          LabeledTap(
            label: AppStrings.t(AppStringKeys.suggestedPostDecline),
            borderRadius: BorderRadius.circular(AppRadius.md),
            onTap: () => _process(id, false),
            child: const Padding(
              padding: EdgeInsets.all(7),
              child: AppIcon(
                HeroAppIcons.circleXmark,
                size: 24,
                color: Color(0xFFFF3B30),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class ForumTopicsAdministrationView extends StatefulWidget {
  const ForumTopicsAdministrationView({super.key, required this.chatId});

  final int chatId;

  @override
  State<ForumTopicsAdministrationView> createState() =>
      _ForumTopicsAdministrationViewState();
}

class _ForumTopicsAdministrationViewState
    extends State<ForumTopicsAdministrationView> {
  static const _colors = [
    0x6FB9F0,
    0xFFD67E,
    0xCB86DB,
    0x8EEE98,
    0xFF93B2,
    0xFB6F5F,
  ];
  final _service = GroupAdministrationService();
  List<Map<String, dynamic>> _topics = const [];
  bool _loading = true;
  bool _failed = false;
  String? _failure;

  /// Topic mutations (create/edit/delete/pin/reorder) all require the
  /// can_manage_topics administrator right; the list itself stays readable
  /// without it. Fail closed until the rights probe lands.
  bool _canManageTopics = false;

  @override
  void initState() {
    super.initState();
    _load();
    unawaited(_loadSelfRights());
  }

  Future<void> _loadSelfRights() async {
    try {
      final me = await _service.myId();
      final member = await _service.getChatMember(widget.chatId, me);
      if (!mounted) return;
      final status = member.obj('status');
      setState(() {
        _canManageTopics =
            status?.type == 'chatMemberStatusCreator' ||
            (status?.type == 'chatMemberStatusAdministrator' &&
                (status?.obj('rights')?.boolean('can_manage_topics') ?? false));
      });
    } catch (_) {
      // Rights unknown: the mutation affordances stay hidden.
    }
  }

  Future<void> _load() async {
    // A reload after a mutation keeps the current list on screen (no spinner
    // flash); only the initial load / a retry from an empty list shows one.
    setState(() {
      _failed = false;
      if (_topics.isEmpty) _loading = true;
    });
    try {
      final topics = await _service.forumTopics(widget.chatId);
      if (mounted) {
        setState(() {
          _topics = topics;
          _loading = false;
        });
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
        _failure = AppStrings.t(
          AppStringKeys.groupAdministrationCouldnTLoadForumTopicsValue1,
          {'value1': error},
        );
      });
    }
  }

  Future<_ForumTopicDraft?> _askTopic(
    String title, {
    required String initialName,
    required int initialColor,
    required int initialCustomEmojiId,
    required bool canChangeColor,
  }) => showGeneralDialog<_ForumTopicDraft>(
    context: context,
    barrierDismissible: true,
    barrierLabel: AppStrings.t(AppStringKeys.confirmCancel),
    barrierColor: const Color(0x99000000),
    pageBuilder: (dialogContext, _, _) => _ForumTopicEditDialog(
      title: title,
      initialName: initialName,
      initialColor: initialColor,
      initialCustomEmojiId: initialCustomEmojiId,
      canChangeColor: canChangeColor,
      colors: _colors,
    ),
  );

  Future<void> _create() async {
    if (!_canManageTopics) return;
    final draft = await _askTopic(
      AppStrings.t(AppStringKeys.groupAdministrationNewTopic),
      initialName: '',
      initialColor: _colors[_topics.length % _colors.length],
      initialCustomEmojiId: 0,
      canChangeColor: true,
    );
    if (draft == null || draft.name.isEmpty) return;
    try {
      await _service.createForumTopic(
        chatId: widget.chatId,
        name: draft.name,
        color: draft.color,
        customEmojiId: draft.customEmojiId,
      );
      await _load();
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(
            AppStringKeys.groupAdministrationCouldnTCreateTopicValue1,
            {'value1': error},
          ),
        );
      }
    }
  }

  Future<void> _edit(Map<String, dynamic> topic) async {
    if (!_canManageTopics) return;
    final info = topic.obj('info');
    final id = info?.integer('forum_topic_id');
    if (id == null || info?.boolean('is_general') == true) return;
    final icon = info?.obj('icon');
    final draft = await _askTopic(
      AppStrings.t(AppStringKeys.groupAdministrationEditTopic),
      initialName: info?.str('name') ?? '',
      initialColor: icon?.integer('color') ?? _colors.first,
      initialCustomEmojiId: icon?.int64('custom_emoji_id') ?? 0,
      canChangeColor: false,
    );
    if (draft == null || draft.name.isEmpty) return;
    try {
      await _service.editForumTopic(
        chatId: widget.chatId,
        forumTopicId: id,
        name: draft.name,
        customEmojiId: draft.customEmojiId,
      );
      await _load();
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(
            AppStringKeys.groupAdministrationCouldnTEditTopicValue1,
            {'value1': error},
          ),
        );
      }
    }
  }

  Future<void> _delete(Map<String, dynamic> topic) async {
    if (!_canManageTopics) return;
    final info = topic.obj('info');
    final id = info?.integer('forum_topic_id');
    if (id == null || info?.boolean('is_general') == true) return;
    final ok = await showAppConfirmDialog(
      context,
      title: AppStrings.t(
        AppStringKeys.groupAdministrationDeleteTopicAndMessages,
        {
          'value1':
              info?.str('name') ??
              AppStrings.t(AppStringKeys.topicChatTopicTitle),
        },
      ),
      confirmText: AppStrings.t(AppStringKeys.chatDelete),
      destructive: true,
    );
    if (!ok) return;
    try {
      await _service.deleteForumTopic(widget.chatId, id);
      await _load();
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(
            AppStringKeys.groupAdministrationCouldnTDeleteTopicValue1,
            {'value1': error},
          ),
        );
      }
    }
  }

  Future<void> _togglePinned(Map<String, dynamic> topic) async {
    if (!_canManageTopics) return;
    final id = topic.obj('info')?.integer('forum_topic_id');
    if (id == null) return;
    try {
      await _service.toggleForumTopicPinned(
        widget.chatId,
        id,
        !(topic.boolean('is_pinned') ?? false),
      );
      await _load();
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.groupAdministrationCouldnTPinTopicValue1, {
            'value1': error,
          }),
        );
      }
    }
  }

  Future<void> _reorder(int oldIndex, int newIndex) async {
    if (!_canManageTopics) return;
    final pinned = _topics
        .where((topic) => topic.boolean('is_pinned') == true)
        .toList();
    if (oldIndex >= pinned.length || newIndex >= pinned.length) return;
    final previous = List<Map<String, dynamic>>.of(_topics);
    pinned.insert(newIndex, pinned.removeAt(oldIndex));
    final unpinned = _topics.where(
      (topic) => topic.boolean('is_pinned') != true,
    );
    setState(() => _topics = [...pinned, ...unpinned]);
    try {
      await _service.reorderPinnedForumTopics(widget.chatId, [
        for (final topic in pinned)
          if (topic.obj('info')?.integer('forum_topic_id') case final int id)
            id,
      ]);
    } catch (error) {
      if (!mounted) return;
      setState(() => _topics = previous);
      showToast(
        context,
        AppStrings.t(
          AppStringKeys.groupAdministrationCouldnTReorderPinnedTopicsValue1,
          {'value1': error},
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final pinned = _topics
        .where((topic) => topic.boolean('is_pinned') == true)
        .toList();
    final others = _topics
        .where((topic) => topic.boolean('is_pinned') != true)
        .toList();
    return _AdminPage(
      title: AppStrings.t(AppStringKeys.groupAdministrationForumTopics),
      trailing: HeaderIconAction(
        icon: HeroAppIcons.plus,
        label: AppStringKeys.groupAdministrationNewTopic,
        onTap: _canManageTopics ? _create : null,
      ),
      child: _loading
          ? const Center(child: AppActivityIndicator())
          : _failed
          ? _AdminLoadError(onRetry: _load, message: _failure)
          : SettingsListView(
              children: [
                if (pinned.isNotEmpty) ...[
                  Text(
                    AppStrings.t(
                      AppStringKeys
                          .groupAdministrationPinnedTopicsDragToReorder,
                    ),
                    style: AppTextStyle.footnote(context.colors.textTertiary),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    decoration: BoxDecoration(
                      color: context.colors.card,
                      borderRadius: BorderRadius.circular(AppRadius.card),
                    ),
                    child: ReorderableListView(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      buildDefaultDragHandles: false,
                      onReorderItem: _reorder,
                      children: [
                        for (var index = 0; index < pinned.length; index++)
                          _topicRow(pinned[index], index: index),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                ],
                _AdminSection(
                  title: AppStrings.t(AppStringKeys.topicChatAllTopics),
                  children: others.isEmpty
                      ? [
                          _AdminEmptyRow(
                            AppStrings.t(
                              AppStringKeys.groupAdministrationNoOtherTopics,
                            ),
                          ),
                        ]
                      : [for (final topic in others) _topicRow(topic)],
                ),
              ],
            ),
    );
  }

  Widget _topicRow(Map<String, dynamic> topic, {int? index}) {
    final info = topic.obj('info');
    final pinned = topic.boolean('is_pinned') ?? false;
    final general = info?.boolean('is_general') ?? false;
    final row = AppInteractiveSurface(
      key: ValueKey('forum-topic-${info?.integer('forum_topic_id') ?? 0}'),
      onTap: _canManageTopics ? () => _edit(topic) : null,
      hoverColor: CardHoverTint.color,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Container(
        height: 58,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            Expanded(
              child: Text(
                info?.str('name') ??
                    AppStrings.t(AppStringKeys.topicChatTopicTitle),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.bodyLarge(context.colors.textPrimary),
              ),
            ),
            LabeledTap(
              label: AppStrings.t(
                pinned
                    ? AppStringKeys.chatListUnpin
                    : AppStringKeys.chatInfoPin,
              ),
              borderRadius: BorderRadius.circular(AppRadius.md),
              onTap: _canManageTopics ? () => _togglePinned(topic) : null,
              child: Padding(
                padding: const EdgeInsets.all(7),
                child: AppIcon(
                  HeroAppIcons.pin,
                  size: 18,
                  color: pinned ? AppTheme.brand : context.colors.textTertiary,
                ),
              ),
            ),
            if (!general && _canManageTopics)
              LabeledTap(
                label: AppStrings.t(AppStringKeys.chatDelete),
                borderRadius: BorderRadius.circular(AppRadius.md),
                onTap: () => _delete(topic),
                child: const Padding(
                  padding: EdgeInsets.all(7),
                  child: AppIcon(
                    HeroAppIcons.trash,
                    size: 18,
                    color: Color(0xFFFF3B30),
                  ),
                ),
              ),
            if (index != null && _canManageTopics)
              ReorderableDragStartListener(
                index: index,
                child: Padding(
                  padding: const EdgeInsets.all(7),
                  child: AppIcon(
                    HeroAppIcons.bars,
                    size: 18,
                    color: context.colors.textTertiary,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    return Column(
      key: ValueKey('forum-topic-${info?.integer('forum_topic_id') ?? 0}'),
      mainAxisSize: MainAxisSize.min,
      children: [
        // The pinned card is a reorderable list, which draws no dividers.
        if (index != null && index > 0) const SettingsDivider.text(),
        row,
      ],
    );
  }
}

class _ForumTopicDraft {
  const _ForumTopicDraft({
    required this.name,
    required this.color,
    required this.customEmojiId,
  });

  final String name;
  final int color;
  final int customEmojiId;
}

class ChatStatisticsAdministrationView extends StatefulWidget {
  const ChatStatisticsAdministrationView({super.key, required this.chatId});

  final int chatId;

  @override
  State<ChatStatisticsAdministrationView> createState() =>
      _ChatStatisticsAdministrationViewState();
}

class _ChatStatisticsAdministrationViewState
    extends State<ChatStatisticsAdministrationView> {
  final _service = GroupAdministrationService();
  Map<String, dynamic>? _statistics;
  bool _loading = true;
  bool _failed = false;

  /// The request names the theme, which [initState] cannot read yet.
  @override
  void initState() {
    super.initState();
    // The is_dark probe reads the theme (an inherited lookup), which is only
    // legal after the first frame — calling it inside initState throws in
    // debug and would leave the page permanently "unavailable".
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final stats = await _service.statistics(
        widget.chatId,
        dark: context.colors.background.computeLuminance() < 0.45,
      );
      if (mounted) {
        setState(() {
          _statistics = stats;
          _loading = false;
        });
      }
    } catch (error) {
      if (!mounted) return;
      debugPrint('Loading statistics failed: $error');
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) => _AdminPage(
    title: AppStrings.t(AppStringKeys.groupAdministrationStatistics),
    child: _loading
        ? const Center(child: AppActivityIndicator())
        : _failed
        ? _AdminLoadError(onRetry: _load)
        : _statistics == null
        ? AppEmptyState(
            icon: HeroAppIcons.chartBar,
            title: AppStringKeys
                .groupAdministrationStatisticsAreUnavailableForThisChat,
            action: AppStringKeys.privacyRetry,
            onAction: () {
              setState(() => _loading = true);
              unawaited(_load());
            },
          )
        : SettingsListView(
            children: [
              _AdminSection(
                title: AppStrings.t(AppStringKeys.groupAdministrationOverview),
                children: _statRows(_statistics!),
              ),
              ?_statPeriod(),
            ],
          ),
  );

  List<Widget> _statRows(Map<String, dynamic> statistics) {
    final number = NumberFormat.decimalPattern();
    Widget? row(String label, String key, {bool onlyIfAny = false}) {
      final stat = statistics.obj(key);
      final value = stat?.dbl('value');
      if (value == null || (onlyIfAny && value == 0)) return null;
      final before = stat?.dbl('previous_value') ?? value;
      final change = (value - before).round();
      final growth = stat?.dbl('growth_rate_percentage')?.abs() ?? 0;
      return SettingsRow(
        title: AppStrings.t(label),
        value: number.format(value.round()),
        subtitle: change == 0
            ? null
            : '${change > 0 ? '+' : '−'}${number.format(change.abs())}'
                  '${growth == 0 ? '' : ' (${growth.toStringAsFixed(1)}%)'}',
        showChevron: false,
      );
    }

    if (statistics.type == 'chatStatisticsChannel') {
      final reachable = statistics.dbl('enabled_notifications_percentage');
      return [
        ?row(AppStringKeys.groupAdministrationStatMembers, 'member_count'),
        ?row(
          AppStringKeys.groupAdministrationStatAverageMessageViews,
          'mean_message_view_count',
        ),
        ?row(
          AppStringKeys.groupAdministrationStatAverageShares,
          'mean_message_share_count',
        ),
        ?row(
          AppStringKeys.groupAdministrationStatAverageReactions,
          'mean_message_reaction_count',
        ),
        ?row(
          AppStringKeys.groupAdministrationStatAverageStoryViews,
          'mean_story_view_count',
          onlyIfAny: true,
        ),
        if (reachable != null)
          SettingsRow(
            title: AppStrings.t(
              AppStringKeys.groupAdministrationStatNotificationsEnabled,
            ),
            value: '${reachable.toStringAsFixed(1)}%',
            showChevron: false,
          ),
      ];
    }
    return [
      ?row(AppStringKeys.groupAdministrationStatMembers, 'member_count'),
      ?row(AppStringKeys.groupAdministrationStatMessages, 'message_count'),
      ?row(AppStringKeys.groupAdministrationStatViewers, 'viewer_count'),
      ?row(AppStringKeys.groupAdministrationStatSenders, 'sender_count'),
    ];
  }

  Widget? _statPeriod() {
    final period = _statistics?.obj('period');
    final start = period?.integer('start_date') ?? 0;
    final end = period?.integer('end_date') ?? 0;
    if (start <= 0 || end <= 0) return null;
    return SettingsNote(
      text: AppStrings.t(AppStringKeys.groupAdministrationStatPeriod, {
        'value1': DateText.dayLabel(start),
        'value2': DateText.dayLabel(end),
      }),
    );
  }
}

class ChatBoostsAdministrationView extends StatefulWidget {
  const ChatBoostsAdministrationView({super.key, required this.chatId});

  final int chatId;

  @override
  State<ChatBoostsAdministrationView> createState() =>
      _ChatBoostsAdministrationViewState();
}

class _ChatBoostsAdministrationViewState
    extends State<ChatBoostsAdministrationView> {
  final _service = GroupAdministrationService();
  Map<String, dynamic>? _status;
  String _link = '';
  List<Map<String, dynamic>> _boosts = const [];
  bool _loading = true;
  bool _failed = false;
  String? _failure;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final values = await Future.wait([
        _service.boostStatus(widget.chatId),
        _service.boostLink(widget.chatId),
        _service.boosts(widget.chatId),
      ]);
      if (!mounted) return;
      setState(() {
        _status = values[0];
        _link = values[1].str('link') ?? '';
        _boosts = values[2].objects('boosts') ?? const [];
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
        _failure = AppStrings.t(
          AppStringKeys.groupAdministrationCouldnTLoadBoostsValue1,
          {'value1': error},
        );
      });
    }
  }

  Future<void> _copyLink() async {
    if (_link.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: _link));
    if (mounted) {
      showToast(
        context,
        AppStrings.t(AppStringKeys.groupAdministrationBoostLinkCopied),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    return _AdminPage(
      title: AppStrings.t(AppStringKeys.groupAdministrationBoostsAndGiveaways),
      child: _loading
          ? const Center(child: AppActivityIndicator())
          : _failed
          ? _AdminLoadError(onRetry: _load, message: _failure)
          : SettingsListView(
              children: [
                _AdminSection(
                  title: AppStrings.t(
                    AppStringKeys.groupAdministrationBoostStatus,
                  ),
                  children: [
                    _AdminNavRow(
                      title: AppStrings.t(
                        AppStringKeys.groupAdministrationLevel,
                      ),
                      value: '${status?.integer('level') ?? 0}',
                    ),
                    _AdminNavRow(
                      title: AppStrings.t(
                        AppStringKeys.groupAdministrationBoosts,
                      ),
                      value:
                          '${status?.integer('boost_count') ?? _boosts.length}',
                    ),
                    _AdminNavRow(
                      title: AppStrings.t(
                        AppStringKeys.groupAdministrationNextLevel,
                      ),
                      value:
                          '${status?.integer('next_level_boost_count') ?? 0}',
                    ),
                    if (_link.isNotEmpty)
                      _AdminNavRow(
                        title: AppStrings.t(
                          AppStringKeys.groupAdministrationCopyBoostLink,
                        ),
                        value: _link,
                        trailing: AppIcon(
                          HeroAppIcons.documentDuplicate,
                          size: 18,
                          color: context.colors.textTertiary,
                        ),
                        onTap: _copyLink,
                      ),
                  ],
                ),
                // Giveaways cannot be bought or launched from here; the page
                // used to list how many purchase options there were.
                if ((status?.objects('prepaid_giveaways') ?? const [])
                    .isNotEmpty)
                  _AdminSection(
                    title: AppStrings.t(
                      AppStringKeys.groupAdministrationGiveawayEntryPoints,
                    ),
                    children: [
                      _AdminNavRow(
                        title: AppStrings.t(
                          AppStringKeys.groupAdministrationPrepaidGiveaways,
                        ),
                        value: AppStrings.t(
                          AppStringKeys.groupAdministrationValue1ReadyToLaunch,
                          {
                            'value1':
                                status?.objects('prepaid_giveaways')?.length ??
                                0,
                          },
                        ),
                      ),
                    ],
                  ),
                SettingsNote(
                  text: AppStrings.t(
                    AppStringKeys
                        .groupAdministrationPurchasesAreCompletedByThePlatformPaymentFlow,
                  ),
                ),
              ],
            ),
    );
  }
}

class _AdminPage extends StatelessWidget {
  const _AdminPage({required this.title, required this.child, this.trailing});

  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: context.colors.groupedBackground,
    body: Column(
      children: [
        NavHeader(
          title: title,
          onBack: () => Navigator.of(context).pop(),
          trailing: trailing,
        ),
        Expanded(child: child),
      ],
    ),
  );
}

class _AdminSection extends StatelessWidget {
  const _AdminSection({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) =>
      SettingsSection(title: title, rows: children);
}

/// Sliver twin of [_AdminSection] for the two pages whose row count is
/// network-sized. Same card, but only the visible rows are inflated.
class _AdminSectionSliver extends StatelessWidget {
  const _AdminSectionSliver({
    required this.title,
    required this.itemCount,
    required this.itemBuilder,
  });

  final String title;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;

  @override
  Widget build(BuildContext context) {
    const radius = Radius.circular(AppRadius.card);
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(child: SettingsSectionHeader.text(title)),
        SliverList.builder(
          itemCount: itemCount,
          itemBuilder: (context, index) {
            final body = ColoredBox(
              color: context.colors.card,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (index > 0) const SettingsDivider.text(),
                  itemBuilder(context, index),
                ],
              ),
            );
            final first = index == 0;
            final last = index == itemCount - 1;
            if (!first && !last) return body;
            return ClipRRect(
              borderRadius: BorderRadius.vertical(
                top: first ? radius : Radius.zero,
                bottom: last ? radius : Radius.zero,
              ),
              child: body,
            );
          },
        ),
      ],
    );
  }
}

class _AdminNavRow extends StatelessWidget {
  const _AdminNavRow({
    required this.title,
    this.value,
    this.onTap,
    this.leading,
    this.trailing,
  });

  final String title;
  final String? value;
  final VoidCallback? onTap;
  final Widget? leading;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => SettingsRow(
    title: title,
    // A person or a link reads as name over detail; a setting shows its
    // value on the right like every other setting.
    subtitle: leading != null || trailing != null ? value : null,
    value: leading != null || trailing != null ? '' : value ?? '',
    leading: leading,
    trailing: trailing,
    onTap: onTap,
    showChevron: trailing == null && onTap != null,
  );
}

class _AdminSwitchRow extends StatelessWidget {
  const _AdminSwitchRow({
    required this.title,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final bool value;

  /// Passing null disables the row: the value shown is not known yet, so
  /// flipping it could overwrite real configuration.
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => SettingsSwitchRow(
    title: title,
    value: value,
    enabled: onChanged != null,
    onChanged: (next) => onChanged?.call(next),
  );
}

class _AdminDiscreteSlider extends StatelessWidget {
  const _AdminDiscreteSlider({
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  void _update(double dx, double width) {
    final fraction = (dx / width).clamp(0.0, 1.0);
    onChanged((min + (max - min) * fraction).roundToDouble());
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, constraints) {
      final fraction = ((value - min) / (max - min)).clamp(0.0, 1.0);
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (details) =>
            _update(details.localPosition.dx, constraints.maxWidth),
        onHorizontalDragUpdate: (details) =>
            _update(details.localPosition.dx, constraints.maxWidth),
        child: SizedBox(
          height: 40,
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              Container(
                height: 4,
                decoration: BoxDecoration(
                  color: context.colors.textTertiary.withValues(alpha: 0.32),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              FractionallySizedBox(
                widthFactor: fraction,
                child: Container(
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppTheme.brand,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Positioned(
                left: (constraints.maxWidth - 22) * fraction,
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: AppTheme.brand,
                    shape: BoxShape.circle,
                    boxShadow: const [
                      BoxShadow(color: Color(0x33000000), blurRadius: 4),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _AdminChoiceRow extends StatelessWidget {
  const _AdminChoiceRow({
    required this.title,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) =>
      SettingsChoiceRow(title: title, selected: selected, onTap: onTap);
}

class _AdminSaveButton extends StatelessWidget {
  const _AdminSaveButton({required this.onTap, required this.saving});

  final VoidCallback onTap;
  final bool saving;

  @override
  Widget build(BuildContext context) => saving
      ? const AppActivityIndicator(size: 19)
      : SettingsHeaderAction(
          label: AppStringKeys.accentColorPickerSave,
          onTap: onTap,
        );
}

class _AdminEmptyRow extends StatelessWidget {
  const _AdminEmptyRow(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(18),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: SettingsMetrics.title(context.colors.textSecondary),
    ),
  );
}

/// A failed list query is not an empty list: show the failure with a retry
/// instead of the "no results" empty state, which would read as a real empty
/// group and offer no way back. Mirrors the member list's load-error card.
class _AdminLoadError extends StatelessWidget {
  const _AdminLoadError({required this.onRetry, this.message});

  final VoidCallback onRetry;

  /// What could not be loaded and why, when the page knows.
  final String? message;

  @override
  Widget build(BuildContext context) => AppEmptyState.failed(
    title: message ?? AppStringKeys.errorGeneric,
    actionKey: const ValueKey('admin-load-retry'),
    onRetry: onRetry,
  );
}

class _AdminActionButton extends StatelessWidget {
  const _AdminActionButton({
    required this.label,
    required this.onTap,
    this.destructive = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) => SettingsButton(
    label: label,
    kind: destructive
        ? SettingsButtonKind.destructive
        : SettingsButtonKind.secondary,
    onTap: onTap,
  );
}

class _ForumTopicEditDialog extends StatefulWidget {
  const _ForumTopicEditDialog({
    required this.title,
    required this.initialName,
    required this.initialColor,
    required this.initialCustomEmojiId,
    required this.canChangeColor,
    required this.colors,
  });

  final String title;
  final String initialName;
  final int initialColor;
  final int initialCustomEmojiId;
  final bool canChangeColor;
  final List<int> colors;

  @override
  State<_ForumTopicEditDialog> createState() => _ForumTopicEditDialogState();
}

class _ForumTopicEditDialogState extends State<_ForumTopicEditDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialName,
  );
  late int _color = widget.initialColor;
  late int _customEmojiId = widget.initialCustomEmojiId;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppDialogSurface(
    title: widget.title,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppDialogField(
          child: TextField(
            controller: _controller,
            autofocus: true,
            maxLength: 128,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: AppStrings.t(AppStringKeys.chatInputBarTopicName),
              border: InputBorder.none,
            ),
          ),
        ),
        const SizedBox(height: 14),
        if (widget.canChangeColor) ...[
          Text(AppStrings.t(AppStringKeys.groupAdministrationIconColor)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            children: [
              for (final candidate in widget.colors)
                LabeledTap(
                  label:
                      '${AppStrings.t(AppStringKeys.groupAdministrationIconColor)} ${widget.colors.indexOf(candidate) + 1}',
                  explainOnHover: false,
                  borderRadius: BorderRadius.circular(15),
                  onTap: () => setState(() => _color = candidate),
                  child: Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Color(0xFF000000 | candidate),
                      border: _color == candidate
                          ? Border.all(color: AppTheme.brand, width: 3)
                          : null,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),
        ],
        AppInteractiveSurface(
          onTap: () async {
            final id = await Navigator.of(context).push<int>(
              MaterialPageRoute(
                builder: (_) => ProfileIconPickerView(
                  selectedId: _customEmojiId,
                  title: AppStrings.t(
                    AppStringKeys.groupAdministrationTopicIcon,
                  ),
                  source: ProfileIconSource.status,
                ),
              ),
            );
            if (mounted && id != null) {
              setState(() => _customEmojiId = id);
            }
          },
          child: Row(
            children: [
              Expanded(
                child: Text(
                  AppStrings.t(
                    AppStringKeys.groupAdministrationCustomEmojiIcon,
                  ),
                ),
              ),
              if (_customEmojiId == 0)
                Text(AppStrings.t(AppStringKeys.groupAppearanceNone))
              else
                CustomEmojiView(id: _customEmojiId, size: 28),
              const SizedBox(width: 8),
              const AppIcon(HeroAppIcons.chevronRight, size: 15),
            ],
          ),
        ),
      ],
    ),
    actions: [
      AppDialogAction(
        label: AppStrings.t(AppStringKeys.confirmCancel),
        onTap: () => Navigator.of(context).pop(),
      ),
      AppDialogAction(
        label: AppStrings.t(AppStringKeys.accentColorPickerSave),
        primary: true,
        enabled: _controller.text.trim().isNotEmpty,
        onTap: () => Navigator.of(context).pop(
          _ForumTopicDraft(
            name: _controller.text.trim(),
            color: _color,
            customEmojiId: _customEmojiId,
          ),
        ),
      ),
    ],
  );
}

String _dateLabel(int unix) {
  if (unix <= 0) return '';
  final date = DateTime.fromMillisecondsSinceEpoch(unix * 1000).toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${date.year}-${two(date.month)}-${two(date.day)}';
}

String _userName(Map<String, dynamic> user, int id) {
  final name = '${user.str('first_name') ?? ''} ${user.str('last_name') ?? ''}'
      .trim();
  return name.isEmpty
      ? AppStrings.t(AppStringKeys.groupAdministrationUserValue1, {
          'value1': id,
        })
      : name;
}
