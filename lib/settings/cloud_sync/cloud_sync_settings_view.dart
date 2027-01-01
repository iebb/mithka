//
//  cloud_sync_settings_view.dart
//
//  Settings › cloud sync: upload the whitelisted user-facing settings to
//  Telegram's own Mini-App CloudStorage, restore them on this device, or
//  delete the cloud backup. The sync-content section carries the two
//  sensitive opt-in toggles (AI API key, user-added filter rules), both
//  default off, with the encoded-not-encrypted warning. Auto-sync follows
//  setting changes with a debounce; every action reports through the app's
//  toast and the card-style confirm dialog guards the destructive delete.
//

import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../components/app_confirm_dialog.dart';
import '../../components/app_icons.dart';
import '../../components/toast.dart';
import '../../components/ui_components.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../../theme/theme_controller.dart';
import 'cloud_storage_client.dart';
import 'settings_cloud_sync.dart';

class CloudSyncSettingsView extends StatefulWidget {
  const CloudSyncSettingsView({super.key, this.showBackButton = true});

  final bool showBackButton;

  @override
  State<CloudSyncSettingsView> createState() => _CloudSyncSettingsViewState();
}

class _CloudSyncSettingsViewState extends State<CloudSyncSettingsView> {
  final SettingsCloudSync _controller = SettingsCloudSync.shared;
  final DateFormat _dateFormat = DateFormat.yMMMd().add_jm();

  @override
  void initState() {
    super.initState();
    // The primary engine initializes the shared controller at startup; a
    // desktop child window reaches this page without that, so the page
    // ensures the preference store and a readable theme itself. Auto-sync
    // stays owned by the primary engine's attachment.
    final theme = context.read<ThemeController>();
    unawaited(_load(theme));
  }

  Future<void> _load(ThemeController theme) async {
    final prefs = await SharedPreferences.getInstance();
    _controller.initialize(prefs);
    _controller.ensureThemeAttached(theme);
    if (!mounted) return;
    try {
      await _controller.fetchCloudSyncedDate();
    } catch (error) {
      _reportFailure(error, AppStringKeys.cloudSyncFailed);
    }
  }

  /// Toasts the localized reason when the transport named one, and keeps the
  /// raw detail in the log instead of the UI.
  void _reportFailure(Object error, String fallbackKey) {
    debugPrint('[cloud_sync] operation failed: $error');
    if (!mounted) return;
    final key = error is CloudStorageException ? error.messageKey : fallbackKey;
    showToast(context, key);
  }

  /// Copies the concrete failure (headline plus TDLib/server detail) to the
  /// clipboard so a user without adb can paste the exact reason into a report.
  Future<void> _copyDiagnostic(CloudStorageException error) async {
    final headline = error.messageKey.l10n(context);
    final detail = error.detail;
    final diagnostic = detail != null && detail.isNotEmpty
        ? '$headline: $detail'
        : headline;
    await Clipboard.setData(ClipboardData(text: diagnostic));
    if (!mounted) return;
    showToast(context, AppStringKeys.cloudSyncErrorCopied);
  }

  Future<void> _sync() async {
    try {
      await _controller.syncToCloud();
      if (mounted) showToast(context, AppStringKeys.cloudSyncSuccess);
    } catch (error) {
      _reportFailure(error, AppStringKeys.cloudSyncFailed);
    }
  }

  Future<void> _restore() async {
    final confirmed = await showAppConfirmDialog(
      context,
      title: AppStringKeys.cloudSyncRestoreConfirmTitle,
      message: AppStringKeys.cloudSyncRestoreConfirmMessage,
      confirmText: AppStringKeys.cloudSyncRestore,
    );
    if (!confirmed || !mounted) return;
    try {
      await _controller.restoreFromCloud();
      // Every whitelisted preference applies live through ThemeController's
      // setters, so no restart prompt is needed.
      if (mounted) showToast(context, AppStringKeys.cloudSyncRestoreSuccess);
    } catch (error) {
      _reportFailure(error, AppStringKeys.cloudSyncRestoreFailed);
    }
  }

