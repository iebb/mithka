import 'dart:async';

import 'package:flutter/material.dart';

import '../../chat/chat_picker_view.dart';
import '../../chat/composer/message_send_options.dart';
import '../../chat/stickers/sticker_item.dart';
import '../../chat/stickers/sticker_preview.dart';
import '../../chat/stickers/sticker_store.dart';
import '../../components/app_icons.dart';
import '../../components/app_interactive_surface.dart';
import '../../components/confirm_dialog.dart';
import '../../components/discard_guard.dart';
import '../../components/empty_state.dart';
import '../../components/labeled_tap.dart';
import '../../components/toast.dart';
import '../../components/ui_components.dart';
import '../../l10n/app_localizations.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/message_kind_label.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_models.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_theme.dart';
import 'business_service.dart';

Future<T?> _businessChoiceSheet<T>(
  BuildContext context, {
  required String title,
  required T selected,
  required List<(T, String)> choices,
}) => showAppModalSheet<T>(
  context: context,
  backgroundColor: Colors.transparent,
  builder: (sheetContext) {
    final c = sheetContext.colors;
    return SafeArea(
      top: false,
      child: SettingsPanel(
        margin: const EdgeInsets.all(10),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 15, 16, 10),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  title,
                  style: TextStyle(
                    color: c.textPrimary,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            for (var index = 0; index < choices.length; index++) ...[
              if (index > 0) Divider(height: 1, color: c.divider),
              SettingsRow(
                title: choices[index].$2,
                showChevron: false,
                trailing: choices[index].$1 == selected
                    ? const AppIcon(HeroAppIcons.check, size: 20)
                    : null,
                onTap: () => Navigator.of(sheetContext).pop(choices[index].$1),
              ),
            ],
          ],
        ),
      ),
    );
  },
);

Widget _businessChoiceRow(
  BuildContext context, {
  required String label,
  required VoidCallback onTap,
}) => SettingsRow(
  title: label,
  showChevron: false,
  trailing: AppIcon(
    HeroAppIcons.chevronDown,
    size: AppIconSize.md,
    color: context.colors.textTertiary,
  ),
  onTap: onTap,
);

class BusinessQuickRepliesView extends StatefulWidget {
  const BusinessQuickRepliesView({super.key});

  @override
  State<BusinessQuickRepliesView> createState() =>
      _BusinessQuickRepliesViewState();
}

class BusinessIntroStickerPickerView extends StatefulWidget {
  const BusinessIntroStickerPickerView({super.key});

  @override
  State<BusinessIntroStickerPickerView> createState() =>
      _BusinessIntroStickerPickerViewState();
}

