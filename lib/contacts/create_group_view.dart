//
//  create_group_view.dart
//
//  发起群聊: pick contacts and a title, then createNewBasicGroupChat. On success
//  the new group's chat opens. Contacts are loaded with getContacts/getUser.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mithka/l10n/app_localizations.dart';

import '../app/primary_chat_launcher.dart';
import '../components/app_icons.dart';
import '../components/app_interactive_surface.dart';
import '../components/empty_state.dart';
import '../components/photo_avatar.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../platform/adaptive_platform.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import 'contact_pick_list.dart';
import 'contact_users.dart';

class CreateGroupView extends StatefulWidget {
  const CreateGroupView({super.key});

  @override
  State<CreateGroupView> createState() => _CreateGroupViewState();
}

class _CreateGroupViewState extends State<CreateGroupView> {
  final TdClient _client = TdClient.shared;
  final _titleController = TextEditingController();
  final _titleFocus = FocusNode();
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  List<Contact> _contacts = [];
  final Set<int> _selected = {};
  bool _loading = true;
  bool _failed = false;
  bool _creating = false;

  @override
  void initState() {
    super.initState();
    _loadContacts();
  }

  @override
  void dispose() {
    _titleController.dispose();
    _titleFocus.dispose();
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  Future<void> _loadContacts() async {
    if (_failed) {
      setState(() {
        _loading = true;
        _failed = false;
      });
    }
    try {
      final loaded = await fetchSortedContacts(_client);
      if (!mounted) return;
      setState(() {
        _contacts = loaded;
        _loading = false;
      });
    } catch (error) {
      debugPrint('Loading contacts failed: $error');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  Future<void> _create() async {
    if (_selected.isEmpty || _creating) return;
    final title = _titleController.text.trim().isEmpty
        ? AppStrings.t(AppStringKeys.chatInfoGroupChat)
        : _titleController.text.trim();
    setState(() => _creating = true);
    try {
      final chat = await _client.query({
        '@type': 'createNewBasicGroupChat',
        'user_ids': _selected.toList(),
        'title': title,
      });
      // TDLib may return a Chat or a CreatedBasicGroupChat { chat_id }.
      final chatId = chat.int64('id') ?? chat.int64('chat_id');
      if (!mounted) return;
      showPeopleNotAdded(
        context,
        peopleNotAdded(chat.obj('failed_to_add_members')),
      );
      if (chatId != null) {
        unawaited(
          openChatFromCurrentWindow(
            context,
            chatId: chatId,
            title: title,
            replaceCurrent: true,
          ),
        );
      } else {
        Navigator.of(context).pop();
      }
    } catch (_) {
      if (mounted) {
        setState(() => _creating = false);
        showToast(context, AppStrings.t(AppStringKeys.createGroupFailed));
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
          _titleField(),
          if (_contacts.isNotEmpty)
            ContactFilterField(
              controller: _search,
              focusNode: _searchFocus,
              onChanged: () => setState(() {}),
            ),
          Expanded(child: _list()),
        ],
      ),
    );
  }

  Widget _header() => NavHeader(
    title: AppStringKeys.createGroupStartGroupChat,
    onBack: () => Navigator.of(context).pop(),
    trailing: SettingsHeaderAction(
      // It creates the group; "Done" said nothing about that.
      label: _selected.isEmpty
          ? AppStrings.t(AppStringKeys.chatInfoCreate)
          : '${AppStrings.t(AppStringKeys.chatInfoCreate)} (${_selected.length})',
      enabled: _selected.isNotEmpty,
      working: _creating,
      onTap: _create,
    ),
  );

  Widget _titleField() {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: c.background,
        border: Border(bottom: BorderSide(color: c.divider, width: 0.5)),
      ),
      child: Row(
        children: [
          Text(
            AppStrings.t(AppStringKeys.groupManagementGroupName),
            style: TextStyle(fontSize: 15, color: c.textSecondary),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: TextField(
              controller: _titleController,
              focusNode: _titleFocus,
              autofocus: isDesktopTargetPlatform(),
              style: TextStyle(fontSize: 15, color: c.textPrimary),
              decoration: InputDecoration(
                hintText: AppStrings.t(AppStringKeys.createGroupOptionalLabel),
                border: InputBorder.none,
                isCollapsed: true,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _list() {
    if (_failed) return AppEmptyState.failed(onRetry: _loadContacts);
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
