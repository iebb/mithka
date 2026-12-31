//
//  add_members_view.dart
//
//  邀请成员: pick contacts and add them to an existing group in the way
//  its kind allows (addPeopleToChat).
//  Reached from the member grid's 邀请 tile in Chat Info.
//

import 'package:flutter/material.dart';
import 'package:mithka/l10n/app_localizations.dart';

import '../../components/app_icons.dart';
import '../../components/app_interactive_surface.dart';
import '../../components/empty_state.dart';
import '../../components/photo_avatar.dart';
import '../../components/toast.dart';
import '../../components/ui_components.dart';
import '../../contacts/contact_pick_list.dart';
import '../../contacts/contact_users.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_models.dart';
import '../../theme/app_theme.dart';

String addMembersDoneLabel(String doneText, int selectionCount) {
  return selectionCount <= 0 ? doneText : '$doneText ($selectionCount)';
}

class AddMembersView extends StatefulWidget {
  const AddMembersView({super.key, required this.chatId});
  final int chatId;

  @override
  State<AddMembersView> createState() => _AddMembersViewState();
}

class _AddMembersViewState extends State<AddMembersView> {
  final TdClient _client = TdClient.shared;
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  List<Contact> _contacts = [];
  final Set<int> _selected = {};
  bool _loading = true;
  bool _loadFailed = false;
  bool _adding = false;

  @override
  void initState() {
    super.initState();
    _loadContacts();
  }

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  Future<void> _loadContacts() async {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    try {
      final loaded = await fetchSortedContacts(_client);
      if (!mounted) return;
      setState(() {
        _contacts = loaded;
        _loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadFailed = true;
        });
      }
    }
  }

  Future<void> _add() async {
    if (_selected.isEmpty || _adding) return;
    setState(() => _adding = true);
    try {
      final refused = await addPeopleToChat(
        _client.query,
        chatId: widget.chatId,
        userIds: _selected.toList(),
      );
      if (!mounted) return;
      showPeopleNotAdded(context, refused);
      Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(() => _adding = false);
        showToast(
          context,
          AppStrings.t(AppStringKeys.addMembersInvitePermissionError),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: c.background,
      body: Column(
        children: [
          _header(),
          if (_contacts.isNotEmpty)
            ContactFilterField(
              controller: _search,
              focusNode: _searchFocus,
              autofocus: true,
              onChanged: () => setState(() {}),
            ),
          Expanded(child: _list()),
        ],
      ),
    );
  }

  Widget _header() => NavHeader(
    title: AppStringKeys.addMembersInviteMembersTitle,
    onBack: () => Navigator.of(context).pop(),
    trailing: SettingsHeaderAction(
      label: addMembersDoneLabel(
        AppStrings.t(AppStringKeys.addMembersDone),
        _selected.length,
      ),
      enabled: _selected.isNotEmpty,
      working: _adding,
      onTap: _add,
    ),
  );

  Widget _list() {
    if (_loadFailed) {
      return AppEmptyState.failed(
        onRetry: _loadContacts,
        actionKey: const ValueKey('add-members-load-retry'),
      );
    }
    if (_loading) {
      return const Center(child: AppActivityIndicator(size: 24));
    }
    if (_contacts.isEmpty) {
      return const AppEmptyState(
        icon: HeroAppIcons.users,
        title: AppStringKeys.contactsNoContacts,
      );
    }
    return ContactPickList(
      contacts: _contacts,
      query: _search.text,
      field: _searchFocus,
      row: _row,
    );
  }

  Widget _row(Contact u) {
    final c = context.colors;
    final selected = _selected.contains(u.id);
    return AppInteractiveSurface(
      semanticLabel: u.name,
      checked: selected,
      onTap: () => setState(() {
        if (selected) {
          _selected.remove(u.id);
        } else {
          _selected.add(u.id);
        }
      }),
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
            PhotoAvatar(title: u.name, photo: u.photo, size: 42),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                u.name,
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