  Future<void> _delete() async {
    final confirmed = await showAppConfirmDialog(
      context,
      title: AppStringKeys.cloudSyncDeleteConfirmTitle,
      message: AppStringKeys.cloudSyncDeleteConfirmMessage,
      confirmText: AppStringKeys.cloudSyncDelete,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    try {
      await _controller.deleteCloudBackup();
      if (mounted) showToast(context, AppStringKeys.cloudSyncDeleteSuccess);
    } catch (error) {
      _reportFailure(error, AppStringKeys.cloudSyncDeleteFailed);
    }
  }

  String _formatDate(DateTime? date) => date == null
      ? AppStringKeys.cloudSyncNever.l10n(context)
      : _dateFormat.format(date);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final busy = _controller.busy;
        final operation = _controller.operation;
        final hasBackup = _controller.hasCloudBackup == true;
        return SettingsPageScaffold(
          title: AppStringKeys.cloudSyncTitle,
          showBackButton: widget.showBackButton,
          // The page itself is the cloud-sync entry's target, so it does not
          // carry an icon pointing at itself.
          showCloudSyncEntry: false,
          onBack: () => Navigator.of(context).pop(),
          child: SettingsListView(
            children: [
              SettingsSection(
                titleKey: AppStringKeys.cloudSyncSectionBackup,
                rows: [
                  if (_controller.lastError != null) ...[
                    SettingsRow(
                      key: const ValueKey('cloud-sync-last-error'),
                      title: (_controller.lastError as CloudStorageException)
                          .messageKey
                          .l10n(context),
                      subtitle: (_controller.lastError as CloudStorageException)
                          .detail,
                      leading: SettingsLeadingIcon(
                        icon: HeroAppIcons.triangleExclamation,
                        color: AppTheme.tagRed,
                      ),
                      showChevron: false,
                      trailing: AppIcon(
                        HeroAppIcons.clipboard,
                        color: AppTheme.tagRed,
                      ),
                      onTap: () => unawaited(
                        _copyDiagnostic(
                          _controller.lastError as CloudStorageException,
                        ),
                      ),
                    ),
                  ],
                  SettingsRow(
                    key: const ValueKey('cloud-sync-now'),
                    title: AppStringKeys.cloudSyncNow,
                    subtitle: AppStringKeys.cloudSyncNowHint,
                    leading: const SettingsLeadingIcon(
                      icon: HeroAppIcons.cloud,
                    ),
                    enabled: !busy,
                    showChevron: false,
                    trailing: operation == SettingsCloudSyncOperation.sync
                        ? const AppActivityIndicator(size: 18)
                        : null,
                    onTap: () => unawaited(_sync()),
                  ),
                  SettingsRow(
                    key: const ValueKey('cloud-sync-restore'),
                    title: AppStringKeys.cloudSyncRestore,
                    subtitle: AppStringKeys.cloudSyncRestoreHint,
                    leading: const SettingsLeadingIcon(
                      icon: HeroAppIcons.cloudArrowDown,
                    ),
                    enabled: !busy && hasBackup,
                    showChevron: false,
                    trailing: operation == SettingsCloudSyncOperation.restore
                        ? const AppActivityIndicator(size: 18)
                        : null,
                    onTap: () => unawaited(_restore()),
                  ),
                  SettingsRow(
                    key: const ValueKey('cloud-sync-delete'),
                    title: AppStringKeys.cloudSyncDelete,
                    titleColor: AppTheme.tagRed,
                    leading: SettingsLeadingIcon(
                      icon: HeroAppIcons.trash,
                      color: AppTheme.tagRed,
                    ),
                    enabled: !busy && hasBackup,
                    showChevron: false,
                    trailing: operation == SettingsCloudSyncOperation.delete
                        ? const AppActivityIndicator(size: 18)
                        : null,
                    onTap: () => unawaited(_delete()),
                  ),
                ],
              ),
              SettingsSection(
                titleKey: AppStringKeys.cloudSyncSectionContent,
                rows: [
                  SettingsSwitchRow(
                    key: const ValueKey('cloud-sync-include-ai-key'),
                    title: AppStringKeys.cloudSyncIncludeAiApiKey,
                    subtitle: AppStringKeys.cloudSyncIncludeAiApiKeyHint,
                    value: _controller.includeAiApiKey,
                    leading: const SettingsLeadingIcon(icon: HeroAppIcons.key),
                    onChanged: (value) =>
                        unawaited(_controller.setIncludeAiApiKey(value)),
                  ),
                  SettingsSwitchRow(
                    key: const ValueKey('cloud-sync-include-filter-rules'),
                    title: AppStringKeys.cloudSyncIncludeFilterRules,
                    subtitle: AppStringKeys.cloudSyncIncludeFilterRulesHint,
                    value: _controller.includeFilterRules,
                    leading: const SettingsLeadingIcon(
                      icon: HeroAppIcons.filter,
                    ),
                    onChanged: (value) =>
                        unawaited(_controller.setIncludeFilterRules(value)),
                  ),
                ],
              ),
              SettingsSection(
                titleKey: AppStringKeys.cloudSyncSectionAuto,
                rows: [
                  SettingsSwitchRow(
                    key: const ValueKey('cloud-sync-auto'),
                    title: AppStringKeys.cloudSyncAuto,
                    subtitle: AppStringKeys.cloudSyncAutoHint,
                    value: _controller.autoSync,
                    leading: const SettingsLeadingIcon(
                      icon: HeroAppIcons.arrowsRotate,
                    ),
                    onChanged: (value) =>
                        unawaited(_controller.setAutoSync(value)),
                  ),
                ],
              ),
              SettingsSection(
                titleKey: AppStringKeys.cloudSyncSectionDates,
                rows: [
                  SettingsRow(
                    key: const ValueKey('cloud-sync-local-date'),
                    title: AppStringKeys.cloudSyncLocalDate,
                    value: _formatDate(_controller.localSyncedDate),
                    leading: const SettingsLeadingIcon(
                      icon: HeroAppIcons.clock,
                    ),
                    showChevron: false,
                  ),
                  SettingsRow(
                    key: const ValueKey('cloud-sync-cloud-date'),
                    title: AppStringKeys.cloudSyncCloudDate,
                    value: _formatDate(_controller.cloudSyncedDate),
                    leading: const SettingsLeadingIcon(
                      icon: HeroAppIcons.cloud,
                    ),
                    showChevron: false,
                  ),
                ],
              ),
              const SettingsNote(text: AppStringKeys.cloudSyncSensitiveWarning),
              const SettingsNote(text: AppStringKeys.cloudSyncAbout),
            ],
          ),
        );
      },
    );
  }
}
