//
//  topic_search_view.dart
//
//  Searches a group with topics: first the topics whose name matches, then the
//  messages of all of them, newest first. Picking a topic pops with its id.
//

import 'dart:async';

import 'package:flutter/material.dart';

import '../app/app_navigator.dart';
import '../chat/chat_view.dart';
import '../chat/messages/message_preview_label.dart';
import '../components/app_icons.dart';
import '../components/app_interactive_surface.dart';
import '../components/empty_state.dart';
import '../components/list_keyboard.dart';
import '../components/photo_avatar.dart';
import '../components/search_page_header.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/date_text.dart';

typedef _Sender = ({String name, TdFileRef? photo});

class TopicSearchView extends StatefulWidget {
  const TopicSearchView({super.key, required this.chat});

  final ChatSummary chat;

  @override
  State<TopicSearchView> createState() => _TopicSearchViewState();
}

class _TopicSearchViewState extends State<TopicSearchView> {
  static const _pageSize = 50;

  final _controller = TextEditingController();
  final _focus = FocusNode();
  final Map<int, _Sender> _senders = {};
  Timer? _debounce;
  List<({int id, String name})> _topics = const [];
  List<ChatMessage> _messages = const [];
  int _nextFrom = 0;
  bool _loading = false;
  bool _loadingMore = false;
  bool _failed = false;

  /// Bumped by every new search, so a late answer cannot replace a newer one.
  int _run = 0;

  String get _query => _controller.text.trim();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _changed(String _) {
    _debounce?.cancel();
    if (_query.isEmpty) {
      _run++;
      setState(() {
        _topics = const [];
        _messages = const [];
        _nextFrom = 0;
        _loading = _loadingMore = _failed = false;
      });
      return;
    }
    // Not "nothing found" while the answer is still on its way.
    setState(() => _loading = true);
    _debounce = Timer(const Duration(milliseconds: 300), _search);
  }

  Future<Map<String, dynamic>> _askMessages(String query, int from) =>
      TdClient.shared.query({
        '@type': 'searchChatMessages',
        'chat_id': widget.chat.id,
        'topic_id': null,
        'query': query,
        'sender_id': null,
        'from_message_id': from,
        'offset': 0,
        'limit': _pageSize,
        'filter': {'@type': 'searchMessagesFilterEmpty'},
      });

  List<ChatMessage> _messagesIn(Map<String, dynamic> answer) => [
    for (final raw
        in answer.objects('messages') ?? const <Map<String, dynamic>>[])
      if (TDParse.message(raw) case final message? when !message.isService)
        message,
  ];

  Future<void> _search() async {
    _debounce?.cancel();
    final query = _query;
    if (query.isEmpty) return;
    final run = ++_run;
    setState(() {
      _loading = true;
      _loadingMore = false;
      _failed = false;
    });
    try {
      final (topicAnswer, messageAnswer) = await (
        TdClient.shared.query({
          '@type': 'getForumTopics',
          'chat_id': widget.chat.id,
          'query': query,
          'offset_date': 0,
          'offset_message_id': 0,
          'offset_forum_topic_id': 0,
          'limit': 50,
        }),
        _askMessages(query, 0),
      ).wait;
      if (!mounted || run != _run) return;
      final topics = <({int id, String name})>[];
      for (final topic
          in topicAnswer.objects('topics') ?? const <Map<String, dynamic>>[]) {
        final info = topic.obj('info') ?? topic;
        final id = info.integer('forum_topic_id') ?? 0;
        final name = info.str('name') ?? '';
        if (id != 0 && name.isNotEmpty) topics.add((id: id, name: name));
      }
      final messages = _messagesIn(messageAnswer);
      setState(() {
        _topics = topics;
        _messages = messages;
        _nextFrom = messageAnswer.int64('next_from_message_id') ?? 0;
        _loading = false;
      });
      unawaited(_resolveSenders(messages));
    } catch (error) {
      debugPrint('Searching topics failed: $error');
      if (!mounted || run != _run) return;
      setState(() {
        _topics = const [];
        _messages = const [];
        _nextFrom = 0;
        _loading = false;
        _failed = true;
      });
    }
  }

  Future<void> _more() async {
    if (_loading || _loadingMore || _nextFrom == 0) return;
    final run = _run;
    setState(() => _loadingMore = true);
    try {
      final answer = await _askMessages(_query, _nextFrom);
      if (!mounted || run != _run) return;
      final messages = _messagesIn(answer);
      setState(() {
        _messages = [..._messages, ...messages];
        _nextFrom = answer.int64('next_from_message_id') ?? 0;
        _loadingMore = false;
      });
      unawaited(_resolveSenders(messages));
    } catch (_) {
      // Scrolling again asks again.
      if (mounted && run == _run) setState(() => _loadingMore = false);
    }
  }

