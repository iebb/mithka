//
//  chat_jump_waiting_test.dart
//
//  Every message jump gets a waiting animation while TDLib loads history
//  around the target: a shared jump-feedback state ([ChatJumpWaitingController])
//  is marked in flight by every jump entry point, shows the indicator only
//  after a real wait (above [ChatJumpWaitingController.showThreshold]), and
//  ends with the existing failure toast when a jump cannot complete.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/chat/chat_jump_waiting_controller.dart';
import 'package:mithka/chat/chat_view.dart';
import 'package:mithka/chat/message_navigation_glow.dart';
import 'package:mithka/chat/messages/message_bubble.dart';
import 'package:mithka/components/ui_components.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/platform/reduced_motion.dart';
import 'package:mithka/settings/ai_translation/translation_controller.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _chatId = 77;
const _jumpWaitKey = ValueKey('chatJumpWaitingIndicator');

Map<String, dynamic> _message(int id, {int? replyTo, int date = 1700000000}) {
  return {
    '@type': 'message',
    'id': id,
    'chat_id': _chatId,
    'date': date,
    'is_outgoing': false,
    if (replyTo != null)
      'reply_to': {
        '@type': 'messageReplyToMessage',
        'message_id': replyTo,
        'chat_id': _chatId,
      },
    'content': {
      '@type': 'messageText',
      'text': {
        '@type': 'formattedText',
        'text': 'm $id',
        'entities': <Map<String, dynamic>>[],
      },
    },
  };
}

/// The marker is a sibling of the text bubble inside the same MessageBubble.
Finder replyQuoteOf(int messageId) => find.descendant(
  of: find.byWidgetPredicate(
    (widget) => widget is MessageBubble && widget.message.id == messageId,
  ),
  matching: find.byKey(const ValueKey('messageReplyOpenOriginal')),
);

Finder bubbleOf(int messageId) =>
    find.byKey(ValueKey('messageTextBubble-$messageId'));

