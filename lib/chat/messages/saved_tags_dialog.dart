import 'package:flutter/widgets.dart';

import '../../components/app_dialog.dart';
import '../../components/app_icons.dart';
import '../../components/app_interactive_surface.dart';
import '../../components/ui_components.dart';
import '../../l10n/app_localizations.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_models.dart';
import '../../theme/app_theme.dart';
import '../stickers/custom_emoji.dart';
import 'forward_options.dart';
import 'message_preview_label.dart';

Future<int?> showSavedTagsDialog(
  BuildContext context, {
  required ForwardQuery query,
}) => showGeneralDialog<int>(
  context: context,
  barrierDismissible: true,
  barrierLabel: AppStringKeys.confirmCancel.l10n(context),
  pageBuilder: (_, _, _) => _SavedTagsDialog(query: query),
);

class _SavedTagsDialog extends StatefulWidget {
  const _SavedTagsDialog({required this.query});
  final ForwardQuery query;

  @override
  State<_SavedTagsDialog> createState() => _SavedTagsDialogState();
}

class _SavedTagsDialogState extends State<_SavedTagsDialog> {
  TdObject? _selected;
  final _pages = <int>[];
  late Future<TdObject> _result = _load();

  TdObject? _pendingRename;

  Future<TdObject> _load() async {
    final rename = _pendingRename;
    if (rename != null) {
      await widget.query(rename);
      _pendingRename = null;
    }
    return widget.query({
      'saved_messages_topic_id': 0,
      if (_selected == null)
        '@type': 'getSavedMessagesTags'
      else ...{
        '@type': 'searchSavedMessages',
        'tag': _selected!.obj('tag'),
        'query': '',
        'from_message_id': _pages.last,
        'offset': 0,
        'limit': 20,
      },
    });
  }

  Future<void> _rename(TdObject item) async {
    final label = await showAppTextEntryDialog(
      context,
      title: AppStringKeys.savedMessagesTagLabel.l10n(context),
      initial: item.str('label') ?? '',
      actionLabel: AppStringKeys.addMembersDone.l10n(context),
      maxLength: 12,
    );
    if (!mounted || label == null || label.trim() == item.str('label')) return;
    setState(() {
      _pendingRename = {
        '@type': 'setSavedMessagesTagLabel',
        'tag': item.obj('tag'),
        'label': label.trim(),
      };
      _result = _load();
    });
  }

  Widget _tag(TdObject item) {
    final type = item.obj('tag')!;
    final custom = type.int64('custom_emoji_id');
    return Row(
      children: [
        Expanded(
          child: AppInteractiveSurface(
            onTap: () => setState(() {
              _selected = item;
              _pages.add(0);
              _result = _load();
            }),
            child: SizedBox(
              height: 48,
              child: Row(
                children: [
                  if (custom != null)
                    CustomEmojiView(id: custom, size: 24, showPlaceholder: true)
                  else
                    Text(
                      type.str('emoji') ?? '⭐',
                      style: const TextStyle(fontSize: 21),
                    ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      item.str('label') ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Text(
                    '${item.integer('count') ?? 0}',
                    style: TextStyle(color: context.colors.textSecondary),
                  ),
                ],
              ),
            ),
          ),
        ),
        AppInteractiveSurface(
          semanticLabel: AppStringKeys.messageActionEdit.l10n(context),
          onTap: () => _rename(item),
          child: SizedBox.square(
            dimension: 44,
            child: Center(
              child: AppIcon(
                HeroAppIcons.pen,
                size: 17,
                color: context.colors.textSecondary,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _messages(TdObject response) {
    final messages = (response.objects('messages') ?? const <TdObject>[])
        .map(TDParse.message)
        .whereType<ChatMessage>()
        .toList();
    final next = response.int64('next_from_message_id') ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (messages.isEmpty)
          Text(AppStringKeys.chatSearchNoMessagesFound.l10n(context)),
        for (final message in messages)
          AppInteractiveSurface(
            onTap: () => Navigator.of(context).pop(message.id),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                message.text.isEmpty
                    ? messagePreviewLabel(message)
                    : message.text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        if (next != 0 && !_pages.contains(next))
          AppInteractiveSurface(
            onTap: () => setState(() {
              _pages.add(next);
              _result = _load();
            }),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                AppStringKeys.momentsMore.l10n(context),
                textAlign: TextAlign.center,
                style: TextStyle(color: AppTheme.brand),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final label = _selected?.str('label') ?? '';
    return AppDialogSurface(
      title: label.isEmpty ? AppStringKeys.savedTags.l10n(context) : label,
      maxWidth: 460,
      content: FutureBuilder<TdObject>(
        future: _result,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: AppActivityIndicator());
          }
          if (snapshot.hasError) {
            return AppInteractiveSurface(
              onTap: () => setState(() {
                _result = _load();
              }),
              child: Text(AppStringKeys.savedMessagesTapToRetry.l10n(context)),
            );
          }
          if (_selected != null) return _messages(snapshot.requireData);
          final tags =
              snapshot.requireData.objects('tags') ?? const <TdObject>[];
          if (tags.isEmpty) {
            return Text(AppStringKeys.savedTagsHint.l10n(context));
          }
          return Column(
            children: [
              for (final item in tags)
                if (item.obj('tag') != null) _tag(item),
            ],
          );
        },
      ),
      actions: [
        if (_selected != null)
          AppDialogAction(
            label: AppStringKeys.linkBrowserBack.l10n(context),
            onTap: () => setState(() {
              _pages.removeLast();
              if (_pages.isEmpty) _selected = null;
              _result = _load();
            }),
          ),
        AppDialogAction(
          label: AppStringKeys.desktopWindowClose.l10n(context),
          onTap: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}
