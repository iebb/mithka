import 'package:flutter/widgets.dart';

enum ChatBottomIndicator { none, newMessages, jumpToBottom }

enum ChatNewMessagesControlPlacement { hidden, top, bottom }

const unreadChatSummaryMinimumUnreadMessages = 100;

/// A live-arrival badge counts messages outside the captured summary range.
bool shouldShowUnreadChatSummaryAttachment({
  required int capturedUnreadRemaining,
  required bool showingLiveUnread,
  required bool summaryEnabled,
  required bool providerAvailable,
}) =>
    summaryEnabled &&
    providerAvailable &&
    !showingLiveUnread &&
    capturedUnreadRemaining >= unreadChatSummaryMinimumUnreadMessages;

/// Keeps the unread-message badge mounted while the optional AI attachment is
/// enabled or disabled. A stable badge subtree avoids coupling the core unread
/// affordance to AI configuration changes.
class ChatNewMessagesControlShell extends StatelessWidget {
  const ChatNewMessagesControlShell({
    super.key,
    required this.unreadBadge,
    this.aiAttachment,
    this.minimumAttachmentHeight = 40,
  });

  static const unreadBadgeKey = ValueKey('chatUnreadMessagesBadge');
  static const aiAttachmentKey = ValueKey('chatUnreadMessagesAiAttachment');

  final Widget unreadBadge;
  final Widget? aiAttachment;
  final double minimumAttachmentHeight;

  @override
  Widget build(BuildContext context) {
    final attachment = aiAttachment;
    final badge = KeyedSubtree(key: unreadBadgeKey, child: unreadBadge);
    if (attachment == null) return badge;

    return Stack(
      alignment: Alignment.centerRight,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(minHeight: minimumAttachmentHeight),
          child: Align(widthFactor: 1, heightFactor: 1, child: badge),
        ),
        Positioned(
          right: 0,
          child: KeyedSubtree(key: aiAttachmentKey, child: attachment),
        ),
      ],
    );
  }
}

ChatBottomIndicator chatBottomIndicator({
  required bool isScrolledUp,
  required bool hasNewMessages,
}) {
  if (!isScrolledUp) return ChatBottomIndicator.none;
  return hasNewMessages
      ? ChatBottomIndicator.newMessages
      : ChatBottomIndicator.jumpToBottom;
}

ChatNewMessagesControlPlacement chatNewMessagesControlPlacement({
  required bool isScrolledUp,
  required bool hasNewMessages,
  required bool isEntryUnread,
}) {
  if (!hasNewMessages) return ChatNewMessagesControlPlacement.hidden;
  if (isScrolledUp) return ChatNewMessagesControlPlacement.bottom;
  return isEntryUnread
      ? ChatNewMessagesControlPlacement.top
      : ChatNewMessagesControlPlacement.hidden;
}

/// Where the page-down control sends the reader, the reference client's
/// `onPageDownClicked`: the return target recorded by the last in-transcript
/// jump while the arrow is on screen, the newest message otherwise.
///
/// The reference client ties that target to the button itself — `returnToMessageId` is
/// zeroed by `updatePagedownButtonVisibility` whenever the button hides — so a
/// target can never outlive the arrow. Deciding from the arrow's own
/// visibility keeps a target recorded before the reader went back to the
/// newest message from hijacking a later tap.
enum ChatPageDownTarget { returnTarget, newest }

ChatPageDownTarget chatPageDownTarget({
  required bool buttonVisible,
  required bool hasReturnTarget,
}) => buttonVisible && hasReturnTarget
    ? ChatPageDownTarget.returnTarget
    : ChatPageDownTarget.newest;

/// Buffers only message IDs received through TDLib's `updateNewMessage` path.
/// History pages loaded while restoring a saved scroll position must never be
/// mistaken for live arrivals.
class ChatLiveMessageBuffer {
  final Set<int> _messageIds = <int>{};

  bool add(int messageId) => _messageIds.add(messageId);

  List<int> takeAll() {
    if (_messageIds.isEmpty) return const <int>[];
    final result = _messageIds.toList(growable: false);
    _messageIds.clear();
    return result;
  }
}

/// Live incoming IDs that were appended to the currently loaded transcript.
///
/// A null previous newest ID means the chat previously had no server message;
/// the first live arrival must still be surfaced if auto-follow is suppressed.
List<int> appendedLiveIncomingMessageIds({
  required int? previousNewestMessageId,
  required Iterable<int> liveIncomingMessageIds,
  required Iterable<int> currentMessageIds,
}) {
  final currentIds = currentMessageIds.toSet();
  return liveIncomingMessageIds
      .where(
        (id) =>
            (previousNewestMessageId == null || id > previousNewestMessageId) &&
            currentIds.contains(id),
      )
      .toList(growable: false);
}

/// Live outgoing IDs that were appended to the currently loaded transcript.
///
/// An own send first lands as a local echo carrying TDLib's temporary id,
/// which comes from a separate counter and can sit far BELOW the newest server
/// id — ordering cannot tell it apart from an old message, so presence in the
/// loaded window is the whole test. A message sent from another device is the
/// same event with a server id, and takes the same path.
List<int> appendedLiveOutgoingMessageIds({
  required Iterable<int> liveOutgoingMessageIds,
  required Iterable<int> currentMessageIds,
}) {
  final currentIds = currentMessageIds.toSet();
  return liveOutgoingMessageIds
      .where(currentIds.contains)
      .toList(growable: false);
}

