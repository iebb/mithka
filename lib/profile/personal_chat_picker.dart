//
//  personal_chat_picker.dart
//
//  Picks the personal channel shown on your profile. TDLib only accepts a
//  suitable channel (`getSuitablePersonalChats` — channels you administer),
//  so the list comes from there rather than the generic chat picker, which
//  would offer groups and channels setPersonalChat rejects.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mithka/l10n/app_localizations.dart';

import '../components/app_icons.dart';
import '../components/app_interactive_surface.dart';
import '../components/empty_state.dart';
import '../components/labeled_tap.dart';
import '../components/list_keyboard.dart';
import '../components/photo_avatar.dart';
import '../components/ui_components.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_motion.dart';
import '../theme/app_theme.dart';

/// Returns the chosen chat id, or null when dismissed without a choice.
Future<int?> showPersonalChatPicker(BuildContext context) {
  return showAppCupertinoModalPopup<int>(
    context: context,
    builder: (_) => const _PersonalChatPickerSheet(),
  );
}

class _PersonalChatPickerSheet extends StatefulWidget {
  const _PersonalChatPickerSheet();

  @override
  State<_PersonalChatPickerSheet> createState() =>
      _PersonalChatPickerSheetState();
}

class _PersonalChatPickerSheetState extends State<_PersonalChatPickerSheet> {
  final TdClient _client = TdClient.shared;
  List<ChatSummary> _chats = const [];
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _retry() {
    setState(() {
      _loading = true;
      _failed = false;
    });
    _load();
  }

  Future<void> _load() async {
    try {
      final response = await _client.query({
        '@type': 'getSuitablePersonalChats',
      });
      final ids = response.int64Array('chat_ids') ?? const <int>[];
      final chats = <ChatSummary>[];
      for (final id in ids) {
        try {
          final chat = await _client.query({'@type': 'getChat', 'chat_id': id});
          chats.add(
            ChatSummary(
              id: id,
              title: chat.str('title') ?? '',
              lastMessage: '',
              lastMessageId: 0,
              date: 0,
              unreadCount: 0,
              order: 0,
              isMuted: false,
              photo: TDParse.smallPhoto(chat.obj('photo')),
            ),
          );
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _chats = chats;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.7;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: SettingsPanel(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          AppStrings.t(
                            AppStringKeys.profileToolsChooseProfileChat,
                          ),
                          style: AppTextStyle.title(
                            c.textPrimary,
                          ).copyWith(fontSize: 17),
                        ),
                      ),
                      LabeledTap(
                        label: AppStrings.t(AppStringKeys.musicPlayerClose),
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        onTap: () => Navigator.of(context).pop(),
                        child: AppIcon(
                          HeroAppIcons.xmark,
                          size: 20,
                          color: c.textTertiary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (_loading)
                  const Padding(
                    padding: EdgeInsets.all(AppSpacing.xxl),
                    child: AppActivityIndicator(size: 22),
                  )
                else if (_failed)
                  AppEmptyState.failed(onRetry: _retry)
                else if (_chats.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(AppSpacing.xxl),
                    child: Text(
                      AppStrings.t(AppStringKeys.personalChatPickerEmpty),
                      style: TextStyle(fontSize: 13, color: c.textSecondary),
                    ),
                  )
                else
                  Flexible(
                    child: ListKeyboard(
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: _chats.length,
                        separatorBuilder: (_, _) =>
                            const InsetDivider(leadingInset: 72),
                        itemBuilder: (context, index) {
                          final chat = _chats[index];
                          return ListKeyboardRow(
                            id: chat.id,
                            child: AppInteractiveSurface(
                              onTap: () => Navigator.of(context).pop(chat.id),
                              child: SizedBox(
                                height: 60,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                  ),
                                  child: Row(
                                    children: [
                                      PhotoAvatar(
                                        title: chat.title,
                                        photo: chat.photo,
                                        size: 42,
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Text(
                                          chat.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 16,
                                            color: c.textPrimary,
                                          ),
                                        ),
                                      ),
                                      AppIcon(
                                        HeroAppIcons.chevronRight,
                                        size: 16,
                                        color: c.textTertiary,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