  Future<void> _resolveSenders(List<ChatMessage> messages) async {
    final missing = {
      for (final message in messages)
        if (message.senderId case final id?
            when id != 0 && !_senders.containsKey(id))
          id,
    };
    await Future.wait([
      for (final id in missing)
        () async {
          try {
            if (id > 0) {
              final user = await TdClient.shared.query({
                '@type': 'getUser',
                'user_id': id,
              });
              _senders[id] = (
                name: TDParse.userName(user),
                photo: TDParse.smallPhoto(user.obj('profile_photo')),
              );
            } else {
              final chat = await TdClient.shared.query({
                '@type': 'getChat',
                'chat_id': id,
              });
              _senders[id] = (
                name: chat.str('title') ?? '',
                photo: TDParse.smallPhoto(chat.obj('photo')),
              );
            }
          } catch (_) {
            // The message is still worth showing without a name.
          }
        }(),
    ]);
    if (mounted) setState(() {});
  }

  void _openMessage(ChatMessage message) => unawaited(
    pushAppChatRoute(
      context,
      AppChatPageRoute(
        builder: (_) => ChatView(
          chatId: widget.chat.id,
          title: widget.chat.title,
          initialMessageId: message.id,
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: context.colors.background,
    body: Column(
      children: [
        SearchPageHeader(
          controller: _controller,
          focusNode: _focus,
          hintText: AppStringKeys.topicChatSearch,
          onChanged: _changed,
          onSubmitted: (_) => _search(),
          onBack: () => Navigator.of(context).pop(),
        ),
        Expanded(child: _body(context.colors)),
      ],
    ),
  );

  Widget _hint(AppColors c, String key) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(
        AppStrings.t(key),
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 14, color: c.textSecondary),
      ),
    ),
  );

  Widget _body(AppColors c) {
    if (_query.isEmpty) return _hint(c, AppStringKeys.topicSearchPrompt);
    if (_failed) return AppEmptyState.failed(onRetry: _search);
    if (_topics.isEmpty && _messages.isEmpty) {
      return _loading
          ? const Center(child: AppActivityIndicator(size: 24))
          : _hint(c, AppStringKeys.topicSearchNothing);
    }
    final rows = <Widget>[
      if (_topics.isNotEmpty) _heading(c, AppStringKeys.groupAdminTopics),
      for (final topic in _topics) _topicRow(c, topic),
      if (_messages.isNotEmpty) _heading(c, AppStringKeys.searchTabMessages),
      for (final message in _messages) _messageRow(c, message),
      if (_loadingMore)
        const SizedBox(
          height: 52,
          child: Center(child: AppActivityIndicator(size: 18)),
        ),
    ];
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.metrics.extentAfter < 600) unawaited(_more());
        return false;
      },
      child: ListKeyboard(
        field: _focus,
        child: ListView.builder(
          padding: const EdgeInsets.only(bottom: 16),
          itemCount: rows.length,
          itemBuilder: (_, index) => rows[index],
        ),
      ),
    );
  }

  Widget _heading(AppColors c, String key) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
    child: Text(
      AppStrings.t(key),
      style: TextStyle(fontSize: 13, color: c.textSecondary),
    ),
  );

  Widget _topicRow(AppColors c, ({int id, String name}) topic) =>
      ListKeyboardRow(
        id: 'topic-${topic.id}',
        child: AppInteractiveSurface(
          semanticLabel: topic.name,
          onTap: () => Navigator.of(context).pop(topic.id),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                SizedBox(
                  width: 38,
                  child: AppIcon(
                    HeroAppIcons.hashtag,
                    size: 20,
                    color: AppTheme.brand,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    topic.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 15, color: c.textPrimary),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

  Widget _messageRow(AppColors c, ChatMessage message) {
    final sender = _senders[message.senderId];
    final name = sender?.name ?? '';
    return ListKeyboardRow(
      id: message.id,
      child: AppInteractiveSurface(
        onTap: () => _openMessage(message),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PhotoAvatar(title: name, photo: sender?.photo, size: 38),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: c.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          DateText.listLabel(message.date),
                          style: TextStyle(fontSize: 12, color: c.textTertiary),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      message.text.trim().isEmpty
                          ? messagePreviewLabel(message)
                          : message.text.trim(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, color: c.textSecondary),
                    ),
                  ],
                ),
              ),
              if (message.image != null) ...[
                const SizedBox(width: 12),
                SizedBox.square(
                  dimension: 44,
                  child: TDImage(
                    photo: message.image,
                    cornerRadius: AppRadius.sm,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
