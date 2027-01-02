//
//  chat_transcript_row_reuse_test.dart
//
//  Scrolling moves the floating date and the jump button several times a
//  second, and each move used to rebuild every visible bubble, as did every
//  arriving message and every member coming online. The rows now sit those
//  out. A row kept by mistake shows stale content, so each case also checks
//  that what had to change did.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/chat/chat_picker_view.dart';
import 'package:mithka/chat/chat_view.dart';
import 'package:mithka/chat/composer/chat_input_bar.dart';
import 'package:mithka/chat/messages/message_bubble.dart';
import 'package:mithka/components/app_press_ripple.dart';
import 'package:mithka/l10n/app_locale_controller.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/ai_translation/translation_controller.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _chatId = -1005160;
const _alice = 777;
const _bob = 778;
const _newest = 40;

/// Alice and Bob take turns, so every message heads its own run.
int _senderOf(int id) => id.isEven ? _alice : _bob;

Map<String, dynamic> _message(int id, {String? text}) => {
  '@type': 'message',
  'id': id,
  'chat_id': _chatId,
  'date': 1700000000 + id * 21600,
  'is_outgoing': false,
  'sender_id': {'@type': 'messageSenderUser', 'user_id': _senderOf(id)},
  'content': {
    '@type': 'messageText',
    'text': {'@type': 'formattedText', 'text': text ?? 'message $id'},
  },
};

