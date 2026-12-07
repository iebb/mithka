//
//  audio_search_view.dart
//
//  Telegram audio search for the composer 音频 action. Uses TDLib's global
//  searchMessages + searchMessagesFilterAudio, then copies the selected audio
//  message into the current chat.
//

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:mithka/l10n/app_localizations.dart';
import '../../app/ipad_window_chrome.dart';
import '../../components/app_icons.dart';
import '../../components/photo_avatar.dart';
import '../../components/settings_window_chrome.dart';
import '../../components/toast.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_models.dart';
import '../../theme/app_theme.dart';
import '../../theme/date_text.dart';

class AudioSearchView extends StatefulWidget {
  const AudioSearchView({
    super.key,
    this.onSend,
    this.onPickLocal,
    this.onPickLocalInWindow,
    this.onClose,
    this.initialQuery = '',
    this.selectOnly = false,
    this.showBackButton = true,
  });

  final Future<void> Function(int sourceChatId, ChatMessage message)? onSend;
  final Future<void> Function()? onPickLocal;
  final Future<bool> Function()? onPickLocalInWindow;
  final Future<void> Function()? onClose;
  final String initialQuery;
  final bool selectOnly;
  final bool showBackButton;

  @override
  State<AudioSearchView> createState() => _AudioSearchViewState();
}

class _AudioResult {
  _AudioResult({required this.sourceChatId, required this.message});
  final int sourceChatId;
  final ChatMessage message;
}

class _SourceInfo {
  const _SourceInfo(this.title, this.photo);
  final String title;
  final TdFileRef? photo;
}