Future<Map<String, dynamic>> _okResponse(Map<String, dynamic> _) async =>
    const <String, dynamic>{'@type': 'ok'};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late StreamController<Map<String, dynamic>> updates;
  late Future<Map<String, dynamic>> Function(Map<String, dynamic>) handler;
  Completer<Map<String, dynamic>>? held;

  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
    updates = StreamController<Map<String, dynamic>>.broadcast();
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async {
          if (held != null) return held!.future;
          return handler(request);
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
    held = null;
    handler = _okResponse;
    ReducedMotion.shared.value = false;
  });

  tearDown(() {
    ReducedMotion.shared.value = false;
  });

  /// Opens the chat with [world] as the initial window and settles the
  /// entrance so jumps can be tapped. [initialMessageId] opens positioned on
  /// that message so its bubble (and any reply marker) is built. [wide] uses
  /// a desktop width so the search results pane renders inline beside the
  /// transcript.
  Future<void> pumpChat(
    WidgetTester tester, {
    required List<Map<String, dynamic>> world,
    Map<int, Map<String, dynamic>>? extraMessages,
    int? initialMessageId,
    bool wide = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = wide
        ? const Size(1200, 844)
        : const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    clearChatMemoryCaches();

    final byId = <int, Map<String, dynamic>>{
      for (final m in world) m['id'] as int: m,
    };
    final allMessages = <int, Map<String, dynamic>>{...byId};
    if (extraMessages != null) allMessages.addAll(extraMessages);
    handler = (request) async {
      switch (request['@type']) {
        case 'getChatHistory':
          return {
            '@type': 'messages',
            'total_count': world.length,
            'messages': world.reversed.toList(growable: false),
          };
        case 'getMessages':
          final wanted = (request['message_ids'] as List?)
              ?.cast<int>()
              .where(allMessages.containsKey)
              .toList(growable: false);
          return {
            '@type': 'messages',
            'messages': [for (final id in wanted ?? []) allMessages[id]!],
          };
        default:
          return const <String, dynamic>{'@type': 'ok'};
      }
    };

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
            platform: TargetPlatform.linux,
          ),
          locale: const Locale('en'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: ChatView(
            chatId: _chatId,
            title: 'Chat',
            initialMessageId: initialMessageId,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(seconds: 1));
    // Finish the initial entrance so the transcript is interactive.
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 120));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(seconds: 1));
  }

  /// Makes getMessage for message 99 hang until [releaseGetMessage] is called.
  void holdGetMessage() {
    held = Completer<Map<String, dynamic>>();
  }

  void releaseGetMessage(Map<String, dynamic> message) {
    held!.complete(message);
    held = null;
  }

  testWidgets(
    'a reply jump to a not-yet-loaded message waits, then clears on landing',
    (tester) async {
      final world = <Map<String, dynamic>>[
        for (final id in List.generate(25, (i) => i + 1))
          _message(id, replyTo: id == 20 ? 99 : null),
        _message(99),
      ];
      // Resolving the reply preview for message 20 fetches message 99 without
      // adding it to the transcript window, so its marker shows but the jump
      // still waits on TDLib.
      await pumpChat(
        tester,
        world: world,
        initialMessageId: 20,
        // Message 99 resolves the reply preview so the marker shows, but it is
        // not part of the transcript window, so the jump still waits on TDLib.
        extraMessages: {99: _message(99)},
      );

      holdGetMessage();
      handler = (request) async {
        if (request['@type'] == 'getMessage' && request['message_id'] == 99) {
          return held!.future;
        }
        switch (request['@type']) {
          case 'getChatHistory':
            return {
              '@type': 'messages',
              'total_count': world.length,
              'messages': [for (final m in world.reversed) m],
            };
          case 'getMessages':
            return {
              '@type': 'messages',
              'messages': [_message(99)],
            };
          default:
            return const <String, dynamic>{'@type': 'ok'};
        }
      };
      // Bubble 20 quotes message 99, which is not in the loaded window.
      await tester.tap(replyQuoteOf(20));
      await tester.pump();

      // No flash while the wait is short.
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(_jumpWaitKey), findsNothing);

      // A real wait shows the indicator.
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(_jumpWaitKey), findsOneWidget);

      // History loads, the jump lands, the indicator comes down. Pump fixed
      // slices: pumpAndSettle never settles while the repeating spinner is up.
      releaseGetMessage(_message(99));
      var landed = false;
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 150));
        if (find.byKey(_jumpWaitKey).evaluate().isEmpty) {
          landed = true;
          break;
        }
      }
      expect(landed, isTrue, reason: 'the waiting indicator came down');
      expect(bubbleOf(99), findsOneWidget);
      expect(find.byType(MessageNavigationGlow), findsOneWidget);
    },
  );

  testWidgets('a slow jump centers the waiting indicator on screen', (
    tester,
  ) async {
    final world = <Map<String, dynamic>>[
      for (final id in List.generate(25, (i) => i + 1))
        _message(id, replyTo: id == 20 ? 99 : null),
      _message(99),
    ];
    await pumpChat(
      tester,
      world: world,
      initialMessageId: 20,
      extraMessages: {99: _message(99)},
    );

    holdGetMessage();
    handler = (request) async {
      if (request['@type'] == 'getMessage' && request['message_id'] == 99) {
        return held!.future;
      }
      switch (request['@type']) {
        case 'getChatHistory':
          return {
            '@type': 'messages',
            'total_count': world.length,
            'messages': world.reversed.toList(growable: false),
          };
        case 'getMessages':
          return {
            '@type': 'messages',
            'messages': [_message(99)],
          };
        default:
          return const <String, dynamic>{'@type': 'ok'};
      }
    };

    await tester.tap(replyQuoteOf(20));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final indicatorFinder = find.byKey(_jumpWaitKey);
    expect(indicatorFinder, findsOneWidget);

    // The 390x844 Scaffold body fills the screen, so its Stack center is the
    // screen center (195, 422), far below the chat header.
    final center = tester.getCenter(indicatorFinder);
    expect(center.dx, closeTo(195, 2));
    expect(center.dy, closeTo(422, 2));
    expect(center.dy, greaterThan(300));

    final ignorePointers = find.descendant(
      of: indicatorFinder,
      matching: find.byType(IgnorePointer),
    );
    expect(ignorePointers, findsWidgets);
    for (final element in ignorePointers.evaluate()) {
      expect((element.widget as IgnorePointer).ignoring, isTrue);
    }

    releaseGetMessage(_message(99));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 150));
      if (find.byKey(_jumpWaitKey).evaluate().isEmpty) break;
    }
    expect(find.byKey(_jumpWaitKey), findsNothing);
  });

  testWidgets('a reply jump that cannot complete ends with a failure toast', (
    tester,
  ) async {
    final world = <Map<String, dynamic>>[
      for (final id in List.generate(25, (i) => i + 1))
        _message(id, replyTo: id == 20 ? 99 : null),
    ];
    await pumpChat(
      tester,
      world: world,
      initialMessageId: 20,
      extraMessages: {99: _message(99)},
    );

    holdGetMessage();
    handler = (request) async {
      if (request['@type'] == 'getMessage' && request['message_id'] == 99) {
        return held!.future;
      }
      if (request['@type'] == 'getChatHistory') {
        return {
          '@type': 'messages',
          'total_count': 0,
          'messages': <Map<String, dynamic>>[],
        };
      }
      return const <String, dynamic>{'@type': 'ok'};
    };

    await tester.tap(replyQuoteOf(20));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400)); // past the threshold
    expect(find.byKey(_jumpWaitKey), findsOneWidget);

    // TDLib cannot resolve the target: the wait ends and failure is reported.
    held!.completeError(
      TdError(<String, dynamic>{
        '@type': 'error',
        'code': 404,
        'message': 'Not Found',
      }),
    );
    held = null;
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 150));
      if (find.byKey(_jumpWaitKey).evaluate().isEmpty) break;
    }
    expect(find.byKey(_jumpWaitKey), findsNothing);
    expect(find.text(AppStrings.t(AppStringKeys.errorGeneric)), findsOneWidget);
  });

  testWidgets('an instant jump never flashes the indicator', (tester) async {
    final world = <Map<String, dynamic>>[
      for (final id in List.generate(25, (i) => i + 1))
        _message(id, replyTo: id == 20 ? 15 : null),
    ];
    // Open on 15 so the jump target is fully on screen: the jump is instant
    // and must not flash the indicator.
    await pumpChat(tester, world: world, initialMessageId: 15);

    // Bubble 20 quotes message 15, already in the loaded window.
    await tester.tap(replyQuoteOf(20));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.byKey(_jumpWaitKey), findsNothing);
    expect(bubbleOf(15), findsOneWidget);
  });

  testWidgets('the indicator respects reduced motion', (tester) async {
    ReducedMotion.shared.value = true;

    final world = <Map<String, dynamic>>[
      for (final id in List.generate(25, (i) => i + 1))
        _message(id, replyTo: id == 20 ? 99 : null),
    ];
    await pumpChat(
      tester,
      world: world,
      initialMessageId: 20,
      extraMessages: {99: _message(99)},
    );

    holdGetMessage();
    handler = (request) async {
      if (request['@type'] == 'getMessage' && request['message_id'] == 99) {
        return held!.future;
      }
      switch (request['@type']) {
        case 'getChatHistory':
          return {
            '@type': 'messages',
            'total_count': world.length,
            'messages': world.reversed.toList(growable: false),
          };
        case 'getMessages':
          return {
            '@type': 'messages',
            'messages': [_message(99)],
          };
        default:
          return const <String, dynamic>{'@type': 'ok'};
      }
    };

    await tester.tap(replyQuoteOf(20));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    // Still shows, just without motion.
    expect(find.byKey(_jumpWaitKey), findsOneWidget);

    releaseGetMessage(_message(99));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 150));
      if (find.byKey(_jumpWaitKey).evaluate().isEmpty) break;
    }
    expect(find.byKey(_jumpWaitKey), findsNothing);
  });

  testWidgets('a search-result jump waits and clears on landing', (
    tester,
  ) async {
    final world = <Map<String, dynamic>>[
      for (final id in List.generate(20, (i) => i + 1)) _message(id),
    ];
    final target = _message(40);
    await pumpChat(tester, world: world, wide: true);

    handler = (request) async {
      switch (request['@type']) {
        case 'getChatHistory':
          return {
            '@type': 'messages',
            'total_count': world.length,
            'messages': world.reversed.toList(growable: false),
          };
        case 'searchChatMessages':
          return {
            '@type': 'messages',
            'total_count': 1,
            'messages': [target],
          };
        default:
          return const <String, dynamic>{'@type': 'ok'};
      }
    };

    // Open search and type: the debounce fires a real searchChatMessages round.
    await tester.tap(find.byKey(const ValueKey('chatHeaderSearch')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('chatSearchField')),
      'needle',
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('m 40'), findsOneWidget);

    holdGetMessage();
    handler = (request) async {
      if (request['@type'] == 'getMessage' && request['message_id'] == 40) {
        return held!.future;
      }
      switch (request['@type']) {
        case 'getChatHistory':
          return {
            '@type': 'messages',
            'total_count': world.length,
            'messages': world.reversed.toList(growable: false),
          };
        case 'searchChatMessages':
          return {
            '@type': 'messages',
            'total_count': 1,
            'messages': [target],
          };
        default:
          return const <String, dynamic>{'@type': 'ok'};
      }
    };

    // Tap the hit: the jump waits on getMessage.
    await tester.tap(find.text('m 40').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(_jumpWaitKey), findsOneWidget);

    releaseGetMessage(target);
    var landed = false;
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 150));
      if (find.byKey(_jumpWaitKey).evaluate().isEmpty) {
        landed = true;
        break;
      }
    }
    expect(landed, isTrue, reason: 'the waiting indicator came down');
    expect(bubbleOf(40), findsOneWidget);
  });

  testWidgets(
    'jump waiting indicator paints frosted glass medallion in light and dark',
    (tester) async {
      const key = _jumpWaitKey;
      final indicatorFinder = find.byKey(key);

      BoxDecoration fillDecoration() {
        final backdrop = find.descendant(
          of: indicatorFinder,
          matching: find.byType(BackdropFilter),
        );
        expect(backdrop, findsOneWidget);
        final fills = find.descendant(
          of: backdrop,
          matching: find.byType(DecoratedBox),
        );
        expect(fills, findsOneWidget);
        return tester.widget<DecoratedBox>(fills).decoration as BoxDecoration;
      }

      void expectNonBlocking() {
        final ignorePointers = find.descendant(
          of: indicatorFinder,
          matching: find.byType(IgnorePointer),
        );
        expect(ignorePointers, findsWidgets);
        for (final element in ignorePointers.evaluate()) {
          expect((element.widget as IgnorePointer).ignoring, isTrue);
        }
      }

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            brightness: Brightness.light,
            extensions: [AppColors.light],
          ),
          home: const Scaffold(
            body: Center(child: AppJumpWaitingIndicator(key: key)),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final size = tester.getSize(indicatorFinder);
      expect(size, const Size(56, 56));
      expect(size.width, greaterThanOrEqualTo(52));
      expect(size.height, size.width);
      final lightDecoration = fillDecoration();
      expect(lightDecoration.shape, BoxShape.circle);
      final lightFill = lightDecoration.color!;
      expect(lightFill.a, greaterThan(0.5));
      expect(lightFill.a, lessThan(0.95));
      expect(lightFill.r, greaterThan(0.5));
      expect(lightFill, isNot(Colors.black));
      // The shadow box outside BackdropFilter carries no fill to block blur.
      final backdropFinder = find.descendant(
        of: indicatorFinder,
        matching: find.byType(BackdropFilter),
      );
      final shadowBox = tester.widget<DecoratedBox>(
        find
            .ancestor(of: backdropFinder, matching: find.byType(DecoratedBox))
            .first,
      );
      expect((shadowBox.decoration as BoxDecoration).color, isNull);
      expectNonBlocking();
      expect(
        find.descendant(
          of: indicatorFinder,
          matching: find.byType(AppActivityIndicator),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: indicatorFinder,
          matching: find.byType(ExcludeSemantics),
        ),
        findsOneWidget,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            brightness: Brightness.dark,
            extensions: [AppColors.dark],
          ),
          home: const Scaffold(
            body: Center(child: AppJumpWaitingIndicator(key: key)),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.getSize(indicatorFinder), const Size(56, 56));
      final darkFill = fillDecoration().color!;
      expect(darkFill.a, greaterThan(0.5));
      expect(darkFill.a, lessThan(0.95));
      expect(darkFill.r, lessThan(lightFill.r));
      expect(darkFill, isNot(Colors.black));
      expectNonBlocking();
      expect(
        find.descendant(
          of: indicatorFinder,
          matching: find.byType(AppActivityIndicator),
        ),
        findsOneWidget,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets('jump waiting indicator settles instantly under reduced motion', (
    tester,
  ) async {
    ReducedMotion.shared.value = true;
    const key = _jumpWaitKey;
    final indicatorFinder = find.byKey(key);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          brightness: Brightness.dark,
          extensions: [AppColors.dark],
        ),
        home: const Scaffold(
          body: Center(child: AppJumpWaitingIndicator(key: key)),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(indicatorFinder, findsOneWidget);
    expect(tester.getSize(indicatorFinder), const Size(56, 56));
    expect(
      find.descendant(
        of: indicatorFinder,
        matching: find.byType(AppActivityIndicator),
      ),
      findsNothing,
    );
    final opacity = tester.widget<Opacity>(
      find.descendant(of: indicatorFinder, matching: find.byType(Opacity)),
    );
    expect(opacity.opacity, 1.0);
    final darkFill = tester.widget<DecoratedBox>(
      find.descendant(
        of: find.descendant(
          of: indicatorFinder,
          matching: find.byType(BackdropFilter),
        ),
        matching: find.byType(DecoratedBox),
      ),
    );
    final color = (darkFill.decoration as BoxDecoration).color!;
    expect(color.a, greaterThan(0.5));
    expect(color.a, lessThan(0.95));

    // MediaQuery.disableAnimations also suppresses the entrance and spin.
    ReducedMotion.shared.value = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          brightness: Brightness.light,
          extensions: [AppColors.light],
        ),
        home: const MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: Center(child: AppJumpWaitingIndicator(key: key)),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(
      find.descendant(
        of: indicatorFinder,
        matching: find.byType(AppActivityIndicator),
      ),
      findsNothing,
    );
    final mqOpacity = tester.widget<Opacity>(
      find.descendant(of: indicatorFinder, matching: find.byType(Opacity)),
    );
    expect(mqOpacity.opacity, 1.0);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  // ----- controller-level tests: threshold, staleness, generation guard -----

  group('ChatJumpWaitingController', () {
    late ChatJumpWaitingController controller;

    setUp(() {
      controller = ChatJumpWaitingController();
    });

    tearDown(() {
      controller.dispose();
    });

    test('does not show for an instant jump', () async {
      final gen = controller.beginJump(1);
      expect(controller.shouldShow, isFalse);
      expect(controller.isWaiting, isTrue);
      controller.endJump(generation: gen);
      await Future.delayed(ChatJumpWaitingController.showThreshold);
      expect(controller.shouldShow, isFalse);
      expect(controller.isWaiting, isFalse);
    });

    test('shows after the threshold and clears on landing', () async {
      controller.beginJump(1);
      expect(controller.shouldShow, isFalse);
      await Future.delayed(ChatJumpWaitingController.showThreshold);
      expect(controller.shouldShow, isTrue);
      controller.endJump(generation: 1);
      expect(controller.shouldShow, isFalse);
      expect(controller.isWaiting, isFalse);
    });

    test('a stale jump cannot clear a newer one', () async {
      final genA = controller.beginJump(1);
      await Future.delayed(const Duration(milliseconds: 50));
      final genB = controller.beginJump(2);
      // The newer jump supersedes: the stale clear is a no-op.
      controller.endJump(generation: genA);
      expect(controller.shouldShow, isFalse);
      expect(controller.targetMessageId, 2);
      controller.endJump(generation: genB);
      expect(controller.isWaiting, isFalse);
      expect(controller.targetMessageId, isNull);
    });

    test(
      'the indicator stays up while a newer jump is still in flight',
      () async {
        final genA = controller.beginJump(1);
        await Future.delayed(ChatJumpWaitingController.showThreshold);
        expect(controller.shouldShow, isTrue);
        final genB = controller.beginJump(2);
        controller.endJump(generation: genA); // stale: must not take it down
        expect(controller.shouldShow, isTrue);
        controller.endJump(generation: genB);
        expect(controller.shouldShow, isFalse);
      },
    );
  });
}
