import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/admin/chat_info_view.dart';
import 'package:mithka/chat/admin/group_remark_controller.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/l10n_fixtures.dart';

/// Regression for the missing self-destruct entry: a secret chat's profile
/// must lead with the timer row directly below the peer card, not bury it in
/// the generic auto-delete toggle card.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final requests = <Map<String, dynamic>>[];

  setUpAll(() {
    L10nFixtures.load().install();
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async {
          requests.add(Map.of(request));
          switch (request['@type']) {
            case 'getChat':
              return {
                '@type': 'chat',
                'id': 42,
                'title': 'Secret',
                'type': {'@type': 'chatTypeSecret'},
                'message_auto_delete_time': 0,
                'positions': const <Object>[],
                'permissions': {'can_send_basic_messages': true},
              };
            case 'getMe':
              return {'@type': 'user', 'id': 1};
            default:
              return {'@type': 'ok'};
          }
        },
        send: (_) async {},
        updates: const Stream.empty(),
      ),
    );
  });
  tearDownAll(TdClient.shared.closeProxy);

  testWidgets('a secret profile leads with the self-destruct timer', (
    tester,
  ) async {
    requests.clear();
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    addTearDown(theme.dispose);

    await tester.pumpWidget(
      Provider<GroupRemarkController?>.value(
        value: null,
        child: ChangeNotifierProvider<ThemeController>.value(
          value: theme,
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            theme: ThemeData(
              brightness: Brightness.light,
              extensions: [AppColors.light],
            ),
            home: const ChatInfoView(chatId: 42, title: 'Secret'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final row = find.byKey(const ValueKey('chatInfoSecretSelfDestruct'));
    expect(row, findsOneWidget);
    expect(find.text('Self-destruct timer'), findsOneWidget);

    await tester.tap(row);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('chatInfoAutoDeleteSheet')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('chatInfoAutoDeleteOption-604800')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('chatInfoAutoDeleteOption-2592000')),
      findsNothing,
    );

    final week = find.byKey(const ValueKey('chatInfoAutoDeleteOption-604800'));
    await tester.ensureVisible(week);
    await tester.pumpAndSettle();
    await tester.tap(week);
    await tester.pumpAndSettle();

    final ttl = requests.lastWhere(
      (request) => request['@type'] == 'setChatMessageAutoDeleteTime',
    );
    expect(ttl['message_auto_delete_time'], 604800);
    expect(ttl['chat_id'], 42);
  });
}
