//
//  privacy_security_view.dart
//
//  隐私与安全 — grouped nav rows whose trailing values are read live from TDLib
//  (privacy rules + password state) and which push the real detail screens.
//  Port of the Swift `PrivacySecurityView`.
//

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../../auth/telegram_passkey_service.dart';
import '../../call/remote_assist/remote_assist_actions.dart';
import '../../call/remote_assist/remote_assist_contacts.dart';
import '../../call/remote_assist/remote_assist_controller.dart';
import '../../chat/group_scheduled_deletion.dart';
import '../../components/app_icons.dart';
import '../../components/toast.dart';
import '../../components/ui_components.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';
import '../../theme/app_theme.dart';
import '../../theme/theme_controller.dart';
import '../scheduled_deletion_view.dart';
import 'account_security_views.dart';
import 'auto_delete_view.dart';
import 'passkeys_view.dart';
import 'privacy_detail_views.dart';
import 'privacy_rule_options.dart';
import 'remote_assist_contacts_view.dart';
import 'sensitive_content_controller.dart';

class PrivacySecurityView extends StatefulWidget {
  const PrivacySecurityView({super.key});

  @override
  State<PrivacySecurityView> createState() => _PrivacySecurityViewState();
}

class _PrivacySecurityViewState extends State<PrivacySecurityView> {
  final TdClient _client = TdClient.shared;
  final GroupScheduledDeletionController _scheduledDeletion =
      GroupScheduledDeletionController.shared;
  final Map<String, String> _ruleValue = {};
  final Map<String, int> _ruleRevision = {};
  StreamSubscription<Map<String, dynamic>>? _updates;
  StreamSubscription<int>? _activeSlotChanges;
  String _twoStep = '';
  String _loginEmail = '';
  String _autoDelete = '';
  String _awayFor = '';
  int _passwordRevision = 0;
  int _passkeyRevision = 0;
  int? _passkeyCount;

  static const _privacyRules = <_PrivacyRuleEntry>[
    _PrivacyRuleEntry(
      icon: HeroAppIcons.mobileScreenButton,
      title: AppStringKeys.privacyPhoneNumber,
      setting: 'userPrivacySettingShowPhoneNumber',
    ),
    _PrivacyRuleEntry(
      icon: HeroAppIcons.clock,
      title: AppStringKeys.privacyLastSeen,
      setting: 'userPrivacySettingShowStatus',
    ),
    _PrivacyRuleEntry(
      icon: HeroAppIcons.circleUser,
      title: AppStringKeys.privacyProfilePhoto,
      setting: 'userPrivacySettingShowProfilePhoto',
    ),
    _PrivacyRuleEntry(
      icon: HeroAppIcons.circleInfo,
      title: AppStringKeys.privacyBio,
      setting: 'userPrivacySettingShowBio',
    ),
    _PrivacyRuleEntry(
      icon: HeroAppIcons.idBadge,
      title: AppStringKeys.privacyBirthDate,
      setting: 'userPrivacySettingShowBirthdate',
    ),
    _PrivacyRuleEntry(
      icon: HeroAppIcons.quoteLeft,
      title: AppStringKeys.privacyForwardedMessages,
      setting: 'userPrivacySettingShowLinkInForwardedMessages',
    ),
    _PrivacyRuleEntry(
      icon: HeroAppIcons.phone,
      title: AppStringKeys.privacyCalls,
      setting: 'userPrivacySettingAllowCalls',
    ),
    _PrivacyRuleEntry(
      icon: HeroAppIcons.microphone,
      title: AppStringKeys.privacyVoiceMessages,
      setting: 'userPrivacySettingAllowPrivateVoiceAndVideoNoteMessages',
    ),
    _PrivacyRuleEntry(
      icon: HeroAppIcons.music,
      title: AppStringKeys.privacyProfileAudio,
      setting: 'userPrivacySettingShowProfileAudio',
    ),
    _PrivacyRuleEntry(
      icon: HeroAppIcons.comments,
      title: AppStringKeys.privacyGroupsAndChannels,
      setting: 'userPrivacySettingAllowChatInvites',
    ),
  ];

