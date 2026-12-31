//
//  folder_invite_sheet.dart
//
//  A link to a shared folder: which of its chats to join and put into it.
//

import 'package:flutter/material.dart';

import '../../components/app_icons.dart';
import '../../components/app_interactive_surface.dart';
import '../../components/labeled_tap.dart';
import '../../components/photo_avatar.dart';
import '../../components/ui_components.dart';
import '../../l10n/app_localizations.dart';
import '../../tdlib/td_models.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_theme.dart';

class FolderInviteChat {
  const FolderInviteChat({required this.id, required this.title, this.photo});

  final int id;
  final String title;
  final TdFileRef? photo;
}

/// The chats the user picked, or null when nothing is to be joined.
Future<List<int>?> showFolderInviteSheet(
  BuildContext context, {
  required String title,
  required List<FolderInviteChat> chats,
}) => showAppModalSheet<List<int>>(
  context: context,
  isScrollControlled: true,
  backgroundColor: Colors.transparent,
  builder: (_) => FolderInviteSheet(title: title, chats: chats),
);

class FolderInviteSheet extends StatefulWidget {
  const FolderInviteSheet({
    super.key,
    required this.title,
    required this.chats,
  });

  final String title;
  final List<FolderInviteChat> chats;

  @override
  State<FolderInviteSheet> createState() => _FolderInviteSheetState();
}

class _FolderInviteSheetState extends State<FolderInviteSheet> {
  late final Set<int> _picked = {for (final chat in widget.chats) chat.id};

  Widget _row(FolderInviteChat chat) {
    final c = context.colors;
    final picked = _picked.contains(chat.id);
    return AppInteractiveSurface(
      semanticLabel: chat.title,
      checked: picked,
      onTap: () => setState(() {
        if (!_picked.remove(chat.id)) _picked.add(chat.id);
      }),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          children: [
            PhotoAvatar(title: chat.title, photo: chat.photo, size: 38),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                chat.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 15, color: c.textPrimary),
              ),
            ),
            const SizedBox(width: 10),
            AppIcon(
              picked ? HeroAppIcons.circleCheck : HeroAppIcons.circle,
              size: 22,
              color: picked ? AppTheme.brand : c.textTertiary,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.all(12),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.75,
        ),
        decoration: BoxDecoration(
          color: c.groupedBackground,
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: c.textPrimary,
                    ),
                  ),
                ),
                LabeledTap(
                  label: AppStrings.t(AppStringKeys.musicPlayerClose),
                  onTap: () => Navigator.of(context).pop(),
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: AppIcon(
                      HeroAppIcons.xmark,
                      size: 18,
                      color: c.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 2, 6, 10),
              child: Text(
                AppStrings.t(AppStringKeys.folderInviteExplain),
                style: TextStyle(fontSize: 13, color: c.textSecondary),
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                child: SettingsCard.rows(
                  dividerInset: 64,
                  rows: [for (final chat in widget.chats) _row(chat)],
                ),
              ),
            ),
            const SizedBox(height: 12),
            SettingsButton(
              label: _picked.isEmpty
                  ? AppStrings.t(AppStringKeys.linkHandlerJoin)
                  : AppStrings.plural(
                      AppStringKeys.folderInviteJoin,
                      _picked.length,
                    ),
              onTap: _picked.isEmpty
                  ? null
                  : () => Navigator.of(context).pop([
                      for (final chat in widget.chats)
                        if (_picked.contains(chat.id)) chat.id,
                    ]),
            ),
          ],
        ),
      ),
    );
  }
}