class _BusinessIntroStickerPickerViewState
    extends State<BusinessIntroStickerPickerView> {
  final StickerStore _store = StickerStore.shared;
  int _activePackId = StickerStore.recentPackId;

  @override
  void initState() {
    super.initState();
    _store.addListener(_changed);
    _store.loadIfNeeded();
  }

  @override
  void dispose() {
    _store.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    if (!_packs.any((pack) => pack.id == _activePackId) && _packs.isNotEmpty) {
      _activePackId = _packs.first.id;
      if (!_packs.first.loaded) unawaited(_store.loadPack(_packs.first.id));
    }
    setState(() {});
  }

  /// Without the tabs that turned out empty, such as Recents before any
  /// sticker was sent.
  List<StickerPack> get _packs => [
    for (final pack in _store.packs)
      if (!pack.loaded || pack.stickers.isNotEmpty) pack,
  ];

  void _selectPack(StickerPack pack) {
    setState(() => _activePackId = pack.id);
    if (!pack.loaded) unawaited(_store.loadPack(pack.id));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final packs = _packs;
    StickerPack? active;
    for (final pack in packs) {
      if (pack.id == _activePackId) active = pack;
    }
    final stickers = active?.stickers ?? const <StickerItem>[];
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.businessToolsGreetingSticker),
      onBack: () => Navigator.of(context).pop(),
      child: Column(
        children: [
          if (packs.isNotEmpty)
            SizedBox(
              height: 58,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                itemCount: packs.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, index) {
                  final pack = packs[index];
                  final selected = pack.id == _activePackId;
                  return LabeledTap(
                    label: pack.title,
                    selected: selected,
                    onTap: () => _selectPack(pack),
                    child: Container(
                      width: 42,
                      height: 42,
                      padding: const EdgeInsets.all(5),
                      decoration: BoxDecoration(
                        color: selected
                            ? AppTheme.brand.withValues(alpha: 0.14)
                            : c.card,
                        borderRadius: BorderRadius.circular(AppRadius.card),
                        border: Border.all(
                          color: selected ? AppTheme.brand : c.divider,
                          width: 0.5,
                        ),
                      ),
                      child: pack.cover == null
                          ? AppIcon(
                              HeroAppIcons.clock,
                              size: 18,
                              color: c.textSecondary,
                            )
                          : StickerTabPreview(item: pack.cover!),
                    ),
                  );
                },
              ),
            ),
          Expanded(
            child: _store.loading || (active != null && !active.loaded)
                ? const Center(child: AppActivityIndicator(size: 24))
                : stickers.isEmpty
                ? _emptyState(
                    context,
                    title: AppStrings.t(
                      AppStringKeys.businessToolsNoStickersInThisSet,
                    ),
                    detail: AppStrings.t(
                      AppStringKeys.businessToolsChooseAnotherStickerSet,
                    ),
                  )
                : GridView.builder(
                    padding: const EdgeInsets.all(12),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 4,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                        ),
                    itemCount: stickers.length,
                    itemBuilder: (_, index) {
                      final sticker = stickers[index];
                      return AppInteractiveSurface(
                        onTap: () => Navigator.of(context).pop(sticker),
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        child: StickerPreview(item: sticker),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _BusinessQuickRepliesViewState extends State<BusinessQuickRepliesView> {
  final BusinessQuickReplyService _service = BusinessQuickReplyService.shared;
  bool _loading = true;
  bool _loadFailed = false;
  bool _everLoaded = false;

  @override
  void initState() {
    super.initState();
    _service.addListener(_changed);
    unawaited(_load());
  }

  @override
  void dispose() {
    _service.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    try {
      await _service.loadShortcuts();
      _everLoaded = true;
    } catch (error) {
      if (mounted) {
        if (!_everLoaded) {
          setState(() => _loadFailed = true);
          return;
        }
        showToast(
          context,
          AppStrings.t(
            AppStringKeys.businessToolsCouldNotLoadQuickRepliesValue1,
            {'value1': error},
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _retryLoad() {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    unawaited(_load());
  }

  Future<void> _edit(BusinessQuickReplyShortcut? shortcut) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => BusinessQuickReplyEditorView(shortcut: shortcut),
      ),
    );
    await _load();
  }

  Future<void> _reorder(int oldIndex, int newIndex) async {
    final items = [..._service.shortcuts];
    final item = items.removeAt(oldIndex);
    items.insert(newIndex, item);
    setState(() {});
    try {
      await _service.reorder([for (final value in items) value.id]);
      await _load();
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(
            AppStringKeys.businessToolsCouldNotReorderQuickRepliesValue1,
            {'value1': error},
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final shortcuts = _service.shortcuts;
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.businessToolsQuickReplies),
      onBack: () => Navigator.of(context).pop(),
      trailing: HeaderIconAction(
        icon: HeroAppIcons.plus,
        label: AppStringKeys.businessToolsCreateQuickReply,
        onTap: () => _edit(null),
      ),
      child: _loading
          ? const Center(child: AppActivityIndicator(size: 24))
          : _loadFailed
          ? AppEmptyState.failed(onRetry: _retryLoad)
          : shortcuts.isEmpty
          ? _emptyState(
              context,
              title: AppStrings.t(AppStringKeys.businessToolsNoQuickReplies),
              detail: AppStrings.t(
                AppStringKeys.businessToolsCreateReusableRepliesDescription,
              ),
              onTap: () => _edit(null),
              action: AppStrings.t(AppStringKeys.businessToolsCreateQuickReply),
            )
          : ReorderableListView.builder(
              padding: AppInsets.screen,
              buildDefaultDragHandles: false,
              itemCount: shortcuts.length,
              onReorderItem: _reorder,
              itemBuilder: (context, index) {
                final shortcut = shortcuts[index];
                return Padding(
                  key: ValueKey('quick-reply-${shortcut.id}'),
                  padding: const EdgeInsets.only(bottom: 9),
                  child: _surface(
                    context,
                    child: AppInteractiveSurface(
                      onTap: () => _edit(shortcut),
                      child: SizedBox(
                        height: AppMetric.rowExtentFor(
                          context,
                          base: 68,
                          lines: const [16, 13],
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          child: Row(
                            children: [
                              AppIcon(
                                HeroAppIcons.message,
                                size: 20,
                                color: AppTheme.brand,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '/${shortcut.name}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w500,
                                        color: c.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      shortcut.preview.isEmpty
                                          ? AppStrings.t(
                                              AppStringKeys
                                                  .businessToolsMessageCount,
                                              {'value1': shortcut.messageCount},
                                            )
                                          : shortcut.preview,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: c.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              ReorderableDragStartListener(
                                index: index,
                                child: Padding(
                                  padding: const EdgeInsets.all(10),
                                  child: AppIcon(
                                    HeroAppIcons.bars,
                                    size: 19,
                                    color: c.textTertiary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }
}

class BusinessQuickReplyEditorView extends StatefulWidget {
  const BusinessQuickReplyEditorView({super.key, this.shortcut});

  final BusinessQuickReplyShortcut? shortcut;

  @override
  State<BusinessQuickReplyEditorView> createState() =>
      _BusinessQuickReplyEditorViewState();
}

class _BusinessQuickReplyEditorViewState
    extends State<BusinessQuickReplyEditorView> {
  final BusinessQuickReplyService _service = BusinessQuickReplyService.shared;
  late final TextEditingController _name = TextEditingController(
    text: widget.shortcut?.name ?? '',
  );
  final TextEditingController _firstMessage = TextEditingController();
  bool _loading = false;
  bool _loadFailed = false;
  bool _saving = false;
  List<BusinessQuickReplyMessage> _messages = const [];

  @override
  void initState() {
    super.initState();
    if (widget.shortcut != null) unawaited(_loadMessages());
  }

  @override
  void dispose() {
    _name.dispose();
    _firstMessage.dispose();
    super.dispose();
  }

  Future<void> _loadMessages() async {
    setState(() => _loading = true);
    try {
      final values = await _service.loadMessages(widget.shortcut!.id);
      if (mounted) {
        setState(() {
          _messages = values;
          _loadFailed = false;
        });
      }
    } catch (error) {
      if (mounted) {
        if (_messages.isEmpty) {
          setState(() => _loadFailed = true);
          return;
        }
        showToast(
          context,
          AppStrings.t(AppStringKeys.businessToolsCouldNotLoadMessagesValue1, {
            'value1': error,
          }),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    final first = _firstMessage.text.trim();
    if (name.isEmpty || (widget.shortcut == null && first.isEmpty)) {
      showToast(
        context,
        AppStrings.t(AppStringKeys.businessToolsEnterAShortcutNameAndMessage),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      await _service.checkName(name);
      if (widget.shortcut == null) {
        await _service.addText(shortcutName: name, text: first);
      } else if (name != widget.shortcut!.name) {
        await _service.rename(widget.shortcut!.id, name);
      }
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(
            AppStringKeys.businessToolsCouldNotSaveQuickReplyValue1,
            {'value1': error},
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _addMessage() async {
    final shortcut = widget.shortcut;
    if (shortcut == null) return;
    final currentName = _name.text.trim();
    if (currentName.isEmpty) {
      showToast(
        context,
        AppStrings.t(AppStringKeys.businessToolsEnterAShortcutNameFirst),
      );
      return;
    }
    final text = await _textEditor(
      title: AppStrings.t(AppStringKeys.businessToolsAddMessage),
    );
    if (text == null || text.trim().isEmpty) return;
    try {
      if (currentName != shortcut.name) {
        await _service.checkName(currentName);
        await _service.rename(shortcut.id, currentName);
      }
      await _service.addText(shortcutName: currentName, text: text.trim());
      await _loadMessages();
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.businessToolsCouldNotAddMessageValue1, {
            'value1': error,
          }),
        );
      }
    }
  }

  Future<void> _editMessage(BusinessQuickReplyMessage message) async {
    if (!message.canBeEdited) return;
    if (message.contentType != 'messageText') {
      showToast(
        context,
        AppStrings.t(
          AppStringKeys.businessToolsThisMediaReplyKeepsItsOriginalMediaType,
        ),
      );
      return;
    }
    final text = await _textEditor(
      title: AppStrings.t(AppStringKeys.chatEditMessageTitle),
      initial: message.preview,
    );
    if (text == null || text.trim().isEmpty) return;
    try {
      await _service.editText(
        shortcutId: widget.shortcut!.id,
        message: message,
        text: text.trim(),
      );
      await _loadMessages();
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.businessToolsCouldNotEditMessageValue1, {
            'value1': error,
          }),
        );
      }
    }
  }

  Future<void> _deleteMessage(BusinessQuickReplyMessage message) async {
    final confirmed = await confirmDialog(
      context,
      title: AppStrings.t(AppStringKeys.businessToolsDeleteMessage),
      message: AppStrings.t(
        AppStringKeys.businessToolsDeleteMessageDescription,
      ),
      confirmText: AppStringKeys.chatDelete,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    try {
      await _service.deleteMessages(widget.shortcut!.id, [message.id]);
      await _loadMessages();
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.businessToolsCouldNotDeleteMessageValue1, {
            'value1': error,
          }),
        );
      }
    }
  }

  Future<void> _deleteShortcut() async {
    final shortcut = widget.shortcut;
    if (shortcut == null) return;
    final confirmed = await confirmDialog(
      context,
      title: AppStrings.t(AppStringKeys.businessToolsDeleteQuickReplyVariant2),
      message: AppStrings.t(
        AppStringKeys.businessToolsDeleteQuickReplyDescription,
        {'value1': '/${shortcut.name}'},
      ),
      confirmText: AppStringKeys.chatDelete,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    try {
      await _service.deleteShortcut(shortcut.id);
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(
            AppStringKeys.businessToolsCouldNotDeleteQuickReplyValue1,
            {'value1': error},
          ),
        );
      }
    }
  }

  Future<String?> _textEditor({required String title, String initial = ''}) {
    return Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => _BusinessTextEditorView(
          title: title,
          initial: initial,
          maxLength: 4096,
          minLines: 5,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final existing = widget.shortcut != null;
    return DiscardGuard(
      hasContent: () =>
          !_saving &&
          (_firstMessage.text.trim().isNotEmpty ||
              _name.text.trim() != (widget.shortcut?.name ?? '')),
      rebuildsWhileTyping: false,
      child: SettingsPageScaffold(
        title: AppStrings.t(
          existing
              ? AppStringKeys.businessToolsEditQuickReply
              : AppStringKeys.businessToolsNewQuickReply,
        ),
        onBack: () => unawaited(Navigator.of(context).maybePop()),
        trailing: ListenableBuilder(
          listenable: Listenable.merge([_name, _firstMessage]),
          builder: (context, _) => SettingsHeaderAction(
            label: AppStringKeys.addMembersDone,
            enabled:
                _name.text.trim().isNotEmpty &&
                (widget.shortcut != null ||
                    _firstMessage.text.trim().isNotEmpty),
            working: _saving,
            onTap: _save,
          ),
        ),
        child: SettingsListView(
          children: [
            _label(context, AppStringKeys.businessToolsShortcut),
            _surface(
              context,
              child: SettingsTextBox(
                controller: _name,
                prefix: '/',
                maxLength: 32,
                hint: AppStrings.t(AppStringKeys.businessToolsShortcut),
              ),
            ),
            if (!existing) ...[
              const SizedBox(height: 16),
              _label(context, AppStringKeys.businessToolsMessage),
              _surface(
                context,
                child: SettingsTextBox(
                  controller: _firstMessage,
                  maxLength: 4096,
                  minLines: 5,
                  maxLines: 10,
                  hint: AppStrings.t(
                    AppStringKeys.businessToolsReusableResponse,
                  ),
                ),
              ),
            ] else ...[
              const SizedBox(height: 20),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: _label(context, AppStringKeys.businessToolsMessages),
                  ),
                  AppInteractiveSurface(
                    onTap: _addMessage,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        10,
                        4,
                        SettingsMetrics.inset,
                        AppSpacing.sm,
                      ),
                      child: Text(
                        AppStrings.t(AppStringKeys.businessToolsAddMessage),
                        style: AppTextStyle.footnote(AppTheme.brand),
                      ),
                    ),
                  ),
                ],
              ),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: AppActivityIndicator(size: 22)),
                )
              else if (_loadFailed)
                AppEmptyState.failed(onRetry: () => unawaited(_loadMessages()))
              else
                _surface(
                  context,
                  child: Column(
                    children: [
                      for (
                        var index = 0;
                        index < _messages.length;
                        index++
                      ) ...[
                        _messageRow(_messages[index]),
                        if (index < _messages.length - 1)
                          const InsetDivider(leadingInset: 14),
                      ],
                    ],
                  ),
                ),
              const SizedBox(height: 22),
              SettingsButton(
                label: AppStringKeys.businessToolsDeleteQuickReply,
                kind: SettingsButtonKind.destructive,
                onTap: _deleteShortcut,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _messageRow(BusinessQuickReplyMessage message) {
    final c = context.colors;
    final kind = messageKindLabel(message.contentType);
    return AppInteractiveSurface(
      onTap: () => _editMessage(message),
      onLongPress: () => _deleteMessage(message),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    message.preview,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: SettingsMetrics.title(c.textPrimary),
                  ),
                  if (kind.isNotEmpty && kind != message.preview) ...[
                    const SizedBox(height: 2),
                    Text(
                      kind,
                      style: TextStyle(fontSize: 12, color: c.textSecondary),
                    ),
                  ],
                ],
              ),
            ),
            AppIcon(
              message.canBeEdited
                  ? HeroAppIcons.penToSquare
                  : HeroAppIcons.lock,
              size: 17,
              color: c.textTertiary,
            ),
            const SizedBox(width: 8),
            LabeledTap(
              label: AppStrings.t(AppStringKeys.chatDelete),
              onTap: () => _deleteMessage(message),
              borderRadius: BorderRadius.circular(AppRadius.control),
              child: SizedBox.square(
                dimension: 32,
                child: Center(
                  child: AppIcon(
                    HeroAppIcons.trash,
                    size: 17,
                    color: c.textTertiary,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Chat-surface picker. Selecting a shortcut sends every message in it using
/// TDLib's atomic `sendQuickReplyShortcutMessages` request.
class BusinessQuickReplyPickerView extends StatefulWidget {
  const BusinessQuickReplyPickerView({
    super.key,
    required this.chatId,
    this.chatTitle = '',
  });

  final int chatId;
  final String chatTitle;

  @override
  State<BusinessQuickReplyPickerView> createState() =>
      _BusinessQuickReplyPickerViewState();
}

class _BusinessQuickReplyPickerViewState
    extends State<BusinessQuickReplyPickerView> {
  final BusinessQuickReplyService _service = BusinessQuickReplyService.shared;
  bool _loading = true;
  bool _loadFailed = false;
  bool _everLoaded = false;
  int? _sendingId;
  String _unavailableReason = '';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final capabilities = await BusinessService().capabilities();
      if (!capabilities.supports('businessFeatureQuickReplies')) {
        _unavailableReason = AppStrings.t(
          AppStringKeys.businessToolsQuickRepliesUnavailableDescription,
        );
        return;
      }
      if (!capabilities.isPremium) {
        _unavailableReason = AppStrings.t(
          AppStringKeys.businessToolsQuickRepliesPremiumRequired,
        );
        return;
      }
      await _service.loadShortcuts();
      _everLoaded = true;
    } catch (error) {
      if (mounted) {
        if (!_everLoaded) {
          setState(() => _loadFailed = true);
          return;
        }
        showToast(
          context,
          AppStrings.t(
            AppStringKeys.businessToolsCouldNotLoadQuickRepliesValue1,
            {'value1': error},
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _retryLoad() {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    unawaited(_load());
  }

  Future<void> _send(BusinessQuickReplyShortcut shortcut) async {
    if (_sendingId != null) return;
    setState(() => _sendingId = shortcut.id);
    try {
      await _service.send(widget.chatId, shortcut.id);
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(
            AppStringKeys.businessToolsCouldNotSendQuickReplyValue1,
            {'value1': error},
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _sendingId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final shortcuts = _service.shortcuts;
    return SettingsPageScaffold(
      title: widget.chatTitle.isEmpty
          ? AppStrings.t(AppStringKeys.businessToolsQuickReplies)
          : AppStrings.t(AppStringKeys.businessToolsReplyToChat, {
              'value1': widget.chatTitle,
            }),
      onBack: () => Navigator.of(context).pop(),
      child: _loading
          ? const Center(child: AppActivityIndicator(size: 24))
          : _loadFailed
          ? AppEmptyState.failed(onRetry: _retryLoad)
          : _unavailableReason.isNotEmpty
          ? _emptyState(
              context,
              title: AppStrings.t(
                AppStringKeys.businessToolsQuickRepliesUnavailable,
              ),
              detail: _unavailableReason,
            )
          : shortcuts.isEmpty
          ? _emptyState(
              context,
              title: AppStrings.t(AppStringKeys.businessToolsNoQuickReplies),
              detail: AppStrings.t(
                AppStringKeys.businessToolsCreateQuickReplyLocation,
              ),
            )
          : ListView.separated(
              padding: AppInsets.screen,
              itemCount: shortcuts.length,
              separatorBuilder: (_, _) => const SizedBox(height: 9),
              itemBuilder: (_, index) {
                final shortcut = shortcuts[index];
                return _surface(
                  context,
                  child: AppInteractiveSurface(
                    onTap: () => _send(shortcut),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '/${shortcut.name}',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w500,
                                    color: c.textPrimary,
                                  ),
                                ),
                                if (shortcut.preview.isNotEmpty) ...[
                                  const SizedBox(height: 3),
                                  Text(
                                    shortcut.preview,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: c.textSecondary,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          if (_sendingId == shortcut.id)
                            const AppActivityIndicator(size: 20)
                          else
                            AppIcon(
                              HeroAppIcons.paperPlane,
                              size: 19,
                              color: AppTheme.brand,
                            ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }
}

class BusinessAutomationView extends StatefulWidget {
  const BusinessAutomationView({super.key});

  @override
  State<BusinessAutomationView> createState() => _BusinessAutomationViewState();
}

class _BusinessAutomationViewState extends State<BusinessAutomationView> {
  final BusinessService _service = BusinessService();
  bool _loading = true;
  bool _loadFailed = false;
  bool _everLoaded = false;
  Map<String, dynamic>? _businessInfo;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final info = await _service.currentBusinessInfo();
      if (mounted) setState(() => _businessInfo = info);
      _everLoaded = true;
    } catch (error) {
      if (mounted) {
        if (!_everLoaded) {
          setState(() => _loadFailed = true);
          return;
        }
        showToast(
          context,
          AppStrings.t(
            AppStringKeys.businessToolsCouldNotLoadAutomationValue1,
            {'value1': error},
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _retryLoad() {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    unawaited(_load());
  }

  Future<void> _open(Widget view) async {
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => view));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final greeting = _businessInfo?.obj('greeting_message_settings');
    final away = _businessInfo?.obj('away_message_settings');
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.businessToolsAutomatedMessages),
      onBack: () => Navigator.of(context).pop(),
      child: _loading
          ? const Center(child: AppActivityIndicator(size: 24))
          : _loadFailed
          ? AppEmptyState.failed(onRetry: _retryLoad)
          : SettingsListView(
              children: [
                _surface(
                  context,
                  child: Column(
                    children: [
                      _navigationRow(
                        context,
                        icon: HeroAppIcons.thumbsUp,
                        color: const Color(0xFF19A874),
                        title: AppStrings.t(
                          AppStringKeys.businessToolsGreetingMessage,
                        ),
                        subtitle: greeting == null
                            ? AppStrings.t(AppStringKeys.groupAdminOff)
                            : AppStrings.t(
                                AppStringKeys.businessToolsAfterInactiveDays,
                                {
                                  'value1':
                                      greeting.integer('inactivity_days') ?? 7,
                                },
                              ),
                        onTap: () => _open(
                          BusinessGreetingMessageView(initial: greeting),
                        ),
                      ),
                      const SettingsDivider(),
                      _navigationRow(
                        context,
                        icon: HeroAppIcons.moon,
                        color: const Color(0xFF675CE8),
                        title: AppStrings.t(
                          AppStringKeys.businessToolsAwayMessage,
                        ),
                        subtitle: AppStrings.t(
                          away == null
                              ? AppStringKeys.groupAdminOff
                              : AppStringKeys.privacyEnabled,
                        ),
                        onTap: () =>
                            _open(BusinessAwayMessageView(initial: away)),
                      ),
                    ],
                  ),
                ),
                SettingsNote(
                  text: AppStrings.t(
                    AppStringKeys
                        .businessToolsAutomatedMessagesUseOneOfYourQuickReply,
                  ),
                ),
              ],
            ),
    );
  }
}

class BusinessGreetingMessageView extends StatefulWidget {
  const BusinessGreetingMessageView({super.key, this.initial});

  final Map<String, dynamic>? initial;

  @override
  State<BusinessGreetingMessageView> createState() =>
      _BusinessGreetingMessageViewState();
}

class _BusinessGreetingMessageViewState
    extends State<BusinessGreetingMessageView> {
  final BusinessService _service = BusinessService();
  final BusinessQuickReplyService _replies = BusinessQuickReplyService.shared;
  late bool _enabled = widget.initial != null;
  late int _shortcutId = widget.initial?.integer('shortcut_id') ?? 0;
  late int _days = widget.initial?.integer('inactivity_days') ?? 7;
  late BusinessRecipientsDraft _recipients = BusinessRecipientsDraft.fromJson(
    widget.initial?.obj('recipients'),
  );
  bool _loading = true;
  bool _loadFailed = false;
  bool _everLoaded = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final values = await _replies.loadShortcuts();
      if (_shortcutId == 0 && values.isNotEmpty) _shortcutId = values.first.id;
      _everLoaded = true;
    } catch (error) {
      if (mounted) {
        if (!_everLoaded) {
          setState(() => _loadFailed = true);
          return;
        }
        showToast(
          context,
          AppStrings.t(
            AppStringKeys.businessToolsCouldNotLoadQuickRepliesValue1,
            {'value1': error},
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _retryLoad() {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    unawaited(_load());
  }

  Future<void> _save() async {
    if (_saving || (_enabled && _shortcutId == 0)) {
      if (_enabled && _shortcutId == 0) {
        showToast(
          context,
          AppStrings.t(
            AppStringKeys.businessToolsCreateAndSelectAQuickReplyFirst,
          ),
        );
      }
      return;
    }
    setState(() => _saving = true);
    try {
      await _service.setGreeting(
        enabled: _enabled,
        shortcutId: _shortcutId,
        recipients: _recipients,
        inactivityDays: _days,
      );
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.businessToolsCouldNotSaveGreetingValue1, {
            'value1': error,
          }),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return _BusinessToolScaffold(
      title: AppStrings.t(AppStringKeys.businessToolsGreetingMessage),
      saving: _saving,
      onSave: _save,
      child: _loading
          ? const Center(child: AppActivityIndicator(size: 24))
          : _loadFailed
          ? AppEmptyState.failed(onRetry: _retryLoad)
          : SettingsListView(
              children: [
                _surface(
                  context,
                  child: _switchRow(
                    context,
                    title: AppStrings.t(
                      AppStringKeys.businessToolsSendGreetingMessage,
                    ),
                    value: _enabled,
                    onChanged: (value) => setState(() => _enabled = value),
                  ),
                ),
                if (_enabled) ...[
                  const SizedBox(height: 18),
                  _label(context, AppStringKeys.businessToolsQuickReply),
                  _shortcutPicker(
                    context,
                    service: _replies,
                    value: _shortcutId,
                    onChanged: (value) => setState(() => _shortcutId = value),
                  ),
                  const SizedBox(height: 18),
                  _label(
                    context,
                    AppStringKeys.businessToolsSendAfterNoActivityFor,
                  ),
                  _surface(
                    context,
                    child: _businessChoiceRow(
                      context,
                      label: AppStrings.t(AppStringKeys.tdMessageDaysDuration, {
                        'value1': _days,
                      }),
                      onTap: () async {
                        final value = await _businessChoiceSheet<int>(
                          context,
                          title: AppStrings.t(
                            AppStringKeys.businessToolsSendAfterNoActivityFor,
                          ),
                          selected: _days,
                          choices: [
                            for (final days in const [7, 14, 21, 28])
                              (
                                days,
                                AppStrings.t(
                                  AppStringKeys.tdMessageDaysDuration,
                                  {'value1': days},
                                ),
                              ),
                          ],
                        );
                        if (value != null && mounted) {
                          setState(() => _days = value);
                        }
                      },
                    ),
                  ),
                  const SizedBox(height: 18),
                  _label(context, AppStringKeys.businessToolsRecipients),
                  BusinessRecipientsEditor(
                    value: _recipients,
                    onChanged: (value) => setState(() => _recipients = value),
                  ),
                ],
              ],
            ),
    );
  }
}

class BusinessAwayMessageView extends StatefulWidget {
  const BusinessAwayMessageView({super.key, this.initial});

  final Map<String, dynamic>? initial;

  @override
  State<BusinessAwayMessageView> createState() =>
      _BusinessAwayMessageViewState();
}

class _BusinessAwayMessageViewState extends State<BusinessAwayMessageView> {
  final BusinessService _service = BusinessService();
  final BusinessQuickReplyService _replies = BusinessQuickReplyService.shared;
  late bool _enabled = widget.initial != null;
  late int _shortcutId = widget.initial?.integer('shortcut_id') ?? 0;
  late bool _offlineOnly = widget.initial?.boolean('offline_only') ?? false;
  late BusinessRecipientsDraft _recipients = BusinessRecipientsDraft.fromJson(
    widget.initial?.obj('recipients'),
  );
  late String _scheduleType =
      widget.initial?.obj('schedule')?.type ??
      'businessAwayMessageScheduleAlways';
  late DateTime _start = DateTime.fromMillisecondsSinceEpoch(
    (widget.initial?.obj('schedule')?.integer('start_date') ??
            DateTime.now().millisecondsSinceEpoch ~/ 1000) *
        1000,
  );
  late DateTime _end = DateTime.fromMillisecondsSinceEpoch(
    (widget.initial?.obj('schedule')?.integer('end_date') ??
            DateTime.now()
                    .add(const Duration(days: 7))
                    .millisecondsSinceEpoch ~/
                1000) *
        1000,
  );
  bool _loading = true;
  bool _loadFailed = false;
  bool _everLoaded = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final values = await _replies.loadShortcuts();
      if (_shortcutId == 0 && values.isNotEmpty) _shortcutId = values.first.id;
      _everLoaded = true;
    } catch (error) {
      if (mounted) {
        if (!_everLoaded) {
          setState(() => _loadFailed = true);
          return;
        }
        showToast(
          context,
          AppStrings.t(
            AppStringKeys.businessToolsCouldNotLoadQuickRepliesValue1,
            {'value1': error},
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _retryLoad() {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    unawaited(_load());
  }

  Map<String, dynamic> get _schedule {
    if (_scheduleType == 'businessAwayMessageScheduleCustom') {
      return {
        '@type': _scheduleType,
        'start_date': _start.millisecondsSinceEpoch ~/ 1000,
        'end_date': _end.millisecondsSinceEpoch ~/ 1000,
      };
    }
    return {'@type': _scheduleType};
  }

  Future<void> _save() async {
    if (_saving || (_enabled && _shortcutId == 0)) {
      if (_enabled && _shortcutId == 0) {
        showToast(
          context,
          AppStrings.t(
            AppStringKeys.businessToolsCreateAndSelectAQuickReplyFirst,
          ),
        );
      }
      return;
    }
    if (_scheduleType == 'businessAwayMessageScheduleCustom' &&
        !_end.isAfter(_start)) {
      showToast(
        context,
        AppStrings.t(AppStringKeys.businessToolsTheEndTimeMustBeAfterTheStart),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      await _service.setAway(
        enabled: _enabled,
        shortcutId: _shortcutId,
        recipients: _recipients,
        schedule: _schedule,
        offlineOnly: _offlineOnly,
      );
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(
            AppStringKeys.businessToolsCouldNotSaveAwayMessageValue1,
            {'value1': error},
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickDate(bool start) async {
    final initial = start ? _start : _end;
    final selected = await showOwnedSchedulePicker(
      context: context,
      initial: initial,
      firstDate: DateTime.now().subtract(const Duration(minutes: 1)),
      lastDate: DateTime.now().add(const Duration(days: 366)),
    );
    if (selected == null || !mounted) return;
    setState(() {
      if (start) {
        _start = selected;
      } else {
        _end = selected;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return _BusinessToolScaffold(
      title: AppStrings.t(AppStringKeys.businessToolsAwayMessage),
      saving: _saving,
      onSave: _save,
      child: _loading
          ? const Center(child: AppActivityIndicator(size: 24))
          : _loadFailed
          ? AppEmptyState.failed(onRetry: _retryLoad)
          : SettingsListView(
              children: [
                _surface(
                  context,
                  child: _switchRow(
                    context,
                    title: AppStrings.t(
                      AppStringKeys.businessToolsSendAwayMessage,
                    ),
                    value: _enabled,
                    onChanged: (value) => setState(() => _enabled = value),
                  ),
                ),
                if (_enabled) ...[
                  const SizedBox(height: 18),
                  _label(context, AppStringKeys.businessToolsQuickReply),
                  _shortcutPicker(
                    context,
                    service: _replies,
                    value: _shortcutId,
                    onChanged: (value) => setState(() => _shortcutId = value),
                  ),
                  const SizedBox(height: 18),
                  _label(context, AppStringKeys.businessToolsSchedule),
                  _surface(
                    context,
                    child: Column(
                      children: [
                        _radioRow(
                          context,
                          title: AppStrings.t(
                            AppStringKeys.businessToolsAlways,
                          ),
                          selected:
                              _scheduleType ==
                              'businessAwayMessageScheduleAlways',
                          onTap: () => setState(
                            () => _scheduleType =
                                'businessAwayMessageScheduleAlways',
                          ),
                        ),
                        const InsetDivider(leadingInset: 14),
                        _radioRow(
                          context,
                          title: AppStrings.t(
                            AppStringKeys.businessToolsOutsideOpeningHours,
                          ),
                          selected:
                              _scheduleType ==
                              'businessAwayMessageScheduleOutsideOfOpeningHours',
                          onTap: () => setState(
                            () => _scheduleType =
                                'businessAwayMessageScheduleOutsideOfOpeningHours',
                          ),
                        ),
                        const InsetDivider(leadingInset: 14),
                        _radioRow(
                          context,
                          title: AppStrings.t(
                            AppStringKeys.businessToolsCustomSchedule,
                          ),
                          selected:
                              _scheduleType ==
                              'businessAwayMessageScheduleCustom',
                          onTap: () => setState(
                            () => _scheduleType =
                                'businessAwayMessageScheduleCustom',
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_scheduleType == 'businessAwayMessageScheduleCustom') ...[
                    const SizedBox(height: 10),
                    _surface(
                      context,
                      child: Column(
                        children: [
                          _dateRow(
                            context,
                            title: AppStrings.t(
                              AppStringKeys.businessToolsStarts,
                            ),
                            value: _start,
                            onTap: () => _pickDate(true),
                          ),
                          const InsetDivider(leadingInset: 14),
                          _dateRow(
                            context,
                            title: AppStrings.t(
                              AppStringKeys.businessToolsEnds,
                            ),
                            value: _end,
                            onTap: () => _pickDate(false),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  _surface(
                    context,
                    child: _switchRow(
                      context,
                      title: AppStrings.t(
                        AppStringKeys.businessToolsSendOnlyWhileOffline,
                      ),
                      value: _offlineOnly,
                      onChanged: (value) =>
                          setState(() => _offlineOnly = value),
                    ),
                  ),
                  const SizedBox(height: 18),
                  _label(context, AppStringKeys.businessToolsRecipients),
                  BusinessRecipientsEditor(
                    value: _recipients,
                    onChanged: (value) => setState(() => _recipients = value),
                  ),
                ],
              ],
            ),
    );
  }
}

class BusinessConnectedBotView extends StatefulWidget {
  const BusinessConnectedBotView({super.key});

  @override
  State<BusinessConnectedBotView> createState() =>
      _BusinessConnectedBotViewState();
}

class _BusinessConnectedBotViewState extends State<BusinessConnectedBotView> {
  final BusinessService _service = BusinessService();
  final TextEditingController _username = TextEditingController();
  bool _loading = true;
  bool _loadFailed = false;
  bool _everLoaded = false;
  bool _saving = false;

  /// The bot connected now, which is the one to disconnect.
  int _connectedBotId = 0;

  /// The bot found for [_checkedUsername]. It is only the chosen one while that
  /// name still stands in the field.
  int _botUserId = 0;
  String _checkedUsername = '';
  String _botName = '';
  String _connectionDetail = '';
  BusinessRecipientsDraft _recipients = const BusinessRecipientsDraft();
  BusinessBotRightsDraft _rights = const BusinessBotRightsDraft();

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _username.dispose();
    super.dispose();
  }

  String get _typedUsername =>
      _username.text.trim().replaceFirst('@', '').toLowerCase();

  bool get _isChecked => _botUserId != 0 && _typedUsername == _checkedUsername;

  Future<void> _load() async {
    try {
      final info = await _service.connectedBot();
      final bot = info?.obj('bot');
      final id = bot?.int64('bot_user_id') ?? 0;
      Map<String, dynamic>? user;
      if (id != 0) {
        user = await TdClient.shared.query({'@type': 'getUser', 'user_id': id});
      }
      if (!mounted) return;
      setState(() {
        _connectedBotId = id;
        _botUserId = id;
        _botName = user == null ? '' : TDParse.userName(user);
        _username.text =
            _activeUsername(user?.obj('usernames')) ?? _username.text;
        _checkedUsername = _typedUsername;
        _recipients = BusinessRecipientsDraft.fromJson(bot?.obj('recipients'));
        _rights = BusinessBotRightsDraft.fromJson(bot?.obj('rights'));
        final device = info?.str('device_model') ?? '';
        final location = info?.str('location') ?? '';
        _connectionDetail = [
          device,
          location,
        ].where((value) => value.isNotEmpty).join(' · ');
      });
      _everLoaded = true;
    } catch (error) {
      if (mounted) {
        if (!_everLoaded) {
          setState(() => _loadFailed = true);
          return;
        }
        showToast(
          context,
          AppStrings.t(
            AppStringKeys.businessToolsCouldNotLoadConnectedBotValue1,
            {'value1': error},
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _retryLoad() {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    unawaited(_load());
  }

  String? _activeUsername(Map<String, dynamic>? usernames) {
    final active = usernames?['active_usernames'];
    if (active is List) {
      return active.whereType<String>().firstOrNull;
    }
    return usernames?.str('editable_username');
  }

  Future<void> _resolve() async {
    final username = _typedUsername;
    if (username.isEmpty) return;
    setState(() => _saving = true);
    try {
      final user = await _service.resolveBot(username);
      if (!mounted) return;
      setState(() {
        _botUserId = user.int64('id') ?? 0;
        _checkedUsername = username;
        _botName = TDParse.userName(user);
        if (_botUserId != _connectedBotId) _connectionDetail = '';
      });
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.businessToolsBotNotFoundValue1, {
            'value1': error,
          }),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!_isChecked) {
      await _resolve();
      if (!mounted || !_isChecked) return;
    }
    setState(() => _saving = true);
    try {
      await _service.setConnectedBot(
        botUserId: _botUserId,
        recipients: _recipients,
        rights: _rights,
      );
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.businessToolsCouldNotConnectBotValue1, {
            'value1': error,
          }),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    if (_connectedBotId == 0) return;
    final confirmed = await confirmDialog(
      context,
      title: AppStrings.t(AppStringKeys.businessToolsDisconnectBotVariant2),
      message: AppStrings.t(
        AppStringKeys.businessToolsDisconnectBotDescription,
      ),
      confirmText: AppStrings.t(AppStringKeys.businessToolsDisconnect),
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    setState(() => _saving = true);
    try {
      await _service.deleteConnectedBot(_connectedBotId);
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.businessToolsCouldNotDisconnectBotValue1, {
            'value1': error,
          }),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _username,
      builder: (context, _) => _page(context),
    );
  }

  Widget _page(BuildContext context) {
    final c = context.colors;
    final canCheck = _typedUsername.isNotEmpty && !_saving;
    return _BusinessToolScaffold(
      title: AppStrings.t(AppStringKeys.businessToolsConnectedBot),
      saving: _saving,
      onSave: _isChecked || _typedUsername.isNotEmpty ? _save : null,
      child: _loading
          ? const Center(child: AppActivityIndicator(size: 24))
          : _loadFailed
          ? AppEmptyState.failed(onRetry: _retryLoad)
          : SettingsListView(
              children: [
                _label(context, AppStringKeys.businessToolsBotUsername),
                _surface(
                  context,
                  child: Row(
                    children: [
                      Expanded(
                        child: SettingsTextBox(
                          controller: _username,
                          prefix: '@',
                          hint: 'business_bot',
                        ),
                      ),
                      AppInteractiveSurface(
                        enabled: canCheck,
                        onTap: canCheck ? _resolve : null,
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Text(
                            AppStrings.t(AppStringKeys.businessToolsCheck),
                            style: SettingsMetrics.title(
                              canCheck ? AppTheme.brand : c.textTertiary,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (_botName.isNotEmpty && _isChecked) ...[
                  const SizedBox(height: 8),
                  Text(
                    _connectionDetail.isEmpty
                        ? AppStrings.t(AppStringKeys.businessToolsSelectedBot, {
                            'value1': _botName,
                          })
                        : '$_botName · $_connectionDetail',
                    style: TextStyle(fontSize: 13, color: c.textSecondary),
                  ),
                ],
                const SizedBox(height: 18),
                _label(context, AppStringKeys.businessToolsChatAccess),
                BusinessRecipientsEditor(
                  value: _recipients,
                  allowExcludedChats: true,
                  onChanged: (value) => setState(() => _recipients = value),
                ),
                const SizedBox(height: 18),
                _label(context, AppStringKeys.businessToolsBotRights),
                _surface(
                  context,
                  child: Column(
                    children: [
                      for (
                        var index = 0;
                        index < _botRightEntries.length;
                        index++
                      ) ...[
                        _switchRow(
                          context,
                          title: AppStrings.t(_botRightEntries[index].label),
                          value: _botRightEntries[index].read(_rights),
                          onChanged: (value) => setState(
                            () => _rights = _botRightEntries[index].write(
                              _rights,
                              value,
                            ),
                          ),
                        ),
                        if (index < _botRightEntries.length - 1)
                          const InsetDivider(leadingInset: 14),
                      ],
                    ],
                  ),
                ),
                if (_connectedBotId != 0) ...[
                  const SizedBox(height: AppSpacing.xl),
                  SettingsButton(
                    label: AppStringKeys.businessToolsDisconnectBot,
                    kind: SettingsButtonKind.destructive,
                    onTap: _saving ? null : _delete,
                  ),
                ],
              ],
            ),
    );
  }
}

class BusinessRecipientsEditor extends StatelessWidget {
  const BusinessRecipientsEditor({
    super.key,
    required this.value,
    required this.onChanged,
    this.allowExcludedChats = false,
  });

  final BusinessRecipientsDraft value;
  final ValueChanged<BusinessRecipientsDraft> onChanged;
  final bool allowExcludedChats;

  Future<void> _addChat(BuildContext context, {required bool excluded}) async {
    final chat = await Navigator.of(context).push<ChatSummary>(
      MaterialPageRoute(
        builder: (_) => ChatPickerView(
          title: AppStrings.t(AppStringKeys.businessToolsChoosePrivateChat),
          allowedKinds: const {ChatKind.privateChat},
        ),
      ),
    );
    if (chat == null || !context.mounted) return;
    if (chat.peerUserId == null) {
      showToast(
        context,
        AppStrings.t(AppStringKeys.businessToolsChooseAPrivateChat),
      );
      return;
    }
    if (excluded) {
      onChanged(
        value.copyWith(
          excludedChatIds: {...value.excludedChatIds, chat.id}.toList(),
        ),
      );
    } else {
      onChanged(value.copyWith(chatIds: {...value.chatIds, chat.id}.toList()));
    }
  }

  @override
  Widget build(BuildContext context) {
    return _surface(
      context,
      child: Column(
        children: [
          _switchRow(
            context,
            title: AppStrings.t(AppStringKeys.businessToolsExistingChats),
            value: value.selectExistingChats,
            onChanged: (enabled) =>
                onChanged(value.copyWith(selectExistingChats: enabled)),
          ),
          const InsetDivider(leadingInset: 14),
          _switchRow(
            context,
            title: AppStrings.t(AppStringKeys.businessToolsNewChats),
            value: value.selectNewChats,
            onChanged: (enabled) =>
                onChanged(value.copyWith(selectNewChats: enabled)),
          ),
          const InsetDivider(leadingInset: 14),
          _switchRow(
            context,
            title: AppStrings.t(AppStringKeys.tabContacts),
            value: value.selectContacts,
            onChanged: (enabled) =>
                onChanged(value.copyWith(selectContacts: enabled)),
          ),
          const InsetDivider(leadingInset: 14),
          _switchRow(
            context,
            title: AppStrings.t(AppStringKeys.businessToolsNonContacts),
            value: value.selectNonContacts,
            onChanged: (enabled) =>
                onChanged(value.copyWith(selectNonContacts: enabled)),
          ),
          const InsetDivider(leadingInset: 14),
          _switchRow(
            context,
            title: AppStrings.t(AppStringKeys.businessToolsInvertSelectedChats),
            value: value.excludeSelected,
            onChanged: (enabled) =>
                onChanged(value.copyWith(excludeSelected: enabled)),
          ),
          const InsetDivider(leadingInset: 14),
          _actionRow(
            context,
            title: value.chatIds.isEmpty
                ? AppStrings.t(AppStringKeys.businessToolsAddSelectedChat)
                : AppStrings.t(AppStringKeys.businessToolsSelectedChatCount, {
                    'value1': value.chatIds.length,
                  }),
            onTap: () => _addChat(context, excluded: false),
          ),
          if (value.chatIds.isNotEmpty)
            _idChips(
              context,
              value.chatIds,
              (id) => onChanged(
                value.copyWith(
                  chatIds: value.chatIds.where((item) => item != id).toList(),
                ),
              ),
            ),
          if (allowExcludedChats) ...[
            const InsetDivider(leadingInset: 14),
            _actionRow(
              context,
              title: value.excludedChatIds.isEmpty
                  ? AppStrings.t(AppStringKeys.businessToolsAddExcludedChat)
                  : AppStrings.t(AppStringKeys.businessToolsExcludedChatCount, {
                      'value1': value.excludedChatIds.length,
                    }),
              onTap: () => _addChat(context, excluded: true),
            ),
            if (value.excludedChatIds.isNotEmpty)
              _idChips(
                context,
                value.excludedChatIds,
                (id) => onChanged(
                  value.copyWith(
                    excludedChatIds: value.excludedChatIds
                        .where((item) => item != id)
                        .toList(),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _idChips(
    BuildContext context,
    List<int> ids,
    ValueChanged<int> onRemove,
  ) {
    return Container(
      alignment: AlignmentDirectional.centerStart,
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final id in ids.toSet())
            _ChatChip(
              key: ValueKey(id),
              chatId: id,
              onRemove: () => onRemove(id),
            ),
        ],
      ),
    );
  }
}

/// A chosen chat by its name, with the mark that takes it out again.
class _ChatChip extends StatefulWidget {
  const _ChatChip({super.key, required this.chatId, required this.onRemove});

  final int chatId;
  final VoidCallback onRemove;

  @override
  State<_ChatChip> createState() => _ChatChipState();
}

class _ChatChipState extends State<_ChatChip> {
  String _title = '';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    var title = '';
    try {
      final chat = await TdClient.shared.query({
        '@type': 'getChat',
        'chat_id': widget.chatId,
      });
      title = chat.str('title')?.trim() ?? '';
    } catch (_) {
      // Chosen on another device and not opened here yet: a private chat has
      // the number of its person.
      try {
        title = TDParse.userName(
          await TdClient.shared.query({
            '@type': 'getUser',
            'user_id': widget.chatId,
          }),
        );
      } catch (_) {}
    }
    if (!mounted) return;
    setState(
      () => _title = title.isEmpty
          ? AppStrings.t(AppStringKeys.chatDeletedAccountName)
          : title,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return AppInteractiveSurface(
      semanticLabel: '${AppStrings.t(AppStringKeys.chatInfoRemove)}: $_title',
      borderRadius: BorderRadius.circular(AppRadius.control),
      onTap: widget.onRemove,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        decoration: BoxDecoration(
          color: c.insetFill,
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                _title.isEmpty ? '…' : _title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: c.textSecondary),
              ),
            ),
            const SizedBox(width: 5),
            AppIcon(HeroAppIcons.xmark, size: 12, color: c.textTertiary),
          ],
        ),
      ),
    );
  }
}

class BusinessBotChatControlSheet extends StatefulWidget {
  const BusinessBotChatControlSheet({
    super.key,
    required this.chatId,
    required this.botName,
    required this.paused,
  });

  final int chatId;
  final String botName;
  final bool paused;

  @override
  State<BusinessBotChatControlSheet> createState() =>
      _BusinessBotChatControlSheetState();
}

class _BusinessBotChatControlSheetState
    extends State<BusinessBotChatControlSheet> {
  final BusinessService _service = BusinessService();
  late bool _paused = widget.paused;
  bool _saving = false;

  Future<void> _toggle(bool value) async {
    setState(() {
      _paused = value;
      _saving = true;
    });
    try {
      await _service.setBotPausedInChat(widget.chatId, value);
    } catch (error) {
      if (!mounted) return;
      setState(() => _paused = !value);
      showToast(
        context,
        AppStrings.t(AppStringKeys.businessToolsCouldNotUpdateBotValue1, {
          'value1': error,
        }),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _remove() async {
    final confirmed = await confirmDialog(
      context,
      title: AppStringKeys.businessToolsRemoveFromThisChat,
      confirmText: AppStringKeys.businessToolsRemoveFromThisChat,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    setState(() => _saving = true);
    try {
      await _service.removeBotFromChat(widget.chatId);
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.businessToolsCouldNotRemoveBotValue1, {
            'value1': error,
          }),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SafeArea(
      top: false,
      child: SettingsPanel(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.botName,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: c.textPrimary,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                Expanded(
                  child: Text(
                    AppStrings.t(AppStringKeys.businessToolsPauseBotInThisChat),
                    style: SettingsMetrics.title(c.textPrimary),
                  ),
                ),
                AppSwitch(
                  value: _paused,
                  onChanged: _saving ? (_) {} : _toggle,
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xl),
            SettingsButton(
              label: AppStringKeys.businessToolsRemoveFromThisChat,
              kind: SettingsButtonKind.destructive,
              onTap: _saving ? null : _remove,
            ),
          ],
        ),
      ),
    );
  }
}

class _BusinessToolScaffold extends StatelessWidget {
  const _BusinessToolScaffold({
    required this.title,
    required this.saving,
    required this.onSave,
    required this.child,
  });

  final String title;
  final bool saving;

  /// Null while there is nothing to save.
  final VoidCallback? onSave;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SettingsPageScaffold(
      title: title,
      onBack: () => Navigator.of(context).pop(),
      trailing: SettingsHeaderAction(
        label: AppStringKeys.addMembersDone,
        working: saving,
        enabled: onSave != null,
        onTap: () => onSave?.call(),
      ),
      child: child,
    );
  }
}

class _BusinessTextEditorView extends StatefulWidget {
  const _BusinessTextEditorView({
    required this.title,
    required this.initial,
    required this.maxLength,
    required this.minLines,
  });

  final String title;
  final String initial;
  final int maxLength;
  final int minLines;

  @override
  State<_BusinessTextEditorView> createState() =>
      _BusinessTextEditorViewState();
}

class _BusinessTextEditorViewState extends State<_BusinessTextEditorView> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DiscardGuard(
      hasContent: () => _controller.text.trim() != widget.initial.trim(),
      rebuildsWhileTyping: false,
      child: SettingsPageScaffold(
        title: widget.title,
        onBack: () => unawaited(Navigator.of(context).maybePop()),
        trailing: ListenableBuilder(
          listenable: _controller,
          builder: (context, _) => SettingsHeaderAction(
            label: AppStringKeys.addMembersDone,
            enabled: _controller.text.trim().isNotEmpty,
            onTap: () => Navigator.of(context).pop(_controller.text),
          ),
        ),
        child: SettingsListView(
          children: [
            _surface(
              context,
              child: SettingsTextBox(
                controller: _controller,
                maxLength: widget.maxLength,
                minLines: widget.minLines,
                maxLines: 12,
                autofocus: true,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Widget _surface(BuildContext context, {required Widget child}) =>
    SettingsPanel(clipBehavior: Clip.antiAlias, child: child);

Widget _label(BuildContext context, String value) =>
    SettingsSectionHeader(value);

Widget _emptyState(
  BuildContext context, {
  required String title,
  required String detail,
  VoidCallback? onTap,
  String action = '',
}) => AppEmptyState(
  icon: HeroAppIcons.message,
  title: title,
  message: detail,
  action: action.isEmpty ? null : action,
  onAction: onTap,
);

Widget _navigationRow(
  BuildContext context, {
  required AppIconData icon,
  required Color color,
  required String title,
  required String subtitle,
  required VoidCallback onTap,
}) {
  return SettingsRow(
    title: title,
    subtitle: subtitle,
    leading: SettingsLeadingIcon(icon: icon),
    onTap: onTap,
  );
}

Widget _switchRow(
  BuildContext context, {
  required String title,
  required bool value,
  required ValueChanged<bool> onChanged,
}) => SettingsSwitchRow(title: title, value: value, onChanged: onChanged);

Widget _actionRow(
  BuildContext context, {
  required String title,
  required VoidCallback onTap,
}) => SettingsRow(
  title: title,
  titleColor: AppTheme.brand,
  showChevron: false,
  trailing: AppIcon(
    HeroAppIcons.plus,
    size: AppIconSize.lg,
    color: context.colors.textTertiary,
  ),
  onTap: onTap,
);

Widget _radioRow(
  BuildContext context, {
  required String title,
  required bool selected,
  required VoidCallback onTap,
}) => SettingsRow(
  title: title,
  showChevron: false,
  trailing: Container(
    width: 20,
    height: 20,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      border: Border.all(
        color: selected ? AppTheme.brand : context.colors.textTertiary,
        width: 1.5,
      ),
    ),
    alignment: Alignment.center,
    child: selected
        ? Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: AppTheme.brand,
              shape: BoxShape.circle,
            ),
          )
        : null,
  ),
  onTap: onTap,
);

Widget _dateRow(
  BuildContext context, {
  required String title,
  required DateTime value,
  required VoidCallback onTap,
}) => SettingsRow(
  title: title,
  value:
      '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')} '
      '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}',
  onTap: onTap,
);

Widget _shortcutPicker(
  BuildContext context, {
  required BusinessQuickReplyService service,
  required int value,
  required ValueChanged<int> onChanged,
}) {
  final c = context.colors;
  final shortcuts = service.shortcuts;
  if (shortcuts.isEmpty) {
    return _surface(
      context,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Text(
          AppStrings.t(AppStringKeys.businessToolsNoQuickRepliesAvailable),
          style: SettingsMetrics.title(c.textSecondary),
        ),
      ),
    );
  }
  final selected = shortcuts.any((item) => item.id == value)
      ? value
      : shortcuts.first.id;
  return _surface(
    context,
    child: _businessChoiceRow(
      context,
      label:
          '/${shortcuts.firstWhere((shortcut) => shortcut.id == selected).name}',
      onTap: () async {
        final next = await _businessChoiceSheet<int>(
          context,
          title: AppStrings.t(AppStringKeys.businessToolsQuickReply),
          selected: selected,
          choices: [
            for (final shortcut in shortcuts)
              (shortcut.id, '/${shortcut.name}'),
          ],
        );
        if (next != null) onChanged(next);
      },
    ),
  );
}

typedef _BusinessRightReader = bool Function(BusinessBotRightsDraft value);
typedef _BusinessRightWriter =
    BusinessBotRightsDraft Function(BusinessBotRightsDraft value, bool enabled);

class _BusinessBotRightEntry {
  const _BusinessBotRightEntry(this.label, this.read, this.write);

  final String label;
  final _BusinessRightReader read;
  final _BusinessRightWriter write;
}

final _botRightEntries = <_BusinessBotRightEntry>[
  _BusinessBotRightEntry(
    AppStringKeys.businessToolsRightReplyToMessages,
    (v) => v.canReply,
    (v, enabled) => v.copyWith(canReply: enabled),
  ),
  _BusinessBotRightEntry(
    AppStringKeys.businessToolsRightReadMessages,
    (v) => v.canReadMessages,
    (v, enabled) => v.copyWith(canReadMessages: enabled),
  ),
  _BusinessBotRightEntry(
    AppStringKeys.businessToolsRightDeleteSentMessages,
    (v) => v.canDeleteSentMessages,
    (v, enabled) => v.copyWith(canDeleteSentMessages: enabled),
  ),
  _BusinessBotRightEntry(
    AppStringKeys.businessToolsRightDeleteAllMessages,
    (v) => v.canDeleteAllMessages,
    (v, enabled) => v.copyWith(canDeleteAllMessages: enabled),
  ),
  _BusinessBotRightEntry(
    AppStringKeys.businessToolsRightEditAccountName,
    (v) => v.canEditName,
    (v, enabled) => v.copyWith(canEditName: enabled),
  ),
  _BusinessBotRightEntry(
    AppStringKeys.businessToolsRightEditAccountBio,
    (v) => v.canEditBio,
    (v, enabled) => v.copyWith(canEditBio: enabled),
  ),
  _BusinessBotRightEntry(
    AppStringKeys.businessToolsRightEditProfilePhoto,
    (v) => v.canEditProfilePhoto,
    (v, enabled) => v.copyWith(canEditProfilePhoto: enabled),
  ),
  _BusinessBotRightEntry(
    AppStringKeys.businessToolsRightEditUsername,
    (v) => v.canEditUsername,
    (v, enabled) => v.copyWith(canEditUsername: enabled),
  ),
  _BusinessBotRightEntry(
    AppStringKeys.businessToolsRightViewGiftsAndStars,
    (v) => v.canViewGiftsAndStars,
    (v, enabled) => v.copyWith(canViewGiftsAndStars: enabled),
  ),
  _BusinessBotRightEntry(
    AppStringKeys.businessToolsRightSellGifts,
    (v) => v.canSellGifts,
    (v, enabled) => v.copyWith(canSellGifts: enabled),
  ),
  _BusinessBotRightEntry(
    AppStringKeys.businessToolsRightChangeGiftSettings,
    (v) => v.canChangeGiftSettings,
    (v, enabled) => v.copyWith(canChangeGiftSettings: enabled),
  ),
  _BusinessBotRightEntry(
    AppStringKeys.businessToolsRightTransferOrUpgradeGifts,
    (v) => v.canTransferAndUpgradeGifts,
    (v, enabled) => v.copyWith(canTransferAndUpgradeGifts: enabled),
  ),
  _BusinessBotRightEntry(
    AppStringKeys.businessToolsRightTransferStars,
    (v) => v.canTransferStars,
    (v, enabled) => v.copyWith(canTransferStars: enabled),
  ),
  _BusinessBotRightEntry(
    AppStringKeys.businessToolsRightManageStories,
    (v) => v.canManageStories,
    (v, enabled) => v.copyWith(canManageStories: enabled),
  ),
];

extension<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
