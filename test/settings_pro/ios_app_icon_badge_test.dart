import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/notifications/ios_communication_notification.dart';
import 'package:mithka/notifications/notification_controller.dart';
import 'package:mithka/tdlib/json_helpers.dart';
import 'package:mithka/tdlib/td_client.dart';

/// The iOS app-icon badge: the bridge writes it, and the controller drives
/// the count from the main chat list's unread chats.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('mithka/communication_notifications');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  final controller = NotificationController.shared;

  const slot = 1;
  const clientId = 101;

  Map<String, dynamic> unreadChatCount({
    required int count,
    String chatList = 'chatListMain',
    int client = clientId,
  }) => {
    '@type': 'updateUnreadChatCount',
    '@client_id': client,
    'chat_list': {'@type': chatList},
    'total_count': count,
    'unread_count': count,
    'unread_unmuted_count': count,
    'marked_as_unread_count': 0,
  };

  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    TdClient.shared.debugSetActiveAccountForTesting(slot, clientId);
    controller.resetSyncStateForTesting();
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
    controller.resetSyncStateForTesting();
    TdClient.shared.debugSetActiveAccountForTesting(0, 1);
  });

  test('the bridge sends the count to the native setBadge method', () async {
    await const IOSCommunicationNotificationBridge().setBadge(7);

    expect(calls, hasLength(1));
    expect(calls.single.method, 'setBadge');
    expect(calls.single.arguments, {'count': 7});

    await const IOSCommunicationNotificationBridge().setBadgeAccountSlot(2);
    expect(calls.last.method, 'setBadgeAccountSlot');
    expect(calls.last.arguments, {'account_slot': 2});
  });

  test(
    'the controller publishes the main-list unread chats and clears on zero',
    () async {
      controller.applyUnreadChatCountUpdateForTesting(
        unreadChatCount(count: 3),
      );
      await Future<void>.delayed(Duration.zero);

      expect(controller.appIconBadgeCount, 3);
      expect(calls.last.method, 'setBadge');
      expect(calls.last.arguments, {'count': 3});
      expect(
        calls
            .where((call) => call.method == 'setBadgeAccountSlot')
            .last
            .arguments,
        {'account_slot': slot},
      );

      // An unchanged count is not re-sent: the controller dedupes on the
      // last value it published.
      final countAfterFirst = calls.length;
      controller.applyUnreadChatCountUpdateForTesting(
        unreadChatCount(count: 3),
      );
      await Future<void>.delayed(Duration.zero);
      expect(calls.length, countAfterFirst);

      // Zero is published: that is what clears the icon.
      controller.applyUnreadChatCountUpdateForTesting(
        unreadChatCount(count: 0),
      );
      await Future<void>.delayed(Duration.zero);
      expect(calls.last.arguments, {'count': 0});
    },
  );

  test('other chat lists do not move the badge', () async {
    controller.applyUnreadChatCountUpdateForTesting(unreadChatCount(count: 3));
    await Future<void>.delayed(Duration.zero);
    final afterMainList = calls.length;

    controller.applyUnreadChatCountUpdateForTesting(
      unreadChatCount(count: 9, chatList: 'chatListArchive'),
    );
    controller.applyUnreadChatCountUpdateForTesting(
      unreadChatCount(count: 9, chatList: 'chatListFolder:2'),
    );
    await Future<void>.delayed(Duration.zero);

    expect(controller.appIconBadgeCount, 3);
    expect(calls.length, afterMainList);
  });

  test('an account with no reported count shows no badge', () {
    // A fresh login slot, or the last account having been removed: there is
    // no total to show, so the icon must not keep advertising an old one.
    expect(controller.appIconBadgeCount, 0);
  });

  test('a folder update does not displace the cached main-list total', () {
    // Archive and folder totals share the update type. When one of those
    // landed last, the seed read a chat list the icon does not follow and
    // dropped the main-list total, leaving the badge at zero until the next
    // main-list change.
    final client = TdClient.shared;
    client.routeUpdateForTesting({
      '@type': 'updateUnreadChatCount',
      '@client_id': clientId,
      'chat_list': {'@type': 'chatListMain'},
      'total_count': 5,
      'unread_count': 5,
      'unread_unmuted_count': 3,
      'marked_as_unread_count': 0,
    });
    client.routeUpdateForTesting({
      '@type': 'updateUnreadChatCount',
      '@client_id': clientId,
      'chat_list': {'@type': 'chatListFolder:2'},
      'total_count': 9,
      'unread_count': 9,
      'unread_unmuted_count': 9,
      'marked_as_unread_count': 0,
    });

    final cached = client.latestUnreadChatCountUpdateForClient(clientId);
    expect(cached, isNotNull);
    final update = cached!;
    expect(update.obj('chat_list')?.type, 'chatListMain');
    expect(update.integer('unread_unmuted_count'), 3);
  });
}
