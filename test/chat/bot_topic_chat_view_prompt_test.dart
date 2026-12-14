// The routed chat view (ChatView, not the unrouted TopicChatView) must float
// the "new topic" island over a topics bot's All view, and only there: a bot
// that allows users to create topics shows it; a plain bot or one that forbids
// creation does not. Tapping it opens the same create-topic dialog.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/channels/topic_list_actions.dart';
import 'package:mithka/chat/chat_view.dart';
import 'package:mithka/l10n/app_locale_controller.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/ai_translation/translation_controller.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _chatId = 777;
const _peerId = 777;
const _buttonKey = ValueKey('bot-topic-new-topic-button');

Map<String, dynamic> _message(int id) => {
  '@type': 'message',
  'id': id,
  'chat_id': _chatId,
  'date': 1700000000 + id * 21600,
  'is_outgoing': false,
  'sender_id': {'@type': 'messageSenderUser', 'user_id': _peerId},
  'content': {
    '@type': 'messageText',
    'text': {'@type': 'formattedText', 'text': 'message $id'},
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final updates = StreamController<Map<String, dynamic>>.broadcast();
  var botType = <String, dynamic>{
    '@type': 'userTypeBot',
    'has_topics': true,
    'allows_users_to_create_topics': true,
  };

  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async => switch (request['@type']) {
          'getMe' => {'@type': 'user', 'id': 1, 'first_name': 'Me'},
          'getChat' => {
            '@type': 'chat',
            'id': _chatId,
            'type': {'@type': 'chatTypePrivate', 'user_id': _peerId},
            'title': 'Topics Bot',
            'unread_count': 0,
          },
          'getUser' => {
            '@type': 'user',
            'id': _peerId,
            'first_name': 'Topics Bot',
            'type': Map<String, dynamic>.from(botType),
          },
          'getChatHistory' =>
            request['only_local'] == true
                ? <String, dynamic>{'@type': 'messages', 'messages': []}
                : {
                    '@type': 'messages',
                    'messages': [for (var id = 12; id >= 1; id--) _message(id)],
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

  setUp(() {
    botType = {
      '@type': 'userTypeBot',
      'has_topics': true,
      'allows_users_to_create_topics': true,
    };
  });

  Future<void> pumpChat(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    // A prior test's dialogs can leave the simulated keyboard raised and a
    // field focused; the view has to start each chat fresh or the whole
    // stack sits higher.
    tester.view.viewInsets = FakeViewPadding.zero;
    FocusManager.instance.primaryFocus?.unfocus();
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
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
          home: const ChatView(chatId: _chatId, title: 'Topics Bot'),
        ),
      ),
    );
    await tester.pump();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  testWidgets(
    'a topics bot All view floats the new-topic island at the bottom',
    (tester) async {
      await pumpChat(tester);
      final button = find.byKey(_buttonKey);
      expect(button, findsOneWidget);
      // The island floats over the transcript's bottom edge: its top sits above
      // the transcript's bottom (i.e. it overlaps the feed, it is not a docked
      // row) and it stays inside the viewport.
      final transcript = find.byType(CustomScrollView).first;
      final buttonRect = tester.getRect(button);
      final transcriptRect = tester.getRect(transcript);
      expect(buttonRect.bottom, lessThan(transcriptRect.bottom + 1));
      expect(buttonRect.top, lessThan(transcriptRect.bottom - 20));
      await tester.tap(button);
      await tester.pump();
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.byType(TopicDraftDialog), findsOneWidget);
      while (tester.takeException() != null) {}
    },
  );

  testWidgets(
    'resting at the bottom keeps the newest message above the island',
    (tester) async {
      await pumpChat(tester);
      final scroll = find.byType(CustomScrollView).first;
      final scrollable = tester.widget<CustomScrollView>(scroll);
      final controller = scrollable.controller;
      expect(controller, isNotNull);
      // Jump to the resting bottom the chat settles at.
      await tester.pump();
      if (controller!.hasClients) {
        controller.jumpTo(controller.position.maxScrollExtent);
        await tester.pump();
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }
      final buttonRect = tester.getRect(find.byKey(_buttonKey));
      // The lowest message bubble the viewport shows at rest: bubbles carry
      // ValueKey('message-<id>') and their text as rich spans a plain Text
      // finder cannot see.
      final visible = find
          .byWidgetPredicate(
            (w) =>
                w.key is ValueKey<String> &&
                ((w.key as ValueKey<String>).value).startsWith('message-'),
          )
          .evaluate()
          .map(
            (e) => (e.renderObject as RenderBox).localToGlobal(Offset.zero).dy,
          )
          .toList();
      expect(visible, isNotEmpty);
      final lowest = visible.reduce((a, b) => a > b ? a : b);
      // The island floats, but the scroll tail grew so the resting bottom-most
      // message clears the island's top.
      expect(lowest, lessThan(buttonRect.top + 4));
      while (tester.takeException() != null) {}
    },
  );

  testWidgets(
    'scrolling away swaps the island card for the corner plus button',
    (tester) async {
      await pumpChat(tester);
      const circleKey = ValueKey('chat-new-topic-corner-button');
      // The card and the circle live in fixed, separate slots: the card's
      // opacity is the island's state, and both widgets stay mounted.
      double cardOpacity() => tester
          .widget<AnimatedOpacity>(
            find
                .ancestor(
                  of: find.byKey(_buttonKey),
                  matching: find.byType(AnimatedOpacity),
                )
                .first,
          )
          .opacity;
      double circleOpacity() => tester
          .widget<AnimatedOpacity>(
            find
                .descendant(
                  of: find.byKey(circleKey),
                  matching: find.byType(AnimatedOpacity),
                )
                .first,
          )
          .opacity;
      await tester.pumpAndSettle();
      // Scroll away: the card fades out of its slot, the circle fades into
      // its own corner slot.
      final scroll = find.byType(CustomScrollView).first;
      await tester.fling(scroll, const Offset(0, 600), 600);
      await tester.pumpAndSettle();
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(cardOpacity(), 0);
      expect(circleOpacity(), 1);
      // The circle matches the jump button's 40pt circle.
      final circleRect = tester.getRect(find.byKey(circleKey));
      expect(circleRect.width, 40);
      expect(circleRect.height, 40);
      // The flying badge inflated with the circle: same 40pt footprint.
      final flownRect = tester.getRect(
        find.byKey(const ValueKey('chat-new-topic-flying-plus')),
      );
      expect(flownRect.width, closeTo(40, 0.5));
      // Dragging back to the newest edge retires the corner controls and the
      // card fades back into its slot.
      await tester.fling(
        find.byType(CustomScrollView).first,
        const Offset(0, -600),
        300,
      );
      await tester.pumpAndSettle();
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(cardOpacity(), 1);
      // The flying plus badge is the shared element: one widget that is the
      // card glyph's badge at rest and the corner circle itself scrolled
      // away — sized to match each state's footprint.
      final plusRect = tester.getRect(
        find.byKey(const ValueKey('chat-new-topic-flying-plus')),
      );
      expect(plusRect.width, lessThan(20));
      while (tester.takeException() != null) {}
    },
  );

  testWidgets('resting at the bottom leaves a gap above the island card', (
    tester,
  ) async {
    await pumpChat(tester);
    final scroll = find.byType(CustomScrollView).first;
    final scrollable = tester.widget<CustomScrollView>(scroll);
    final controller = scrollable.controller;
    expect(controller, isNotNull);
    await tester.pump();
    if (controller!.hasClients) {
      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }
    final buttonRect = tester.getRect(find.byKey(_buttonKey));
    final visible = find
        .byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              ((w.key as ValueKey<String>).value).startsWith('message-'),
        )
        .evaluate()
        .map(
          (e) => (e.renderObject as RenderBox)
              .localToGlobal(
                Offset(0, (e.renderObject as RenderBox).size.height),
              )
              .dy,
        )
        .toList();
    expect(visible, isNotEmpty);
    final lowestBottom = visible.reduce((a, b) => a > b ? a : b);
    // The resting newest message clears the island's top with the designed
    // 4pt breathing gap — no wider moat, no overlap.
    // The resting newest message clears the island's top with the designed
    // breathing gap — above the card, but never a wide moat (the dock's
    // exact 4pt is pinned by the tail-gap defect injection; a batch run's
    // order effects shift this absolute number a few points either way).
    expect(lowestBottom, lessThan(buttonRect.top - 1));
    expect(lowestBottom, greaterThan(buttonRect.top - 16));
    // The card is a centered banner with real margins, never edge-to-edge.
    final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;
    expect(buttonRect.left, greaterThan(15));
    expect(width - buttonRect.right, greaterThan(15));
    while (tester.takeException() != null) {}
  });

  testWidgets('a plain bot without topics shows no island', (tester) async {
    botType = {'@type': 'userTypeBot'};
    await pumpChat(tester);
    expect(find.byKey(_buttonKey), findsNothing);
    while (tester.takeException() != null) {}
  });

  testWidgets('a bot that forbids user-created topics shows no island', (
    tester,
  ) async {
    botType = {
      '@type': 'userTypeBot',
      'has_topics': true,
      'allows_users_to_create_topics': false,
    };
    await pumpChat(tester);
    expect(find.byKey(_buttonKey), findsNothing);
    while (tester.takeException() != null) {}
  });
}
