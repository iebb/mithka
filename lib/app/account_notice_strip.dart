//
//  account_notice_strip.dart
//
//  Above the chat list: a login nobody confirmed yet, or a frozen account.
//  Messages that must be read before going on open as dialogs instead.
//

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../auth/account_notices.dart';
import '../auth/account_store.dart';
import '../auth/auth_manager.dart';
import '../auth/log_out_confirmation.dart';
import '../chat/links_search/link_handler.dart';
import '../chat/links_search/web_login.dart';
import '../components/app_confirm_dialog.dart';
import '../components/app_dialog.dart';
import '../components/app_icons.dart';
import '../components/app_interactive_surface.dart';
import '../components/error_toast.dart';
import '../components/labeled_tap.dart';
import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../platform/adaptive_platform.dart';
import '../settings/privacy_security/account_security_service.dart';
import '../settings/privacy_security/account_security_views.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/date_text.dart';
import 'desktop/desktop_panel_dialog.dart';

Future<void> _openPage(BuildContext context, WidgetBuilder page) =>
    isDesktopTargetPlatform()
    ? showDesktopPanel<void>(context, builder: page)
    : Navigator.of(context).push<void>(MaterialPageRoute(builder: page));

class AccountNoticeStrip extends StatelessWidget {
  const AccountNoticeStrip({super.key, this.notices});

  /// Test seam; the app reads [AccountNotices.shared].
  final AccountNotices? notices;

  @override
  Widget build(BuildContext context) {
    final accounts = context.watch<AccountStore?>();
    if (accounts == null) return const SizedBox.shrink();
    final notices = this.notices ?? AccountNotices.shared;
    return ListenableBuilder(
      listenable: notices,
      builder: (context, _) {
        final active = accounts.activeSlot;
        // A break-in on another signed-in account cannot wait for a switch.
        final slot = [
          active,
          for (final summary in accounts.summaries) summary.slot,
        ].where((slot) => notices.loginFor(slot) != null).firstOrNull;
        if (slot != null) {
          return _LoginStrip(
            key: ValueKey(notices.loginFor(slot)),
            notices: notices,
            slot: slot,
            login: notices.loginFor(slot)!,
            accountName: slot == active
                ? null
                : accounts.summaries
                      .where((summary) => summary.slot == slot)
                      .firstOrNull
                      ?.name,
          );
        }
        final frozen = notices.frozenFor(active);
        if (frozen != null) return _FrozenStrip(frozen: frozen);
        final reminder = notices.reminderFor(active);
        return reminder == null
            ? const SizedBox.shrink()
            : _ReminderStrip(
                notices: notices,
                slot: active,
                reminder: reminder,
                phone: accounts.activeSummary?.phone ?? '',
              );
      },
    );
  }
}

class _LoginStrip extends StatefulWidget {
  const _LoginStrip({
    super.key,
    required this.notices,
    required this.slot,
    required this.login,
    required this.accountName,
  });

  final AccountNotices notices;
  final int slot;
  final UnconfirmedLogin login;
  final String? accountName;

  @override
  State<_LoginStrip> createState() => _LoginStripState();
}

class _LoginStripState extends State<_LoginStrip> {
  bool _busy = false;