  @override
  void initState() {
    super.initState();
    _updates = _client.subscribe().listen(_handleUpdate);
    _activeSlotChanges = _client.subscribeActiveSlotChanges().listen(
      _handleActiveSlotChanged,
    );
    _scheduledDeletion.addListener(_handleScheduledDeletionChanged);
    unawaited(_load());
  }

  @override
  void dispose() {
    _scheduledDeletion.removeListener(_handleScheduledDeletionChanged);
    unawaited(_updates?.cancel());
    unawaited(_activeSlotChanges?.cancel());
    super.dispose();
  }

  void _handleScheduledDeletionChanged() {
    if (mounted) setState(() {});
  }

  void _handleUpdate(Map<String, dynamic> update) {
    final parsed = privacyRulesUpdateFromTdObject(update);
    if (parsed == null || !mounted) return;
    if (!_privacyRules.any((entry) => parsed.matchesSetting(entry.setting))) {
      return;
    }
    _bumpRuleRevision(parsed.setting);
    setState(
      () => _ruleValue[parsed.setting] = parsed.selection.visibility.labelKey,
    );
  }

  void _handleActiveSlotChanged(int _) {
    if (!mounted) return;
    for (final entry in _privacyRules) {
      _bumpRuleRevision(entry.setting);
    }
    _passwordRevision += 1;
    _passkeyRevision += 1;
    setState(() {
      _ruleValue.clear();
      _twoStep = '';
      _loginEmail = '';
      _autoDelete = '';
      _awayFor = '';
      _passkeyCount = null;
    });
    unawaited(_load());
  }

  int _bumpRuleRevision(String setting) =>
      _ruleRevision.update(setting, (value) => value + 1, ifAbsent: () => 1);

  bool _isCurrentRuleRevision(String setting, int revision, int clientId) =>
      mounted &&
      _client.activeClientId == clientId &&
      _ruleRevision[setting] == revision;

  bool _isCurrentPasswordRevision(int revision, int clientId) =>
      mounted &&
      _client.activeClientId == clientId &&
      _passwordRevision == revision;

  Future<void> _load() async {
    for (final entry in _privacyRules) {
      unawaited(_loadRule(entry.setting));
    }
    unawaited(_loadPasskeys());
    unawaited(_loadTimers());
    final clientId = _client.activeClientId;
    final revision = ++_passwordRevision;
    try {
      final state = await _client.queryTo({
        '@type': 'getPasswordState',
      }, clientId);
      if (_isCurrentPasswordRevision(revision, clientId)) {
        setState(() {
          _twoStep = (state.boolean('has_password') ?? false)
              ? AppStringKeys.privacyEnabled
              : AppStringKeys.privacyDisabled;
          _loginEmail = state.str('login_email_address_pattern') ?? '';
        });
      }
    } catch (_) {}
  }

  /// Each row stays without a value when its question fails.
  Future<void> _loadTimers() async {
    final clientId = _client.activeClientId;
    Future<void> ask(
      String request,
      void Function(Map<String, dynamic> answer) show,
    ) async {
      try {
        final answer = await _client.queryTo({'@type': request}, clientId);
        if (mounted && _client.activeClientId == clientId) {
          setState(() => show(answer));
        }
      } catch (_) {}
    }

    await Future.wait([
      ask(
        'getDefaultMessageAutoDeleteTime',
        (answer) => _autoDelete = answer.type == 'messageAutoDeleteTime'
            ? autoDeleteLabel(autoDeleteSecondsFrom(answer))
            : '',
      ),
      ask('getAccountTtl', (answer) {
        final days = answer.integer('days');
        _awayFor = days == null ? '' : accountInactivityLabel(days);
      }),
    ]);
  }

  Future<void> _loadPasskeys() async {
    if (!Platform.isAndroid) return;
    final clientId = _client.activeClientId;
    final revision = ++_passkeyRevision;
    try {
      final service = TelegramPasskeyService.shared;
      if (!await service.canUse(clientId: clientId)) return;
      final passkeys = await service.list(clientId: clientId);
      if (mounted &&
          _client.activeClientId == clientId &&
          _passkeyRevision == revision) {
        setState(() => _passkeyCount = passkeys.length);
      }
    } catch (_) {
      // Older TDLib builds and unsupported providers simply omit the row.
    }
  }

