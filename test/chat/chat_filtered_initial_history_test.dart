// Regression tests for opening or updating a chat when local filters (such as
// KeywordBlocker) hide every initially loaded message.
//
// In TDLib, a channel whose local cache only holds its latest post commonly
// answers `getChatHistory(from_message_id: 0)` with just that single cached
// message before a cache gap. When that post is filtered out, `_allMessages`
// is non-empty while visible `messages` is empty: the open path must not treat
// hidden messages as ready-to-render content, and ChatView must still trigger
// short-transcript older-history fill instead of waiting for a user scroll.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/chat/chat_view.dart';
import 'package:mithka/chat/chat_view_model.dart';
import 'package:mithka/l10n/app_locale_controller.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/ai_translation/translation_controller.dart';
import 'package:mithka/settings/privacy_security/keyword_blocker.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _channelId = -10020260409;
const _supergroupId = 20260409;

Map<String, dynamic> _rawChannelPost(int id, String text) => {
  '@type': 'message',
  'id': id,
  'chat_id': _channelId,
  'date': 1700000000 + id,
  'is_outgoing': false,
  'sender_id': {'@type': 'messageSenderChat', 'chat_id': _channelId},
  'content': {
    '@type': 'messageText',
    'text': {'@type': 'formattedText', 'text': text, 'entities': []},
  },
};

