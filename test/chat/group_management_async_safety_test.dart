import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/admin/add_members_view.dart';
import 'package:mithka/chat/admin/channel_direct_messages_service.dart';
import 'package:mithka/chat/admin/channel_direct_messages_view.dart';
import 'package:mithka/chat/admin/chat_administrator_edit_view.dart';
import 'package:mithka/chat/admin/chat_info_view.dart';
import 'package:mithka/chat/admin/chat_members_view.dart';
import 'package:mithka/chat/admin/group_administration_service.dart';
import 'package:mithka/chat/admin/group_administration_view.dart';
import 'package:mithka/chat/admin/group_appearance_view.dart';
import 'package:mithka/chat/admin/group_management_view.dart';
import 'package:mithka/chat/admin/group_remark_controller.dart';
import 'package:mithka/components/app_icons.dart';
import 'package:mithka/components/ui_components.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/profile_account/edit_field_view.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Completer<Map<String, dynamic>>? titleGate;
  Completer<Map<String, dynamic>>? pinGate;
  Completer<Map<String, dynamic>>? historyGate;
  Completer<Map<String, dynamic>>? topicsGate;
  var membersFail = false;
  var sendFail = false;
  var contactsFail = false;
  var historyFail = false;
  var joinRequestsFail = false;
  var forumTopicsFail = false;
  var inviteMembersFail = false;
  var discussionFail = false;
  var appearanceFail = false;
  var pagedHistory = false;
  var revenueFail = false;
  var statisticsFail = false;
  var boostsFail = false;
  var chatFail = false;

  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async {
          switch (request['@type']) {
            case 'getChat':
              if (chatFail) {
                return {'@type': 'error', 'code': 400, 'message': 'chat gone'};
              }
              return {
                '@type': 'chat',
                'id': 10,
                'title': 'Test Group',
                'type': {
                  '@type': 'chatTypeSupergroup',
                  'supergroup_id': 20,
                  'is_channel': false,
                },
              };
            case 'getMe':
              return {'@type': 'user', 'id': 1, 'first_name': 'Me'};
            case 'getChatMember':
              return {
                '@type': 'chatMember',
                'status': {'@type': 'chatMemberStatusCreator'},
              };
            case 'getSupergroup':
              return {
                '@type': 'supergroup',
                'id': 20,
                'is_channel': false,
                'usernames': {'@type': 'usernames', 'editable_username': 'grp'},
              };
            case 'getSupergroupFullInfo':
              return {
                '@type': 'supergroupFullInfo',
                'member_count': 1,
                'can_get_statistics': false,
              };
            case 'getSupergroupMembers':
              if (membersFail) {
                return {'@type': 'error', 'code': 400, 'message': 'flood'};
              }
              return {
                '@type': 'chatMembers',
                'member_count': 1,
                'members': [
                  {
                    '@type': 'chatMember',
                    'member_id': {'@type': 'messageSenderUser', 'user_id': 42},
                    'status': {'@type': 'chatMemberStatusMember'},
                  },
                ],
              };
            case 'getUser':
              return {
                '@type': 'user',
                'id': request['user_id'],
                'first_name': 'Bob',
                'last_name': '',
              };
            case 'setChatTitle':
              return titleGate?.future ?? {'@type': 'ok'};
            case 'toggleChatIsPinned':
              return pinGate?.future ?? {'@type': 'ok'};
            case 'getContacts':
              if (contactsFail) {
                return {
                  '@type': 'error',
                  'code': 400,
                  'message': 'contacts gone',
                };
              }
              return {'@type': 'users', 'user_ids': const <int>[]};
            case 'getDirectMessagesChatTopicHistory':
              if (historyGate != null) return historyGate!.future;
              if (pagedHistory) {
                final from = (request['from_message_id'] as int?) ?? 0;
                final List<Map<String, dynamic>> page;
                if (from == 0) {
                  page = [for (var id = 100; id < 130; id++) _topicMessage(id)];
                } else if (from == 100) {
                  page = [for (var id = 70; id < 100; id++) _topicMessage(id)];
                } else {
                  page = const [];
                }
                return {'@type': 'messages', 'messages': page};
              }
              if (historyFail) {
                return {
                  '@type': 'error',
                  'code': 400,
                  'message': 'history gone',
                };
              }
              return {'@type': 'messages', 'messages': const <Object>[]};
            case 'getDirectMessagesChatTopicRevenue':
              if (revenueFail) {
                return {'@type': 'error', 'code': 400, 'message': 'flood'};
              }
              return {'@type': 'starCount', 'star_count': 7};
            case 'getChatStatistics':
              if (statisticsFail) {
                return {'@type': 'error', 'code': 400, 'message': 'flood'};
              }
              return {
                '@type': 'chatStatisticsSupergroup',
                'member_count': {
                  '@type': 'statisticalValue',
                  'current': 5.0,
                  'previous': 3.0,
                },
              };
            case 'getChatBoostStatus':
              if (boostsFail) {
                return {'@type': 'error', 'code': 400, 'message': 'flood'};
              }
              return {
                '@type': 'chatBoostStatus',
                'level': 1,
                'boost_count': 2,
                'next_level_boost_count': 5,
              };
            case 'loadDirectMessagesChatTopics':
              if (topicsGate != null) return topicsGate!.future;
              return {'@type': 'ok'};
            case 'getChatJoinRequests':
              if (joinRequestsFail) {
                return {'@type': 'error', 'code': 400, 'message': 'flood'};
              }
              return {
                '@type': 'chatJoinRequests',
                'requests': const <Object>[],
              };
            case 'getForumTopics':
              if (forumTopicsFail) {
                return {'@type': 'error', 'code': 400, 'message': 'flood'};
              }
              return {'@type': 'forumTopics', 'topics': const <Object>[]};
            case 'getChatInviteLinkMembers':
              if (inviteMembersFail) {
                return {'@type': 'error', 'code': 400, 'message': 'flood'};
              }
              return {
                '@type': 'chatInviteLinkMembers',
                'members': const <Object>[],
              };
            case 'getSuitableDiscussionChats':
              if (discussionFail) {
                return {'@type': 'error', 'code': 400, 'message': 'flood'};
              }
              return {'@type': 'chats', 'chat_ids': const <int>[]};
            case 'getChatBoostFeatures':
              if (appearanceFail) {
                return {'@type': 'error', 'code': 400, 'message': 'flood'};
              }
              return {
                '@type': 'chatBoostFeatures',
                'features': const <Object>[],
              };
            case 'sendMessage':
              if (pagedHistory) {
                return {
                  ..._topicMessage(-10),
                  'is_outgoing': true,
                  'sending_state': {'@type': 'messageSendingStatePending'},
                };
              }
              if (sendFail) {
                return {'@type': 'error', 'code': 400, 'message': 'blocked'};
              }
              return {'@type': 'ok'};
            default:
              return {'@type': 'ok'};
          }
        },
        send: (_) async {},
        updates: const Stream<Map<String, dynamic>>.empty(),
      ),
    );
  });

  tearDownAll(TdClient.shared.closeProxy);

  setUp(() {
    titleGate = null;
    pinGate = null;
    historyGate = null;
    topicsGate = null;
    membersFail = false;
    sendFail = false;
    contactsFail = false;
    historyFail = false;
    joinRequestsFail = false;
    forumTopicsFail = false;
    inviteMembersFail = false;
    discussionFail = false;
    appearanceFail = false;
    pagedHistory = false;
    revenueFail = false;
    statisticsFail = false;
    boostsFail = false;
    chatFail = false;
  });

  Future<void> pumpPage(WidgetTester tester, Widget page) async {
    SharedPreferences.setMockInitialValues({});
    final theme = ThemeController(await SharedPreferences.getInstance());
    addTearDown(theme.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
        child: MaterialApp(
          theme: ThemeData(extensions: [AppColors.light]),
          locale: const Locale('en'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: page,
        ),
      ),
    );
  }

  testWidgets('a title save that lands after the page closed does not crash', (
    tester,
  ) async {
    titleGate = Completer<Map<String, dynamic>>();
    await pumpPage(
      tester,
      const GroupManagementView(chatId: 10, title: 'Test Group'),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Test Group'));
    await tester.pumpAndSettle();
    expect(find.byType(EditFieldView), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'New Name');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    // The save is in flight; close the page before the response lands.
    await tester.pumpWidget(const SizedBox.shrink());
    titleGate!.complete({'@type': 'ok'});
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      tester.takeException(),
      isNull,
      reason: 'a late setChatTitle response must not setState a disposed page',
    );
  });

  testWidgets('admin rights switches read as disabled without edit rights', (
    tester,
  ) async {
    await pumpPage(
      tester,
      const ChatAdministratorEditView(
        chatId: 10,
        userId: 42,
        name: 'Bob',
        canEdit: false,
        status: {
          '@type': 'chatMemberStatusAdministrator',
          'custom_title': '',
          'rights': {
            '@type': 'chatAdministratorRights',
            'can_manage_chat': true,
          },
        },
      ),
    );
    await tester.pumpAndSettle();

    final switches = tester
        .widgetList<SettingsSwitchRow>(find.byType(SettingsSwitchRow))
        .toList();
    expect(switches, isNotEmpty);
    expect(
      switches.every((row) => !row.enabled),
      isTrue,
      reason: 'a switch that cannot persist must not look tappable',
    );
  });

  testWidgets('a failed member load offers retry instead of the empty state', (
    tester,
  ) async {
    membersFail = true;
    await pumpPage(tester, const ChatMembersView(chatId: 10, title: 'Group'));
    await tester.pumpAndSettle();

    expect(find.text('Failed to load group management'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('chat-members-load-retry')),
      findsOneWidget,
    );
    expect(find.text('No results'), findsNothing);

    membersFail = false;
    await tester.tap(find.byKey(const ValueKey('chat-members-load-retry')));
    await tester.pumpAndSettle();
    expect(find.text('Bob'), findsOneWidget);
  });

  testWidgets('a disposed chat info model survives a late pin failure', (
    tester,
  ) async {
    pinGate = Completer<Map<String, dynamic>>();
    final vm = ChatInfoViewModel(chatId: 10, title: 'Group');
    vm.setPinned(true);
    vm.dispose();
    pinGate!.complete({
      '@type': 'error',
      'code': 400,
      'message': 'PIN_LIMIT_REACHED',
    });
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      tester.takeException(),
      isNull,
      reason: 'the rollback must not notify a disposed ChangeNotifier',
    );
  });

  testWidgets('a failed direct-message send restores the composed text', (
    tester,
  ) async {
    sendFail = true;
    const topic = DirectMessagesTopic(
      chatId: 10,
      id: 5,
      senderId: {'@type': 'messageSenderUser', 'user_id': 42},
      order: 1,
      canSendUnpaidMessages: false,
      isMarkedAsUnread: false,
      unreadCount: 0,
      lastReadInboxMessageId: 0,
      lastReadOutboxMessageId: 0,
      unreadReactionCount: 0,
      senderTitle: 'Bob',
    );
    await pumpPage(
      tester,
      ChannelDirectMessageTopicView(
        service: ChannelDirectMessagesService(chatId: 10),
        topic: topic,
        channelTitle: 'Channel',
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'hello world');
    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is AppIcon && w.icon == HeroAppIcons.paperPlane,
      ),
    );
    await tester.pumpAndSettle();

    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'hello world',
      reason: 'a failed send must not swallow the composed message',
    );

    // Flush the error toast's timer before the body ends.
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('add members shows an empty state when there are no contacts', (
    tester,
  ) async {
    await pumpPage(tester, const AddMembersView(chatId: 10));
    await tester.pumpAndSettle();
    expect(find.text('No contacts yet'), findsOneWidget);
  });

  // --- Dispose safety: a late async result must not notify a disposed
  // ChangeNotifier (which throws). Mirrors the ChatInfoViewModel guard. ---

  testWidgets('a remark write that lands after dispose does not crash', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = GroupRemarkController(prefs, initialAccountUserId: 1);
    unawaited(controller.setRemark(10, 'My Group'));
    controller.dispose();
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      tester.takeException(),
      isNull,
      reason: 'a late setRemark must not notify a disposed ChangeNotifier',
    );
  });

  testWidgets('a topic-list load that lands after dispose does not crash', (
    tester,
  ) async {
    topicsGate = Completer<Map<String, dynamic>>();
    final service = ChannelDirectMessagesService(chatId: 10);
    unawaited(service.loadMore());
    service.dispose();
    topicsGate!.complete({'@type': 'ok'});
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      tester.takeException(),
      isNull,
      reason: 'a late loadMore must not notify a disposed ChangeNotifier',
    );
  });

  testWidgets('a topic-history load that lands after dispose does not crash', (
    tester,
  ) async {
    historyGate = Completer<Map<String, dynamic>>();
    final controller = ChannelDirectMessageTopicController(
      chatId: 10,
      topicId: 5,
    );
    unawaited(controller.loadHistory());
    controller.dispose();
    historyGate!.complete({'@type': 'messages', 'messages': const <Object>[]});
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      tester.takeException(),
      isNull,
      reason: 'a late loadHistory must not notify a disposed ChangeNotifier',
    );
  });

  // --- Fail-closed load states: a failed query offers a retry instead of a
  // misleading empty state (or, for appearance, unlocked boost-gated rows). ---

  testWidgets('a failed appearance load offers retry, not unlocked settings', (
    tester,
  ) async {
    appearanceFail = true;
    await pumpPage(
      tester,
      const GroupAppearanceView(
        chatId: 10,
        supergroupId: 20,
        title: 'Group',
        isChannel: false,
        canChangeInfo: true,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.byKey(const ValueKey('group-appearance-load-retry')),
      findsOneWidget,
    );
    expect(find.text('Profile icon'), findsNothing);

    appearanceFail = false;
    await tester.tap(find.byKey(const ValueKey('group-appearance-load-retry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.byKey(const ValueKey('group-appearance-load-retry')),
      findsNothing,
    );
    expect(find.text('Profile icon'), findsOneWidget);
  });

  testWidgets('a failed contact load offers retry instead of the empty state', (
    tester,
  ) async {
    contactsFail = true;
    await pumpPage(tester, const AddMembersView(chatId: 10));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.byKey(const ValueKey('add-members-load-retry')),
      findsOneWidget,
    );
    expect(find.text('No contacts yet'), findsNothing);

    contactsFail = false;
    await tester.tap(find.byKey(const ValueKey('add-members-load-retry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('No contacts yet'), findsOneWidget);
  });

  testWidgets('a failed direct-message history load offers reload', (
    tester,
  ) async {
    historyFail = true;
    const topic = DirectMessagesTopic(
      chatId: 10,
      id: 5,
      senderId: {'@type': 'messageSenderUser', 'user_id': 42},
      order: 1,
      canSendUnpaidMessages: false,
      isMarkedAsUnread: false,
      unreadCount: 0,
      lastReadInboxMessageId: 0,
      lastReadOutboxMessageId: 0,
      unreadReactionCount: 0,
      senderTitle: 'Bob',
    );
    await pumpPage(
      tester,
      ChannelDirectMessageTopicView(
        service: ChannelDirectMessagesService(chatId: 10),
        topic: topic,
        channelTitle: 'Channel',
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.byKey(const ValueKey('direct-message-history-retry')),
      findsOneWidget,
    );
    expect(find.text('Start the conversation'), findsNothing);

    historyFail = false;
    await tester.tap(
      find.byKey(const ValueKey('direct-message-history-retry')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Start the conversation'), findsOneWidget);
  });

  testWidgets('a failed join-requests load offers retry, not the empty state', (
    tester,
  ) async {
    joinRequestsFail = true;
    await pumpPage(
      tester,
      const ChatJoinRequestsAdministrationView(chatId: 10),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('admin-load-retry')), findsOneWidget);
    expect(find.text('No pending join requests'), findsNothing);

    joinRequestsFail = false;
    await tester.tap(find.byKey(const ValueKey('admin-load-retry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('No pending join requests'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('a failed forum-topics load offers retry, not the empty state', (
    tester,
  ) async {
    forumTopicsFail = true;
    await pumpPage(tester, const ForumTopicsAdministrationView(chatId: 10));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('admin-load-retry')), findsOneWidget);
    expect(find.text('No other topics'), findsNothing);

    forumTopicsFail = false;
    await tester.tap(find.byKey(const ValueKey('admin-load-retry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('No other topics'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('a failed invite-analytics load offers retry, not empty', (
    tester,
  ) async {
    inviteMembersFail = true;
    await pumpPage(
      tester,
      InviteLinkAnalyticsView(
        chatId: 10,
        inviteLink: 'https://t.me/+abc',
        service: GroupAdministrationService(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('admin-load-retry')), findsOneWidget);
    expect(find.text('No members joined through this link'), findsNothing);

    inviteMembersFail = false;
    await tester.tap(find.byKey(const ValueKey('admin-load-retry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('No members joined through this link'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('a failed discussion-group load offers retry, not just None', (
    tester,
  ) async {
    discussionFail = true;
    await pumpPage(
      tester,
      DiscussionGroupPickerView(
        chatId: 10,
        selectedChatId: 0,
        service: GroupAdministrationService(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('admin-load-retry')), findsOneWidget);
    expect(find.text('None'), findsNothing);

    discussionFail = false;
    await tester.tap(find.byKey(const ValueKey('admin-load-retry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('None'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  // --- Follow-up: newest-id scroll tracking, revenue failure state, and
  // fail-closed retry cards for statistics / boosts / advanced admin. ---

  // The transcript is laid out from the bottom, so its offset is the distance
  // to the newest message.
  double fromNewest(ScrollController scroll) =>
      scroll.position.axisDirection == AxisDirection.up
      ? scroll.position.pixels
      : scroll.position.maxScrollExtent - scroll.position.pixels;
  void jumpToOldest(ScrollController scroll) => scroll.jumpTo(
    scroll.position.axisDirection == AxisDirection.up
        ? scroll.position.maxScrollExtent
        : 0,
  );

  testWidgets('loading older history does not yank the reader to the bottom', (
    tester,
  ) async {
    pagedHistory = true;
    await pumpPage(
      tester,
      ChannelDirectMessageTopicView(
        service: ChannelDirectMessagesService(chatId: 10),
        topic: _testTopic,
        channelTitle: 'Channel',
      ),
    );
    await tester.pumpAndSettle();

    final scroll = tester.widget<ListView>(find.byType(ListView)).controller!;
    // It opens at the newest message.
    expect(fromNewest(scroll), lessThan(50));

    // Move to the top to reach the "Load older messages" row, then load a page
    // of older history (prepended, newest id unchanged).
    jumpToOldest(scroll);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Load older messages'));
    await tester.pumpAndSettle();

    expect(
      fromNewest(scroll),
      greaterThan(50),
      reason: 'prepending older history must not scroll the reader to bottom',
    );
  });

  testWidgets('a pending outgoing message is shown below confirmed history', (
    tester,
  ) async {
    pagedHistory = true;
    await pumpPage(
      tester,
      ChannelDirectMessageTopicView(
        service: ChannelDirectMessagesService(chatId: 10),
        topic: _testTopic,
        channelTitle: 'Channel',
      ),
    );
    await tester.pumpAndSettle();
    final scroll = tester.widget<ListView>(find.byType(ListView)).controller!;
    jumpToOldest(scroll);
    await tester.enterText(find.byType(TextField), 'pending');
    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is AppIcon && w.icon == HeroAppIcons.paperPlane,
      ),
    );
    // A message on its way keeps turning, so this never settles.
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(fromNewest(scroll), lessThan(50));
    expect(find.byKey(const ValueKey('direct-message--10')), findsOneWidget);
  });

  testWidgets('a failed revenue load offers retry instead of loading forever', (
    tester,
  ) async {
    revenueFail = true;
    await pumpPage(
      tester,
      ChannelDirectMessageTopicView(
        service: ChannelDirectMessagesService(chatId: 10),
        topic: _testTopic,
        channelTitle: 'Channel',
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is AppIcon && w.icon == HeroAppIcons.ellipsis,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.byKey(const ValueKey('direct-message-revenue-retry')),
      findsOneWidget,
    );
    expect(find.text('Loading revenue…'), findsNothing);

    revenueFail = false;
    await tester.tap(
      find.byKey(const ValueKey('direct-message-revenue-retry')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('7 Stars received'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('statistics load on first open (theme read is frame-safe)', (
    tester,
  ) async {
    await pumpPage(tester, const ChatStatisticsAdministrationView(chatId: 10));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Overview'), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-load-retry')), findsNothing);
  });

  testWidgets('a failed statistics load offers retry', (tester) async {
    statisticsFail = true;
    await pumpPage(tester, const ChatStatisticsAdministrationView(chatId: 10));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('admin-load-retry')), findsOneWidget);
    expect(find.text('Statistics are unavailable for this chat'), findsNothing);

    statisticsFail = false;
    await tester.tap(find.byKey(const ValueKey('admin-load-retry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Overview'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('a failed boosts load offers retry', (tester) async {
    boostsFail = true;
    await pumpPage(tester, const ChatBoostsAdministrationView(chatId: 10));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('admin-load-retry')), findsOneWidget);

    boostsFail = false;
    await tester.tap(find.byKey(const ValueKey('admin-load-retry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Level'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('a failed advanced-admin load offers retry', (tester) async {
    chatFail = true;
    await pumpPage(
      tester,
      const GroupAdvancedAdministrationView(chatId: 10, supergroupId: 20),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('admin-load-retry')), findsOneWidget);
    expect(find.text('Description'), findsNothing);

    chatFail = false;
    await tester.tap(find.byKey(const ValueKey('admin-load-retry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Description'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });
}

const DirectMessagesTopic _testTopic = DirectMessagesTopic(
  chatId: 10,
  id: 5,
  senderId: {'@type': 'messageSenderUser', 'user_id': 42},
  order: 1,
  canSendUnpaidMessages: false,
  isMarkedAsUnread: false,
  unreadCount: 0,
  lastReadInboxMessageId: 0,
  lastReadOutboxMessageId: 0,
  unreadReactionCount: 0,
  senderTitle: 'Bob',
);

Map<String, dynamic> _topicMessage(int id) => {
  '@type': 'message',
  'id': id,
  'chat_id': 10,
  'date': 1700000000 + id,
  'is_outgoing': false,
  'sender_id': {'@type': 'messageSenderUser', 'user_id': 42},
  'content': {
    '@type': 'messageText',
    'text': {'@type': 'formattedText', 'text': 'msg $id'},
  },
};
