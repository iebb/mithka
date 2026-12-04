import '../tdlib/td_models.dart';

/// TDLib exposes yet-unsent messages with a normal positive ID plus
/// `sending_state`; the state, not the ID sign, is authoritative.
bool isPendingChatMessage(ChatMessage message) => message.isSending;

/// Server history follows TDLib message IDs. A pending outgoing message still
/// has a temporary ID, so compare it by its displayed send time instead of
/// forcing it after every server message. That keeps a 10:52 live update below
/// outgoing messages shown at 10:51 while upload/send completion is pending.
int compareChatMessagesChronologically(ChatMessage a, ChatMessage b) {
  if (isPendingChatMessage(a) || isPendingChatMessage(b)) {
    final byDate = a.date.compareTo(b.date);
    if (byDate != 0) return byDate;
  }
  return a.id.compareTo(b.id);
}

/// Highest server-assigned ID, ignoring local pending messages.
int latestServerMessageId(Iterable<ChatMessage> messages) {
  var latest = 0;
  for (final message in messages) {
    if (!isPendingChatMessage(message) &&
        message.id > 0 &&
        message.id > latest) {
      latest = message.id;
    }
  }
  return latest;
}

/// Latest server ID visible to the transcript, falling back to the complete
/// loaded window when filtering leaves only local pending messages.
int latestServerMessageReadBoundary({
  required Iterable<ChatMessage> visibleMessages,
  required Iterable<ChatMessage> allMessages,
}) {
  final visible = latestServerMessageId(visibleMessages);
  return visible > 0 ? visible : latestServerMessageId(allMessages);
}

/// Pending local sends cannot have been acknowledged by the peer yet.
bool isOutgoingServerMessageRead({
  required ChatMessage message,
  required int lastReadOutboxId,
}) {
  return message.isOutgoing &&
      !message.isSending &&
      message.id > 0 &&
      message.id <= lastReadOutboxId;
}

/// Only an empty remote history page proves that no older page exists.
bool confirmsOlderHistoryExhausted({required bool onlyLocal}) {
  return !onlyLocal;
}

/// An empty remote latest page (from the newest message, no offset) for a
/// window holding no server messages proves the chat has no history yet, so
/// the window already reaches the latest edge and live messages can join it.
/// A local-cache miss proves nothing, and anchored or session-restored
/// windows keep their own latest-edge bookkeeping.
bool confirmsEmptyChatReachesLatest({
  required bool onlyLocal,
  required int fromMessageId,
  required int offset,
  required bool anchoredHistory,
  required bool restoredFromSession,
  required int windowLatestServerMessageId,
}) {
  return !onlyLocal &&
      fromMessageId == 0 &&
      offset == 0 &&
      !anchoredHistory &&
      !restoredFromSession &&
      windowLatestServerMessageId <= 0;
}

/// Chat-list preview / cold local cache often yields a single bubble. Windows
/// thinner than this must await a remote page before the transcript is marked
/// ready, otherwise the UI settles on the preview until the user scrolls.
const kThinInitialHistoryMessageCount = 12;

bool isThinInitialHistoryWindow(int messageCount) =>
    messageCount > 0 && messageCount < kThinInitialHistoryMessageCount;

/// Caught-up chats should open on the latest window. Around-last-read is only
/// for chats that still have unread inbox messages.
bool shouldLoadInitialHistoryAroundLastRead({
  required bool openAtLatest,
  required int lastReadInboxId,
  required int unreadCount,
}) => !openAtLatest && lastReadInboxId > 0 && unreadCount > 0;

