// A private chat's settings screen describes a person, so its identity row has
// to lead to that person: the same "open the user's profile" action the avatar
// carries everywhere else.
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/admin/chat_info_view.dart';
import 'package:mithka/chat/admin/group_remark_controller.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/profile/profile_detail_view.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/l10n_fixtures.dart';

const _peerUserId = 777;
const _chatId = 4210;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    L10nFixtures.load().install();
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async {
          switch (request['@type']) {
            case 'getChat':
              return {
                '@type': 'chat',
                'id': _chatId,
                'title': 'Empty',
                'type': {'@type': 'chatTypePrivate', 'user_id': _peerUserId},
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

  testWidgets('a private chat offers the peer profile from its identity row', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(440, 900);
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
            home: const ChatInfoView(chatId: _chatId, title: 'Empty'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // The identity row is the only Avatar+name block at the top of the screen.
    final row = find.ancestor(
      of: find.text('Empty').first,
      matching: find.byType(GestureDetector),
    );
    expect(row, findsWidgets);
    await tester.tap(find.text('Empty').first);
    await tester.pumpAndSettle();

    final profile = tester.widget<ProfileDetailView>(
      find.byType(ProfileDetailView),
    );
    expect(
      profile.userId,
      _peerUserId,
      reason: 'the row opens the peer it describes',
    );
  });
}