class _AudioSearchViewState extends State<AudioSearchView> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  final TdClient _client = TdClient.shared;
  final Map<int, _SourceInfo> _sources = {};
  Timer? _debounce;
  String _query = '';
  bool _loading = false;
  bool _pickingLocal = false;
  int? _sendingMessageId;
  List<_AudioResult> _results = [];

  @override
  void initState() {
    super.initState();
    final initial = widget.initialQuery.trim();
    if (initial.isNotEmpty) {
      _controller.text = initial;
      _query = initial;
      unawaited(_search(initial));
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.selectOnly && initial.isNotEmpty) return;
      _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    setState(() => _query = value);
    _debounce?.cancel();
    final q = value.trim();
    if (q.isEmpty) {
      setState(() {
        _loading = false;
        _results = [];
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 350), () => _search(q));
  }

  Future<void> _search(String q) async {
    setState(() => _loading = true);
    try {
      final res = await _client.query({
        '@type': 'searchMessages',
        'chat_list': {'@type': 'chatListMain'},
        'query': q,
        'offset_date': 0,
        'offset_chat_id': 0,
        'offset_message_id': 0,
        'limit': 50,
        'filter': {'@type': 'searchMessagesFilterAudio'},
        'min_date': 0,
        'max_date': 0,
      });
      final raw = res.objects('messages') ?? const <Map<String, dynamic>>[];
      final results = <_AudioResult>[];
      for (final object in raw) {
        final sourceChatId = object.int64('chat_id');
        final message = TDParse.message(object);
        if (sourceChatId == null || message == null || message.music == null) {
          continue;
        }
        results.add(_AudioResult(sourceChatId: sourceChatId, message: message));
      }
      for (final r in results.take(12)) {
        unawaited(_resolveSource(r.sourceChatId));
      }
      if (!mounted || q != _query.trim()) return;
      setState(() {
        _results = results;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
      showToast(context, AppStrings.t(AppStringKeys.audioSearchFailed));
    }
  }

  Future<void> _resolveSource(int chatId) async {
    if (_sources.containsKey(chatId)) return;
    try {
      final chat = await _client.query({'@type': 'getChat', 'chat_id': chatId});
      final info = _SourceInfo(
        chat.str('title') ?? AppStrings.t(AppStringKeys.audioSearchChatTab),
        TDParse.smallPhoto(chat.obj('photo')),
      );
      if (!mounted) return;
      setState(() => _sources[chatId] = info);
    } catch (_) {}
  }

  Future<void> _send(_AudioResult result) async {
    if (widget.selectOnly) {
      Navigator.of(context).pop((result.sourceChatId, result.message));
      return;
    }
    final send = widget.onSend;
    if (send == null) return;
    if (_sendingMessageId != null) return;
    setState(() => _sendingMessageId = result.message.id);
    try {
      await send(result.sourceChatId, result.message);
      if (mounted) await _close();
    } catch (_) {
      if (!mounted) return;
      setState(() => _sendingMessageId = null);
      showToast(
        context,
        AppStrings.t(AppStringKeys.audioSearchSendAudioFailed),
      );
    }
  }

  Future<void> _pickLocal() async {
    final inWindowAction = widget.onPickLocalInWindow;
    if (inWindowAction != null) {
      if (_pickingLocal) return;
      setState(() => _pickingLocal = true);
      try {
        final sent = await inWindowAction();
        if (mounted && sent) await _close();
      } catch (_) {
        if (mounted) {
          showToast(
            context,
            AppStrings.t(AppStringKeys.audioSearchSendAudioFailed),
          );
        }
      } finally {
        if (mounted) setState(() => _pickingLocal = false);
      }
      return;
    }
    final action = widget.onPickLocal;
    if (action == null) return;
    Navigator.of(context).pop();
    await action();
  }

  Future<void> _close() async {
    final close = widget.onClose;
    if (close != null) {
      await close();
      return;
    }
    if (mounted) await Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: c.background,
      body: Column(
        children: [
          _header(),
          Expanded(child: _body()),
        ],
      ),
    );
  }

  Widget _header() {
    final c = context.colors;
    return Container(
      padding: headerChromePaddingOf(context),
      decoration: BoxDecoration(
        color: c.navBar,
        border: Border(bottom: BorderSide(color: c.divider, width: 0.5)),
      ),
      child: SizedBox(
        height: 50,
        child: Stack(
          children: [
            // The header's own empty chrome carries the drag the missing
            // title bar used to provide. It sits behind the row, so the
            // search field keeps every gesture of its own.
            Positioned.fill(
              child: settingsWindowDragRegion(context, const SizedBox.expand()),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                children: [
                  if (widget.showBackButton)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => unawaited(_close()),
                      child: Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: AppIcon(
                          HeroAppIcons.chevronLeft,
                          size: 22,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                  Expanded(child: _searchField()),
                  if (widget.onPickLocal != null ||
                      widget.onPickLocalInWindow != null) ...[
                    const SizedBox(width: 10),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _pickingLocal ? null : _pickLocal,
                      child: AppIcon(
                        HeroAppIcons.folder,
                        size: 21,
                        color: AppTheme.brand,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _searchField() {
    final c = context.colors;
    return Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: c.searchFill,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          AppIcon(
            HeroAppIcons.magnifyingGlass,
            size: 15,
            color: c.textTertiary,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: TextField(
              controller: _controller,
              focusNode: _focus,
              autocorrect: false,
              textInputAction: TextInputAction.search,
              style: TextStyle(fontSize: 15, color: c.textPrimary),
              decoration: InputDecoration(
                hintText: AppStrings.t(
                  AppStringKeys.audioSearchTelegramAudioTitle,
                ),
                border: InputBorder.none,
                isCollapsed: true,
              ),
              onChanged: _onChanged,
              onSubmitted: (v) => _search(v.trim()),
            ),
          ),
          if (_query.isNotEmpty)
            GestureDetector(
              onTap: () {
                _controller.clear();
                _onChanged('');
              },
              child: AppIcon(
                HeroAppIcons.xmark,
                size: 16,
                color: c.textTertiary,
              ),
            ),
        ],
      ),
    );
  }

  Widget _body() {
    final c = context.colors;
    if (_loading && _results.isEmpty) {
      return const Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator.adaptive(strokeWidth: 2),
        ),
      );
    }
    if (_query.trim().isEmpty) {
      return Center(
        child: Text(
          AppStrings.t(AppStringKeys.audioSearchPlaceholder),
          style: TextStyle(fontSize: 14, color: c.textSecondary),
        ),
      );
    }
    if (_results.isEmpty) {
      return Center(
        child: Text(
          AppStrings.t(AppStringKeys.audioSearchNoResults),
          style: TextStyle(fontSize: 14, color: c.textSecondary),
        ),
      );
    }
    return ListView.builder(
      padding: EdgeInsets.zero,
      itemCount: _results.length,
      itemBuilder: (context, index) => _row(_results[index]),
    );
  }

  Widget _row(_AudioResult result) {
    final c = context.colors;
    final music = result.message.music!;
    final source = _sources[result.sourceChatId];
    final sending = _sendingMessageId == result.message.id;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: sending ? null : () => _send(result),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: c.background,
          border: Border(bottom: BorderSide(color: c.divider, width: 0.5)),
        ),
        child: Row(
          children: [
            _cover(music.cover),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    music.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: c.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    (music.performer ?? '').trim().isEmpty
                        ? DateText.listLabel(result.message.date)
                        : music.performer!.trim(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: c.textSecondary),
                  ),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      PhotoAvatar(
                        title:
                            source?.title ??
                            AppStrings.t(AppStringKeys.audioSearchChatTab),
                        photo: source?.photo,
                        size: 16,
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          source?.title ??
                              AppStrings.t(
                                AppStringKeys.audioSearchFetchingSource,
                              ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: c.textTertiary),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            sending
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator.adaptive(strokeWidth: 2),
                  )
                : AppIcon(
                    HeroAppIcons.paperPlane,
                    size: 19,
                    color: AppTheme.brand,
                  ),
          ],
        ),
      ),
    );
  }

  Widget _cover(TdFileRef? cover) {
    final c = context.colors;
    if (cover != null) {
      return SizedBox(width: 48, height: 48, child: TDImage(photo: cover));
    }
    return Container(
      width: 48,
      height: 48,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AppTheme.brand.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadius.control),
      ),
      child: AppIcon(
        HeroAppIcons.compactDisc,
        size: 25,
        color: c.textSecondary,
      ),
    );
  }
}