List<ChatMessage> mergeChatMessages(
  Iterable<ChatMessage> current,
  Iterable<ChatMessage> incoming, {
  Set<int> ignoredMessageIds = const <int>{},
}) {
  final byId = {for (final message in current) message.id: message};
  for (final message in incoming) {
    if (ignoredMessageIds.contains(message.id)) continue;
    final existing = byId[message.id];
    if (existing != null) {
      message.isSendAcknowledged = existing.isSendAcknowledged;
      if (message.localEchoId == 0) {
        message.localEchoId = existing.localEchoId;
      }
      message.senderName ??= existing.senderName;
      message.senderIsChat = message.senderIsChat || existing.senderIsChat;
      message.senderPhoto ??= existing.senderPhoto;
      message.senderRole ??= existing.senderRole;
      message.senderTitle ??= existing.senderTitle;
      if (message.senderId == existing.senderId && existing.senderIsDeleted) {
        message.senderIsDeleted = true;
      }
      if (message.replyToMessageId == existing.replyToMessageId &&
          message.replyToChatId == existing.replyToChatId) {
        message.replyToSender ??= existing.replyToSender;
        if (!message.isContentRestricted) {
          // A restriction-redacted refresh withdraws the quoted content: the
          // cached quote text/entities must go with the image, not survive.
          message.replyToPreview ??= existing.replyToPreview;
          message.replyToDate ??= existing.replyToDate;
          if (message.replyToEntities.isEmpty) {
            message.replyToEntities = existing.replyToEntities;
          }
          message.replyToImage ??= existing.replyToImage;
          message.replyToImageWidth ??= existing.replyToImageWidth;
          message.replyToImageHeight ??= existing.replyToImageHeight;
          // A refresh is parsed from raw TDLib and carries no resolved quote
          // styling. Losing it here made a reply-to-me marker flip between my
          // name colour and the theme fallback whenever history or an edit
          // replaced the message object.
          message.replyToIsOwnMessage =
              message.replyToIsOwnMessage || existing.replyToIsOwnMessage;
          if (message.replyToSenderId == 0) {
            message.replyToSenderId = existing.replyToSenderId;
          }
          if (message.replyToSenderAccentColorId < 0) {
            message.replyToSenderAccentColorId =
                existing.replyToSenderAccentColorId;
          }
          if (message.replyToSenderBackgroundEmojiId == 0) {
            message.replyToSenderBackgroundEmojiId =
                existing.replyToSenderBackgroundEmojiId;
          }
          if (message.replyToSenderEmojiStatusId == 0) {
            message.replyToSenderEmojiStatusId =
                existing.replyToSenderEmojiStatusId;
          }
          message.replyToSenderIsPremium =
              message.replyToSenderIsPremium || existing.replyToSenderIsPremium;
        }
      }
      message.forwardOrigin ??= existing.forwardOrigin;
      if (!message.isContentRestricted &&
          message.viaBotUserId != null &&
          message.viaBotUserId! > 0 &&
          message.viaBotUserId == existing.viaBotUserId) {
        message.viaBotUsername ??= existing.viaBotUsername;
      }
      if (!message.commentThreadMetadataKnown &&
          existing.commentThreadMetadataKnown) {
        message.hasCommentThread = existing.hasCommentThread;
        message.commentCount = existing.commentCount;
        message.lastCommentMessageId = existing.lastCommentMessageId;
        message.commentThreadMetadataKnown = true;
      }
    }
    byId[message.id] = message;
  }
  return byId.values.toList()..sort(compareChatMessagesChronologically);
}

/// Applies the result of a history request that was started while live message
/// updates could still arrive.
///
/// A foreground/background hydration request must merge into the visible
/// transcript. An explicit jump may replace the old window, but still keeps
/// messages that arrived after the request began so its late response cannot
/// erase live updates.
List<ChatMessage> mergeChatHistoryWindow({
  required Iterable<ChatMessage> currentAtRequestStart,
  required Iterable<ChatMessage> currentAtCompletion,
  required Iterable<ChatMessage> fetched,
  required bool replaceCurrentWindow,
  bool preserveLiveArrivals = true,
  Set<int> ignoredMessageIds = const <int>{},
}) {
  if (!replaceCurrentWindow) {
    return mergeChatMessages(
      currentAtCompletion,
      fetched,
      ignoredMessageIds: ignoredMessageIds,
    );
  }

  final startingIds = currentAtRequestStart
      .map((message) => message.id)
      .toSet();
  final liveArrivals = preserveLiveArrivals
      ? currentAtCompletion.where(
          (message) => !startingIds.contains(message.id),
        )
      : const <ChatMessage>[];
  return mergeChatMessages(
    fetched,
    liveArrivals,
    ignoredMessageIds: ignoredMessageIds,
  );
}

/// Whether a live message can be appended without creating a disconnected
/// transcript (an older history window followed directly by the newest item).
bool shouldMergeLiveMessageIntoChatWindow({
  required bool historyReachesLatest,
}) => historyReachesLatest;

/// Media kinds that have a dedicated multi-item presentation in the chat
/// transcript. Telegram permits photos/videos to share an album, while
/// documents form document-only albums.
enum ChatMediaAlbumKind { visual, document }

ChatMediaAlbumKind? chatMediaAlbumKind(ChatMessage message) {
  if (message.isService || message.isContentRestricted) return null;
  if (message.isAlbumVisualMedia) return ChatMediaAlbumKind.visual;
  if (message.contentType == 'messageDocument' && message.document != null) {
    return ChatMediaAlbumKind.document;
  }
  return null;
}

/// Whether two adjacent messages are members of the same renderable TDLib
/// media album. A non-zero `media_album_id` is authoritative; timestamps alone
/// must never merge unrelated files sent consecutively.
bool areMessagesInSameMediaAlbum(ChatMessage previous, ChatMessage next) {
  final previousKind = chatMediaAlbumKind(previous);
  if (previousKind == null || previousKind != chatMediaAlbumKind(next)) {
    return false;
  }
  if (previous.isOutgoing != next.isOutgoing) return false;
  if (previous.senderId != next.senderId) return false;
  return previous.mediaAlbumId != 0 &&
      previous.mediaAlbumId == next.mediaAlbumId;
}
