//
//  profile_common_groups_view.dart
//
//  The groups two accounts share (`getGroupsInCommon`), reached from the
//  "Groups in common" row on a profile. One page of chats at a time; scrolling
//  near the end pages the next batch in with the last chat id as the offset.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mithka/l10n/app_localizations.dart';

import '../app/primary_chat_launcher.dart';
import '../components/app_icons.dart';
import '../components/app_interactive_surface.dart';
import '../components/list_keyboard.dart';
import '../components/photo_avatar.dart';
import '../components/ui_components.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';

class ProfileCommonGroupsView extends StatefulWidget {
  const ProfileCommonGroupsView({
    super.key,
    required this.userId,
    this.name = '',
  });

  final int userId;
  final String name;

  @override
  State<ProfileCommonGroupsView> createState() =>
      _ProfileCommonGroupsViewState();
}

class _CommonGroupEntry {
  const _CommonGroupEntry({
    required this.id,
    required this.title,
    this.photo,
    this.memberCount = 0,
  });

  final int id;
  final String title;
  final TdFileRef? photo;
  final int memberCount;
}

class _ProfileCommonGroupsViewState extends State<ProfileCommonGroupsView> {
  static const _pageSize = 50;

  final TdClient _client = TdClient.shared;
  final ScrollController _scroll = ScrollController();
  List<_CommonGroupEntry> _entries = const [];
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _loadPage(offsetChatId: 0);
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_hasMore || _loadingMore || _loading) return;
    if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 240) {
      final last = _entries.isEmpty ? 0 : _entries.last.id;
      unawaited(_loadPage(offsetChatId: last));
    }
  }

  Future<void> _loadPage({required int offsetChatId}) async {
    if (offsetChatId == 0) {
      setState(() {
        _loading = true;
        _failed = false;
      });
    } else {
      setState(() => _loadingMore = true);
    }
    try {
      final response = await _client.query({
        '@type': 'getGroupsInCommon',
        'user_id': widget.userId,
        'offset_chat_id': offsetChatId,
        'limit': _pageSize,
      });
      final ids = response.int64Array('chat_ids') ?? const <int>[];
      final entries = await Future.wait(ids.map(_resolveEntry));
      if (!mounted) return;
      setState(() {
        _entries = offsetChatId == 0 ? entries : [..._entries, ...entries];
        _hasMore = ids.length >= _pageSize;
        _loading = false;
        _loadingMore = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        // A failed first page is an explicit error with a retry; a failed
        // later page keeps what is already on screen.
        if (offsetChatId == 0) _failed = true;
        _hasMore = false;
      });
    }
  }

  Future<_CommonGroupEntry> _resolveEntry(int chatId) async {
    try {
      final chat = await _client.query({'@type': 'getChat', 'chat_id': chatId});
      final title = chat.str('title') ?? '';
      final photo = TDParse.smallPhoto(chat.obj('photo'));
      var memberCount = 0;
      final type = chat.obj('type');
      if (type?.type == 'chatTypeSupergroup') {
        final supergroupId = type?.int64('supergroup_id');
        if (supergroupId != null) {
          final supergroup = await _client.query({
            '@type': 'getSupergroup',
            'supergroup_id': supergroupId,
          });
          memberCount = supergroup.integer('member_count') ?? 0;
        }
      } else if (type?.type == 'chatTypeBasicGroup') {
        final basicGroupId = type?.int64('basic_group_id');
        if (basicGroupId != null) {
          final group = await _client.query({
            '@type': 'getBasicGroup',
            'basic_group_id': basicGroupId,
          });
          memberCount = group.integer('member_count') ?? 0;
        }
      }
      return _CommonGroupEntry(
        id: chatId,
        title: title,
        photo: photo,
        memberCount: memberCount,
      );
    } catch (_) {
      return _CommonGroupEntry(id: chatId, title: '');
    }
  }

  void _open(_CommonGroupEntry entry) {
    unawaited(
      openChatFromCurrentWindow(context, chatId: entry.id, title: entry.title),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.profileCommonGroupsTitle),
      onBack: () => Navigator.of(context).pop(),
      child: _loading
          ? const Center(child: AppActivityIndicator(size: 24))
          : _failed
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    AppStrings.t(AppStringKeys.profileCommonGroupsLoadFailed),
                    style: TextStyle(fontSize: 14, color: c.textSecondary),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  AppInteractiveSurface(
                    onTap: () => _loadPage(offsetChatId: 0),
                    borderRadius: BorderRadius.circular(AppRadius.control),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.xl,
                        vertical: AppSpacing.sm,
                      ),
                      child: Text(
                        AppStrings.t(AppStringKeys.profileCommonGroupsRetry),
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: AppTheme.brand,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            )
          : _entries.isEmpty
          ? Center(
              child: Text(
                AppStrings.t(AppStringKeys.profileCommonGroupsEmpty),
                style: TextStyle(fontSize: 14, color: c.textSecondary),
              ),
            )
          : ColoredBox(
              color: c.background,
              child: ListKeyboard(
                scroll: _scroll,
                child: ListView.separated(
                  controller: _scroll,
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                  itemCount: _entries.length + (_loadingMore ? 1 : 0),
                  separatorBuilder: (_, _) => const InsetDivider(),
                  itemBuilder: (context, index) {
                    if (index >= _entries.length) {
                      return const Padding(
                        padding: EdgeInsets.all(AppSpacing.lg),
                        child: Center(child: AppActivityIndicator(size: 20)),
                      );
                    }
                    final entry = _entries[index];
                    return ListKeyboardRow(
                      id: index,
                      child: _row(context, entry),
                    );
                  },
                ),
              ),
            ),
    );
  }

  Widget _row(BuildContext context, _CommonGroupEntry entry) {
    final c = context.colors;
    return AppInteractiveSurface(
      onTap: () => _open(entry),
      child: SizedBox(
        height: AppMetric.rowExtentFor(
          context,
          base: 64,
          lines: const [16, 13],
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
          child: Row(
            children: [
              PhotoAvatar(title: entry.title, photo: entry.photo, size: 46),
              const SizedBox(width: AppSpacing.lg),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: context.appFontWeight(AppTextWeight.medium),
                        color: c.textPrimary,
                      ),
                    ),
                    if (entry.memberCount > 0) ...[
                      const SizedBox(height: 2),
                      Text(
                        AppStrings.plural(
                          AppStringKeys.chatMemberCount,
                          entry.memberCount,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: c.textSecondary),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              AppIcon(
                HeroAppIcons.chevronRight,
                size: 16,
                color: c.textTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
