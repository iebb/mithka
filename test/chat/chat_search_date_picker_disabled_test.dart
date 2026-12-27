// The search date-jump picker is pessimistic: with a selectable-day
// predicate every in-range day starts grey and inert, and a day becomes
// tappable only when the predicate PROVES it selectable. Probes that have
// not settled (in flight, errored — 404 included, as TDLib answers for any
// date whose history it has not loaded) are retried on a repeating tick, so
// old months fill in progressively as their history loads. A day that never
// settles stays grey. Callers that pass no predicate keep every in-range
// day live.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/links_search/chat_message_search_controller.dart';
import 'package:mithka/components/app_date_picker.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';

const _chatId = 700;

Map<String, dynamic> _message({required int date}) => {
  '@type': 'message',
  'id': 900 << 20,
  'chat_id': _chatId,
  'date': date,
  'is_outgoing': false,
  'sender_id': {'@type': 'messageSenderUser', 'user_id': 55},
  'content': {
    '@type': 'messageText',
    'text': {'@type': 'formattedText', 'text': 'hello'},
  },
};

/// The picker's re-probe cadence, mirrored so a test can pump exactly one
/// (or a few) retry round(s).
const _probeRetryDelay = Duration(milliseconds: 350);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late StreamController<Map<String, dynamic>> updates;
  late List<Map<String, dynamic>> requests;
  late Future<Map<String, dynamic>> Function(Map<String, dynamic>) handler;

  setUpAll(() {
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

  setUp(() {
    requests = [];
    handler = (request) async => const <String, dynamic>{'@type': 'ok'};
  });

  tearDownAll(() async {
    await TdClient.shared.closeProxy();
    await updates.close();
  });

  Future<void> pumpOpener(
    WidgetTester tester,
    Future<DateTime?> Function(BuildContext context) open,
  ) async {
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
              behavior: HitTestBehavior.opaque,
              onTap: () => open(context),
              child: const SizedBox(
                width: 200,
                height: 40,
                child: Center(child: Text('open picker')),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<DateTime?> openPicker(
    BuildContext context, {
    Future<AppDateDayProbe> Function(DateTime)? predicate,
    DateTime? initialDate,
    DateTime? lastDate,
  }) => showAppDatePicker(
    context,
    title: 'Jump to date',
    initialDate: initialDate ?? DateTime(2024, 6, 16),
    firstDate: DateTime(2024, 6),
    lastDate: lastDate ?? DateTime(2024, 6, 30),
    selectableDayPredicate: predicate,
  );

  /// The day cell's tap handler: null exactly when the day renders inert.
  VoidCallback? dayTap(WidgetTester tester, String day) => tester
      .widget<GestureDetector>(
        find
            .ancestor(
              of: find.text(day),
              matching: find.byType(GestureDetector),
            )
            .first,
      )
      .onTap;

  testWidgets('a proven-empty day cannot be picked', (tester) async {
    DateTime? picked;
    await pumpOpener(
      tester,
      (context) async => picked = await openPicker(
        context,
        initialDate: DateTime(2024, 6, 15),
        predicate: (date) async =>
            date.day == 15 ? AppDateDayProbe.rejected : AppDateDayProbe.proven,
      ),
    );
    await tester.tap(find.text('open picker'));
    await tester.pumpAndSettle();

    // The 15th is the seeded selection but the predicate proves it rejected,
    // so confirm is inert and the sheet stays open.
    await tester.tap(find.byKey(const ValueKey('appDatePickerConfirm')));
    await tester.pumpAndSettle();
    expect(picked, isNull);
    expect(find.byKey(const ValueKey('appDatePickerConfirm')), findsOneWidget);

    // A day proven selectable is pickable.
    await tester.tap(find.text('20'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('appDatePickerConfirm')));
    await tester.pumpAndSettle();
    expect(picked, DateTime(2024, 6, 20));
  });

  testWidgets('a rejected day does not steal the selection on tap', (
    tester,
  ) async {
    DateTime? picked;
    await pumpOpener(
      tester,
      (context) async => picked = await openPicker(
        context,
        predicate: (date) async =>
            date.day == 15 ? AppDateDayProbe.rejected : AppDateDayProbe.proven,
      ),
    );
    await tester.tap(find.text('open picker'));
    await tester.pumpAndSettle();

    // Tapping the inert 15th leaves the seeded 16th selected.
    await tester.tap(find.text('15'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('appDatePickerConfirm')));
    await tester.pumpAndSettle();
    expect(picked, DateTime(2024, 6, 16));
  });

  testWidgets('without a predicate every in-range day stays selectable', (
    tester,
  ) async {
    DateTime? picked;
    await pumpOpener(
      tester,
      (context) async => picked = await openPicker(context),
    );
    await tester.tap(find.text('open picker'));
    await tester.pumpAndSettle();

    // No predicate: nothing probes, nothing greys. Every in-range day is
    // live from the very first frame.
    expect(dayTap(tester, '15'), isNotNull);
    expect(dayTap(tester, '16'), isNotNull);
    expect(dayTap(tester, '25'), isNotNull);
    await tester.tap(find.text('15'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('appDatePickerConfirm')));
    await tester.pumpAndSettle();
    expect(picked, DateTime(2024, 6, 15));
  });

  testWidgets('a rejected day is inert and dimmed like a future day', (
    tester,
  ) async {
    await pumpOpener(
      tester,
      (context) => openPicker(
        context,
        // The 20th is the last selectable day: the 25th is out of range
        // ("future") and the 15th is proven rejected.
        lastDate: DateTime(2024, 6, 20),
        predicate: (date) async =>
            date.day == 15 ? AppDateDayProbe.rejected : AppDateDayProbe.proven,
      ),
    );
    await tester.tap(find.text('open picker'));
    await tester.pumpAndSettle();

    expect(dayTap(tester, '15'), isNull);
    expect(dayTap(tester, '25'), isNull);
    Color dayColor(String day) =>
        tester.widget<Text>(find.text(day)).style!.color!;
    expect(dayColor('15'), dayColor('25'));
    expect(dayTap(tester, '16'), isNotNull);
  });

  testWidgets(
    'with a predicate every in-range day starts grey until its probe settles',
    (tester) async {
      DateTime? picked;
      // Probes for the whole month hang on one gate, so the sheet first
      // renders with nothing proven.
      final gate = Completer<AppDateDayProbe>();
      await pumpOpener(
        tester,
        (context) async => picked = await openPicker(
          context,
          predicate: (date) => gate.future,
        ),
      );
      await tester.tap(find.text('open picker'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Pessimistic: no day has proven selectable yet, so every in-range day
      // — the seeded 16th included — is grey and inert.
      for (var day = 1; day <= 30; day++) {
        expect(dayTap(tester, '$day'), isNull, reason: 'day $day enabled');
      }
      // Confirm with no selectable selection is inert; the sheet stays open.
      await tester.tap(find.byKey(const ValueKey('appDatePickerConfirm')));
      await tester.pumpAndSettle();
      expect(picked, isNull);
      expect(
        find.byKey(const ValueKey('appDatePickerConfirm')),
        findsOneWidget,
      );

      // The probes land: every day becomes tappable.
      gate.complete(AppDateDayProbe.proven);
      await tester.pumpAndSettle();
      expect(dayTap(tester, '16'), isNotNull);
      await tester.tap(find.text('16'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('appDatePickerConfirm')));
      await tester.pumpAndSettle();
      expect(picked, DateTime(2024, 6, 16));
    },
  );

  testWidgets(
    'a probe that fails settles grey and is retried, then enables the day once proven',
    (tester) async {
      DateTime? picked;
      // First probe for the 16th throws (a transport error — 404 included,
      // as TDLib answers for a day whose history is not loaded); the retry
      // proves the day.
      var probesFor16 = 0;
      await pumpOpener(
        tester,
        (context) async => picked = await openPicker(
          context,
          predicate: (date) async {
            if (date.day != 16) return AppDateDayProbe.proven;
            probesFor16++;
            if (probesFor16 == 1) {
              throw StateError('probe transport error');
            }
            return AppDateDayProbe.proven;
          },
        ),
      );
      await tester.tap(find.text('open picker'));
      await tester.pump();

      // The errored probe left the day grey and inert — never enabled.
      await tester.pump(const Duration(milliseconds: 50));
      expect(dayTap(tester, '16'), isNull);
      expect(dayTap(tester, '17'), isNotNull);

      // The sheet's re-probe tick retries the unsettled day; the retry
      // proves it and the day enables.
      await tester.pump(_probeRetryDelay);
      await tester.pumpAndSettle();
      expect(probesFor16, 2);
      expect(dayTap(tester, '16'), isNotNull);
      await tester.tap(find.text('16'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('appDatePickerConfirm')));
      await tester.pumpAndSettle();
      expect(picked, DateTime(2024, 6, 16));
    },
  );

  testWidgets(
    'a day that never settles stays grey after the retry rounds end',
    (tester) async {
      DateTime? picked;
      var probesFor16 = 0;
      await pumpOpener(
        tester,
        (context) async => picked = await openPicker(
          context,
          predicate: (date) async {
            if (date.day != 16) return AppDateDayProbe.proven;
            probesFor16++;
            throw StateError('probe transport error');
          },
        ),
      );
      await tester.tap(find.text('open picker'));
      await tester.pump();
      await tester.pumpAndSettle();

      // Far past the bounded retry rounds: the day stays grey (never enables
      // on a failure) and the query count is bounded.
      await tester.pump(_probeRetryDelay * 12);
      await tester.pumpAndSettle();
      expect(dayTap(tester, '16'), isNull);
      expect(probesFor16, 4);
      // Other days prove fine.
      expect(dayTap(tester, '17'), isNotNull);
      // Tapping the inert day cannot select it, and confirm stays inert.
      await tester.tap(find.text('16'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('appDatePickerConfirm')));
      await tester.pumpAndSettle();
      expect(picked, isNull);
      expect(
        find.byKey(const ValueKey('appDatePickerConfirm')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'a very old day enables when TDLib loads it and the confirm jumps',
    (tester) async {
      DateTime? picked;
      // The progressive-load path: the 15th's first probe 404s (history not
      // loaded), the re-probe settles on a message inside the day.
      final dayStart = DateTime(2024, 6, 15).millisecondsSinceEpoch ~/ 1000;
      handler = (request) async {
        if (request['@type'] == 'getChatMessageByDate') {
          final date = request['date'] as int;
          if (date >= DateTime(2024, 6, 16).millisecondsSinceEpoch ~/ 1000) {
            return _message(date: date);
          }
          throw TdError(<String, dynamic>{
            '@type': 'error',
            'code': 404,
            'message': 'Not Found',
          });
        }
        return const {'@type': 'ok'};
      };
      await pumpOpener(
        tester,
        (context) async => picked = await openPicker(
          context,
          initialDate: DateTime(2024, 6, 15),
          predicate: (date) async {
            // The predicate speaks the controller's tri-state protocol.
            final response = await _probeThroughTransport(date);
            return response;
          },
        ),
      );
      await tester.tap(find.text('open picker'));
      await tester.pump();

      // The 15th is grey while its probe 404s.
      await tester.pump(const Duration(milliseconds: 50));
      expect(dayTap(tester, '15'), isNull);

      // TDLib "loads" the old history: from now on the anchor settles inside
      // the 15th, and the re-probe round enables it.
      handler = (request) async {
        if (request['@type'] == 'getChatMessageByDate') {
          final date = request['date'] as int;
          final dt = DateTime.fromMillisecondsSinceEpoch(date * 1000);
          if (dt.day == 15) return _message(date: dayStart + 3600);
          return _message(date: date);
        }
        return const {'@type': 'ok'};
      };
      await tester.pump(_probeRetryDelay);
      await tester.pumpAndSettle();
      expect(dayTap(tester, '15'), isNotNull);
      await tester.tap(find.text('15'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('appDatePickerConfirm')));
      await tester.pumpAndSettle();
      expect(picked, DateTime(2024, 6, 15));
    },
  );

  test(
    'probeDayMessages is tri-state and caches only settled answers',
    () async {
      final controller = ChatMessageSearchController(chatId: _chatId);
      addTearDown(controller.dispose);
      controller.open();
      requests = [];

      // Settled empty: cached.
      handler = (request) async {
        if (request['@type'] == 'getChatMessageByDate') {
          return _message(
            date: DateTime(2024, 6, 14, 12).millisecondsSinceEpoch ~/ 1000,
          );
        }
        return const {'@type': 'ok'};
      };
      expect(
        await controller.probeDayMessages(DateTime(2024, 6, 15)),
        DateDayProbe.empty,
      );

      // Settled hasMessages: cached, and the same day as above stays empty.
      handler = (request) async {
        if (request['@type'] == 'getChatMessageByDate') {
          return _message(
            date: DateTime(2024, 6, 16, 12).millisecondsSinceEpoch ~/ 1000,
          );
        }
        return const {'@type': 'ok'};
      };
      expect(
        await controller.probeDayMessages(DateTime(2024, 6, 16)),
        DateDayProbe.hasMessages,
      );

      // Unresolved (404): never cached, so a re-probe re-queries.
      handler = (request) async {
        if (request['@type'] == 'getChatMessageByDate') {
          throw TdError(<String, dynamic>{
            '@type': 'error',
            'code': 404,
            'message': 'Not Found',
          });
        }
        return const {'@type': 'ok'};
      };
      expect(
        await controller.probeDayMessages(DateTime(2024, 6, 17)),
        DateDayProbe.unresolved,
      );
      requests.clear();
      expect(
        await controller.probeDayMessages(DateTime(2024, 6, 17)),
        DateDayProbe.unresolved,
      );
      expect(
        requests.where((r) => r['@type'] == 'getChatMessageByDate').length,
        1,
        reason: 'unresolved answers are retried, never cached',
      );

      // A non-message success answer is unresolved too, not empty.
      handler = (request) async => const {'@type': 'ok'};
      expect(
        await controller.probeDayMessages(DateTime(2024, 6, 18)),
        DateDayProbe.unresolved,
      );

      // The settled days keep their cached answers without re-querying.
      requests.clear();
      expect(
        await controller.probeDayMessages(DateTime(2024, 6, 15)),
        DateDayProbe.empty,
      );
      expect(
        await controller.probeDayMessages(DateTime(2024, 6, 16)),
        DateDayProbe.hasMessages,
      );
      expect(
        requests.where((r) => r['@type'] == 'getChatMessageByDate'),
        isEmpty,
      );

      // A closed session answers unresolved without querying.
      controller.close();
      requests.clear();
      expect(
        await controller.probeDayMessages(DateTime(2024, 6, 15)),
        DateDayProbe.unresolved,
      );
      expect(requests, isEmpty);
    },
  );
}

/// Drives one day probe through the fake transport and maps it onto the
/// picker's tri-state answer, exactly the way the search bar adapts
/// `probeDayMessages` for the picker.
Future<AppDateDayProbe> _probeThroughTransport(DateTime date) async {
  final dayStart = date.millisecondsSinceEpoch ~/ 1000;
  final dayEnd =
      DateTime(date.year, date.month, date.day + 1).millisecondsSinceEpoch ~/
      1000;
  try {
    final response = await TdClient.shared.query({
      '@type': 'getChatMessageByDate',
      'chat_id': _chatId,
      'date': dayEnd - 1,
    });
    final messageDate = response['date'] as int?;
    if (messageDate == null) return AppDateDayProbe.pending;
    return messageDate >= dayStart
        ? AppDateDayProbe.proven
        : AppDateDayProbe.rejected;
  } catch (_) {
    return AppDateDayProbe.pending;
  }
}
