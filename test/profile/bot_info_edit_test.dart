// A bot you own (userTypeBot.can_be_edited) exposes an Edit entry on its
// profile and an info editor wired to the owner-only setBot* methods.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/l10n/app_locale_controller.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/profile/bot_info_edit_view.dart';
import 'package:mithka/profile/profile_detail_view.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  var editable = true;
  final requests = <Map<String, dynamic>>[];
  // Held setter responses: a test completes the completer explicitly, so no
  // request (and no 30s query timeout timer) is left pending at test end.
  final setterHolds = <String, Completer<Map<String, dynamic>>>{};

  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        accountUserId: 33,
        query: (request) async {
          requests.add(Map<String, dynamic>.from(request));
          switch (request['@type']) {
            case 'getMe':
              return {'@type': 'user', 'id': 33};
            case 'getUser':
              return {
                '@type': 'user',
                'id': 901,
                'first_name': 'BotName',
                'type': {'@type': 'userTypeBot', 'can_be_edited': editable},
              };
            case 'getUserFullInfo':
              return {'@type': 'userFullInfo', 'user_id': 901};
            case 'createPrivateChat':
              return {'@type': 'chat', 'id': 901};
            case 'getBotName':
              return {'@type': 'text', 'text': 'BotName'};
            case 'getBotInfoShortDescription':
              return {'@type': 'text', 'text': 'short blurb'};
            case 'getBotInfoDescription':
              return {'@type': 'text', 'text': 'long about'};
            case 'setBotName':
            case 'setBotInfoShortDescription':
            case 'setBotInfoDescription':
              final hold = setterHolds[request['@type']];
              if (hold != null) return hold.future;
              return {'@type': 'ok'};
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
    await TdClient.shared.closeProxy();
  });
  setUp(() {
    editable = true;
    requests.clear();
    setterHolds.clear();
  });

  Future<void> pump(WidgetTester tester, Widget home) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 2600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    final accounts = AccountStore(prefs);
    final auth = AuthManager();
    addTearDown(theme.dispose);
    addTearDown(accounts.dispose);
    addTearDown(auth.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ThemeController>.value(value: theme),
          ChangeNotifierProvider<AppLocaleController>.value(
            value: AppLocaleController(prefs),
          ),
          ChangeNotifierProvider<AccountStore>.value(value: accounts),
          ChangeNotifierProvider<AuthManager>.value(value: auth),
        ],
        child: MaterialApp(
          theme: ThemeData(
            brightness: Brightness.light,
            extensions: [AppColors.light],
            platform: TargetPlatform.android,
          ),
          locale: const Locale('en'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: home,
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  testWidgets('owned bot profile offers Edit bot; a foreign bot does not', (
    tester,
  ) async {
    editable = true;
    await pump(
      tester,
      const ProfileDetailView(
        userId: 901,
        name: 'BotName',
        showBackButton: false,
      ),
    );
    expect(find.text('Edit bot'), findsOneWidget);
    while (tester.takeException() != null) {}
  });

  testWidgets('foreign bot has no Edit bot row', (tester) async {
    editable = false;
    await pump(
      tester,
      const ProfileDetailView(
        userId: 901,
        name: 'BotName',
        showBackButton: false,
      ),
    );
    expect(find.text('Edit bot'), findsNothing);
    while (tester.takeException() != null) {}
  });

  testWidgets('a bot profile offers no Add friend button', (tester) async {
    editable = true;
    await pump(
      tester,
      const ProfileDetailView(
        userId: 901,
        name: 'BotName',
        showBackButton: false,
      ),
    );
    expect(find.text('Add friend'), findsNothing);
    expect(find.text('Send message'), findsOneWidget);
    while (tester.takeException() != null) {}
  });

  testWidgets('editor loads the bot texts and saves each through its setter', (
    tester,
  ) async {
    await pump(
      tester,
      const BotInfoEditView(
        botUserId: 901,
        name: 'BotName',
        showBackButton: false,
      ),
    );
    expect(find.text('short blurb'), findsOneWidget);
    expect(find.text('long about'), findsOneWidget);

    // Name.
    await tester.tap(find.text('Name'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.enterText(find.byType(TextField), 'NewBot');
    await tester.tap(find.text('Save'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(
      requests.lastWhere((r) => r['@type'] == 'setBotName')['name'],
      'NewBot',
    );

    // Short description.
    await tester.tap(find.text('Short description'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.enterText(find.byType(TextField), 'new short');
    await tester.tap(find.text('Save'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(
      requests.lastWhere(
        (r) => r['@type'] == 'setBotInfoShortDescription',
      )['short_description'],
      'new short',
    );

    // Description.
    await tester.tap(find.text('Description'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.enterText(find.byType(TextField), 'new about');
    await tester.tap(find.text('Save'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(
      requests.lastWhere(
        (r) => r['@type'] == 'setBotInfoDescription',
      )['description'],
      'new about',
    );
    while (tester.takeException() != null) {}
  });

  // Opens the editor, saves [row] through its setter while the response is
  // held, disposes the page mid-flight, then completes the response. [fail]
  // completes it with an error instead, exercising the catch-path toast.
  Future<void> saveThenLeave(WidgetTester tester, String row, bool fail) async {
    final type = switch (row) {
      'Name' => 'setBotName',
      'Short description' => 'setBotInfoShortDescription',
      _ => 'setBotInfoDescription',
    };
    final hold = Completer<Map<String, dynamic>>();
    setterHolds[type] = hold;
    await pump(
      tester,
      const BotInfoEditView(
        botUserId: 901,
        name: 'BotName',
        showBackButton: false,
      ),
    );
    await tester.tap(find.text(row));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.enterText(find.byType(TextField), 'pending value');
    await tester.tap(find.text('Save'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(requests.any((r) => r['@type'] == type), isTrue);
    // Leave the page while the setter is still in flight.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    if (fail) {
      hold.completeError(StateError('save failed'));
    } else {
      hold.complete({'@type': 'ok'});
    }
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(tester.takeException(), isNull);
    setterHolds.remove(type);
  }

  testWidgets('a save completing after the page is gone never setStates', (
    tester,
  ) async {
    for (final row in ['Name', 'Short description', 'Description']) {
      await saveThenLeave(tester, row, false);
    }
  });

  testWidgets('a save failing after the page is gone never toasts', (
    tester,
  ) async {
    for (final row in ['Name', 'Short description', 'Description']) {
      await saveThenLeave(tester, row, true);
    }
  });
}
