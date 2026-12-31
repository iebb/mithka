import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';

import '../../auth/account_backup_service.dart';
import '../../components/app_confirm_dialog.dart';
import '../../components/app_icons.dart';
import '../../components/app_interactive_surface.dart';
import '../../components/desktop_affordances.dart';
import '../../components/error_toast.dart';
import '../../components/keyboard_inset_padding.dart';
import '../../components/labeled_tap.dart';
import '../../components/toast.dart';
import '../../components/ui_components.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/byte_text.dart';
import '../../platform/ohos_support.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_theme.dart';
import 'account_backup_gateway.dart';

class AccountBackupView extends StatefulWidget {
  const AccountBackupView({
    super.key,
    this.showCreateAction = true,
    this.closeAfterRestore = false,
    this.returnToPhoneOnBack = false,
    this.excludeLoggedInBackups = false,
    this.gateway = const LocalAccountBackupGateway(),
  });

  final bool showCreateAction;
  final bool closeAfterRestore;
  final bool returnToPhoneOnBack;
  final bool excludeLoggedInBackups;

  /// Who does the account work; a settings window cannot do it itself.
  final AccountBackupGateway gateway;

  @override
  State<AccountBackupView> createState() => _AccountBackupViewState();
}

class _AccountBackupViewState extends State<AccountBackupView> {
  AccountBackupGateway get _gateway => widget.gateway;
  final _dateFormat = DateFormat.yMMMd().add_jm();
  var _loading = true;
  var _working = false;
  var _consented = false;
  var _supported = false;
  var _localSupported = false;
  var _transferSupported = false;
  List<AccountSessionBackup> _backups = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final status = await _gateway.status(
        withConsent: widget.showCreateAction,
        excludeLoggedIn: widget.excludeLoggedInBackups,
      );
      if (mounted) {
        setState(() {
          _consented = status.consented;
          _supported = status.synced;
          _localSupported = status.local;
          _transferSupported = status.transfer;
          _backups = status.backups;
        });
      }
    } catch (error) {
      if (mounted) showErrorToast(context, error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _setEnabled(bool value) async {
    if (_working) return;
    setState(() {
      _consented = value;
      _working = true;
    });
    try {
      await _gateway.setConsent(value);
      await _load();
    } catch (error) {
      if (mounted) showErrorToast(context, error);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _backupActive(AccountSessionBackupStorage storage) async {
    if (_working) return;
    setState(() => _working = true);
    try {
      final sizeBytes = await _gateway.backUp(storage);
      await _load();
      if (mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.accountBackupSaved, {
            'value1': formatByteSize(sizeBytes),
          }),
        );
      }
    } catch (error) {
      if (mounted) showErrorToast(context, error);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<bool> _handleInvalidSavedSession(
    AccountSessionBackup backup,
    Object error,
  ) async {
    if (!isInvalidSessionError(error)) return false;
    if (!mounted) return true;
    final delete = await showAppConfirmDialog(
      context,
      title: AppStringKeys.accountBackupInvalidTitle,
      message: AppStrings.t(AppStringKeys.accountBackupInvalidMessage, {
        'value1': backup.displayName,
      }),
      confirmText: AppStringKeys.accountBackupDeleteInvalidSession,
      destructive: true,
    );
    if (!mounted) return true;
    if (delete) {
      await _gateway.delete(backup);
      await _load();
    }
    return true;
  }

  Future<void> _showInvalidImportedSessionAlert() async {
    final c = context.colors;
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: AppStringKeys.confirmOk.l10n(context),
      barrierColor: const Color(0x99000000),
      transitionDuration: const Duration(milliseconds: 160),
      pageBuilder: (dialogContext, _, _) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: c.card,
                borderRadius: BorderRadius.circular(AppRadius.card),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x44000000),
                    blurRadius: 24,
                    offset: Offset(0, 8),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 24, 22, 22),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          AppStringKeys.accountBackupInvalidTitle.l10n(
                            dialogContext,
                          ),
                          textAlign: TextAlign.center,
                          style: AppTextStyle.title(
                            c.textPrimary,
                            weight: AppTextWeight.semibold,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          AppStringKeys.accountBackupInvalidImportedMessage
                              .l10n(dialogContext),
                          textAlign: TextAlign.center,
                          style: AppTextStyle.body(
                            c.textSecondary,
                          ).copyWith(height: 1.35),
                        ),
                      ],
                    ),
                  ),
                  ColoredBox(
                    color: c.divider,
                    child: const SizedBox(height: 1),
                  ),
                  Semantics(
                    button: true,
                    child: AppInteractiveSurface(
                      onTap: () => Navigator.of(dialogContext).pop(),
                      child: SizedBox(
                        height: 50,
                        child: Center(
                          child: Text(
                            AppStringKeys.confirmOk.l10n(dialogContext),
                            style: AppTextStyle.bodyLarge(
                              c.linkBlue,
                              weight: AppTextWeight.medium,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      transitionBuilder: (context, animation, _, child) => AppMotion.fadeWith(
        context,
        animation,
        move: (child) => ScaleTransition(
          scale: Tween<double>(begin: 0.96, end: 1).animate(animation),
          child: child,
        ),
        child: child,
      ),
    );
  }

  Future<void> _copySession({required bool gramJs}) async {
    final ok = await showAppConfirmDialog(
      context,
      title: gramJs
          ? AppStringKeys.accountBackupCopyGramJsTitle
          : AppStringKeys.accountBackupCopyPyrogramTitle,
      message: gramJs
          ? AppStringKeys.accountBackupCopyGramJsMessage
          : AppStringKeys.accountBackupCopyPyrogramMessage,
      confirmText: gramJs
          ? AppStringKeys.accountBackupCopyGramJsSession
          : AppStringKeys.accountBackupCopyPyrogramSession,
    );
    if (!ok || !mounted || _working) return;
    setState(() => _working = true);
    try {
      await _gateway.copySession(gramJs: gramJs);
      if (mounted) {
        showToast(context, AppStrings.t(AppStringKeys.accountBackupCopied));
      }
    } catch (error) {
      if (mounted) showErrorToast(context, error);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _restore(AccountSessionBackup backup) async {
    final ok = await showAppConfirmDialog(
      context,
      title: AppStringKeys.accountBackupRestoreTitle,
      message: AppStringKeys.accountBackupRestoreMessage,
      confirmText: AppStringKeys.accountBackupRestore,
    );
    if (!ok || !mounted || _working) return;
    setState(() => _working = true);
    try {
      final slot = await _gateway.restore(backup);
      await _finishRestore(slot, toastKey: AppStringKeys.accountBackupRestored);
    } catch (error) {
      final handled = await _handleInvalidSavedSession(backup, error);
      if (!mounted) return;
      if (!handled) {
        showErrorToast(context, error);
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _loadSession() async {
    if (_working) return;
    final sessionString = await showAppAdaptiveSheetDialog<String>(
      context: context,
      barrierLabel: AppStringKeys.countryPickerCancel.l10n(context),
      barrierColor: const Color(0x66000000),
      transitionDuration: const Duration(milliseconds: 190),
      centeredBackgroundColor: context.colors.groupedBackground,
      centeredConstraints: const BoxConstraints(maxWidth: 460),
      builder: (sheetContext) =>
          appModalUsesCenteredPresentation(MediaQuery.sizeOf(sheetContext))
          ? const _SessionImportSheet()
          : const Align(
              alignment: Alignment.bottomCenter,
              child: _SessionImportSheet(),
            ),
      mobileTransitionBuilder: (_, animation, _, child) => SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.08),
          end: Offset.zero,
        ).animate(animation),
        child: FadeTransition(opacity: animation, child: child),
      ),
    );
    if (sessionString == null || sessionString.trim().isEmpty || !mounted) {
      return;
    }

    setState(() => _working = true);
    try {
      final slot = await _gateway.loadSession(sessionString);
      await _finishRestore(slot, toastKey: AppStringKeys.accountBackupImported);
    } catch (error) {
      if (mounted && isInvalidSessionError(error)) {
        await _showInvalidImportedSessionAlert();
      } else if (mounted) {
        showErrorToast(context, error);
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  /// Null when the main window is already finishing the sign-in.
  Future<void> _finishRestore(int? slot, {required String toastKey}) async {
    if (slot == null || !mounted) return;
    await finishAccountRestore(context, slot, toastKey: toastKey);
    if (widget.closeAfterRestore && mounted) Navigator.of(context).pop();
  }

  Future<void> _delete(AccountSessionBackup backup) async {
    final ok = await showAppConfirmDialog(
      context,
      title: AppStringKeys.accountBackupDeleteTitle,
      message: backup.storage == AccountSessionBackupStorage.local
          ? AppStringKeys.accountBackupDeleteLocalMessage
          : AppStringKeys.accountBackupDeleteMessage,
      confirmText: AppStringKeys.chatDelete,
      destructive: true,
    );
    if (!ok || !mounted || _working) return;
    setState(() => _working = true);
    try {
      await _gateway.delete(backup);
      await _load();
    } catch (error) {
      if (mounted) showErrorToast(context, error);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  void _close() {
    Navigator.of(context).pop(widget.returnToPhoneOnBack ? true : null);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !widget.returnToPhoneOnBack,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && widget.returnToPhoneOnBack) {
          _close();
        }
      },
      child: SettingsPageScaffold(
        title: AppStrings.t(AppStringKeys.accountBackupTitle),
        onBack: _close,
        child: SettingsListView(
          children: [
            if (isOhosTarget) ...[
              if (_localSupported)
                SettingsCard.rows(
                  rows: [
                    if (widget.showCreateAction) _localBackupButton(),
                    _loadSessionButton(),
                  ],
                ),
            ] else if (widget.showCreateAction) ...[
              SettingsCard.rows(
                rows: [
                  // A Mac build that cannot reach iCloud leaves its rows out
                  // instead of showing two that never work.
                  if (_supported || !AccountBackupService.isMac) ...[
                    _enabledSwitch(),
                    _actionButton(),
                  ],
                  _localBackupButton(),
                ],
              ),
            ] else
              SettingsCard.rows(rows: [_loadSessionButton()]),
            _notice(),
            const SettingsSectionHeader(AppStringKeys.accountBackupSessions),
            if (_loading)
              const Padding(
                padding: EdgeInsets.only(top: 24),
                child: Center(child: AppActivityIndicator()),
              )
            else if (!_supported && !_localSupported)
              _empty(AppStringKeys.accountBackupUnavailable)
            else if (_backups.isEmpty)
              _empty(AppStringKeys.accountBackupEmpty)
            else
              _backupList(),
            // Raw session strings are developer tools and grant full access to
            // the account, so they sit apart from the everyday backup.
            if (!isOhosTarget && widget.showCreateAction) ...[
              const SettingsSectionHeader(AppStringKeys.advancedTitle),
              SettingsCard.rows(
                rows: [
                  _copyPyrogramButton(),
                  _copyGramJsButton(),
                  _loadSessionButton(),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _actionButton() {
    return SettingsRow(
      title: AppStrings.t(AppStringKeys.accountBackupNow),
      leading: const SettingsLeadingIcon(icon: HeroAppIcons.upload),
      enabled: !_working && _consented && _supported,
      showChevron: false,
      trailing: _working ? const AppActivityIndicator(size: 18) : null,
      onTap: () => _backupActive(AccountSessionBackupStorage.synced),
    );
  }

  Widget _localBackupButton() {
    return _tileButton(
      icon: AccountBackupService.isMac
          ? HeroAppIcons.computer
          : HeroAppIcons.mobileScreenButton,
      title: AppStringKeys.accountBackupSaveOnDevice,
      onTap: _working || !_localSupported
          ? null
          : () => _backupActive(AccountSessionBackupStorage.local),
    );
  }

  Widget _copyPyrogramButton() {
    return _tileButton(
      icon: HeroAppIcons.code,
      title: AppStringKeys.accountBackupCopyPyrogramSession,
      onTap: _working || !_transferSupported
          ? null
          : () => _copySession(gramJs: false),
    );
  }

  Widget _copyGramJsButton() {
    return _tileButton(
      icon: HeroAppIcons.commandLine,
      title: AppStringKeys.accountBackupCopyGramJsSession,
      onTap: _working || !_transferSupported
          ? null
          : () => _copySession(gramJs: true),
    );
  }

  Widget _loadSessionButton() {
    return _tileButton(
      icon: HeroAppIcons.upload,
      title: AppStringKeys.accountBackupLoadSession,
      onTap:
          _working || !(_transferSupported || (isOhosTarget && _localSupported))
          ? null
          : _loadSession,
    );
  }

  Widget _tileButton({
    required AppIconData icon,
    required String title,
    required VoidCallback? onTap,
  }) {
    final enabled = onTap != null;
    return SettingsRow(
      title: title,
      leading: SettingsLeadingIcon(icon: icon),
      enabled: enabled,
      // These act at once instead of opening a page.
      showChevron: false,
      trailing: _working ? const AppActivityIndicator(size: 18) : null,
      onTap: onTap,
    );
  }

  bool get _usesICloud => Platform.isIOS || AccountBackupService.isMac;

  Widget _enabledSwitch() {
    return SettingsSwitchRow(
      title: _usesICloud
          ? AppStringKeys.accountBackupLoginICloud
          : AppStringKeys.accountBackupLoginAndroid,
      value: _consented,
      enabled: _supported && !_working,
      onChanged: _setEnabled,
      leading: const SettingsLeadingIcon(icon: HeroAppIcons.key),
    );
  }

  Widget _notice() {
    return SettingsNote(
      text: AppStrings.t(
        isOhosTarget
            ? AppStringKeys.accountBackupNoticeDeviceOnly
            : AccountBackupService.isMac && !_supported
            ? AppStringKeys.accountBackupNoticeMac
            : _usesICloud
            ? AppStringKeys.accountBackupNoticeICloud
            : AppStringKeys.accountBackupNoticeWithLocal,
      ),
    );
  }

  Widget _empty(String message) {
    final c = context.colors;
    return SettingsPanel(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      child: Text(
        message.l10n(context),
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 14, color: c.textSecondary),
      ),
    );
  }

  Widget _backupList() {
    return SettingsCard.rows(
      rows: [
        for (final backup in _backups)
          _BackupRow(
            backup: backup,
            subtitle:
                '${_storageLabel(backup.storage)} · ${_dateFormat.format(backup.createdAt.toLocal())}',
            userIdLabel: backup.userId == null
                ? null
                : AppStrings.t(AppStringKeys.accountBackupUserId, {
                    'value1': backup.userId,
                  }),
            onRestore: () => _restore(backup),
            onDelete: () => _delete(backup),
          ),
      ],
    );
  }

  String _storageLabel(AccountSessionBackupStorage storage) {
    if (storage == AccountSessionBackupStorage.local) {
      return AppStrings.t(AppStringKeys.accountBackupStorageOnDevice);
    }
    return AppStrings.t(
      _usesICloud
          ? AppStringKeys.accountBackupStorageICloud
          : AppStringKeys.accountBackupStorageAndroid,
    );
  }
}

class _SessionImportSheet extends StatefulWidget {
  const _SessionImportSheet();

  @override
  State<_SessionImportSheet> createState() => _SessionImportSheetState();
}

class _SessionImportSheetState extends State<_SessionImportSheet> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (text == null || text.isEmpty || !mounted) return;
    setState(() => _controller.text = text);
  }

  void _submit() {
    final value = _controller.text.trim();
    if (value.isEmpty) return;
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final media = MediaQuery.of(context);
    return EscapeToDismiss(
      onDismiss: () => Navigator.of(context).pop(),
      child: KeyboardInsetPadding(
        backgroundColor: c.groupedBackground,
        child: DefaultTextStyle(
          style: SettingsMetrics.title(c.textPrimary),
          child: Container(
            decoration: BoxDecoration(
              color: c.groupedBackground,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(18),
              ),
            ),
            padding: EdgeInsets.fromLTRB(16, 14, 16, media.padding.bottom + 16),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          AppStrings.t(
                            AppStringKeys.accountBackupLoadSessionTitle,
                          ),
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                            color: c.textPrimary,
                          ),
                        ),
                      ),
                      LabeledTap(
                        label: AppStrings.t(AppStringKeys.musicPlayerClose),
                        onTap: () => Navigator.of(context).pop(),
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: AppIcon(
                            HeroAppIcons.circleXmark,
                            size: 24,
                            color: c.textTertiary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    AppStrings.t(AppStringKeys.accountBackupLoadSessionMessage),
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.35,
                      color: c.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    constraints: const BoxConstraints(
                      minHeight: 112,
                      maxHeight: 184,
                    ),
                    decoration: BoxDecoration(
                      color: c.card,
                      borderRadius: BorderRadius.circular(AppRadius.card),
                      border: Border.all(color: c.divider),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 11,
                    ),
                    child: Stack(
                      children: [
                        ValueListenableBuilder<TextEditingValue>(
                          valueListenable: _controller,
                          builder: (_, value, _) => value.text.isEmpty
                              ? IgnorePointer(
                                  child: Text(
                                    AppStrings.t(
                                      AppStringKeys
                                          .accountBackupLoadSessionPlaceholder,
                                    ),
                                    style: TextStyle(
                                      fontSize: 14,
                                      color: c.textTertiary,
                                    ),
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                        EditableText(
                          controller: _controller,
                          focusNode: _focusNode,
                          autofocus: true,
                          maxLines: null,
                          autocorrect: false,
                          enableSuggestions: false,
                          keyboardType: TextInputType.visiblePassword,
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => _submit(),
                          style: TextStyle(
                            fontSize: 14,
                            height: 1.3,
                            color: c.textPrimary,
                          ),
                          cursorColor: AppTheme.brand,
                          backgroundCursorColor: c.textTertiary,
                          selectionColor: AppTheme.brand.withValues(
                            alpha: 0.24,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: SettingsButton(
                          label: AppStringKeys.accountBackupLoadSessionPaste,
                          kind: SettingsButtonKind.secondary,
                          icon: HeroAppIcons.clipboard,
                          onTap: _paste,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ValueListenableBuilder<TextEditingValue>(
                          valueListenable: _controller,
                          builder: (_, value, _) => SettingsButton(
                            label:
                                AppStringKeys.accountBackupLoadSessionConfirm,
                            onTap: value.text.trim().isEmpty ? null : _submit,
                          ),
                        ),
                      ),
                    ],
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

class _BackupRow extends StatelessWidget {
  const _BackupRow({
    required this.backup,
    required this.subtitle,
    required this.userIdLabel,
    required this.onRestore,
    required this.onDelete,
  });

  final AccountSessionBackup backup;
  final String subtitle;
  final String? userIdLabel;
  final VoidCallback onRestore;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SizedBox(
      height: AppMetric.rowExtentFor(
        context,
        base: userIdLabel == null ? 68 : 86,
        lines: [14, 13, if (userIdLabel != null) 12],
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            AppIcon(HeroAppIcons.circleUser, size: 24, color: AppTheme.brand),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    backup.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: SettingsMetrics.title(c.textPrimary),
                  ),
                  const SizedBox(height: 3),
                  if (userIdLabel != null) ...[
                    Text(
                      userIdLabel!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: c.textTertiary),
                    ),
                    const SizedBox(height: 2),
                  ],
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: c.textSecondary),
                  ),
                ],
              ),
            ),
            _BackupIconButton(
              icon: HeroAppIcons.restore,
              label: AppStringKeys.accountBackupRestore,
              color: AppTheme.brand,
              onTap: onRestore,
            ),
            _BackupIconButton(
              icon: HeroAppIcons.trash,
              label: AppStringKeys.chatDelete,
              color: AppTheme.tagRed,
              onTap: onDelete,
            ),
          ],
        ),
      ),
    );
  }
}

class _BackupIconButton extends StatelessWidget {
  const _BackupIconButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  final AppIconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final name = label.l10n(context);
    return DesktopTooltip(
      message: name,
      child: AppInteractiveSurface(
        semanticLabel: name,
        isButton: true,
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.control),
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(child: AppIcon(icon, size: 22, color: color)),
        ),
      ),
    );
  }
}
