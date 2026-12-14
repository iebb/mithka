// The bio band must hug the bio: the panel ends just under the bio (or under
// the identity block when there is none) with only the paddings the layout
// intends — 16 (panel bottom) + 12 (section gap) + ~16.5 (row leading) — and
// the rounded panel still overlaps the cover. This locks the geometry after
// the transform-era 34px layout hole was removed.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/l10n/app_locale_controller.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/profile/profile_detail_view.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_image_loader.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pngBase64 =
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';
  var user = <String, dynamic>{};
  var fullInfo = <String, dynamic>{};

  void seedImage(int id) {
    final file = File('/tmp/mithka-bio-$id.png')
      ..writeAsBytesSync(base64Decode(pngBase64));
    addTearDown(() {
      if (file.existsSync()) file.deleteSync();
    });
    TdFileCenter.shared.rememberForTest(0, id, file.path);
  }

  Map<String, dynamic> baseUser() => {
    '@type': 'user',
    'id': 901,
    'first_name': 'Peer',
    'type': {'@type': 'userTypeRegular'},
    'status': {'@type': 'userStatusOffline'},
    'profile_photo': {
      '@type': 'chatPhoto',
      'id': 5823701948455129310,
      'small': {
        '@type': 'file',
        'id': 11,
        'remote': {'@type': 'remoteFile', 'id': 'AQADBAAD'},
      },
    },
  };

  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        accountUserId: 33,
        query: (request) async => switch (request['@type']) {
          'getMe' => {'@type': 'user', 'id': 33},
          'getUser' => Map<String, dynamic>.from(user),
          'getUserFullInfo' => Map<String, dynamic>.from(fullInfo),
          'createPrivateChat' => {'@type': 'chat', 'id': 901},
          'getChatHistory' => {
            '@type': 'messages',
            'messages': <Map<String, dynamic>>[],
          },
          'getChat' => {
            '@type': 'chat',
            'id': request['chat_id'],
            'title': 'Chat ${request['chat_id']}',
          },
          'getChatFullInfo' => {'@type': 'chatFullInfo', 'member_count': 0},
          _ => {'@type': 'ok'},
        },
        send: (_) async {},
        updates: const Stream.empty(),
      ),
    );
  });
  tearDownAll(() async => TdClient.shared.closeProxy());
  setUp(() {
    user = baseUser();
    fullInfo = {'@type': 'userFullInfo', 'user_id': 901};
    seedImage(11);
  });

  Future<double> measureGap(WidgetTester tester) async {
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
          locale: const Locale('zh'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: const ProfileDetailView(
            userId: 901,
            name: 'Peer',
            showBackButton: false,
          ),
        ),
      ),
    );
    await tester.pump();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    // The first row of the tools card is the first thing after the header.
    final search = find.text(AppStrings.t(AppStringKeys.chatInfoSearchHistory));
    final searchTop = tester.getRect(search.first).top;
    if (find.byKey(const ValueKey('profileBio')).evaluate().isNotEmpty) {
      final bioRect = tester.getRect(find.byKey(const ValueKey('profileBio')));
      while (tester.takeException() != null) {}
      return searchTop - bioRect.bottom;
    }
    while (tester.takeException() != null) {}
    // No bio: the gap from the panel's end is bounded by the same budget.
    return searchTop;
  }

  testWidgets('a one-line bio leaves no blank band below it', (tester) async {
    fullInfo['bio'] = {
      '@type': 'formattedText',
      'text': 'One-line bio for measuring.',
    };
    final gap = await measureGap(tester);
    // Panel bottom padding 16 + section gap 12 + row leading ~16.5 ≈ 44.5;
    // the old transform hole alone added 34 more.
    expect(gap, lessThan(60));
  });

  testWidgets('no bio: the panel is short and the header still works', (
    tester,
  ) async {
    final searchTop = await measureGap(tester);
    // Without a bio the identity block ends ~34px higher than with a one-line
    // bio; the old blank band pushed the first card past 300.
    expect(searchTop, lessThan(280));
    expect(find.byKey(const ValueKey('profileBio')), findsNothing);
  });
}
