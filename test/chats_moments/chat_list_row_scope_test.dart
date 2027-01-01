//
//  chat_list_row_scope_test.dart
//
//  One message, one read receipt or one contact coming online used to rebuild
//  every row of the chat list. The model now names the rows a notification
//  changed and the list keeps the others. A row the model forgets to name
//  would show stale text, so the names are checked against what the rows draw.
//

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chats/chat_list_view.dart';
import 'package:mithka/chats/chat_list_view_model.dart';
import 'package:mithka/chats/chat_row_view.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _text(
  int chatId,
  int id,
  String text, {
  int date = 100,
}) => {
  '@type': 'message',
  'id': id,
  'chat_id': chatId,
  'date': date,
  'is_outgoing': false,
  'content': {
    '@type': 'messageText',
    'text': {'@type': 'formattedText', 'text': text, 'entities': <Object>[]},
  },
};

Map<String, dynamic> _position(int order, {bool pinned = false}) => {
  '@type': 'chatPosition',
  'list': {'@type': 'chatListMain'},
  'order': order,
  'is_pinned': pinned,
};

Map<String, dynamic> _chat(int id, {required int order}) => {
  '@type': 'chat',
  'id': id,
  'title': 'Chat $id',
  'type': {'@type': 'chatTypePrivate', 'user_id': 1000 + id},
  'last_message': _text(id, id * 1000, 'hello $id', date: order),
  'positions': [_position(order)],
};

Map<String, dynamic> _online(int userId) => {
  '@type': 'updateUserStatus',
  'user_id': userId,
  'status': {'@type': 'userStatusOnline', 'expires': 2000000000},
};