  Future<void> _loadRule(String setting) async {
    final clientId = _client.activeClientId;
    final revision = _bumpRuleRevision(setting);
    try {
      final res = await _client.queryTo({
        '@type': 'getUserPrivacySettingRules',
        'setting': {'@type': setting},
      }, clientId);
      if (res.type != 'userPrivacySettingRules') return;
      final values = res['rules'];
      if (values is! List) return;
      final rules = <Map<String, dynamic>>[];
      for (final value in values) {
        if (value is! Map<String, dynamic> || value.type == null) return;
        rules.add(value);
      }
      final value = privacyVisibilityFromRules(rules).labelKey;
      if (_isCurrentRuleRevision(setting, revision, clientId)) {
        setState(() => _ruleValue[setting] = value);
      }
    } catch (_) {}
  }

  Future<void> _open(Widget screen) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));

  Future<void> _openRemoteAssist() async {
    final assist = context.read<RemoteAssistController?>();
    final RemoteAssistContacts contacts;
    if (assist == null) {
      contacts = const BridgedRemoteAssistContacts();
    } else {
      final me = await _client.query({'@type': 'getMe'});
      final userId = me.int64('id');
      if (userId == null || !mounted) return;
      contacts = LocalRemoteAssistContacts(assist.trust, userId);
    }
    await _open(RemoteAssistContactsView(contacts: contacts));
  }

  /// Trailing label of the scheduled-deletion row: the chosen delay while the
  /// feature is on, blank while it is off.
  String get _scheduledDeletionValue {
    if (!_scheduledDeletion.enabled) {
      return AppStrings.t(AppStringKeys.chatInfoAutoDeleteOff);
    }
    return AppStrings.t(
      GroupScheduledDeletionController.durationLabelKey(
        _scheduledDeletion.durationSeconds,
      ),
    );
  }

  Future<void> _setSensitiveContentEnabled(bool value) async {
    try {
      await SensitiveContentController.shared.setEnabled(value);
    } catch (error) {
      if (!mounted) return;
      showToast(
        context,
        AppStrings.t(AppStringKeys.sensitiveContentUnblockFailed, {
          'value1': error,
        }),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final sensitiveContent = context.watch<SensitiveContentController>();
    final theme = context.watch<ThemeController>();
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.privacySecurityTitle),
      onBack: () => Navigator.of(context).pop(),
      child: SettingsListView(
        children: [
          _group(AppStrings.t(AppStringKeys.privacySectionTitle), [
            for (final entry in _privacyRules)
              _Row(
                entry.icon,
                AppStrings.t(entry.title),
                _ruleValue[entry.setting] ?? '',
                () {
                  unawaited(
                    _open(
                      PrivacyRuleView(
                        title: entry.title,
                        setting: entry.setting,
                      ),
                    ).then((_) => _loadRule(entry.setting)),
                  );
                },
              ),
          ]),
          _group(AppStrings.t(AppStringKeys.privacySecuritySectionTitle), [
            _Row(
              HeroAppIcons.lock,
              AppStrings.t(AppStringKeys.privacyTwoStepVerification),
              _twoStep,
              () => _open(const TwoStepPasswordView()).then((_) => _load()),
            ),
            if (_loginEmail.isNotEmpty)
              _Row(
                HeroAppIcons.at,
                AppStrings.t(AppStringKeys.loginEmailTitle),
                _loginEmail,
                () => _open(
                  LoginEmailView(currentPattern: _loginEmail),
                ).then((_) => _load()),
              ),
            _Row(
              HeroAppIcons.phone,
              AppStrings.t(AppStringKeys.accountSecurityChangePhoneNumber),
              '',
              () => _open(const ChangePhoneNumberView()),
            ),
            _Row(
              HeroAppIcons.computer,
              AppStrings.t(AppStringKeys.privacyLoggedInDevices),
              '',
              () => _open(const ActiveSessionsView()),
            ),
            if (remoteAssistAvailableIn(context))
              _Row(
                HeroAppIcons.cursor,
                AppStrings.t(AppStringKeys.remoteAssistTitle),
                '',
                () => unawaited(_openRemoteAssist()),
              ),
            if (_passkeyCount != null)
              _Row(
                HeroAppIcons.key,
                AppStrings.t(AppStringKeys.passkeysTitle),
                '$_passkeyCount',
                () => _open(const PasskeysView()).then((_) => _loadPasskeys()),
              ),
            if (sensitiveContent.shouldShowToggle)
              _SwitchRow(
                HeroAppIcons.eye,
                AppStrings.t(AppStringKeys.privacySensitiveContent),
                sensitiveContent.enabled,
                (value) => unawaited(_setSensitiveContentEnabled(value)),
              ),
            _SwitchRow(
              HeroAppIcons.eye,
              AppStrings.t(AppStringKeys.privacyAutoRevealRestrictedMedia),
              theme.autoRevealRestrictedMedia,
              (value) => theme.autoRevealRestrictedMedia = value,
              subtitle: AppStringKeys.privacyAutoRevealRestrictedMediaHint,
            ),
            _Row(
              HeroAppIcons.stopwatch,
              AppStringKeys.chatInfoAutoDeleteMessages,
              _autoDelete,
              () => _open(const AutoDeleteView()).then((_) => _loadTimers()),
            ),
            _Row(
              HeroAppIcons.clock,
              AppStrings.t(AppStringKeys.scheduledDeleteTitle),
              _scheduledDeletionValue,
              () => _open(const ScheduledDeletionSettingsView()),
            ),
          ]),
          _group(AppStrings.t(AppStringKeys.privacyDangerZone), [
            _Row(
              HeroAppIcons.stopwatch,
              AppStrings.t(AppStringKeys.accountSecurityDeleteAccountIfAwayFor),
              _awayFor,
              () => _open(
                const AccountInactivityView(),
              ).then((_) => _loadTimers()),
            ),
            _Row(
              HeroAppIcons.trash,
              AppStrings.t(AppStringKeys.privacyDeleteTelegramAccount),
              '',
              () => _open(const DeleteTelegramAccountView()),
            ),
          ], destructive: true),
        ],
      ),
    );
  }

  Widget _group(
    String title,
    List<_SettingsEntry> rows, {
    bool destructive = false,
  }) {
    return SettingsSection(
      key: destructive ? const ValueKey('privacy-danger-zone') : null,
      title: title,
      headerColor: destructive ? AppTheme.tagRed : null,
      rows: [
        for (final row in rows) _settingsRow(row, destructive: destructive),
      ],
    );
  }

  Widget _settingsRow(_SettingsEntry row, {required bool destructive}) {
    final foreground = destructive ? AppTheme.tagRed : AppTheme.brand;
    final leading = SettingsLeadingIcon(icon: row.icon, color: foreground);
    if (row is _SwitchRow) {
      return SettingsSwitchRow(
        title: row.title,
        value: row.value,
        leading: leading,
        subtitle: row.subtitle,
        titleColor: destructive ? AppTheme.tagRed : null,
        onChanged: row.onChanged,
      );
    }
    final navigationRow = row as _Row;
    return SettingsRow(
      title: navigationRow.title,
      value: navigationRow.value,
      leading: leading,
      onTap: navigationRow.onTap,
      showChevron: navigationRow.onTap != null,
      titleColor: destructive ? AppTheme.tagRed : null,
    );
  }
}

class _PrivacyRuleEntry {
  const _PrivacyRuleEntry({
    required this.icon,
    required this.title,
    required this.setting,
  });

  final AppIconData icon;
  final String title;
  final String setting;
}

abstract class _SettingsEntry {
  _SettingsEntry(this.icon, this.title);

  final AppIconData icon;
  final String title;

  VoidCallback? get onTap;
}

class _Row extends _SettingsEntry {
  _Row(super.icon, super.title, this.value, this.onTap);

  final String value;

  @override
  final VoidCallback? onTap;
}

class _SwitchRow extends _SettingsEntry {
  _SwitchRow(
    super.icon,
    super.title,
    this.value,
    this.onChanged, {
    this.subtitle,
  });

  final bool value;
  final ValueChanged<bool> onChanged;

  /// Localization key for the explanatory line under the title.
  final String? subtitle;

  @override
  VoidCallback get onTap =>
      () => onChanged(!value);
}
