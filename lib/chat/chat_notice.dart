//
//  chat_notice.dart
//
//  What Telegram suggests doing about a chat and what is going on in it, for
//  the bars above its messages.
//

import '../tdlib/json_helpers.dart';

class ChatNotices {
  const ChatNotices({
    this.actionBar,
    this.isBlocked = false,
    this.joinRequestCount = 0,
    this.videoChatId = 0,
  });

  factory ChatNotices.fromChat(Map<String, dynamic> chat) => ChatNotices(
    actionBar: chat.obj('action_bar'),
    isBlocked: _isBlocked(chat),
    joinRequestCount: _joinRequests(chat),
    videoChatId: _videoChat(chat),
  );

  /// Telegram's `ChatActionBar`: report, block or add a stranger, and so on.
  final Map<String, dynamic>? actionBar;
  final bool isBlocked;

  /// People waiting to be let in; only administrators get a number.
  final int joinRequestCount;

  /// The group call that is running with somebody in it, otherwise 0.
  final int videoChatId;

  bool get canUnarchive => actionBar?.boolean('can_unarchive') ?? false;

  static bool _isBlocked(Map<String, dynamic> value) =>
      value.obj('block_list')?.type == 'blockListMain';

  static int _joinRequests(Map<String, dynamic> value) =>
      value.obj('pending_join_requests')?.integer('total_count') ?? 0;

  static int _videoChat(Map<String, dynamic> value) {
    final call = value.obj('video_chat');
    return (call?.boolean('has_participants') ?? false)
        ? call?.integer('group_call_id') ?? 0
        : 0;
  }

  static const updateTypes = {
    'updateChatActionBar',
    'updateChatBlockList',
    'updateChatPendingJoinRequests',
    'updateChatVideoChat',
  };

  /// These notices after [update], one of [updateTypes].
  ChatNotices after(Map<String, dynamic> update) => switch (update.type) {
    'updateChatActionBar' => _with(actionBar: () => update.obj('action_bar')),
    'updateChatBlockList' => _with(isBlocked: _isBlocked(update)),
    'updateChatPendingJoinRequests' => _with(
      joinRequestCount: _joinRequests(update),
    ),
    'updateChatVideoChat' => _with(videoChatId: _videoChat(update)),
    _ => this,
  };

  ChatNotices withoutActionBar() => _with(actionBar: () => null);

  ChatNotices _with({
    Map<String, dynamic>? Function()? actionBar,
    bool? isBlocked,
    int? joinRequestCount,
    int? videoChatId,
  }) => ChatNotices(
    actionBar: actionBar == null ? this.actionBar : actionBar(),
    isBlocked: isBlocked ?? this.isBlocked,
    joinRequestCount: joinRequestCount ?? this.joinRequestCount,
    videoChatId: videoChatId ?? this.videoChatId,
  );
}
