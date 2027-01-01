//
//  bot_request_actions.dart
//
//  Keys with which a bot asks for people or a chat, and the web logins and
//  passwords its message buttons can ask for.
//

import 'package:flutter/material.dart';

import '../components/app_confirm_dialog.dart';
import '../components/app_dialog.dart';
import '../components/app_icons.dart';
import '../components/app_interactive_surface.dart';
import '../components/empty_state.dart';
import '../components/error_toast.dart';
import '../components/photo_avatar.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../contacts/contact_pick_list.dart';
import '../contacts/contact_users.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import 'admin/add_members_view.dart' show addMembersDoneLabel;
import 'chat_picker_view.dart';
import 'chat_view_model.dart';
import 'links_search/link_handler.dart';
import 'links_search/web_login.dart';
import 'mini_apps/telegram_invoice_checkout_view.dart';

Map<String, dynamic> _source(ChatViewModel vm, ChatMessage message) => {
  '@type': 'keyboardButtonSourceMessage',
  'chat_id': vm.chatId,
  'message_id': message.id,
};

/// Lets the user choose people for a `keyboardButtonTypeRequestUsers` key.
/// True when they were shared.
Future<bool> shareUsersWithBot(
  BuildContext context,
  ChatViewModel vm,
  ChatMessage message,
  MessageButton button,
) async {
  final picked = await Navigator.of(context).push<Set<int>>(
    MaterialPageRoute(
      builder: (_) => _SharePeopleView(
        botName: vm.peerTitle,
        request: button.request ?? const {},
      ),
    ),
  );
  if (picked == null || picked.isEmpty) return false;
  try {
    await TdClient.shared.queryForSlot({
      '@type': 'shareUsersWithBot',
      'source': _source(vm, message),
      'button_id': button.requestId ?? 0,
      'shared_user_ids': picked.toList(),
      'only_check': false,
    }, vm.accountSlot);
    return true;
  } catch (error) {
    if (context.mounted) showErrorToast(context, error);
    return false;
  }
}

/// The same for a `keyboardButtonTypeRequestChat` key.
Future<bool> shareChatWithBot(
  BuildContext context,
  ChatViewModel vm,
  ChatMessage message,
  MessageButton button,
) async {
  Map<String, dynamic> share(int chatId, {required bool onlyCheck}) => {
    '@type': 'shareChatWithBot',
    'source': _source(vm, message),
    'button_id': button.requestId ?? 0,
    'shared_chat_id': chatId,
    'only_check': onlyCheck,
  };
  Future<Map<String, dynamic>> query(Map<String, dynamic> request) =>
      TdClient.shared.queryForSlot(request, vm.accountSlot);
  try {
    // Telegram knows best which chats the bot's conditions leave.
    final chats = <int>{
      for (final list in ['chatListMain', 'chatListArchive'])
        ...(await query({
              '@type': 'getChats',
              'chat_list': {'@type': list},
              'limit': 500,
            })).int64Array('chat_ids') ??
            const <int>[],
    }.where((id) => id < 0);
    final allowed = <int>{};
    await Future.wait([
      for (final id in chats)
        query(
          share(id, onlyCheck: true),
        ).then((_) => allowed.add(id), onError: (_) => false),
    ]);
    if (!context.mounted) return false;
    if (allowed.isEmpty) {
      showToast(context, AppStringKeys.botShareNoChats);
      return false;
    }
    final picked = await Navigator.of(context).push<ChatSummary>(
      MaterialPageRoute(
        builder: (_) => ChatPickerView(
          title: AppStrings.t(AppStringKeys.botShareWith, {
            'value1': vm.peerTitle,
          }),
          allowedChatIds: allowed,
          allowContacts: false,
          accountSlot: vm.accountSlot,
        ),
      ),
    );
    if (picked == null || !context.mounted) return false;
    final request = button.request;
    final confirmed = await showAppConfirmDialog(
      context,
      title: AppStrings.t(AppStringKeys.botShareChatQuestion, {
        'value1': picked.title,
        'value2': vm.peerTitle,
      }),
      message: request?.obj('bot_administrator_rights') != null
          ? AppStringKeys.botShareChatMakesAdmin
          : request?.boolean('bot_is_member') ?? false
          ? AppStringKeys.botShareChatAddsBot
          : null,
      confirmText: AppStringKeys.contactShareConfirmAction,
    );
    if (!confirmed) return false;
    await query(share(picked.id, onlyCheck: false));
    return true;
  } catch (error) {
    if (context.mounted) showErrorToast(context, error);
    return false;
  }
}