/// Everything a row reads from its summary.
String _drawn(ChatSummary chat) => [
  chat.title,
  chat.lastMessage,
  chat.lastSender,
  chat.date,
  chat.unreadCount,
  chat.unreadMentionCount,
  chat.unreadReactionCount,
  chat.unreadPollVoteCount,
  chat.isMuted,
  chat.isPinned,
  chat.trust,
  chat.isMarkedUnread,
  chat.isForum,
  chat.isSavedMessages,
  chat.draftText,
  chat.photo?.id,
  chat.peerPresence,
  chat.peerIsDeleted,
  chat.peerIsPremium,
  chat.peerEmojiStatusId,
].join('|');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final updates = StreamController<Map<String, dynamic>>.broadcast();

  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async => switch (request['@type']) {
          'getMe' => {'@type': 'user', 'id': 1, 'first_name': 'Test'},
          'getUser' => {
            '@type': 'user',
            'id': request['user_id'],
            'first_name': 'Contact',
            'type': {'@type': 'userTypeRegular'},
          },
          'getConnectionState' => {'@type': 'connectionStateReady'},
          _ => {'@type': 'ok'},
        },
        send: (_) async {},
        updates: updates.stream,
      ),
    );
  });

  tearDownAll(() async {
    await TdClient.shared.closeProxy();
    await updates.close();
  });

  group('the model', () {
    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 80));

    ChatSummary summary(int id, {required int order}) => ChatSummary(
      id: id,
      title: 'C$id',
      lastMessage: '',
      lastMessageId: 1,
      date: 1,
      unreadCount: 0,
      order: order,
      isMuted: false,
      peerUserId: 1000 + id,
    );

    ChatListViewModel seeded(int count) {
      final model = ChatListViewModel();
      addTearDown(model.dispose);
      final chats = [
        for (var id = 1; id <= count; id++) summary(id, order: 1000 - id),
      ];
      chats.forEach(model.seedChatForTesting);
      model.debugIngestChatsForTest(chats);
      return model;
    }

    test('names every row whose content moved', () async {
      final model = seeded(40);
      await settle();
      final random = math.Random(11);
      var shown = {for (final chat in model.chats) chat.id: _drawn(chat)};
      var narrowed = 0;
      var deliveries = 0;
      // Collected rather than asserted: a listener's exceptions are swallowed.
      final missed = <int>{};
      model.addListener(() {
        deliveries++;
        final named = model.notifiedRowIds;
        final now = {for (final chat in model.chats) chat.id: _drawn(chat)};
        if (named != null) {
          narrowed++;
          missed.addAll([
            for (final id in now.keys)
              if (shown.containsKey(id) &&
                  shown[id] != now[id] &&
                  !named.contains(id))
                id,
          ]);
        }
        shown = now;
      });

      for (var round = 0; round < 40; round++) {
        for (var i = 0; i <= random.nextInt(4); i++) {
          final id = 1 + random.nextInt(40);
          final value = random.nextInt(9);
          model.applyUpdateForTesting(switch (random.nextInt(12)) {
            0 => {
              '@type': 'updateChatReadInbox',
              'chat_id': id,
              'last_read_inbox_message_id': value,
              'unread_count': value,
            },
            1 => {
              '@type': 'updateChatUnreadMentionCount',
              'chat_id': id,
              'unread_mention_count': value,
            },
            2 => {
              '@type': 'updateChatUnreadReactionCount',
              'chat_id': id,
              'unread_reaction_count': value,
            },
            3 => {
              '@type': 'updateChatIsMarkedAsUnread',
              'chat_id': id,
              'is_marked_as_unread': value.isEven,
            },
            4 => {
              '@type': 'updateChatTitle',
              'chat_id': id,
              'title': 'Title $value',
            },
            5 => {
              '@type': 'updateChatNotificationSettings',
              'chat_id': id,
              'notification_settings': {
                'use_default_mute_for': false,
                'mute_for': value.isEven ? 100000 : 0,
              },
            },
            6 => {
              '@type': 'updateChatPosition',
              'chat_id': id,
              'position': _position(
                1 + random.nextInt(2000),
                pinned: value == 0,
              ),
            },
            7 => {
              '@type': 'updateChatDraftMessage',
              'chat_id': id,
              'draft_message': {
                '@type': 'draftMessage',
                'input_message_text': {
                  '@type': 'inputMessageText',
                  'text': {'@type': 'formattedText', 'text': 'draft $value'},
                },
              },
              'positions': [_position(1 + random.nextInt(2000))],
            },
            8 => {
              '@type': 'updateUser',
              'user': {
                '@type': 'user',
                'id': 1000 + id,
                'first_name': 'Contact',
                'is_premium': value.isEven,
                'type': {'@type': 'userTypeRegular'},
              },
            },
            9 => _online(1000 + id),
            _ => {
              '@type': 'updateChatLastMessage',
              'chat_id': id,
              'last_message': _text(id, 5000 + round * 10 + i, 'text $value'),
              'positions': [_position(1 + random.nextInt(2000))],
            },
          });
        }
        await settle();
        expect(missed, isEmpty, reason: 'round $round');
        // Nothing may change without a notification that follows it.
        expect({for (final chat in model.chats) chat.id: _drawn(chat)}, shown);
      }

      expect(deliveries, greaterThan(20));
      expect(narrowed, greaterThan(deliveries ~/ 2));
    });

    test('names no row when the change reached all of them', () async {
      final model = seeded(3);
      await settle();
      final named = <Set<int>?>[];
      model.addListener(() => named.add(model.notifiedRowIds));

      model.applyUpdateForTesting(_online(1001));
      model.scheduleResortForTesting();
      await settle();
      expect(named, [null]);

      // The wide notification settles the debt; the next one is narrow again.
      named.clear();
      model.applyUpdateForTesting(_online(1002));
      await settle();
      expect(named, [
        {2},
      ]);
      expect(model.notifiedRowIds, isNull, reason: 'only valid on delivery');
    });
  });

  group('the list', () {
    Future<void> open(
      WidgetTester tester, {
      ValueNotifier<int?>? openChat,
    }) async {
      tester.view.physicalSize = const Size(1170, 2532);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({
        'communitiesEnabled': false,
        'showChatListSearch': false,
      });
      final theme = ThemeController(await SharedPreferences.getInstance());
      addTearDown(theme.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider<ThemeController>.value(
          value: theme,
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: const [AppLocalizations.delegate],
            supportedLocales: AppLocalizations.supportedLocales,
            theme: ThemeData(extensions: [AppColors.light]),
            home: Scaffold(
              body: openChat == null
                  ? const ChatListView()
                  : ValueListenableBuilder(
                      valueListenable: openChat,
                      builder: (_, id, _) => ChatListView(selectedChatId: id),
                    ),
            ),
          ),
        ),
      );
      updates.add({
        '@type': 'updateConnectionState',
        'state': {'@type': 'connectionStateReady'},
      });
      for (var id = 1; id <= 8; id++) {
        updates.add({
          '@type': 'updateNewChat',
          'chat': _chat(id, order: 1000 - id),
        });
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      await tester.pumpAndSettle();
      expect(find.byType(ChatRowView), findsNWidgets(8));
    }

    /// The chats whose rows [act] rebuilt.
    Future<Set<int>> rebuiltBy(
      WidgetTester tester,
      FutureOr<void> Function() act,
    ) async {
      final rebuilt = <int>{};
      debugOnRebuildDirtyWidget = (element, _) {
        final widget = element.widget;
        if (widget is ChatRowView) rebuilt.add(widget.chat.id);
      };
      try {
        await act();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        await tester.pumpAndSettle();
      } finally {
        debugOnRebuildDirtyWidget = null;
      }
      return rebuilt;
    }

    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 6));
    }

    testWidgets('a new message rebuilds its own row and moves it up', (
      tester,
    ) async {
      await open(tester);
      final rebuilt = await rebuiltBy(
        tester,
        () => updates.add({
          '@type': 'updateChatLastMessage',
          'chat_id': 6,
          'last_message': _text(6, 6001, 'brand new', date: 2000),
          'positions': [_position(2000)],
        }),
      );

      expect(rebuilt, {6});
      expect(
        find.textContaining('brand new', findRichText: true),
        findsOneWidget,
      );
      expect(
        tester
            .getTopLeft(find.textContaining('brand new', findRichText: true))
            .dy,
        lessThan(
          tester
              .getTopLeft(find.textContaining('hello 1', findRichText: true))
              .dy,
        ),
      );
      await close(tester);
    });

    testWidgets('a read receipt clears the badge of the row it names', (
      tester,
    ) async {
      await open(tester);
      Map<String, dynamic> unread(int count) => {
        '@type': 'updateChatReadInbox',
        'chat_id': 3,
        'last_read_inbox_message_id': 1,
        'unread_count': count,
      };
      expect(await rebuiltBy(tester, () => updates.add(unread(37))), {3});
      expect(find.text('37'), findsWidgets);
      expect(await rebuiltBy(tester, () => updates.add(unread(0))), {3});
      expect(find.text('37'), findsNothing);
      await close(tester);
    });

    testWidgets('a kept row still follows the view around it', (tester) async {
      final openChat = ValueNotifier<int?>(null);
      addTearDown(openChat.dispose);
      await open(tester, openChat: openChat);
      Set<int> selected() => {
        for (final row in tester.widgetList<ChatRowView>(
          find.byType(ChatRowView),
        ))
          if (row.selected) row.chat.id,
      };

      // Leaves every other row kept from the build before.
      await rebuiltBy(tester, () => updates.add(_online(1002)));
      expect(selected(), isEmpty);

      final rebuilt = await rebuiltBy(tester, () => openChat.value = 5);
      expect(selected(), {5});
      expect(rebuilt, {1, 2, 3, 4, 5, 6, 7, 8});
      await close(tester);
    });
  });
}