ChatMessage _channelPost(int id, String text) => ChatMessage(
  id: id,
  chatId: _channelId,
  isOutgoing: false,
  senderId: _channelId,
  senderIsChat: true,
  text: text,
  date: 1700000000 + id,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final historyRequests = <Map<String, dynamic>>[];
  late FutureOr<Map<String, dynamic>> Function(Map<String, dynamic> request)
  historyHandler;
  late Map<String, dynamic> chatResponse;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    KeywordBlocker.shared.initialize(await SharedPreferences.getInstance());
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async {
          switch (request['@type']) {
            case 'getChat':
              return chatResponse;
            case 'getSupergroup':
              return {
                '@type': 'supergroup',
                'id': _supergroupId,
                'is_channel': true,
                'member_count': 49806,
                'status': {'@type': 'chatMemberStatusMember'},
              };
            case 'getSupergroupFullInfo':
              return {
                '@type': 'supergroupFullInfo',
                'member_count': 49806,
                'linked_chat_id': 0,
              };
            case 'getChatHistory':
              historyRequests.add(Map<String, dynamic>.of(request));
              return historyHandler(request);
            default:
              return {'@type': 'ok'};
          }
        },
        send: (_) async {},
        updates: const Stream.empty(),
      ),
    );
  });

  tearDownAll(() async {
    KeywordBlocker.shared.replaceAll(const []);
    await TdClient.shared.closeProxy();
  });

  setUp(() {
    historyRequests.clear();
    clearChatMemoryCaches();
    KeywordBlocker.shared.replaceAll(const ['blocked-promo']);
    chatResponse = {
      '@type': 'chat',
      'id': _channelId,
      'title': 'Channel',
      'type': {
        '@type': 'chatTypeSupergroup',
        'supergroup_id': _supergroupId,
        'is_channel': true,
      },
      'unread_count': 0,
      'last_read_inbox_message_id': 100,
      'last_message': _rawChannelPost(101, 'blocked-promo latest ad'),
    };
    historyHandler = (_) => {
      '@type': 'messages',
      'total_count': 0,
      'messages': const <Map<String, dynamic>>[],
    };
  });

  tearDown(() {
    KeywordBlocker.shared.replaceAll(const []);
  });

  Future<ChatViewModel> openChannelVm({ChatMessage? seedMessage}) async {
    final vm = ChatViewModel(
      chatId: _channelId,
      title: 'Channel',
      markReadOnOpen: false,
      seedMessage: seedMessage,
    );
    addTearDown(vm.dispose);
    vm.onAppear();
    for (var i = 0; i < 120 && !vm.initialLoaded; i++) {
      await pumpEventQueue();
    }
    expect(vm.initialLoaded, isTrue);
    return vm;
  }

  test(
    'blocked seed and single cached latest message backfill older visible posts on open',
    () async {
      historyHandler = (request) {
        final fromId = request['from_message_id'] as int? ?? 0;
        if (fromId == 0) {
          // Matches TDLib returning only the locally cached latest message
          // before an uncached gap on both local and first remote calls.
          return {
            '@type': 'messages',
            'total_count': 1,
            'messages': [_rawChannelPost(101, 'blocked-promo latest ad')],
          };
        }
        if (fromId == 101) {
          return {
            '@type': 'messages',
            'total_count': 3,
            'messages': [
              _rawChannelPost(100, 'visible post 100'),
              _rawChannelPost(99, 'visible post 99'),
              _rawChannelPost(98, 'visible post 98'),
            ],
          };
        }
        return {
          '@type': 'messages',
          'total_count': 0,
          'messages': const <Map<String, dynamic>>[],
        };
      };

      final vm = await openChannelVm(
        seedMessage: _channelPost(101, 'blocked-promo latest ad'),
      );

      expect(vm.messages.map((m) => m.id), [98, 99, 100]);
      expect(
        historyRequests.any(
          (r) => r['from_message_id'] == 101 && r['only_local'] == false,
        ),
        isTrue,
        reason: 'initial open must page past the blocked cached tail',
      );
    },
  );

  test(
    'initial open backfills across multiple consecutive blocked pages until visible content is found',
    () async {
      historyHandler = (request) {
        final fromId = request['from_message_id'] as int? ?? 0;
        if (fromId == 0) {
          return {
            '@type': 'messages',
            'total_count': 2,
            'messages': [
              _rawChannelPost(101, 'blocked-promo 101'),
              _rawChannelPost(100, 'blocked-promo 100'),
            ],
          };
        }
        if (fromId == 100) {
          return {
            '@type': 'messages',
            'total_count': 2,
            'messages': [
              _rawChannelPost(99, 'blocked-promo 99'),
              _rawChannelPost(98, 'blocked-promo 98'),
            ],
          };
        }
        if (fromId == 98) {
          return {
            '@type': 'messages',
            'total_count': 2,
            'messages': [
              _rawChannelPost(97, 'visible post 97'),
              _rawChannelPost(96, 'visible post 96'),
            ],
          };
        }
        return {
          '@type': 'messages',
          'total_count': 0,
          'messages': const <Map<String, dynamic>>[],
        };
      };

      final vm = await openChannelVm(
        seedMessage: _channelPost(101, 'blocked-promo 101'),
      );

      expect(vm.messages.map((m) => m.id), [96, 97]);
      expect(
        historyRequests
            .where((r) => r['only_local'] == false)
            .map((r) => r['from_message_id']),
        [0, 100, 98],
      );
    },
  );

  test(
    'initial open stops cleanly when all messages in history are blocked',
    () async {
      historyHandler = (request) {
        final fromId = request['from_message_id'] as int? ?? 0;
        if (fromId == 0) {
          return {
            '@type': 'messages',
            'total_count': 1,
            'messages': [_rawChannelPost(101, 'blocked-promo only post')],
          };
        }
        return {
          '@type': 'messages',
          'total_count': 0,
          'messages': const <Map<String, dynamic>>[],
        };
      };

      final vm = await openChannelVm(
        seedMessage: _channelPost(101, 'blocked-promo only post'),
      );

      expect(vm.messages, isEmpty);
      expect(vm.canLoadOlder, isFalse);
      expect(
        historyRequests
            .where((r) => r['only_local'] == false)
            .map((r) => r['from_message_id']),
        [0, 101],
      );
    },
  );

  test(
    'initial open stops when older backfill does not advance the cursor',
    () async {
      historyHandler = (_) => {
        '@type': 'messages',
        'total_count': 1,
        'messages': [_rawChannelPost(101, 'blocked-promo stuck cursor')],
      };

      final vm = await openChannelVm(
        seedMessage: _channelPost(101, 'blocked-promo stuck cursor'),
      );

      expect(vm.messages, isEmpty);
      expect(
        historyRequests
            .where((r) => r['only_local'] == false)
            .map((r) => r['from_message_id']),
        [0, 101],
      );
    },
  );

  test(
    'a message deleted during the latest refresh backfill stays deleted',
    () async {
      historyHandler = (request) {
        final fromId = request['from_message_id'] as int? ?? 0;
        if (fromId == 0) {
          return {
            '@type': 'messages',
            'total_count': 1,
            'messages': [_rawChannelPost(101, 'blocked-promo latest ad')],
          };
        }
        return {
          '@type': 'messages',
          'total_count': 0,
          'messages': const <Map<String, dynamic>>[],
        };
      };
      final vm = await openChannelVm(
        seedMessage: _channelPost(101, 'blocked-promo latest ad'),
      );
      expect(vm.messages, isEmpty);

      final olderPage = Completer<Map<String, dynamic>>();
      historyHandler = (request) {
        final fromId = request['from_message_id'] as int? ?? 0;
        if (fromId == 0) {
          return {
            '@type': 'messages',
            'total_count': 1,
            'messages': [_rawChannelPost(101, 'blocked-promo latest ad')],
          };
        }
        return olderPage.future;
      };
      historyRequests.clear();
      final loading = vm.loadLatestHistory();
      for (var i = 0; i < 40; i++) {
        if (historyRequests.any((r) => r['from_message_id'] == 101)) break;
        await pumpEventQueue();
      }
      expect(historyRequests.any((r) => r['from_message_id'] == 101), isTrue);

      vm.applyLiveUpdateForTesting({
        '@type': 'updateDeleteMessages',
        'chat_id': _channelId,
        'message_ids': [100],
        'is_permanent': true,
      });
      olderPage.complete({
        '@type': 'messages',
        'total_count': 2,
        'messages': [
          _rawChannelPost(100, 'deleted post 100'),
          _rawChannelPost(99, 'visible post 99'),
        ],
      });
      expect(await loading, isTrue);
      expect(vm.messages.map((m) => m.id), [99]);
    },
  );

  Future<void> pumpChatView(
    WidgetTester tester, {
    ChatMessage? seedMessage,
    int? initialMessageId,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    final accounts = AccountStore(prefs);
    final auth = AuthManager();
    final translation = TranslationController(prefs);
    addTearDown(theme.dispose);
    addTearDown(accounts.dispose);
    addTearDown(auth.dispose);
    addTearDown(translation.dispose);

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
            brightness: Brightness.dark,
            extensions: [AppColors.dark],
            platform: TargetPlatform.iOS,
          ),
          locale: const Locale('zh', 'CN'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: ChatView(
            chatId: _channelId,
            title: 'Channel',
            seedMessage: seedMessage,
            initialMessageId: initialMessageId,
          ),
        ),
      ),
    );
  }

  testWidgets(
    'ChatView displays older unblocked posts without scrolling when latest post is keyword-blocked',
    (tester) async {
      historyHandler = (request) {
        final fromId = request['from_message_id'] as int? ?? 0;
        if (fromId == 0) {
          return {
            '@type': 'messages',
            'total_count': 1,
            'messages': [_rawChannelPost(101, 'blocked-promo latest ad')],
          };
        }
        if (fromId == 101) {
          return {
            '@type': 'messages',
            'total_count': 5,
            'messages': [
              for (var id = 100; id >= 96; id--)
                _rawChannelPost(id, 'Visible channel post #$id'),
            ],
          };
        }
        return {
          '@type': 'messages',
          'total_count': 0,
          'messages': const <Map<String, dynamic>>[],
        };
      };

      await pumpChatView(
        tester,
        seedMessage: _channelPost(101, 'blocked-promo latest ad'),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(
        find.textContaining('Visible channel post #100', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.textContaining('blocked-promo', findRichText: true),
        findsNothing,
      );
      final transcriptOpacity = tester.widget<Opacity>(
        find
            .ancestor(
              of: find.textContaining(
                'Visible channel post #100',
                findRichText: true,
              ),
              matching: find.byType(Opacity),
            )
            .first,
      );
      expect(transcriptOpacity.opacity, 1.0);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 6));
      await tester.pump();
    },
  );

  testWidgets(
    'ChatView automatically loads older posts when a live keyword rule hides all loaded messages',
    (tester) async {
      KeywordBlocker.shared.replaceAll(const []);
      chatResponse = {
        '@type': 'chat',
        'id': _channelId,
        'title': 'Channel',
        'type': {
          '@type': 'chatTypeSupergroup',
          'supergroup_id': _supergroupId,
          'is_channel': true,
        },
        'unread_count': 0,
        'last_read_inbox_message_id': 200,
        'last_message': _rawChannelPost(200, 'soon-hidden post 200'),
      };
      historyHandler = (request) {
        final fromId = request['from_message_id'] as int? ?? 0;
        if (fromId == 0) {
          return {
            '@type': 'messages',
            'total_count': 15,
            'messages': [
              for (var id = 200; id >= 186; id--)
                _rawChannelPost(id, 'soon-hidden post $id'),
            ],
          };
        }
        if (fromId == 186) {
          return {
            '@type': 'messages',
            'total_count': 5,
            'messages': [
              for (var id = 185; id >= 181; id--)
                _rawChannelPost(id, 'Older surviving post #$id'),
            ],
          };
        }
        return {
          '@type': 'messages',
          'total_count': 0,
          'messages': const <Map<String, dynamic>>[],
        };
      };

      await pumpChatView(
        tester,
        seedMessage: _channelPost(200, 'soon-hidden post 200'),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(
        find.textContaining('soon-hidden post 200', findRichText: true),
        findsOneWidget,
      );

      // Hide every currently loaded message without touching or scrolling the
      // transcript. Short-transcript fill should fetch the older unblocked page
      // automatically.
      KeywordBlocker.shared.replaceAll(const ['soon-hidden']);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(
        find.textContaining('Older surviving post #185', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.textContaining('soon-hidden', findRichText: true),
        findsNothing,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 6));
      await tester.pump();
    },
  );

  testWidgets(
    'ChatView recovers without scrolling when a thin unread open refreshes into a blocked latest page',
    (tester) async {
      chatResponse = {
        '@type': 'chat',
        'id': _channelId,
        'title': 'Channel',
        'type': {
          '@type': 'chatTypeSupergroup',
          'supergroup_id': _supergroupId,
          'is_channel': true,
        },
        'unread_count': 1,
        'last_read_inbox_message_id': 100,
        'last_message': _rawChannelPost(101, 'blocked-promo latest ad'),
      };
      historyHandler = (request) {
        final fromId = request['from_message_id'] as int? ?? 0;
        if (fromId == 100) {
          // Thin around-last-read response: only 1 visible message plus the
          // blocked unread tail, which falls through to latest hydration.
          return {
            '@type': 'messages',
            'total_count': 2,
            'messages': [
              _rawChannelPost(101, 'blocked-promo latest ad'),
              _rawChannelPost(100, 'Visible channel post #100'),
            ],
          };
        }
        if (fromId == 0) {
          // Latest hydration returns only the locally cached blocked post,
          // replacing the thin window with 0 visible messages.
          return {
            '@type': 'messages',
            'total_count': 1,
            'messages': [_rawChannelPost(101, 'blocked-promo latest ad')],
          };
        }
        if (fromId == 101) {
          return {
            '@type': 'messages',
            'total_count': 5,
            'messages': [
              for (var id = 100; id >= 96; id--)
                _rawChannelPost(id, 'Visible channel post #$id'),
            ],
          };
        }
        return {
          '@type': 'messages',
          'total_count': 0,
          'messages': const <Map<String, dynamic>>[],
        };
      };

      await pumpChatView(
        tester,
        seedMessage: _channelPost(101, 'blocked-promo latest ad'),
      );
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(
        find.textContaining('Visible channel post #100', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.textContaining('blocked-promo', findRichText: true),
        findsNothing,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 6));
      await tester.pump();
    },
  );

  testWidgets(
    'a reopened anchored session whose cached posts are now all blocked pages back to visible history',
    (tester) async {
      KeywordBlocker.shared.replaceAll(const []);
      chatResponse = {
        '@type': 'chat',
        'id': _channelId,
        'title': 'Channel',
        'type': {
          '@type': 'chatTypeSupergroup',
          'supergroup_id': _supergroupId,
          'is_channel': true,
        },
        'unread_count': 0,
        'last_read_inbox_message_id': 200,
        'last_message': _rawChannelPost(200, 'Restorable post #200'),
      };
      historyHandler = (request) {
        final fromId = request['from_message_id'] as int? ?? 0;
        if (fromId == 130) {
          return {
            '@type': 'messages',
            'total_count': 5,
            'messages': [
              for (var id = 129; id >= 125; id--)
                _rawChannelPost(id, 'Older survivor #$id'),
            ],
          };
        }
        if (fromId > 0 && fromId < 130) {
          return {
            '@type': 'messages',
            'total_count': 0,
            'messages': const <Map<String, dynamic>>[],
          };
        }
        return {
          '@type': 'messages',
          'total_count': 41,
          'messages': [
            for (var id = 170; id >= 130; id--)
              _rawChannelPost(id, 'Restorable post #$id'),
          ],
        };
      };

      // Open at a message in the middle of the history, so the session is
      // saved as an anchored window with a non-bottom scroll anchor.
      await pumpChatView(tester, initialMessageId: 150);
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(
        find.textContaining('Restorable post #150', findRichText: true),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));

      // A rule added while the chat was closed hides every cached post.
      KeywordBlocker.shared.replaceAll(const ['Restorable']);
      await pumpChatView(tester);
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(
        find.textContaining('Older survivor #129', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.textContaining('Restorable post', findRichText: true),
        findsNothing,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 6));
      await tester.pump();
    },
  );
}
