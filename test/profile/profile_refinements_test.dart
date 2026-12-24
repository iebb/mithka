// The profile refinements: the datacenter rides along with the Telegram ID for
// display only (the clipboard keeps the bare id), the ID menu is the app's
// anchored popup, the featured strip needs a second photo, and the personal
// channel preview understands every message kind, not just plain text.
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
import 'package:mithka/profile/profile_identity_summary.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_image_loader.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('dcIdFromRemoteFileId', () {
    // Real TDLib remote ids: a profile photo (type 1) on DC 4 and DC 1. The
    // payload is the zero-encoded full remote location, base64url-wrapped.
    test('reads the datacenter from a profile-photo remote id', () {
      expect(dcIdFromRemoteFileId('AQADBAAD'), 4);
      expect(dcIdFromRemoteFileId('AQADAQAD'), 1);
    });
    test('returns null for absent or unreadable ids', () {
      expect(dcIdFromRemoteFileId(null), isNull);
      expect(dcIdFromRemoteFileId(''), isNull);
      expect(dcIdFromRemoteFileId('!!!not-base64!!!'), isNull);
      expect(dcIdFromRemoteFileId('AQAD'), isNull); // too short to hold a dc
    });
  });

  group('fullProfileIdentityLines', () {
    test(
      'the avatar-adjacent ID line shows the datacenter, copies the bare id',
      () {
        final lines = fullProfileIdentityLines(
          formattedPhone: '',
          usernames: const [],
          userId: 901,
          dc: 4,
        );
        final id = lines.firstWhere(
          (l) => l.kind == ProfileIdentityKind.telegramId,
        );
        expect(id.text, 'ID: 901 · DC 4');
        expect(id.copyText, '901');
      },
    );
  });

  group('profile widget refinements', () {
    const pngBase64 =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';
    var user = <String, dynamic>{};
    var fullInfo = <String, dynamic>{};
    var history = <Map<String, dynamic>>[];
    var memberCount = 0;

    void seedImage(int id) {
      final file = File('/tmp/mithka-refine-$id.png')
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
              'messages': List<Map<String, dynamic>>.from(history),
            },
            'getChat' => {
              '@type': 'chat',
              'id': request['chat_id'],
              'title': 'Chat ${request['chat_id']}',
              'type': {'@type': 'chatTypeSupergroup', 'supergroup_id': 601},
            },
            'getSupergroupFullInfo' => {
              '@type': 'supergroupFullInfo',
              'member_count': memberCount,
            },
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
      history = [];
      memberCount = 0;
      seedImage(11); // the avatar photo, so no download timer is armed
    });

    Future<void> pumpProfile(WidgetTester tester) async {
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
    }

    testWidgets('the header ID line beside the avatar keeps the datacenter', (
      tester,
    ) async {
      await pumpProfile(tester);
      expect(find.text('ID: 901 · DC 4'), findsOneWidget);
      // The info card's Telegram ID row carries no DC.
      expect(find.text('901'), findsOneWidget);
      while (tester.takeException() != null) {}
    });

    testWidgets('tapping the ID line opens the anchored copy menu', (
      tester,
    ) async {
      await pumpProfile(tester);
      await tester.tap(find.text('ID: 901 · DC 4'));
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.byKey(const ValueKey('app-anchored-menu')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('app-anchored-menu-copy-id')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('app-anchored-menu-copy-link-android')),
        findsOneWidget,
      );
      // The menu's title is the bare Telegram id; the info card's row shows
      // the same digits, so the assertion scopes into the menu itself.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('app-anchored-menu')),
          matching: find.text('901'),
        ),
        findsOneWidget,
      );
      while (tester.takeException() != null) {}
    });

    testWidgets('tapping the username pill opens the @username copy menu', (
      tester,
    ) async {
      user['usernames'] = {
        '@type': 'usernames',
        'active_usernames': ['peer_handle'],
        'editable_username': '',
      };
      await pumpProfile(tester);
      await tester.tap(find.byKey(const ValueKey('profileUsernamePill')));
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.byKey(const ValueKey('app-anchored-menu')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('app-anchored-menu-copy-username')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('app-anchored-menu-copy-link')),
        findsOneWidget,
      );
      // The menu's title is the @username itself.
      expect(find.text('@peer_handle'), findsOneWidget);
      while (tester.takeException() != null) {}
    });

    testWidgets('a lone featured photo hides the strip', (tester) async {
      seedImage(7001);
      fullInfo['profile_photos'] = [
        {
          '@type': 'chatPhoto',
          'id': 7001,
          'small': {'@type': 'file', 'id': 7001},
        },
      ];
      await pumpProfile(tester);
      expect(find.text('Featured photos'), findsNothing);
      while (tester.takeException() != null) {}
    });

    testWidgets('the channel preview names an album message', (tester) async {
      fullInfo['personal_chat_id'] = 601;
      memberCount = 1200;
      history = [
        {
          '@type': 'message',
          'id': 5,
          'chat_id': 601,
          'date': 1700000000,
          'media_album_id': '99',
          'content': {
            '@type': 'messagePhoto',
            'photo': {
              '@type': 'photo',
              'id': 1,
              'sizes': [
                {
                  '@type': 'photoSize',
                  'type': 'm',
                  'photo': {'@type': 'file', 'id': 1},
                  'width': 320,
                  'height': 320,
                },
              ],
            },
            'caption': {'@type': 'formattedText', 'text': ''},
          },
        },
      ];
      await pumpProfile(tester);
      expect(find.text('Album'), findsOneWidget);
      // The subscriber count sits in the header pill beside the title.
      expect(find.text('1.2K subscribers'), findsOneWidget);
      while (tester.takeException() != null) {}
    });

    testWidgets('the channel preview flattens a rich-message post', (
      tester,
    ) async {
      fullInfo['personal_chat_id'] = 601;
      memberCount = 0;
      history = [
        {
          '@type': 'message',
          'id': 7,
          'chat_id': 601,
          'date': 1700000000,
          'content': {
            '@type': 'messageRichMessage',
            'message': {
              '@type': 'richMessage',
              'blocks': [
                {
                  '@type': 'pageBlockParagraph',
                  'text': {
                    '@type': 'richTextPlain',
                    'text': 'Hello from the rich world',
                  },
                },
              ],
            },
          },
        },
      ];
      await pumpProfile(tester);
      // The flattened text shows, not the generic "[message]" label.
      expect(find.textContaining('Hello from the rich world'), findsOneWidget);
      expect(
        find.text(AppStrings.t(AppStringKeys.chatSearchMessageResultLabel)),
        findsNothing,
      );
      // member_count 0 leaves the pill hidden.
      expect(find.textContaining('subscribers'), findsNothing);
      while (tester.takeException() != null) {}
    });
  });
}
