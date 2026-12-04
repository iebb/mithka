//
//  chat_initial_viewport_target_test.dart
//
//  One shared contract decides where an opened transcript starts: an explicit
//  message target (a link, a reply jump, the music player's track row) unless
//  that target IS the newest message — aligning the newest row under the
//  header leaves empty space below it, which showed a "jump to latest" arrow
//  and let a downward drag travel through half a screen of nothing.
//

import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/chat_auto_scroll_policy.dart';

void main() {
  ChatInitialViewportTarget resolve({
    int? explicitMessageId,
    int? pendingMessageId,
    bool openAtBottom = false,
    bool explicitTargetIsNewest = false,
    bool anchoredHistory = false,
    int unreadCount = 0,
    int? firstUnreadMessageId,
    bool unreadBoundaryLoaded = false,
    int lastReadInboxId = 0,
  }) => resolveChatInitialViewportTarget(
    explicitMessageId: explicitMessageId,
    pendingMessageId: pendingMessageId,
    openAtBottom: openAtBottom,
    explicitTargetIsNewest: explicitTargetIsNewest,
    anchoredHistory: anchoredHistory,
    unreadCount: unreadCount,
    firstUnreadMessageId: firstUnreadMessageId,
    unreadBoundaryLoaded: unreadBoundaryLoaded,
    lastReadInboxId: lastReadInboxId,
  );

  test('an explicit newest target opens at the loaded bottom', () {
    final target = resolve(
      explicitMessageId: 900,
      explicitTargetIsNewest: true,
      unreadCount: 4,
      firstUnreadMessageId: 910,
      unreadBoundaryLoaded: true,
    );
    expect(target.kind, ChatInitialViewportTargetKind.loadedBottom);
    expect(target.messageId, isNull);
  });

  test('an explicit older target still aligns that message', () {
    final target = resolve(
      explicitMessageId: 700,
      openAtBottom: true,
      unreadCount: 4,
      firstUnreadMessageId: 910,
      unreadBoundaryLoaded: true,
    );
    expect(target.kind, ChatInitialViewportTargetKind.message);
    expect(target.messageId, 700);
  });

  test('a newest flag without an explicit target changes nothing', () {
    final target = resolve(
      openAtBottom: true,
      explicitTargetIsNewest: true,
      unreadCount: 2,
      firstUnreadMessageId: 910,
      unreadBoundaryLoaded: true,
    );
    expect(target.kind, ChatInitialViewportTargetKind.loadedBottom);
  });

  test('the unread boundary still wins over anchored history', () {
    final target = resolve(
      anchoredHistory: true,
      unreadCount: 2,
      firstUnreadMessageId: 910,
      unreadBoundaryLoaded: true,
      lastReadInboxId: 905,
    );
    expect(target.kind, ChatInitialViewportTargetKind.firstUnread);
    expect(target.messageId, 910);
  });
}
