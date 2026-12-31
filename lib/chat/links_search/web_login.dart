//
//  web_login.dart
//
//  "Log in with Telegram": a website or another app asks who the user is. The
//  request comes as a link, or by itself when a phone number was typed there.
//

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../auth/account_store.dart';
import '../../components/app_confirm_dialog.dart';
import '../../components/app_dialog.dart';
import '../../components/app_interactive_surface.dart';
import '../../components/error_toast.dart';
import '../../components/toast.dart';
import '../../components/ui_components.dart';
import '../../l10n/app_localizations.dart';
import '../../tdlib/json_helpers.dart';
import '../../theme/app_theme.dart';

typedef WebLoginQuery =
    Future<Map<String, dynamic>> Function(Map<String, dynamic> request);

/// Asks about the login behind [url] and answers it. [openUrl] gets the page
/// that finishes it, if there is one.
Future<void> confirmWebLogin(
  BuildContext context, {
  required String url,
  required int accountSlot,
  required WebLoginQuery query,
  required Future<void> Function(String url) openUrl,
}) async {
  Future<void> decline() => query({
    '@type': 'declineOauthRequest',
    'url': url,
  }).then<void>((_) {}, onError: (_) {});
  try {
    final info = await query({
      '@type': 'getOauthLinkInfo',
      'url': url,
      'in_app_origin': '',
    });
    if (!context.mounted) return;
    final codes = [
      for (final code in info['match_codes'] as List? ?? const [])
        if (code is String && code.isNotEmpty) code,
    ];
    final checksCodeFirst = info.boolean('match_code_first') ?? false;
    var code = '';
    if (checksCodeFirst) {
      final chosen = await askWebLoginCode(context, codes);
      if (chosen == null) return await decline();
      code = chosen;
      await query({
        '@type': 'checkOauthRequestMatchCode',
        'url': url,
        'match_code': code,
      });
      if (!context.mounted) return;
    }
    final answer = await showWebLoginDialog(
      context,
      info,
      accountName: _accountName(context, accountSlot),
    );
    if (answer == null || !context.mounted) return await decline();
    if (!checksCodeFirst && codes.isNotEmpty) {
      final chosen = await askWebLoginCode(context, codes);
      if (chosen == null) return await decline();
      code = chosen;
    }
    final result = await query({
      '@type': 'acceptOauthRequest',
      'url': url,
      'match_code': code,
      'allow_write_access': answer.mayWrite,
      'allow_phone_number_access': answer.maySeePhone,
      'ton_connect_connect_data': null,
    });
    final next = result.str('url')?.trim() ?? '';
    if (next.isNotEmpty) {
      await openUrl(next);
    } else if (context.mounted) {
      showToast(context, AppStringKeys.webLoginDone);
    }
  } catch (error) {
    if (context.mounted) showErrorToast(context, error);
  }
}

/// The name of the account that would log in, when there is a choice.
String? _accountName(BuildContext context, int slot) {
  final accounts = context.read<AccountStore?>()?.summaries ?? const [];
  if (accounts.length < 2) return null;
  return accounts.where((account) => account.slot == slot).firstOrNull?.name;
}

typedef WebLoginAnswer = ({bool mayWrite, bool maySeePhone});

/// Shows an `oauthLinkInfo`. Null when the user refuses.
Future<WebLoginAnswer?> showWebLoginDialog(
  BuildContext context,
  Map<String, dynamic> info, {
  String? accountName,
}) async {
  final asksToWrite = info.boolean('request_write_access') ?? false;
  final asksForPhone = info.boolean('request_phone_number_access') ?? false;
  final fromApp = info.boolean('from_app') ?? false;
  final appName = info.str('verified_app_name')?.trim() ?? '';
  final domain = info.str('domain')?.trim() ?? '';
  final site = !fromApp
      ? domain
      : appName.isEmpty
      ? AppStrings.t(AppStringKeys.webLoginUnverifiedApp)
      : appName;
  // Who is asking, and from where: the one way to notice someone else's try.
  final origin = [
    [info.str('browser'), info.str('platform')],
    [info.str('location'), info.str('ip_address')],
  ];
  var mayWrite = asksToWrite;
  // A phone number is never handed over without a look at the switch.
  var maySeePhone = false;
  final accepted = await showAppConfirmDialog(
    context,
    title: AppStrings.t(AppStringKeys.botLoginQuestion, {'value1': site}),
    content: StatefulBuilder(
      builder: (context, setState) => Column(
        children: [
          for (final line in origin)
            if (line.nonNulls.where((part) => part.isNotEmpty).toList()
                case final parts when parts.isNotEmpty)
              Text(
                parts.join(' · '),
                textAlign: TextAlign.center,
                style: AppTextStyle.footnote(
                  context.colors.textPrimary,
                ).copyWith(height: 1.5),
              ),
          if (accountName != null && accountName.isNotEmpty)
            Text(
              AppStrings.t(AppStringKeys.webLoginAs, {'value1': accountName}),
              textAlign: TextAlign.center,
              style: AppTextStyle.footnote(
                context.colors.textPrimary,
              ).copyWith(height: 1.5),
            ),
          if (asksToWrite || asksForPhone)
            const SizedBox(height: AppSpacing.md),
          if (asksToWrite)
            SettingsSwitchRow(
              title: AppStringKeys.webLoginAllowMessages,
              value: mayWrite,
              onChanged: (value) => setState(() => mayWrite = value),
            ),
          if (asksForPhone)
            SettingsSwitchRow(
              title: AppStringKeys.webLoginSharePhone,
              value: maySeePhone,
              onChanged: (value) => setState(() => maySeePhone = value),
            ),
        ],
      ),
    ),
    message: AppStringKeys.webLoginExplain,
    confirmText: AppStringKeys.loginSubmit,
  );
  return accepted ? (mayWrite: mayWrite, maySeePhone: maySeePhone) : null;
}

/// The code the website shows, picked from [codes] or typed when Telegram sent
/// none to pick from.
Future<String?> askWebLoginCode(
  BuildContext context,
  List<String> codes,
) async {
  if (codes.isEmpty) {
    final typed = await showAppTextEntryDialog(
      context,
      title: AppStrings.t(AppStringKeys.linkHandlerEnterMatchingCode),
      actionLabel: AppStrings.t(AppStringKeys.confirmContinue),
      maxLength: 64,
      allowEmpty: false,
    );
    return typed == null || typed.trim().isEmpty ? null : typed.trim();
  }
  return showDialog<String>(
    context: context,
    builder: (context) => AppDialogSurface(
      title: AppStrings.t(AppStringKeys.webLoginPickCode),
      content: Wrap(
        alignment: WrapAlignment.center,
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final code in codes)
            AppInteractiveSurface(
              onTap: () => Navigator.of(context).pop(code),
              semanticLabel: code,
              borderRadius: BorderRadius.circular(AppRadius.control),
              child: Container(
                constraints: const BoxConstraints(minWidth: 72, minHeight: 52),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: context.colors.insetFill,
                  borderRadius: BorderRadius.circular(AppRadius.control),
                ),
                child: Text(
                  code,
                  style: TextStyle(
                    fontSize: 22,
                    color: context.colors.textPrimary,
                  ),
                ),
              ),
            ),
        ],
      ),
      actions: [
        AppDialogAction(
          label: AppStrings.t(AppStringKeys.webLoginNoCode),
          onTap: () => Navigator.of(context).pop(),
        ),
      ],
    ),
  );
}
