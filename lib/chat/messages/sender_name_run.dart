import '../../tdlib/td_models.dart';

/// Whether [messages] at [index] should paint the sender's name above its
/// bubble in a group transcript.
///
/// Groups draw the author once per run: consecutive messages from the same
/// sender share one header, and a date/time gap, a service message, or a change
/// of sender starts a new run. A message from us never carries a group header.
///
/// A channel post always carries the channel's name — every post, not one per
/// run: the transcript is the channel's own feed, and dropping the name from
/// consecutive posts left bare bubbles the reference client never draws.
bool showsSenderNameForMessage({
  required List<ChatMessage> messages,
  required int index,
  required bool isGroup,
  required int separatorGap,
  bool isChannel = false,
}) {
  if (!isGroup || index < 0 || index >= messages.length) return false;
  final message = messages[index];
  if (isChannel) {
    return !message.isService &&
        (message.senderName != null || message.senderIsChat);
  }
  if (message.isOutgoing || message.senderName == null) return false;
  if (index == 0) return true;
  final previous = messages[index - 1];
  if (message.date - previous.date > separatorGap) return true;
  if (message.forumTopicId != previous.forumTopicId) return true;
  if (previous.isService || previous.isOutgoing) return true;
  final previousSender = previous.senderId;
  final sender = message.senderId;
  if (previousSender != null && sender != null) {
    return previousSender != sender;
  }
  return previous.senderName != message.senderName;
}

/// Whether [messages] at [index] should paint the sender's avatar beside its
/// bubble.
///
/// Every message carries its sender's face — both directions, every chat kind.
/// The reference client never suppresses an avatar because the previous row
/// came from the same person: a run of messages from one member keeps the
/// portrait column filled instead of leaving a tall blank lane. (The NAME
/// still paints once per run; only the avatar repeats.)
bool showsAvatarForMessage({
  required List<ChatMessage> messages,
  required int index,
  required int separatorGap,
}) {
  if (index < 0 || index >= messages.length) return false;
  return !messages[index].isService;
}