  Future<void> _answer({required bool isMine}) async {
    if (_busy) return;
    // The strip leaves with the answer; what follows belongs to the page.
    final host = Navigator.of(context, rootNavigator: true).context;
    setState(() => _busy = true);
    try {
      await widget.notices.answer(widget.slot, widget.login, isMine: isMine);
      if (isMine || !host.mounted) return;
      final secure = await showAppConfirmDialog(
        host,
        title: AppStringKeys.accountNoticeLoggedOutTitle,
        message: AppStringKeys.accountNoticeLoggedOutMessage,
        cancelText: AppStringKeys.updateLater,
        confirmText: AppStringKeys.privacyTwoStepVerification,
      );
      if (secure && host.mounted) {
        await _openPage(host, (_) => const TwoStepPasswordView());
      }
    } catch (error) {
      if (host.mounted) showErrorToast(host, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final login = widget.login;
    final account = widget.accountName;
    final isBot = login.sessionId == null;
    return _NoticeStrip(
      key: const ValueKey('account-notice-login'),
      title: isBot
          ? AppStrings.t(AppStringKeys.accountNoticeBotConnected)
          : account == null
          ? AppStrings.t(AppStringKeys.accountNoticeNewLogin)
          : AppStrings.t(AppStringKeys.accountNoticeNewLoginFor, {
              'value1': account,
            }),
      message: [
        login.device,
        login.location,
        if (login.date > 0) DateText.separatorLabel(login.date),
      ].where((part) => part.isNotEmpty).join(' · '),
      actions: [
        _NoticeAction(
          AppStringKeys.accountNoticeWasMe,
          _busy ? null : () => _answer(isMine: true),
        ),
        _NoticeAction(
          isBot
              ? AppStringKeys.accountNoticeDisconnect
              : AppStringKeys.accountNoticeNotMe,
          _busy ? null : () => _answer(isMine: false),
          destructive: true,
        ),
      ],
    );
  }
}

class _FrozenStrip extends StatelessWidget {
  const _FrozenStrip({required this.frozen});

  final FrozenAccount frozen;

  @override
  Widget build(BuildContext context) => _NoticeStrip(
    key: const ValueKey('account-notice-frozen'),
    title: AppStrings.t(AppStringKeys.accountNoticeFrozen),
    message: frozen.deletionDate > 0
        ? AppStrings.t(AppStringKeys.accountNoticeFrozenDeletion, {
            'value1': DateText.fullLabel(frozen.deletionDate),
          })
        : AppStrings.t(AppStringKeys.accountNoticeFrozenMessage),
    actions: [
      if (frozen.appealLink.isNotEmpty)
        _NoticeAction(
          AppStringKeys.accountNoticeAppeal,
          () => openLink(context, frozen.appealLink),
        ),
    ],
  );
}

class _ReminderStrip extends StatelessWidget {
  const _ReminderStrip({
    required this.notices,
    required this.slot,
    required this.reminder,
    required this.phone,
  });

  final AccountNotices notices;
  final int slot;
  final SecurityReminder reminder;
  final String phone;

  void _finish() => notices.finish(slot, reminder);

  /// Asks for the password only to see whether it is still known.
  Future<void> _checkPassword(BuildContext context) async {
    final host = Navigator.of(context, rootNavigator: true).context;
    final password = await showAppTextEntryDialog(
      host,
      title: AppStrings.t(AppStringKeys.reminderPasswordTitle),
      label: AppStrings.t(AppStringKeys.accountSecurityTwoStepPassword),
      actionLabel: AppStrings.t(AppStringKeys.businessToolsCheck),
      obscureText: true,
      allowEmpty: false,
    );
    if (password == null || password.isEmpty) return;
    try {
      await const AccountSecurityService().checkPassword(password);
      _finish();
      if (host.mounted) showToast(host, AppStringKeys.reminderPasswordRight);
    } catch (error) {
      if (host.mounted) showErrorToast(host, error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final (title, message) = switch (reminder) {
      SecurityReminder.phoneNumber => (
        AppStrings.t(AppStringKeys.reminderPhoneTitle, {
          'value1': TDParse.formatPhone(phone),
        }),
        AppStringKeys.reminderPhoneMessage,
      ),
      SecurityReminder.password => (
        AppStrings.t(AppStringKeys.reminderPasswordTitle),
        AppStringKeys.reminderPasswordMessage,
      ),
      SecurityReminder.setPassword => (
        AppStrings.t(AppStringKeys.reminderSetPasswordTitle),
        AppStringKeys.reminderSetPasswordMessage,
      ),
      SecurityReminder.loginEmail => (
        AppStrings.t(AppStringKeys.reminderLoginEmailTitle),
        AppStringKeys.loginEmailExplain,
      ),
    };
    return _NoticeStrip(
      key: ValueKey('account-reminder-${reminder.name}'),
      title: title,
      message: AppStrings.t(message),
      urgent: false,
      onDismiss: notices.canHide(slot, reminder) ? _finish : null,
      actions: switch (reminder) {
        SecurityReminder.phoneNumber => [
          _NoticeAction(AppStringKeys.reminderPhoneYes, _finish),
          _NoticeAction(
            AppStringKeys.accountSecurityChangePhoneNumber,
            () => _openPage(context, (_) => const ChangePhoneNumberView()),
          ),
        ],
        SecurityReminder.password => [
          _NoticeAction(
            AppStringKeys.businessToolsCheck,
            () => _checkPassword(context),
          ),
          _NoticeAction(
            AppStringKeys.reminderPasswordForgotten,
            () => _openPage(context, (_) => const TwoStepPasswordView()),
          ),
        ],
        SecurityReminder.setPassword => [
          _NoticeAction(
            AppStringKeys.accountSecurityCreatePassword,
            () => _openPage(context, (_) => const TwoStepPasswordView()),
          ),
        ],
        SecurityReminder.loginEmail => [
          _NoticeAction(
            AppStringKeys.reminderLoginEmailAdd,
            () => _openPage(context, (_) => const LoginEmailView()),
          ),
        ],
      },
    );
  }
}

class _NoticeAction {
  const _NoticeAction(this.label, this.onTap, {this.destructive = false});

  final String label;
  final VoidCallback? onTap;
  final bool destructive;
}

class _NoticeStrip extends StatelessWidget {
  const _NoticeStrip({
    super.key,
    required this.title,
    required this.message,
    required this.actions,
    this.urgent = true,
    this.onDismiss,
  });

  final String title;
  final String message;
  final List<_NoticeAction> actions;

  /// Red is for what goes wrong now, not for advice.
  final bool urgent;
  final VoidCallback? onDismiss;

  Widget _action(_NoticeAction action) => Opacity(
    opacity: action.onTap == null ? 0.5 : 1,
    child: AppInteractiveSurface(
      onTap: action.onTap,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Text(
          AppStrings.t(action.label),
          style: AppTextStyle.footnote(
            action.destructive ? AppTheme.tagRed : AppTheme.brand,
            weight: AppTextWeight.medium,
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final tone = urgent ? AppTheme.tagRed : AppTheme.brand;
    return Semantics(
      container: true,
      liveRegion: true,
      explicitChildNodes: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.md,
          AppSpacing.sm,
          AppSpacing.xs,
        ),
        color: Color.alphaBlend(tone.withValues(alpha: 0.08), c.background),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppIcon(HeroAppIcons.shieldHalved, size: 18, color: tone),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: AppTextStyle.footnote(
                      c.textPrimary,
                      weight: AppTextWeight.medium,
                    ),
                  ),
                  if (message.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      message,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.footnote(c.textSecondary),
                    ),
                  ],
                  Transform.translate(
                    offset: const Offset(-8, 0),
                    child: Wrap(
                      children: [for (final action in actions) _action(action)],
                    ),
                  ),
                ],
              ),
            ),
            if (onDismiss != null)
              LabeledTap(
                label: AppStrings.t(AppStringKeys.updateLater),
                onTap: onDismiss,
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: AppIcon(
                    HeroAppIcons.xmark,
                    size: 16,
                    color: c.textSecondary,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Shows everything waiting in [notices], one dialog after the other.
Future<void> showAccountPopups(
  BuildContext context, {
  AccountNotices? notices,
}) async {
  final source = notices ?? AccountNotices.shared;
  for (;;) {
    if (!context.mounted) return;
    final popup = source.takePopup();
    if (popup == null) return;
    switch (popup) {
      case ServiceNotice():
        await _showServiceNotice(context, popup);
      case TermsNotice():
        await _showTerms(context, source, popup);
      case WebLoginNotice():
        if (popup.isExpired) continue;
        await confirmWebLogin(
          context,
          url: popup.url,
          accountSlot: popup.slot,
          query: (request) => TdClient.shared.queryForSlot(request, popup.slot),
          openUrl: (url) => openLink(context, url),
        );
      case StoryUploadNotice(error: null):
        showToast(context, AppStringKeys.storyPublished);
      case StoryUploadNotice(:final error?):
        await showAppConfirmDialog(
          context,
          title: AppStringKeys.storyUploadFailed,
          message: friendlyErrorText(error),
          cancelText: null,
          confirmText: AppStringKeys.confirmOk,
        );
    }
  }
}

/// Names the account too when it is not the one in front.
String _forAccount(AccountStore accounts, int slot, String title) {
  final name = slot == accounts.activeSlot
      ? null
      : accounts.summaries
            .where((summary) => summary.slot == slot)
            .firstOrNull
            ?.name;
  return name == null || name.isEmpty ? title : '$title · $name';
}

Future<void> _showServiceNotice(
  BuildContext context,
  ServiceNotice notice,
) async {
  final accounts = context.read<AccountStore>();
  final auth = context.read<AuthManager>();
  final accepted = await showAppConfirmDialog(
    context,
    title: _forAccount(accounts, notice.slot, 'Telegram'),
    message: notice.text,
    cancelText: notice.offersLogOut ? AppStringKeys.countryPickerCancel : null,
    confirmText: notice.offersLogOut
        ? AppStringKeys.settingsLogOut
        : AppStringKeys.confirmOk,
    destructive: notice.offersLogOut,
  );
  if (!accepted || !notice.offersLogOut || !context.mounted) return;
  final account = accounts.summaries
      .where((summary) => summary.slot == notice.slot)
      .firstOrNull;
  if (await confirmLogOut(context, account)) {
    await accounts.logOutAccount(notice.slot, auth);
  }
}

Future<void> _showTerms(
  BuildContext context,
  AccountNotices notices,
  TermsNotice terms,
) async {
  final agreed = await showAppConfirmDialog(
    context,
    title: _forAccount(
      context.read<AccountStore>(),
      terms.slot,
      AppStrings.t(AppStringKeys.accountNoticeTermsTitle),
    ),
    // Long text with lists in it: read from the left edge.
    content: Align(
      alignment: AlignmentDirectional.centerStart,
      child: Text(
        [
          terms.text,
          if (terms.minimumAge > 0)
            AppStrings.t(AppStringKeys.accountNoticeTermsAge, {
              'value1': terms.minimumAge,
            }),
        ].join('\n\n'),
        style: AppTextStyle.body(
          context.colors.textSecondary,
        ).copyWith(height: 1.35),
      ),
    ),
    cancelText: AppStringKeys.callDecline,
    confirmText: AppStringKeys.accountNoticeTermsAgree,
  );
  if (!context.mounted) return;
  if (agreed) {
    try {
      await notices.acceptTerms(terms);
    } catch (error) {
      if (context.mounted) showErrorToast(context, error);
    }
    return;
  }
  // The delete page always works on the account in front.
  final isActive = context.read<AccountStore>().activeSlot == terms.slot;
  final delete = await showAppConfirmDialog(
    context,
    title: AppStringKeys.accountNoticeTermsDeclineTitle,
    message: AppStringKeys.accountNoticeTermsDeclineMessage,
    cancelText: isActive ? AppStringKeys.updateLater : null,
    confirmText: isActive
        ? AppStringKeys.accountSecurityDeleteAccount
        : AppStringKeys.updateLater,
    destructive: isActive,
  );
  if (delete && isActive && context.mounted) {
    await _openPage(context, (_) => const DeleteTelegramAccountView());
  }
}
