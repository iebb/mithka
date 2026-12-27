import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/chat/chat_jump_waiting_controller.dart';
import 'package:mithka/chat/chat_view.dart';
import 'package:mithka/components/app_date_picker.dart';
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

int _packed(int serverId) => serverId << 20;

Map<String, dynamic> _message(int serverId, {required int date}) => {
  '@type': 'message',
  'id': _packed(serverId),
  'chat_id': _chatId,
  'date': date,
  'is_outgoing': false,
  'sender_id': {'@type': 'messageSenderUser', 'user_id': 55},
  'content': {
    '@type': 'messageText',
    'text': {
      '@type': 'formattedText',
      'text': 'm $serverId',
      'entities': <Map<String, dynamic>>[],
    },
  },
};

Finder bubbleOf(int packedMessageId) =>
    find.byKey(ValueKey('messageTextBubble-$packedMessageId'));

TdError _notFound() => TdError(<String, dynamic>{
  '@type': 'error',
  'code': 404,
  'message': 'Not Found',
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late StreamController<Map<String, dynamic>> updates;
  late Future<Map<String, dynamic>> Function(Map<String, dynamic>) handler;
  late List<Map<String, dynamic>> requests;
  late Future<Map<String, dynamic>> Function(Map<String, dynamic>)
  byDateHandler;

  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
    updates = StreamController<Map<String, dynamic>>.broadcast();
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async {
          requests.add(Map<String, dynamic>.from(request));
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
    requests = <Map<String, dynamic>>[];
    byDateHandler = (_) async => const {'@type': 'ok'};
    handler = (request) async => request['@type'] == 'getChatMessageByDate'
        ? byDateHandler(request)
        : const <String, dynamic>{'@type': 'ok'};
    ReducedMotion.shared.value = false;
  });

  tearDown(() {
    ReducedMotion.shared.value = false;
  });

  Future<void> pumpChat(
    WidgetTester tester, {
    required List<Map<String, dynamic>> world,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    clearChatMemoryCaches();

    final allMessages = <int, Map<String, dynamic>>{
      for (final m in world) m['id'] as int: m,
    };
    byDateHandler = (_) async => world.last;
    handler = (request) async {
      switch (request['@type']) {
        case 'getChatMessageByDate':
          return byDateHandler(request);
        case 'getChatHistory':
          final fromId = request['from_message_id'] as int? ?? 0;
          final limit = request['limit'] as int? ?? 100;
          if (fromId == 0) {
            final recentCutoff =
                DateTime.now().millisecondsSinceEpoch ~/ 1000 - 7200;
            final initial =
                world
                    .where((m) => (m['date'] as int) >= recentCutoff)
                    .toList(growable: false)
                  ..sort(
                    (a, b) => (b['date'] as int).compareTo(a['date'] as int),
                  );
            final page = initial.take(limit).toList(growable: false);
            return {
              '@type': 'messages',
              'total_count': page.length,
              'messages': page,
            };
          }
          final candidates =
              allMessages.values
                  .where((m) => (m['id'] as int) <= fromId)
                  .toList(growable: false)
                ..sort((a, b) => (b['id'] as int).compareTo(a['id'] as int));
          final page = candidates.take(limit).toList(growable: false);
          return {
            '@type': 'messages',
            'total_count': page.length,
            'messages': page,
          };
        case 'getMessage':
          final found = allMessages[request['message_id'] as int];
          if (found == null) throw _notFound();
          return found;
        case 'getMessages':
          final ids = (request['message_ids'] as List?)?.cast<int>() ?? [];
          return {
            '@type': 'messages',
            'messages': [
              for (final id in ids)
                if (allMessages[id] != null) allMessages[id]!,
            ],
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
          home: const ChatView(chatId: _chatId, title: 'Chat'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(seconds: 1));
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 120));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> openCalendar(WidgetTester tester) async {
    if (find.byKey(const ValueKey('chatSearchDateJump')).evaluate().isEmpty) {
      await tester.tap(find.byKey(const ValueKey('chatHeaderSearch')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }
    await tester.tap(find.byKey(const ValueKey('chatSearchDateJump')));
    // The picker owns a periodic re-probe timer: never pumpAndSettle while open.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> showMonthOf(WidgetTester tester, DateTime month) async {
    final now = DateTime.now();
    var shown = DateTime(now.year, now.month);
    final goal = DateTime(month.year, month.month);
    while (shown != goal) {
      final backwards = shown.isAfter(goal);
      await tester.tap(
        find.byKey(
          ValueKey(
            backwards ? 'appDatePickerPrevMonth' : 'appDatePickerNextMonth',
          ),
        ),
      );
      shown = DateTime(shown.year, shown.month + (backwards ? -1 : 1));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> pumpUntil(
    WidgetTester tester,
    bool Function() condition, {
    int steps = 40,
    Duration step = const Duration(milliseconds: 100),
  }) async {
    for (var i = 0; i < steps; i++) {
      await tester.pump(step);
      if (condition()) return;
    }
  }

  group('ChatJumpWaitingController lookup phase', () {
    test(
      'null target still waits, shows after threshold and ends cleanly',
      () async {
        final controller = ChatJumpWaitingController();
        addTearDown(controller.dispose);
        var notifications = 0;
        controller.addListener(() => notifications++);

        final genA = controller.beginJump();
        expect(controller.isWaiting, isTrue);
        expect(controller.targetMessageId, isNull);
        expect(controller.shouldShow, isFalse);

        await Future<void>.delayed(
          ChatJumpWaitingController.showThreshold +
              const Duration(milliseconds: 80),
        );
        expect(controller.shouldShow, isTrue);
        expect(notifications, greaterThanOrEqualTo(2));

        final genB = controller.beginJump(42);
        controller.endJump(generation: genA);
        expect(controller.isWaiting, isTrue);
        expect(controller.shouldShow, isTrue);
        expect(controller.targetMessageId, 42);

        controller.endJump(generation: genB);
        expect(controller.isWaiting, isFalse);
        expect(controller.shouldShow, isFalse);
        expect(controller.targetMessageId, isNull);
      },
    );

    test('lookup ended before threshold never flashes', () async {
      final controller = ChatJumpWaitingController();
      addTearDown(controller.dispose);
      final gen = controller.beginJump();
      controller.endJump(generation: gen);
      expect(controller.isWaiting, isFalse);
      await Future<void>.delayed(ChatJumpWaitingController.showThreshold);
      expect(controller.shouldShow, isFalse);
    });
  });

  testWidgets(
    'selecting a 40-day-old date waits for confirm then shows lookup waiting and lands',
    (tester) async {
      final now = DateTime.now();
      final targetDate = DateTime(now.year, now.month, now.day - 40);
      final dayStart = targetDate.millisecondsSinceEpoch ~/ 1000;
      final morning = _message(1001, date: dayStart + 8 * 3600);
      final evening = _message(1002, date: dayStart + 20 * 3600);
      final previous = _message(1000, date: dayStart - 3600);
      final recent = [
        for (var serverId = 3000; serverId >= 2976; serverId--)
          _message(
            serverId,
            date: now.millisecondsSinceEpoch ~/ 1000 - (3000 - serverId) * 120,
          ),
      ];
      final morningId = morning['id'] as int;
      await pumpChat(
        tester,
        world: [...recent.reversed, previous, morning, evening],
      );
      byDateHandler = (_) async => evening;

      await openCalendar(tester);
      await showMonthOf(tester, targetDate);
      // Let initial month probes settle; all days in this mode stay tappable
      // unless a probe proves them empty.
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('${targetDate.day}'), findsOneWidget);

      final gate = Completer<Map<String, dynamic>>();
      var lookupRequests = 0;
      byDateHandler = (_) {
        lookupRequests++;
        return gate.future;
      };

      await tester.tap(find.text('${targetDate.day}'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      // Selecting a day only updates the sheet: lookup and jump wait for OK.
      expect(
        find.byKey(const ValueKey('appDatePickerConfirm')),
        findsOneWidget,
      );
      expect(
        tester.widget<Text>(find.text('${targetDate.day}')).style?.color,
        const Color(0xFFFFFFFF),
      );
      expect(lookupRequests, 0);
      expect(find.byKey(_jumpWaitKey), findsNothing);
      expect(bubbleOf(morningId), findsNothing);

      await tester.tap(find.byKey(const ValueKey('appDatePickerConfirm')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 650));

      // OK closed the sheet and started messageAtDate under the shared wait.
      expect(find.byKey(const ValueKey('appDatePickerConfirm')), findsNothing);
      expect(lookupRequests, greaterThanOrEqualTo(1));
      expect(gate.isCompleted, isFalse);
      expect(find.byKey(_jumpWaitKey), findsOneWidget);

      gate.complete(evening);
      await pumpUntil(
        tester,
        () =>
            find.byKey(_jumpWaitKey).evaluate().isEmpty &&
            bubbleOf(morningId).evaluate().isNotEmpty,
      );
      expect(find.byKey(_jumpWaitKey), findsNothing);
      expect(bubbleOf(morningId), findsOneWidget);
      expect(
        find.text(AppStrings.t(AppStringKeys.chatSearchDateJumpFailed)),
        findsNothing,
      );
    },
  );

  testWidgets('failed date lookup clears waiting and toasts failure once', (
    tester,
  ) async {
    final now = DateTime.now();
    final targetDate = DateTime(now.year, now.month, now.day - 40);
    final dayStart = targetDate.millisecondsSinceEpoch ~/ 1000;
    final morning = _message(1101, date: dayStart + 8 * 3600);
    final recent = [
      for (var serverId = 3000; serverId >= 2976; serverId--)
        _message(
          serverId,
          date: now.millisecondsSinceEpoch ~/ 1000 - (3000 - serverId) * 120,
        ),
    ];
    await pumpChat(tester, world: [...recent.reversed, morning]);
    byDateHandler = (_) async => morning;
    await openCalendar(tester);
    await showMonthOf(tester, targetDate);
    await tester.pump(const Duration(milliseconds: 400));

    final gate = Completer<Map<String, dynamic>>();
    var calls = 0;
    byDateHandler = (_) {
      calls++;
      if (calls == 1) return gate.future;
      return Future<Map<String, dynamic>>.error(_notFound());
    };

    await tester.tap(find.text('${targetDate.day}'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byKey(const ValueKey('appDatePickerConfirm')), findsOneWidget);
    expect(find.byKey(_jumpWaitKey), findsNothing);

    await tester.tap(find.byKey(const ValueKey('appDatePickerConfirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 650));
    expect(find.byKey(_jumpWaitKey), findsOneWidget);

    gate.completeError(_notFound());
    // Advance past the remaining bounded anchor retries and their delays.
    await pumpUntil(tester, () => find.byKey(_jumpWaitKey).evaluate().isEmpty);
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(_jumpWaitKey), findsNothing);
    expect(
      find.text(AppStrings.t(AppStringKeys.chatSearchDateJumpFailed)),
      findsOneWidget,
    );
    expect(
      find.text(AppStrings.t(AppStringKeys.chatSearchNoMessagesAtDate)),
      findsNothing,
    );
    expect(bubbleOf(morning['id'] as int), findsNothing);
  });

  testWidgets('proven-empty date clears waiting and reports empty once', (
    tester,
  ) async {
    final now = DateTime.now();
    final targetDate = DateTime(now.year, now.month, now.day - 40);
    final dayStart = targetDate.millisecondsSinceEpoch ~/ 1000;
    final morning = _message(1201, date: dayStart + 8 * 3600);
    final previous = _message(1200, date: dayStart - 3600);
    final recent = [
      for (var serverId = 3000; serverId >= 2976; serverId--)
        _message(
          serverId,
          date: now.millisecondsSinceEpoch ~/ 1000 - (3000 - serverId) * 120,
        ),
    ];
    await pumpChat(tester, world: [...recent.reversed, previous, morning]);
    byDateHandler = (_) async => morning;
    await openCalendar(tester);
    await showMonthOf(tester, targetDate);

    // Return a previous-day anchor from the post-tap lookup: that settled
    // boundary response proves the day empty.
    var inLookup = false;
    final gate = Completer<Map<String, dynamic>>();
    byDateHandler = (_) {
      if (inLookup) return gate.future;
      return Future<Map<String, dynamic>>.value(morning);
    };

    await tester.tap(find.text('${targetDate.day}'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byKey(const ValueKey('appDatePickerConfirm')), findsOneWidget);
    expect(find.byKey(_jumpWaitKey), findsNothing);

    inLookup = true;
    await tester.tap(find.byKey(const ValueKey('appDatePickerConfirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 650));
    expect(find.byKey(_jumpWaitKey), findsOneWidget);

    gate.complete(previous);
    await pumpUntil(
      tester,
      () => find.byKey(_jumpWaitKey).evaluate().isEmpty,
      steps: 20,
    );
    expect(find.byKey(_jumpWaitKey), findsNothing);
    expect(
      find.text(AppStrings.t(AppStringKeys.chatSearchNoMessagesAtDate)),
      findsOneWidget,
    );
    expect(
      find.text(AppStrings.t(AppStringKeys.chatSearchDateJumpFailed)),
      findsNothing,
    );
  });

  testWidgets('close-reopen supersession ignores stale lookup completion', (
    tester,
  ) async {
    final now = DateTime.now();
    final targetDate = DateTime(now.year, now.month, now.day - 40);
    final firstDate = DateTime(targetDate.year, targetDate.month, 10);
    final secondDate = DateTime(targetDate.year, targetDate.month, 15);
    final firstStart = firstDate.millisecondsSinceEpoch ~/ 1000;
    final secondStart = secondDate.millisecondsSinceEpoch ~/ 1000;
    final firstMorning = _message(1301, date: firstStart + 8 * 3600);
    final firstEvening = _message(1302, date: firstStart + 20 * 3600);
    final secondMorning = _message(1311, date: secondStart + 8 * 3600);
    final secondEvening = _message(1312, date: secondStart + 20 * 3600);
    final older = _message(1290, date: firstStart - 86400);
    final recent = [
      for (var serverId = 3000; serverId >= 2976; serverId--)
        _message(
          serverId,
          date: now.millisecondsSinceEpoch ~/ 1000 - (3000 - serverId) * 120,
        ),
    ];
    await pumpChat(
      tester,
      world: [
        ...recent.reversed,
        older,
        firstMorning,
        firstEvening,
        secondMorning,
        secondEvening,
      ],
    );

    byDateHandler = (_) async => firstEvening;
    await openCalendar(tester);
    await showMonthOf(tester, targetDate);
    await tester.pump(const Duration(milliseconds: 400));

    final staleGate = Completer<Map<String, dynamic>>();
    byDateHandler = (_) => staleGate.future;
    await tester.tap(find.text('10'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byKey(const ValueKey('appDatePickerConfirm')), findsOneWidget);
    expect(find.byKey(_jumpWaitKey), findsNothing);
    await tester.tap(find.byKey(const ValueKey('appDatePickerConfirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 650));
    expect(find.byKey(_jumpWaitKey), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('chatSearchClose')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await openCalendar(tester);
    await showMonthOf(tester, secondDate);

    final currentGate = Completer<Map<String, dynamic>>();
    byDateHandler = (_) => currentGate.future;
    await tester.tap(find.text('15'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byKey(const ValueKey('appDatePickerConfirm')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('appDatePickerConfirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 650));
    expect(find.byKey(_jumpWaitKey), findsOneWidget);

    staleGate.complete(firstEvening);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(_jumpWaitKey), findsOneWidget);
    expect(bubbleOf(firstMorning['id'] as int), findsNothing);

    currentGate.complete(secondEvening);
    await pumpUntil(
      tester,
      () =>
          find.byKey(_jumpWaitKey).evaluate().isEmpty &&
          bubbleOf(secondMorning['id'] as int).evaluate().isNotEmpty,
    );
    expect(find.byKey(_jumpWaitKey), findsNothing);
    expect(bubbleOf(secondMorning['id'] as int), findsOneWidget);
    expect(
      find.text(AppStrings.t(AppStringKeys.chatSearchDateJumpFailed)),
      findsNothing,
    );
    expect(
      find.text(AppStrings.t(AppStringKeys.chatSearchNoMessagesAtDate)),
      findsNothing,
    );
  });

  testWidgets('default showAppDatePicker still selects then confirms', (
    tester,
  ) async {
    DateTime? picked;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData(extensions: [AppColors.light]),
        home: Scaffold(
          body: Builder(
            builder: (context) => GestureDetector(
              onTap: () async {
                picked = await showAppDatePicker(
                  context,
                  title: 'Date range start',
                  initialDate: DateTime(2024, 6, 16),
                  firstDate: DateTime(2024, 6),
                  lastDate: DateTime(2024, 6, 30),
                );
              },
              child: const SizedBox(
                width: 200,
                height: 60,
                child: Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('15'));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byKey(const ValueKey('appDatePickerConfirm')), findsOneWidget);
    expect(picked, isNull);
    expect(
      tester.widget<Text>(find.text('15')).style?.color,
      const Color(0xFFFFFFFF),
    );

    await tester.tap(find.byKey(const ValueKey('appDatePickerConfirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(picked, DateTime(2024, 6, 15));
    expect(find.byKey(const ValueKey('appDatePickerConfirm')), findsNothing);
  });
}
