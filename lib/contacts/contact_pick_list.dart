//
//  contact_pick_list.dart
//
//  Choosing people for a group: the search field and the list under it, and
//  adding them the way the kind of group allows.
//

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../components/list_keyboard.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../platform/adaptive_platform.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import 'contact_users.dart';

/// Narrows a [ContactPickList] by name, username or id.
class ContactFilterField extends StatelessWidget {
  const ContactFilterField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.onChanged,
    this.autofocus = false,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback onChanged;

  /// Only with a hardware keyboard; on a phone it would cover the list.
  final bool autofocus;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
    child: SettingsSearchField(
      hintText: AppStringKeys.contactShareSearch,
      controller: controller,
      focusNode: focusNode,
      autofocus: autofocus && isDesktopTargetPlatform(),
      onWhite: true,
      onChanged: (_) => onChanged(),
    ),
  );
}

class ContactPickList extends StatelessWidget {
  const ContactPickList({
    super.key,
    required this.contacts,
    required this.query,
    required this.field,
    required this.row,
  });

  final List<Contact> contacts;
  final String query;
  final FocusNode field;
  final Widget Function(Contact contact) row;

  @override
  Widget build(BuildContext context) {
    final wanted = query.trim().toLowerCase().replaceFirst(RegExp('^@+'), '');
    final shown = [
      for (final contact in contacts)
        if (contactMatches(contact, wanted)) contact,
    ];
    if (shown.isEmpty) {
      return Center(
        child: Text(
          AppStrings.t(AppStringKeys.chatsSearchNoResults),
          style: TextStyle(fontSize: 14, color: context.colors.textSecondary),
        ),
      );
    }
    return ListKeyboard(
      field: field,
      child: ListView.builder(
        padding: EdgeInsets.zero,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        itemCount: shown.length,
        itemBuilder: (context, index) =>
            ListKeyboardRow(id: shown[index].id, child: row(shown[index])),
      ),
    );
  }
}

/// How many people a `failedToAddMembers` answer names.
int peopleNotAdded(Map<String, dynamic>? answer) =>
    answer?.objects('failed_to_add_members')?.length ?? 0;

/// Telegram adds the others and says nothing, so the page has to.
void showPeopleNotAdded(BuildContext context, int count) {
  if (count == 0) return;
  showToast(
    context,
    AppStrings.plural(AppStringKeys.addMembersNotAllowed, count),
  );
}

/// Adds people to a group or channel and returns how many Telegram refused.
///
/// A basic group takes one person at a time, a supergroup 20 and a channel
/// 100. Throws when nobody could be added.
Future<int> addPeopleToChat(
  Future<Map<String, dynamic>> Function(Map<String, dynamic>) query, {
  required int chatId,
  required List<int> userIds,
}) async {
  final chat = await query({'@type': 'getChat', 'chat_id': chatId});
  final type = chat.obj('type');
  final basic = type?.type == 'chatTypeBasicGroup';
  final size = basic
      ? 1
      : (type?.boolean('is_channel') ?? false)
      ? 100
      : 20;
  var refused = 0;
  var added = false;
  for (var at = 0; at < userIds.length; at += size) {
    final batch = userIds.sublist(at, math.min(at + size, userIds.length));
    try {
      final answer = await query(
        basic
            ? {
                '@type': 'addChatMember',
                'chat_id': chatId,
                'user_id': batch.single,
                // Nobody was asked whether to show them earlier messages.
                'forward_limit': 0,
              }
            : {'@type': 'addChatMembers', 'chat_id': chatId, 'user_ids': batch},
      );
      refused += peopleNotAdded(answer);
      added = true;
    } catch (_) {
      if (!added && at + size >= userIds.length) rethrow;
      refused += batch.length;
    }
  }
  return refused;
}
