//
//  archive_settings_view.dart
//
//  The archive's own settings page — Telegram's `ArchiveSettingsActivity`:
//  the three switches that decide what the Archive keeps.
//
//  It follows the reference implementation's shape rather than a form that
//  waits on the network. Telegram caches the settings object per account,
//  draws the page from that cache, refreshes it in the background and writes
//  the whole object back once the user leaves. That page cannot fail: the
//  worst case is a switch set that is a moment out of date, not an error
//  screen over a page the user can already see.
//
//  The method names matter here: the settings moved to
//  `get/setArchiveChatListSettings` in TDLib 1.8; the older
//  `get/setGlobalPrivacySettings` no longer exists in the pinned build, and
//  calling it fails with "Unknown class" — which is exactly what a page that
//  waits on it would report forever.
//

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../components/app_icons.dart';
import '../components/app_interactive_surface.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';

/// The switches TDLib keeps in `archiveChatListSettings`.
///
/// The page writes the whole object on every change, so a toggle never resets
/// a sibling the page did not touch.
class ArchiveSettingsView extends StatefulWidget {
  const ArchiveSettingsView({
    super.key,
    this.showBackButton = true,
    this.showFolderChats = true,
    this.accountSlot,
  });

  final bool showBackButton;

  /// Telegram hides the folder switch when the account has no folders beyond
  /// All: there is nothing for it to keep archived.
  final bool showFolderChats;

  /// The account whose archive this page was opened from. Settings are
  /// per-account, so the read must not follow the app's active account when the
  /// user switched away with the archive still open.
  final int? accountSlot;

  @override
  State<ArchiveSettingsView> createState() => _ArchiveSettingsViewState();
}

class _ArchiveSettingsViewState extends State<ArchiveSettingsView> {
  static const _type = 'archiveChatListSettings';
  static const _unmutedKey = 'keep_unmuted_chats_archived';
  static const _foldersKey = 'keep_chats_from_folders_archived';
  static const _nonContactsKey =
      'archive_and_mute_new_chats_from_unknown_users';

  /// The last settings object this account left behind, so the page can draw
  /// real values on the first frame instead of a spinner.
  Map<String, dynamic>? _settings;

  /// The background refresh has failed since the page opened: what is on
  /// screen is the cached state, not the server's current one.
  bool _stale = false;

  /// A read has never answered for this account — the switches wait, dimmed,
  /// rather than showing "off" for a state nobody has seen.
  bool get _unread => _settings == null;

  @override
  void initState() {
    super.initState();
    _restoreCache();
    _refresh();
  }

  int get _slot => widget.accountSlot ?? TdClient.shared.activeSlot;

  String get _cacheKey => 'archive_chat_list_settings.$_slot';

  Future<Map<String, dynamic>> _query(Map<String, dynamic> request) {
    final slot = widget.accountSlot;
    return slot == null
        ? TdClient.shared.query(request)
        : TdClient.shared.queryForSlot(request, slot);
  }