/// Returns the earliest loaded incoming message beyond a captured read
/// boundary. The boundary must be the value from when the chat opened: TDLib
/// advances its live boundary as soon as the latest messages are marked read.
int? firstUnreadMessageIdAfterBoundary({
  required Iterable<int> incomingMessageIds,
  required int lastReadInboxId,
}) {
  int? earliest;
  for (final messageId in incomingMessageIds) {
    if (messageId <= lastReadInboxId) continue;
    if (earliest == null || messageId < earliest) earliest = messageId;
  }
  return earliest;
}

/// Whether [messageId] belonged to the unread range captured when the chat
/// entry state was recorded. The upper bound prevents later auto-followed
/// arrivals from consuming the fixed entry unread count after their live-ID
/// marker has already been cleared.
bool isCapturedEntryUnreadMessage({
  required int messageId,
  required int lastReadInboxId,
  required int latestMessageId,
}) => messageId > lastReadInboxId && messageId <= latestMessageId;

/// Whether a transcript row begins the unread range captured when the chat
/// opened. Live TDLib read updates must not be used here: viewing the row can
/// advance the live boundary while the divider is still on screen.
bool isCapturedUnreadDividerMessage({
  required int entryUnreadCount,
  required int? firstUnreadMessageId,
  required int messageId,
  required bool isIncoming,
  required bool isService,
  required int lastReadInboxId,
  required int latestMessageId,
}) {
  if (entryUnreadCount <= 0 ||
      firstUnreadMessageId == null ||
      messageId != firstUnreadMessageId ||
      !isIncoming ||
      isService) {
    return false;
  }
  if (!isCapturedEntryUnreadMessage(
    messageId: messageId,
    lastReadInboxId: lastReadInboxId,
    latestMessageId: latestMessageId,
  )) {
    return false;
  }
  return true;
}

int resolveCapturedEntryLatestMessageId({
  required int knownLatestMessageId,
  required int loadedLatestMessageId,
}) => knownLatestMessageId > 0 ? knownLatestMessageId : loadedLatestMessageId;

class ChatUnreadProgress {
  final Set<int> _seenInitialMessageIds = <int>{};
  final Set<int> _liveMessageIds = <int>{};
  final Set<int> _reportedVisibleMessageIds = <int>{};

  /// Set once the reader has caught up with the newest message and the unread
  /// range captured at chat open is spent. The reference client zeroes its page-down
  /// counter (`newUnreadMessageCount`) as soon as the list reaches the bottom,
  /// so a count captured at open must never come back afterwards.
  bool _entryRemainderCleared = false;

  bool get entryRemainderCleared => _entryRemainderCleared;

  int get liveCount => _liveMessageIds.length;

  int initialRemaining({required int entryUnreadCount}) =>
      _entryRemainderCleared
      ? 0
      : (entryUnreadCount - _seenInitialMessageIds.length).clamp(0, 1 << 30);

  /// Drops the entry remainder for good: the reader reached the newest
  /// message, so everything the chat opened with is behind them.
  bool clearEntryRemainder() {
    if (_entryRemainderCleared) return false;
    _entryRemainderCleared = true;
    return true;
  }

  int remaining({required int entryUnreadCount}) =>
      initialRemaining(entryUnreadCount: entryUnreadCount) + liveCount;

  /// Count shown by the new-message control: every unread message the chat
  /// still holds — the entry range the reader has not reached plus live
  /// arrivals.
  ///
  /// The reference client keeps ONE counter for exactly this (`newUnreadMessageCount`:
  /// a live arrival increments it, reading the message decrements it), so an
  /// arrival must add to the count instead of replacing it. Letting the live
  /// count win made the badge drop to it and jump back to the entry count as
  /// soon as that arrival was read — the flicker between the two numbers.
  int badgeCount({required int entryUnreadCount}) =>
      remaining(entryUnreadCount: entryUnreadCount);

  bool addLiveMessage(int messageId) => _liveMessageIds.add(messageId);

  bool addLiveMessages(Iterable<int> messageIds) {
    var changed = false;
    for (final messageId in messageIds) {
      changed = _liveMessageIds.add(messageId) || changed;
    }
    return changed;
  }

  bool markVisible({required int messageId, required bool initialUnread}) {
    if (_liveMessageIds.remove(messageId)) return true;
    return initialUnread && _seenInitialMessageIds.add(messageId);
  }

  /// Channel posts already reported to TDLib while they stayed on screen.
  final Set<int> _reportedChannelPostIds = <int>{};

  /// Records one channel post intersecting the laid-out viewport.
  ///
  /// True only while the post stays on screen. TDLib refreshes a channel
  /// post's counters solely from a `messages.getMessagesViews` answer, and it
  /// asks for one exactly when `viewMessages` names the post — so a post that
  /// left the viewport must be reportable again, or its counts would stay at
  /// whatever the page that first loaded it carried.
  bool markChannelPostReported({required int messageId}) =>
      _reportedChannelPostIds.add(messageId);

  /// Forgets the reports of posts that are no longer on screen, so scrolling
  /// back to one reports it again.
  void retainVisibleChannelPosts(Set<int> visibleMessageIds) =>
      _reportedChannelPostIds.retainAll(visibleMessageIds);

  /// Records one incoming message intersecting the laid-out viewport.
  ///
  /// [shouldReportViewed] is true only on the first observation so callers can
  /// issue TDLib's `viewMessages` exactly once even when layout is measured
  /// again without a scroll event.
  ({bool shouldReportViewed, bool unreadCountChanged}) observeVisibleIncoming({
    required int messageId,
    required bool initialUnread,
  }) => (
    shouldReportViewed: _reportedVisibleMessageIds.add(messageId),
    unreadCountChanged: markVisible(
      messageId: messageId,
      initialUnread: initialUnread,
    ),
  );

  bool clearLiveMessages() {
    if (_liveMessageIds.isEmpty) return false;
    _liveMessageIds.clear();
    return true;
  }
}
