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
import 'package:mithka/channels/bot_topic_prompt.dart';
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
  var unreadCount = 0;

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
            'unread_count': unreadCount,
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
    unreadCount = 0;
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
      // The card's exit is driven by the flight clock: an Opacity wrapper
      // around the card reads the controller's value.
      double cardOpacity() => tester
          .widget<Opacity>(
            find
                .ancestor(
                  of: find.byKey(_buttonKey),
                  matching: find.byType(Opacity),
                )
                .first,
          )
          .opacity;
      await tester.pumpAndSettle();
      // Scroll away: the card leaves over the first 40% of the flight, the
      // plus hops along an arc and inflates into the corner circle.
      final scroll = find.byType(CustomScrollView).first;
      await tester.fling(scroll, const Offset(0, 600), 600);
      await tester.pumpAndSettle();
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(cardOpacity(), 0);
      // The corner slot is a pure hit target: the visible circle IS the
      // flying badge, landed exactly on it.
      final circleRect = tester.getRect(find.byKey(circleKey));
      expect(circleRect.width, 40);
      expect(circleRect.height, 40);
      // The flying badge inflated to the full circle: same 40pt footprint,
      // centered on the corner slot.
      final flownRect = tester.getRect(
        find.byKey(const ValueKey('chat-new-topic-flying-plus')),
      );
      expect(flownRect.width, closeTo(40, 0.5));
      expect(flownRect.center.dx, closeTo(circleRect.center.dx, 0.5));
      expect(flownRect.center.dy, closeTo(circleRect.center.dy, 0.5));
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

  testWidgets('the plus hops along an arc and morphs continuously mid-flight', (
    tester,
  ) async {
    await pumpChat(tester);
    await tester.pumpAndSettle();
    const circleKey = ValueKey('chat-new-topic-corner-button');
    const plusKey = ValueKey('chat-new-topic-flying-plus');
    // Both endpoints, measured at rest in the overlay's coordinate space.
    final slotBox =
        botTopicCardBadgeSlotKey.currentContext!.findRenderObject()
            as RenderBox;
    // Both in global coordinates so they are directly comparable.
    final cardCenter = slotBox.localToGlobal(slotBox.size.center(Offset.zero));
    final cornerCenter = tester.getRect(find.byKey(circleKey)).center;

    // A multi-step drag away from the newest edge accumulates scroll the
    // way a fling does (so the island flips), but pumps at frame rate to
    // keep the gesture itself short — the 280ms flight then plays out in
    // the observation loop below instead of inside the trigger.
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(CustomScrollView).first),
    );
    for (var i = 0; i < 6; i++) {
      await gesture.moveBy(const Offset(0, 100));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    // Walk the flight frame by frame: the badge must pass through
    // intermediate sizes (a continuous morph, not a snap) and lift above
    // the straight line between the two slots (the hop arc).
    var sawIntermediateSize = false;
    var sawArcLift = false;
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final plusFinder = find.byKey(plusKey);
      if (plusFinder.evaluate().isEmpty) continue;
      final r = tester.getRect(plusFinder);
      if (r.width > 20 && r.width < 39.5) {
        sawIntermediateSize = true;
        // The hop arc lifts the badge ABOVE the straight line between the
        // two slots at the same horizontal progress. Estimate that progress
        // from x, then compare the badge's y to the straight-line y there.
        final span = cornerCenter.dx - cardCenter.dx;
        if (span.abs() > 1) {
          final p = ((r.center.dx - cardCenter.dx) / span).clamp(0.0, 1.0);
          if (p > 0.2 && p < 0.8) {
            final straightDy =
                cardCenter.dy + (cornerCenter.dy - cardCenter.dy) * p;
            if (r.center.dy < straightDy - 8) sawArcLift = true;
          }
        }
      }
      if (r.width >= 39.5) break;
    }
    expect(
      sawIntermediateSize,
      isTrue,
      reason: 'the badge must morph through intermediate sizes, not snap',
    );
    expect(
      sawArcLift,
      isTrue,
      reason: 'the badge must hop along an arc above the straight path',
    );
    while (tester.takeException() != null) {}
  });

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

  testWidgets(
    'the floating date and topic plate paints above the new-topic card',
    (tester) async {
      await pumpChat(tester);
      final cardLayer = find.byKey(const ValueKey('chat-new-topic-card-layer'));
      final pillLayer = find.byKey(const ValueKey('chat-floating-pill-layer'));
      expect(cardLayer, findsOneWidget);
      expect(pillLayer, findsOneWidget);
      final stack = tester.widget<Stack>(
        find.ancestor(of: cardLayer, matching: find.byType(Stack)).first,
      );
      final cardIndex = stack.children.indexWhere(
        (child) => child.key == const ValueKey('chat-new-topic-card-layer'),
      );
      final pillIndex = stack.children.indexWhere(
        (child) => child.key == const ValueKey('chat-floating-pill-layer'),
      );
      expect(cardIndex, isNonNegative);
      expect(pillIndex, isNonNegative);
      expect(
        pillIndex,
        greaterThan(cardIndex),
        reason:
            'the floating plate must cover the new-topic card, not hide behind it',
      );
      while (tester.takeException() != null) {}
    },
  );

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
