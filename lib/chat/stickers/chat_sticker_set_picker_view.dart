import 'package:flutter/widgets.dart';

import '../../components/app_icons.dart';
import '../../components/empty_state.dart';
import '../../components/photo_avatar.dart';
import '../../components/ui_components.dart';
import '../../l10n/app_localizations.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_models.dart';
import '../../theme/app_theme.dart';

class ChatStickerSetPickerView extends StatefulWidget {
  const ChatStickerSetPickerView({
    super.key,
    required this.title,
    required this.customEmoji,
    required this.selectedId,
  });

  final String title;
  final bool customEmoji;
  final int selectedId;

  @override
  State<ChatStickerSetPickerView> createState() =>
      _ChatStickerSetPickerViewState();
}

class _ChatStickerSetPickerViewState extends State<ChatStickerSetPickerView> {
  List<_StickerSetChoice> _sets = const [];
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
      final response = await TdClient.shared.query({
        '@type': 'getInstalledStickerSets',
        'sticker_type': {
          '@type': widget.customEmoji
              ? 'stickerTypeCustomEmoji'
              : 'stickerTypeRegular',
        },
      });
      final sets = <_StickerSetChoice>[];
      for (final value
          in response.objects('sets') ?? const <Map<String, dynamic>>[]) {
        final id = value.int64('id');
        final title = value.str('title');
        if (id == null || title == null) continue;
        sets.add(
          _StickerSetChoice(
            id: id,
            title: title,
            thumbnail: TDParse.fileRef(value.obj('thumbnail')?.obj('file')),
          ),
        );
      }
      if (!mounted) return;
      setState(() {
        _sets = sets;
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
    return ColoredBox(
      color: c.groupedBackground,
      child: Column(
        children: [
          NavHeader(
            title: widget.title,
            onBack: () => Navigator.of(context).pop(),
          ),
          Expanded(
            child: _loading
                ? const Center(child: AppActivityIndicator(size: 24))
                : _failed
                ? AppEmptyState.failed(onRetry: _retry)
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 14, 12, 24),
                    itemCount: _sets.length + 1,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (context, index) {
                      if (index == 0) {
                        return _row(
                          id: 0,
                          title: AppStringKeys.groupAppearanceNone.l10n(
                            context,
                          ),
                        );
                      }
                      final set = _sets[index - 1];
                      return _row(
                        id: set.id,
                        title: set.title,
                        thumbnail: set.thumbnail,
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _row({required int id, required String title, TdFileRef? thumbnail}) =>
      SettingsCard(
        children: [
          SettingsChoiceRow(
            title: title,
            leading: SizedBox(
              width: 32,
              height: 32,
              child: thumbnail == null
                  ? AppIcon(
                      id == 0
                          ? HeroAppIcons.circleXmark
                          : HeroAppIcons.faceSmile,
                      size: 22,
                      color: context.colors.textTertiary,
                    )
                  : TDImage(photo: thumbnail),
            ),
            selected: widget.selectedId == id,
            onTap: () => Navigator.of(context).pop(id),
          ),
        ],
      );
}

class _StickerSetChoice {
  const _StickerSetChoice({
    required this.id,
    required this.title,
    this.thumbnail,
  });

  final int id;
  final String title;
  final TdFileRef? thumbnail;
}