/// Opens the page of an `inlineKeyboardButtonTypeLoginUrl` button, signed in
/// there if the user agrees.
Future<void> openBotLoginLink(
  BuildContext context, {
  required int chatId,
  required int messageId,
  required int accountSlot,
  required MessageButton button,
}) async {
  Future<Map<String, dynamic>> query(
    String type, [
    Map<String, dynamic> extra = const {},
  ]) => TdClient.shared.queryForSlot({
    '@type': type,
    'chat_id': chatId,
    'message_id': messageId,
    'button_id': button.requestId ?? 0,
    ...extra,
  }, accountSlot);
  var url = button.url ?? '';
  try {
    final info = await query('getLoginUrlInfo');
    if (!context.mounted) return;
    url = info.str('url') ?? url;
    if (info.type == 'loginUrlInfoRequestConfirmation') {
      final answer = await showWebLoginDialog(context, info);
      if (answer == null) return;
      final signed = await query('getLoginUrl', {
        'allow_write_access': answer.mayWrite,
      });
      url = signed.str('url') ?? url;
    }
  } catch (_) {
    // The plain page still opens; only the login is missing.
  }
  if (url.isEmpty || !context.mounted) return;
  await openLink(context, url);
}

/// Pays the bill in [messageId].
Future<void> payBill(
  BuildContext context, {
  required int chatId,
  required int messageId,
}) async {
  final outcome = await openTelegramInvoiceCheckout(
    context,
    inputInvoice: {
      '@type': 'inputInvoiceMessage',
      'chat_id': chatId,
      'message_id': messageId,
    },
  );
  final note = outcome.message;
  if (context.mounted && note != null && note.isNotEmpty) {
    showToast(context, note);
  }
}

/// Shows what a bot answered to a pressed button.
Future<void> showBotAnswer(
  BuildContext context,
  Map<String, dynamic> answer, {
  required String botName,
}) async {
  final text = answer.str('text') ?? '';
  if (text.isEmpty) return;
  if (!(answer.boolean('show_alert') ?? false)) {
    showToast(context, text);
    return;
  }
  // The bot wants it read, not glimpsed.
  await showAppConfirmDialog(
    context,
    title: botName,
    message: text,
    cancelText: null,
    confirmText: AppStringKeys.confirmOk,
  );
}

/// The two-step password some buttons of [botName] need. Null when cancelled.
Future<String?> askPasswordForBot(BuildContext context, String botName) async {
  final password = await showAppTextEntryDialog(
    context,
    title: AppStrings.t(AppStringKeys.accountSecurityTwoStepPassword),
    description: AppStrings.t(AppStringKeys.botPasswordExplain, {
      'value1': botName,
    }),
    label: AppStrings.t(AppStringKeys.proxyPassword),
    actionLabel: AppStrings.t(AppStringKeys.confirmContinue),
    obscureText: true,
    allowEmpty: false,
  );
  return password?.isEmpty ?? true ? null : password;
}

class _SharePeopleView extends StatefulWidget {
  const _SharePeopleView({required this.botName, required this.request});

  final String botName;

  /// The key's `keyboardButtonTypeRequestUsers`.
  final Map<String, dynamic> request;

  @override
  State<_SharePeopleView> createState() => _SharePeopleViewState();
}

