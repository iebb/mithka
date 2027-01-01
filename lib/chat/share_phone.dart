//
//  share_phone.dart
//
//  A bot's "Share my phone number" key: asks, then sends the contact card of
//  the account itself.
//

import 'package:flutter/widgets.dart';

import '../components/app_confirm_dialog.dart';
import '../components/error_toast.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_models.dart';
import 'chat_view_model.dart';

/// True when the number was sent.
Future<bool> sharePhoneWithBot(BuildContext context, ChatViewModel vm) async {
  final accepted = await showAppConfirmDialog(
    context,
    title: AppStrings.t(
      AppStringKeys.telegramMiniAppValue1WantsYourPhoneNumber,
      {'value1': vm.peerTitle},
    ),
    confirmText: AppStrings.t(AppStringKeys.profileContactManagementSharePhone),
  );
  if (!accepted) return false;
  try {
    final me = await vm.ownUser();
    final sent = await vm.sendContact(
      MessageContactCard(
        phoneNumber: me.str('phone_number') ?? '',
        firstName: me.str('first_name') ?? '',
        lastName: me.str('last_name') ?? '',
        vcard: '',
        userId: me.int64('id') ?? 0,
      ),
    );
    return sent;
  } catch (error) {
    if (context.mounted) showErrorToast(context, error);
    return false;
  }
}
