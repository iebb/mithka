import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/admin/group_management_log_view.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> event(int id, {int? actorUserId}) => {
  '@type': 'chatEvent',
  'id': id,
  'date': 1700000000,
  'action': {'@type': 'chatEventMessageDeleted'},
  if (actorUserId != null)
    'member_id': {'@type': 'messageSenderUser', 'user_id': actorUserId},
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final requests = <Map<String, dynamic>>[];
  var actorMode = false;
  Completer<void>? heldPage;

  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async {
          requests.add(Map.of(request));
          switch (request['@type']) {
            case 'getChatEventLog':
              if (actorMode) {
                return {
                  '@type': 'chatEvents',
                  'events': [event(1, actorUserId: 42)],
                };
              }
              final from = request['from_event_id'] as int? ?? 0;
              if (from == 0) {
                return {
                  '@type': 'chatEvents',
                  'events': [for (var id = 1000; id > 950; id--) event(id)],
                };
              }
              if (from == 951) {
                await heldPage?.future;
                return {
                  '@type': 'chatEvents',
                  'events': [event(950), event(949), event(948)],
                };
              }
              return {'@type': 'chatEvents', 'events': const <Object>[]};
            case 'getUser':
              // No first/last name and no username: the row must fall back
              // to the identified user label, not a generic "Users".
              return {'@type': 'user', 'id': request['user_id']};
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
    requests.clear();
    actorMode = false;
    heldPage = null;
  });

  Future<void> pumpView(WidgetTester tester) async {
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
          home: const GroupManagementLogView(chatId: 10, title: 'Group'),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  // The log list is lazy: count its items, not the rendered rows.
  int rowCount(WidgetTester tester) =>
      tester.widget<ListView>(find.byType(ListView)).semanticChildCount ?? -1;

  testWidgets('the event log loads older pages when scrolled', (tester) async {
    await pumpView(tester);
    expect(rowCount(tester), 50);

    await tester.drag(find.byType(ListView), const Offset(0, -4000));
    await tester.pumpAndSettle();

    expect(
      requests.where(
        (r) => r['@type'] == 'getChatEventLog' && r['from_event_id'] == 951,
      ),
      hasLength(1),
      reason: 'the log must continue past the first 50 events',
    );
    expect(rowCount(tester), 53);
  });

  testWidgets('refresh supersedes a pending page and restores pagination', (
    tester,
  ) async {
    heldPage = Completer<void>();
    await pumpView(tester);
    await tester.drag(find.byType(ListView), const Offset(0, -4000));
    await tester.pump();
    expect(rowCount(tester), 51);
    await tester
        .widget<RefreshIndicator>(find.byType(RefreshIndicator))
        .onRefresh();
    heldPage!.complete();
    await tester.pumpAndSettle();
    expect(rowCount(tester), 50);
    await tester.drag(find.byType(ListView), const Offset(0, -4000));
    await tester.pumpAndSettle();
    expect(rowCount(tester), 53);
  });

  testWidgets('an unnamed actor falls back to the identified user label', (
    tester,
  ) async {
    actorMode = true;
    await pumpView(tester);
    expect(find.text('User 42'), findsOneWidget);
    expect(find.text('Users'), findsNothing);
  });
}
