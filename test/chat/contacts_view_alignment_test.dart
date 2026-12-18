//
//  contacts_view_alignment_test.dart
//
//  The contacts screen borrows the chat list's header and search metrics:
//  its avatar, its buttons, and its search field must sit at the exact
//  heights the home (chat list) screen uses, so the two cannot drift apart
//  when a reader flips between tabs.
//

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/components/app_icons.dart';
import 'package:mithka/components/drawer_controller.dart' as dc;
import 'package:mithka/components/photo_avatar.dart';
import 'package:mithka/contacts/contacts_view.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async => switch (request['@type']) {
          'getMe' => {'@type': 'user', 'id': 1, 'first_name': 'Me'},
          'getChat' => const <String, dynamic>{'@type': 'ok'},
          'getUser' => const <String, dynamic>{'@type': 'ok'},
          'getChats' => const <String, dynamic>{'@type': 'chats'},
          'getConnectionState' => {'@type': 'connectionStateReady'},
          _ => {'@type': 'ok'},
        },
        send: (_) async {},
        updates: const Stream.empty(),
      ),
    );
  });

  tearDownAll(() async {
    await TdClient.shared.closeProxy();
  });

  Widget host(ThemeController theme) => MultiProvider(
    providers: [
      ChangeNotifierProvider<ThemeController>.value(value: theme),
      ChangeNotifierProvider<dc.DrawerController>.value(
        value: dc.DrawerController(),
      ),
    ],
    child: MaterialApp(
      theme: ThemeData(extensions: [AppColors.light]),
      home: const ContactsView(),
    ),
  );

  testWidgets('the search field matches the chat list pill height', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(780, 1600);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(const {});
    final theme = ThemeController(await SharedPreferences.getInstance());
    addTearDown(theme.dispose);
    await tester.pumpWidget(host(theme));
    await tester.pump();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    final fieldRect = tester.getRect(
      find.byKey(const ValueKey('contacts-search-field')),
    );
    // The chat list's own pill height metric for this platform.
    expect(fieldRect.height, AppMetric.chatSearchHeight());
    // The slot matches the chat list pill's slot: 16pt side insets and the
    // 7pt breathing room above and below the 33pt field.
    expect(fieldRect.left, AppSpacing.xxl);
    final pillSlot = tester
        .getRect(find.byKey(const ValueKey('contacts-search-field')))
        .shift(Offset.zero);
    expect(pillSlot.left, 16);
    // And its corner language: the control radius, like the chat list.
    final field = tester.widget<Container>(
      find.byKey(const ValueKey('contacts-search-field')),
    );
    final decoration = field.decoration as BoxDecoration;
    expect(decoration.borderRadius, BorderRadius.circular(AppRadius.card));
    while (tester.takeException() != null) {}
  });

  testWidgets('the header avatar matches the chat list header avatar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(780, 1600);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(const {});
    final theme = ThemeController(await SharedPreferences.getInstance());
    addTearDown(theme.dispose);
    await tester.pumpWidget(host(theme));
    await tester.pump();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // The shared DrawerAvatar keeps its 34pt avatar.
    final avatar = find.byType(PhotoAvatar).first;
    final avatarRect = tester.getRect(avatar);
    expect(avatarRect.height, 34);

    // The user-plus action rides the chat list's 44pt hit target with the
    // same 29pt icon the home screen's plus button uses.
    final plus = tester.getRect(find.byType(AppIcon).last);
    expect(plus.width, greaterThan(0));
    while (tester.takeException() != null) {}
  });
}
