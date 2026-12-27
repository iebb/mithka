//
//  remote_assist_contacts_view.dart
//
//  Who may control this computer without asking first.
//

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../call/remote_assist/remote_assist_contacts.dart';
import '../../call/remote_assist/remote_assist_protocol.dart';
import '../../components/app_confirm_dialog.dart';
import '../../components/app_dialog.dart';
import '../../components/app_icons.dart';
import '../../components/toast.dart';
import '../../components/ui_components.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';

class RemoteAssistContactsView extends StatefulWidget {
  const RemoteAssistContactsView({super.key, required this.contacts});
  final RemoteAssistContacts contacts;

  @override
  State<RemoteAssistContactsView> createState() =>
      _RemoteAssistContactsViewState();
}

class _RemoteAssistContactsViewState extends State<RemoteAssistContactsView> {
  List<RemoteAssistContact>? _contacts;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final contacts = await widget.contacts.list();
    if (!mounted) return;
    setState(() {
      _contacts = contacts;
      _loading = false;
    });
  }

  Future<void> _change(
    Future<bool> change, {
    String failure = AppStringKeys.remoteAssistUnavailable,
  }) async {
    final done = await change;
    if (!mounted) return;
    if (!done) showToast(context, failure);
    await _load();
  }

  Future<void> _setPassword(RemoteAssistContact contact) async {
    Future<String?> ask(String label) => showAppTextEntryDialog(
      context,
      title: contact.name,
      description: AppStrings.t(label),
      actionLabel: AppStrings.t(AppStringKeys.confirmOk),
      hint: AppStrings.t(AppStringKeys.remoteAssistPassword),
      maxLength: 128,
      obscureText: true,
      allowEmpty: false,
    );
    final password = await ask(AppStringKeys.remoteAssistChangePassword);
    if (password == null || !mounted) return;
    if (password.length < RemoteAssistSecret.minimumLength) {
      showToast(
        context,
        AppStrings.t(AppStringKeys.remoteAssistPasswordTooShort, {
          'value1': RemoteAssistSecret.minimumLength,
        }),
      );
      return;
    }
    final repeated = await ask(AppStringKeys.remoteAssistPasswordRepeat);
    if (repeated == null || !mounted) return;
    if (repeated != password) {
      showToast(context, AppStringKeys.remoteAssistPasswordMismatch);
      return;
    }
    await _change(
      widget.contacts.setPassword(contact.userId, password),
      failure: AppStringKeys.remoteAssistChangePasswordFailed,
    );
  }

  Future<void> _remove(RemoteAssistContact contact) async {
    final confirmed = await showAppConfirmDialog(
      context,
      title: AppStringKeys.remoteAssistRemoveContact,
      message: AppStrings.t(AppStringKeys.remoteAssistRemoveConfirm, {
        'value1': contact.name,
      }),
      confirmText: AppStringKeys.remoteAssistRemoveContact,
      destructive: true,
    );
    if (confirmed && mounted) {
      await _change(widget.contacts.remove(contact.userId));
    }
  }

  @override
  Widget build(BuildContext context) {
    final contacts = _contacts;
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.remoteAssistTitle),
      onBack: () => Navigator.of(context).pop(),
      child: _loading
          ? const Center(child: AppActivityIndicator())
          : SettingsListView(
              children: [
                if (contacts == null)
                  const SettingsNote(
                    text: AppStringKeys.remoteAssistUnavailable,
                  )
                else if (contacts.isEmpty)
                  const SettingsNote(
                    text: AppStringKeys.remoteAssistContactsEmpty,
                  )
                else ...[
                  for (final contact in contacts)
                    _contactSection(context, contact),
                  const SettingsNote(
                    text: AppStringKeys.remoteAssistAnswerWhenAwayNote,
                  ),
                  const SettingsNote(
                    text: AppStringKeys.remoteAssistContactsNote,
                  ),
                ],
              ],
            ),
    );
  }

  Widget _contactSection(BuildContext context, RemoteAssistContact contact) =>
      SettingsSection(
        key: ValueKey('remote-assist-contact-${contact.userId}'),
        title: contact.name,
        rows: [
          SettingsSwitchRow(
            title: AppStringKeys.remoteAssistAnswerWhenAway,
            value: contact.answersWhenAway,
            leading: const SettingsLeadingIcon(icon: HeroAppIcons.phone),
            onChanged: (value) => unawaited(
              _change(
                widget.contacts.setAnswersWhenAway(contact.userId, value),
              ),
            ),
          ),
          SettingsRow(
            title: AppStringKeys.remoteAssistChangePassword,
            value: contact.locked
                ? AppStrings.t(AppStringKeys.remoteAssistLocked)
                : '',
            leading: const SettingsLeadingIcon(icon: HeroAppIcons.key),
            onTap: () => unawaited(_setPassword(contact)),
          ),
          SettingsRow(
            title: AppStringKeys.remoteAssistRemoveContact,
            titleColor: AppTheme.tagRed,
            leading: SettingsLeadingIcon(
              icon: HeroAppIcons.trash,
              color: AppTheme.tagRed,
            ),
            showChevron: false,
            onTap: () => unawaited(_remove(contact)),
          ),
        ],
      );
}