class _SharePeopleViewState extends State<_SharePeopleView> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  final Set<int> _selected = {};
  List<Contact> _people = const [];
  bool _loading = true;
  bool _failed = false;

  int get _limit => (widget.request.integer('max_quantity') ?? 1).clamp(1, 100);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  bool _suits(Map<String, dynamic> user) {
    if (TDParse.isDeletedUser(user)) return false;
    final request = widget.request;
    if ((request.boolean('restrict_user_is_bot') ?? false) &&
        TDParse.isBotUser(user) != (request.boolean('user_is_bot') ?? false)) {
      return false;
    }
    return !(request.boolean('restrict_user_is_premium') ?? false) ||
        (user.boolean('is_premium') ?? false) ==
            (request.boolean('user_is_premium') ?? false);
  }

  /// Contacts and everyone the account has a private chat with.
  Future<void> _load() async {
    if (_failed) {
      setState(() {
        _loading = true;
        _failed = false;
      });
    }
    try {
      final client = TdClient.shared;
      final people = <int, Contact>{
        for (final (id, user) in await fetchContactUsers(client))
          if (_suits(user)) id: contactFromUser(id, user),
      };
      final chats = await client.query({
        '@type': 'getChats',
        'chat_list': {'@type': 'chatListMain'},
        'limit': 300,
      });
      // A private chat has the id of its user.
      final others = (chats.int64Array('chat_ids') ?? const <int>[]).where(
        (id) => id > 0 && !people.containsKey(id),
      );
      await Future.wait([
        for (final id in others)
          client.query({'@type': 'getUser', 'user_id': id}).then((user) {
            if (_suits(user)) people[id] = contactFromUser(id, user);
          }, onError: (_) {}),
      ]);
      if (!mounted) return;
      setState(() {
        _people = people.values.toList()
          ..sort(
            (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
          );
        _loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  void _toggle(int id) {
    if (!_selected.contains(id) && _selected.length >= _limit) {
      if (_limit > 1) {
        showToast(
          context,
          AppStrings.plural(AppStringKeys.botShareLimit, _limit),
        );
        return;
      }
      _selected.clear();
    }
    setState(() {
      if (!_selected.remove(id)) _selected.add(id);
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: context.colors.background,
    body: Column(
      children: [
        NavHeader(
          title: AppStrings.t(AppStringKeys.botShareWith, {
            'value1': widget.botName,
          }),
          onBack: () => Navigator.of(context).pop(),
          trailing: SettingsHeaderAction(
            label: addMembersDoneLabel(
              AppStrings.t(AppStringKeys.contactShareConfirmAction),
              _limit > 1 ? _selected.length : 0,
            ),
            enabled: _selected.isNotEmpty,
            onTap: () => Navigator.of(context).pop(_selected),
          ),
        ),
        if (_people.isNotEmpty)
          ContactFilterField(
            controller: _search,
            focusNode: _searchFocus,
            autofocus: true,
            onChanged: () => setState(() {}),
          ),
        Expanded(
          child: _failed
              ? AppEmptyState.failed(onRetry: _load)
              : _loading
              ? const Center(child: AppActivityIndicator(size: 24))
              : _people.isEmpty
              ? const AppEmptyState(
                  icon: HeroAppIcons.users,
                  title: AppStringKeys.contactsNoContacts,
                )
              : ContactPickList(
                  contacts: _people,
                  query: _search.text,
                  field: _searchFocus,
                  row: _row,
                ),
        ),
      ],
    ),
  );

  Widget _row(Contact person) {
    final c = context.colors;
    final selected = _selected.contains(person.id);
    return AppInteractiveSurface(
      semanticLabel: person.name,
      checked: selected,
      onTap: () => _toggle(person.id),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        color: c.background,
        child: Row(
          children: [
            AppIcon(
              selected ? HeroAppIcons.circleCheck : HeroAppIcons.circle,
              size: 22,
              color: selected ? AppTheme.brand : c.textTertiary,
            ),
            const SizedBox(width: 12),
            PhotoAvatar(title: person.name, photo: person.photo, size: 42),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                person.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 16, color: c.textPrimary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
