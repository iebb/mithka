//
//  profile_music_sheet.dart
//
//  The account's saved profile music (`getUserProfileAudios`). The first
//  track is the one a profile shows; here a track can be moved to the top
//  (`setProfileAudioPosition`) or removed (`removeProfileAudio`). Tracks are
//  added from a music message's action menu, not from this sheet.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mithka/l10n/app_localizations.dart';

import '../components/app_icons.dart';
import '../components/labeled_tap.dart';
import '../components/photo_avatar.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_motion.dart';
import '../theme/app_theme.dart';

/// Opens the manager. Returns true when the list was changed so the caller
/// can refresh the profile's saved track.
Future<bool> showProfileMusicSheet(
  BuildContext context, {
  required int userId,
}) async {
  // File ids and the profile belong to the account that opened the sheet;
  // every request stays pinned to that slot even if another account becomes
  // active while the sheet is mounted.
  final accountSlot = TdClient.shared.activeSlot;
  final changed = await showAppCupertinoModalPopup<bool>(
    context: context,
    builder: (_) =>
        _ProfileMusicSheet(userId: userId, accountSlot: accountSlot),
  );
  return changed ?? false;
}

class _ProfileMusicSheet extends StatefulWidget {
  const _ProfileMusicSheet({required this.userId, required this.accountSlot});
  final int userId;
  final int accountSlot;

  @override
  State<_ProfileMusicSheet> createState() => _ProfileMusicSheetState();
}

class _ProfileMusicSheetState extends State<_ProfileMusicSheet> {
  final TdClient _client = TdClient.shared;
  List<MessageMusic> _tracks = const [];
  List<int> _fileIds = const [];
  bool _loading = true;
  bool _changed = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final response = await _client.queryForSlot({
        '@type': 'getUserProfileAudios',
        'user_id': widget.userId,
        'offset': 0,
        'limit': 50,
      }, widget.accountSlot);
      final audios =
          response.objects('audios') ?? const <Map<String, dynamic>>[];
      final tracks = <MessageMusic>[];
      final ids = <int>[];
      for (final audio in audios) {
        final music = TDParse.musicFromAudio(audio);
        final id = audio.obj('audio')?.integer('id');
        if (music == null || id == null) continue;
        tracks.add(music);
        ids.add(id);
      }
      if (!mounted) return;
      setState(() {
        _tracks = tracks;
        _fileIds = ids;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  /// Drag-to-reorder: move the track at [oldIndex] to [newIndex] (already
  /// adjusted for the removal by onReorderItem) by telling TDLib which track
  /// it should follow.
  void _reorder(int oldIndex, int newIndex) {
    if (_busy) return;
    if (oldIndex == newIndex || oldIndex >= _fileIds.length) return;
    final ids = [..._fileIds];
    final moved = ids.removeAt(oldIndex);
    ids.insert(newIndex, moved);
    final afterId = newIndex == 0 ? 0 : ids[newIndex - 1];
    unawaited(_setPosition(moved, afterId));
  }

  Future<void> _setPosition(int fileId, int afterFileId) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _client.queryForSlot({
        '@type': 'setProfileAudioPosition',
        'file_id': fileId,
        'after_file_id': afterFileId,
      }, widget.accountSlot);
      _changed = true;
      await _load();
    } catch (_) {
      if (mounted) {
        showToast(context, AppStrings.t(AppStringKeys.editProfileSaveFailed));
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _remove(int index) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _client.queryForSlot({
        '@type': 'removeProfileAudio',
        'file_id': _fileIds[index],
      }, widget.accountSlot);
      _changed = true;
      await _load();
    } catch (_) {
      if (mounted) {
        showToast(context, AppStrings.t(AppStringKeys.editProfileSaveFailed));
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  void _close() => Navigator.of(context).pop(_changed);

  String _duration(int seconds) {
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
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
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          AppStrings.t(AppStringKeys.editProfileMusic),
                          style: AppTextStyle.title(
                            c.textPrimary,
                          ).copyWith(fontSize: 17),
                        ),
                      ),
                      LabeledTap(
                        label: AppStrings.t(AppStringKeys.musicPlayerClose),
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        onTap: _close,
                        child: AppIcon(
                          HeroAppIcons.xmark,
                          size: 20,
                          color: c.textTertiary,
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      AppStrings.t(AppStringKeys.profileMusicHint),
                      style: TextStyle(fontSize: 12, color: c.textTertiary),
                    ),
                  ),
                ),
                if (_loading)
                  const Padding(
                    padding: EdgeInsets.all(AppSpacing.xxl),
                    child: AppActivityIndicator(size: 22),
                  )
                else if (_tracks.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(AppSpacing.xxl),
                    child: Text(
                      AppStrings.t(AppStringKeys.profileMusicEmpty),
                      style: TextStyle(fontSize: 13, color: c.textSecondary),
                    ),
                  )
                else
                  Flexible(
                    child: ReorderableListView.builder(
                      shrinkWrap: true,
                      padding: EdgeInsets.zero,
                      buildDefaultDragHandles: false,
                      itemCount: _tracks.length,
                      onReorderItem: _reorder,
                      itemBuilder: _row,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context, int index) {
    final c = context.colors;
    final track = _tracks[index];
    final isFirst = index == 0;
    return SizedBox(
      key: ValueKey(_fileIds[index]),
      height: AppMetric.rowExtentFor(context, base: 64, lines: const [15, 12]),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.control),
              child: SizedBox(
                width: 44,
                height: 44,
                child: track.cover != null
                    ? TDImage(photo: track.cover!, cornerRadius: 0)
                    : ColoredBox(
                        color: c.groupedBackground,
                        child: Center(
                          child: AppIcon(
                            HeroAppIcons.music,
                            size: 20,
                            color: c.textTertiary,
                          ),
                        ),
                      ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: context.appFontWeight(AppTextWeight.medium),
                      color: c.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      if ((track.performer ?? '').isNotEmpty) track.performer!,
                      _duration(track.duration),
                      if (isFirst)
                        AppStrings.t(AppStringKeys.profileMusicOnProfile),
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: c.textSecondary),
                  ),
                ],
              ),
            ),
            ReorderableDragStartListener(
              index: index,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: AppIcon(
                  HeroAppIcons.bars,
                  size: 18,
                  color: c.textTertiary,
                ),
              ),
            ),
            LabeledTap(
              label: AppStrings.t(AppStringKeys.chatInfoRemove),
              onTap: () => unawaited(_remove(index)),
              borderRadius: BorderRadius.circular(AppRadius.md),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: AppIcon(
                  HeroAppIcons.trash,
                  size: 18,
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
