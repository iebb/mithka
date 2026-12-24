//
//  log_out_confirmation.dart
//
//  The one confirmation every "Log out" entry point shows. Logging out revokes
//  the Telegram session and deletes the account's local data, so no screen may
//  do it on a single tap.
//

import 'package:flutter/widgets.dart';

import '../components/app_confirm_dialog.dart';
import '../l10n/app_localizations.dart';
import 'account_store.dart';

/// Asks before logging [account] out. Returns true only on an explicit yes.
Future<bool> confirmLogOut(BuildContext context, AccountSummary? account) {
  final name = account?.name.trim() ?? '';
  final phone = account?.phone.trim() ?? '';
  final label = switch ((name.isNotEmpty, phone.isNotEmpty)) {
    (true, true) => '$name ($phone)',
    (true, false) => name,
    _ => phone,
  };
  return showAppConfirmDialog(
    context,
    title: AppStringKeys.profileLogOutAccount,
    message: AppStrings.t(AppStringKeys.profileLogOutAccountConfirm, {
      'value1': label,
    }),
    confirmText: AppStringKeys.settingsLogOut,
    destructive: true,
  );
}

extension ActiveAccountSummary on AccountStore {
  AccountSummary? get activeSummary =>
      summaries.where((summary) => summary.slot == activeSlot).firstOrNull;
}