Map<String, dynamic> _user(int id, String name) => {
  '@type': 'user',
  'id': id,
  'first_name': name,
  'type': {'@type': 'userTypeRegular'},
  'status': {'@type': 'userStatusOffline', 'was_online': 1},
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final updates = StreamController<Map<String, dynamic>>.broadcast();

  final sentBatches = <List<int>>[];
  Map<String, dynamic> sendBatch(List<int> ids) {
    sentBatches.add(ids);
    return {
      '@type': 'messages',
      'messages': [
        for (final id in ids) {'@type': 'message', 'id': id + 100},
      ],
    };
  }

  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async => switch (request['@type']) {
          'getMe' => {'@type': 'user', 'id': 1, 'first_name': 'Me'},
          'getChat' => {
            '@type': 'chat',
            'id': _chatId,
            'type': {'@type': 'chatTypeSupergroup', 'supergroup_id': 43},
            'title': 'Group',
            'unread_count': 0,
          },
          'getSupergroup' => {
            '@type': 'supergroup',
            'id': 43,
            'is_channel': false,
            'member_count': 3,
            'status': {'@type': 'chatMemberStatusMember'},
          },
          'getUser' => _user(
            request['user_id'] as int,
            request['user_id'] == _alice ? 'Alice' : 'Bob',
          ),
          'getChatHistory' =>
            request['only_local'] == true || request['from_message_id'] != 0
                ? <String, dynamic>{'@type': 'messages', 'messages': []}
                : {
                    '@type': 'messages',
                    'messages': [
                      for (var id = _newest; id >= 1; id--) _message(id),
                    ],
                  },
          'getMessageProperties' => {
            '@type': 'messageProperties',
            'can_be_forwarded': true,
          },
          'forwardMessages' => sendBatch(
            List<int>.from(request['message_ids'] as List),
          ),
          'getConnectionState' => {'@type': 'connectionStateReady'},
          _ => {'@type': 'ok'},
        },
        send: (_) async {},
        updates: updates.stream,
      ),
    );
  });

  setUp(clearChatMemoryCaches);

  tearDownAll(() async {
    await TdClient.shared.closeProxy();
    await updates.close();
  });

  Future<void> open(
    WidgetTester tester, {
    Map<String, Object> settings = const {},
  }) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues(settings);
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    final accounts = AccountStore(prefs);
    final auth = AuthManager();
    final translation = TranslationController(prefs);
    addTearDown(theme.dispose);
    addTearDown(accounts.dispose);
    addTearDown(auth.dispose);
    addTearDown(translation.dispose);

    // The user index outlives a test, and one of them renames Alice.
    updates
      ..add({'@type': 'updateUser', 'user': _user(_alice, 'Alice')})
      ..add({'@type': 'updateUser', 'user': _user(_bob, 'Bob')});
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ThemeController>.value(value: theme),
          ChangeNotifierProvider<AppLocaleController>.value(
            value: AppLocaleController(prefs),
          ),
          ChangeNotifierProvider<AccountStore>.value(value: accounts),
          ChangeNotifierProvider<AuthManager>.value(value: auth),
          ChangeNotifierProvider<TranslationController>.value(
            value: translation,
          ),
        ],
        child: MaterialApp(
          theme: ThemeData(
            brightness: Brightness.light,
            extensions: [AppColors.light],
            platform: TargetPlatform.iOS,
          ),
          locale: const Locale('en'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: const ChatView(chatId: _chatId, title: 'Group'),
        ),
      ),
    );
    await tester.pump();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(find.text('Alice'), findsWidgets);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
  }

  /// The messages whose bubble was on screen before [act] and was rebuilt by
  /// it. Bubbles that scroll in are new and have to build.
  Future<Set<int>> rebuiltBy(
    WidgetTester tester,
    Future<void> Function() act,
  ) async {
    final mounted = find.byType(MessageBubble).evaluate().toSet();
    expect(mounted.length, greaterThan(5));
    final rebuilt = <int>{};
    debugOnRebuildDirtyWidget = (element, _) {
      final widget = element.widget;
      if (widget is MessageBubble && mounted.contains(element)) {
        rebuilt.add(widget.message.id);
      }
    };
    try {
      await act();
    } finally {
      debugOnRebuildDirtyWidget = null;
    }
    return rebuilt;
  }

  Future<void> deliver(WidgetTester tester, Map<String, dynamic> update) async {
    updates.add(update);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Set<int> visible() => {
    for (final element in find.byType(MessageBubble).evaluate())
      (element.widget as MessageBubble).message.id,
  };

  for (final grouped in [true, false]) {
    testWidgets('forward respects document grouping (grouped: $grouped)', (
      tester,
    ) async {
      sentBatches.clear();
      await open(
        tester,
        settings: {
          'doubleTapAction.incoming.v1': 'forward',
          'groupImageMessages': grouped,
        },
      );
      for (final id in [41, 42]) {
        await deliver(tester, {
          '@type': 'updateNewMessage',
          'message': {
            ..._message(id),
            'date': 1700000000 + _newest * 21600 + id,
            'media_album_id': '7007',
            'sender_id': {'@type': 'messageSenderUser', 'user_id': _alice},
            'content': {
              '@type': 'messageDocument',
              'document': {
                'file_name': id == 41 ? 'preview.png' : 'files.zip',
                'mime_type': id == 41 ? 'image/png' : 'application/zip',
                'document': {'id': id, 'size': 12000},
              },
              'caption': {
                '@type': 'formattedText',
                'text': id == 42 ? 'files' : '',
              },
            },
          },
        });
      }
      final bubble = tester
          .widgetList<MessageBubble>(find.byType(MessageBubble))
          .firstWhere(
            (b) => grouped ? b.groupedMedia.length == 2 : b.message.id == 41,
          );
      bubble.onDoubleTap!();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      final picker = find.byType(ChatPickerView);
      Navigator.of(tester.element(picker)).pop(
        ChatPickerResult(
          chat: ChatSummary(
            id: _chatId,
            title: 'Group',
            lastMessage: '',
            lastMessageId: 42,
            date: 1,
            unreadCount: 0,
            order: 1,
            isMuted: false,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      final vm = tester.widget<ChatInputBar>(find.byType(ChatInputBar)).vm;
      final pending = vm.pendingForward!;
      expect(pending.messages.map((m) => m.id), grouped ? [41, 42] : [41]);
      expect(pending.hasCaption, grouped);
      expect(sentBatches, isEmpty);
      await vm.sendPendingForward();
      expect(sentBatches.single, grouped ? [41, 42] : [41]);
      expect(vm.pendingForward, isNull);
      await close(tester);
    });
  }

  testWidgets('scrolling moves the overlays and rebuilds no bubble', (
    tester,
  ) async {
    await open(tester);
    final date = find.byKey(const ValueKey('chat-floating-date-animation'));
    final jump = find.byKey(const ValueKey('chat-jump-to-bottom'));
    double dateOpacity() => tester.widget<AnimatedOpacity>(date).opacity;
    expect(dateOpacity(), 0);
    expect(jump, findsNothing);
    // It steps aside whenever a real separator sits at the top.
    var dateShown = false;

    final transcript = find.byType(CustomScrollView);
    late TestGesture gesture;
    final rebuilt = await rebuiltBy(tester, () async {
      gesture = await tester.startGesture(tester.getCenter(transcript));
      for (var i = 0; i < 12; i++) {
        await gesture.moveBy(const Offset(0, 60));
        await tester.pump(const Duration(milliseconds: 16));
        dateShown = dateShown || dateOpacity() == 1;
      }
    });

    expect(rebuilt, isEmpty);
    expect(dateShown, isTrue);
    expect(jump, findsOneWidget);
    final feedback = find.descendant(
      of: jump,
      matching: find.byType(AppPressRipple),
    );
    expect(feedback, findsOneWidget);
    expect(
      tester.widget<AppPressRipple>(feedback).borderRadius,
      BorderRadius.circular(tester.getSize(jump).width / 2),
    );

    await gesture.up();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(dateOpacity(), 0);

    await tester.tap(jump);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(visible(), contains(_newest));
    expect(jump, findsNothing);
    await close(tester);
  });

  testWidgets('a new message rebuilds only the row it follows', (tester) async {
    await open(tester);
    final before = visible();
    final rebuilt = await rebuiltBy(
      tester,
      () => deliver(tester, {
        '@type': 'updateNewMessage',
        'message': _message(_newest + 1),
      }),
    );

    expect(visible(), contains(_newest + 1));
    expect(before, contains(_newest));
    expect(rebuilt, {_newest});
    await close(tester);
  });

  testWidgets('rows kept through a new message still follow later changes', (
    tester,
  ) async {
    await open(tester);
    await deliver(tester, {
      '@type': 'updateNewMessage',
      'message': _message(_newest + 1),
    });

    // One kept bubble on its own.
    await deliver(tester, {
      '@type': 'updateMessageContent',
      'chat_id': _chatId,
      'message_id': _newest - 1,
      'new_content': {
        '@type': 'messageText',
        'text': {'@type': 'formattedText', 'text': 'edited later'},
      },
    });
    expect(
      find.textContaining('edited later', findRichText: true),
      findsOneWidget,
    );

    // Every kept row by its sender's name.
    await deliver(tester, {
      '@type': 'updateUser',
      'user': _user(_alice, 'Alicia'),
    });
    expect(find.text('Alicia'), findsWidgets);
    expect(find.text('Alice'), findsNothing);
    await close(tester);
  });

  testWidgets("a member's presence rebuilds that member's bubbles", (
    tester,
  ) async {
    await open(tester);
    final shown = visible();
    final rebuilt = await rebuiltBy(
      tester,
      () => deliver(tester, {
        '@type': 'updateUserStatus',
        'user_id': _alice,
        'status': {'@type': 'userStatusOnline', 'expires': 2000000000},
      }),
    );

    expect(rebuilt, isNotEmpty);
    expect(rebuilt, {
      for (final id in shown)
        if (_senderOf(id) == _alice) id,
    });
    await close(tester);
  });

  testWidgets('a change of the page itself rebuilds every bubble', (
    tester,
  ) async {
    await open(tester);
    final shown = visible();
    final rebuilt = await rebuiltBy(tester, () async {
      unawaited(tester.binding.reassembleApplication());
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
    });
    expect(rebuilt, shown);
    await close(tester);
  });
}