  Future<void> _restoreCache() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final raw = preferences.getString(_cacheKey);
      if (raw == null || raw.isEmpty || !mounted) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      setState(() => _settings = Map<String, dynamic>.from(decoded));
    } catch (_) {
      // A cache that cannot be read is the same as no cache.
    }
  }

  Future<void> _refresh() async {
    try {
      final response = await _query({'@type': 'getArchiveChatListSettings'});
      if (!mounted) return;
      final settings = Map<String, dynamic>.from(response);
      setState(() {
        _settings = settings;
        _stale = false;
      });
      unawaited(_cache(settings));
    } catch (error) {
      debugPrint('ArchiveSettingsView: refresh failed: $error');
      if (!mounted) return;
      setState(() => _stale = true);
    }
  }

  Future<void> _cache(Map<String, dynamic> settings) async {
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(_cacheKey, jsonEncode(settings));
    } catch (_) {
      // The switch still answered the tap; only the next cold open pays.
    }
  }

  bool _flag(String key) => _settings?.boolean(key) ?? false;

  Future<void> _setFlag(String key, bool value) async {
    final current = _settings;
    if (current == null || current.boolean(key) == value) return;
    // The switch answers the tap immediately; a rejected write puts it back.
    final next = Map<String, dynamic>.from(current)
      ..['@type'] = _type
      ..[key] = value;
    setState(() => _settings = next);
    try {
      await _query({'@type': 'setArchiveChatListSettings', 'settings': next});
      unawaited(_cache(next));
    } catch (_) {
      if (!mounted) return;
      setState(() => _settings = current);
      showToast(context, AppStringKeys.archiveSettingsSaveFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SettingsPageScaffold(
      title: AppStringKeys.archiveSettingsTitle,
      showBackButton: widget.showBackButton,
      onBack: () => Navigator.of(context).pop(),
      child: SettingsListView(
        children: [
          _section(
            headerKey: AppStringKeys.archiveSettingsUnmutedChats,
            switchLabel: AppStringKeys.archiveSettingsUnmutedChatsAlways,
            infoKey: AppStringKeys.archiveSettingsUnmutedChatsInfo,
            key: _unmutedKey,
            icon: HeroAppIcons.bell,
            rowKey: 'archive-settings-unmuted',
          ),
          if (widget.showFolderChats)
            _section(
              headerKey: AppStringKeys.archiveSettingsFolderChats,
              switchLabel: AppStringKeys.archiveSettingsFolderChatsAlways,
              infoKey: AppStringKeys.archiveSettingsFolderChatsInfo,
              key: _foldersKey,
              icon: HeroAppIcons.folder,
              rowKey: 'archive-settings-folders',
            ),
          _section(
            headerKey: AppStringKeys.archiveSettingsUnknownChats,
            switchLabel: AppStringKeys.archiveSettingsUnknownChatsAlways,
            infoKey: AppStringKeys.archiveSettingsUnknownChatsInfo,
            key: _nonContactsKey,
            icon: HeroAppIcons.userPlus,
            rowKey: 'archive-settings-non-contacts',
          ),
          // Nothing failed loudly: a page that answered from its cache says so
          // in one quiet line, and offers the read again.
          if (_stale) _notice(),
        ],
      ),
    );
  }

  /// The refresh failed. With a cache the page keeps working and says it is
  /// showing the last known state; without one the switches have nothing to
  /// show and stay dimmed.
  Widget _notice() {
    final c = context.colors;
    final text = _unread
        ? AppStringKeys.archiveSettingsLoadFailed.l10n(context)
        : AppStringKeys.archiveSettingsStale.l10n(context);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xxl,
        vertical: AppSpacing.sm,
      ),
      child: Row(
        children: [
          AppIcon(
            HeroAppIcons.exclamationCircle,
            size: AppIconSize.sm,
            color: c.textTertiary,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(text, style: AppTextStyle.footnote(c.textTertiary)),
          ),
          AppInteractiveSurface(
            key: const ValueKey('archive-settings-retry'),
            semanticLabel: AppStringKeys.archiveSettingsRetry.l10n(context),
            onTap: _refresh,
            borderRadius: BorderRadius.circular(AppRadius.control),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.xs,
              ),
              child: Text(
                AppStringKeys.archiveSettingsRetry.l10n(context),
                style: AppTextStyle.footnote(
                  AppTheme.brand,
                  weight: AppTextWeight.medium,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _section({
    required String headerKey,
    required String switchLabel,
    required String infoKey,
    required String key,
    required AppIconData icon,
    required String rowKey,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSection(
          titleKey: headerKey,
          rows: [
            SettingsSwitchRow(
              key: ValueKey(rowKey),
              title: AppStrings.t(switchLabel),
              value: _flag(key),
              leading: SettingsLeadingIcon(icon: icon),
              enabled: !_unread,
              onChanged: (value) => _setFlag(key, value),
            ),
          ],
        ),
        SettingsNote(text: infoKey),
      ],
    );
  }
}
