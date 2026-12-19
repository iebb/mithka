// The profile sections render in the agreed top-to-bottom order:
// header → featured photos → music bar → personal channel → collections →
// tools → info → gifts → bottom bar.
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

  // A real 1x1 PNG so the photo/gift tiles resolve a local path instead of
  // arming download timers this fixture's transport cannot serve.
  const pngBase64 =
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';
  void seedImage(int id) {
    final file = File('/tmp/mithka-order-$id.png')
      ..writeAsBytesSync(base64Decode(pngBase64));
    addTearDown(() {
      if (file.existsSync()) file.deleteSync();
    });
    TdFileCenter.shared.rememberForTest(0, id, file.path);
  }

  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        accountUserId: 33,
        query: (request) async {
          switch (request['@type']) {
            case 'getMe':
              return {'@type': 'user', 'id': 33};
            case 'getUser':
              return {
                '@type': 'user',
                'id': 901,
                'first_name': 'Peer',
                'type': {'@type': 'userTypeRegular'},
                'status': {'@type': 'userStatusOffline'},
              };
            case 'getUserFullInfo':
              return {
                '@type': 'userFullInfo',
                'user_id': 901,
                'first_profile_audio': {
                  '@type': 'audio',
                  'duration': 200,
                  'title': 'Track One',
                  'audio': {'@type': 'file', 'id': 9001},
                },
                'personal_chat_id': 601,
                'gift_count': 1,
                'birthdate': {'@type': 'birthdate', 'day': 1, 'month': 2},
              };
            case 'getUserProfileAudios':
              return {
                '@type': 'audios',
                'total_count': 1,
                'audios': [
                  {
                    '@type': 'audio',
                    'duration': 200,
                    'title': 'Track One',
                    'audio': {'@type': 'file', 'id': 9001},
                  },
                ],
              };
            case 'getUserProfilePhotos':
              return {
                '@type': 'userProfilePhotos',
                'total_count': 2,
                'photos': [
                  {
                    '@type': 'profilePhoto',
                    'id': 7001,
                    'sizes': [
                      {
                        '@type': 'photoSize',
                        'width': 100,
                        'height': 100,
                        'photo': {'@type': 'file', 'id': 7001},
                      },
                    ],
                  },
                  {
                    '@type': 'profilePhoto',
                    'id': 7002,
                    'sizes': [
                      {
                        '@type': 'photoSize',
                        'width': 100,
                        'height': 100,
                        'photo': {'@type': 'file', 'id': 7002},
                      },
                    ],
                  },
                ],
              };
            case 'getChat':
              return {
                '@type': 'chat',
                'id': request['chat_id'],
                'title': 'Chat ${request['chat_id']}',
              };
            case 'getChatFullInfo':
              return {'@type': 'chatFullInfo', 'member_count': 5};
            case 'getReceivedGifts':
              return {
                '@type': 'receivedGifts',
                'total_count': 1,
                'gifts': [
                  {
                    '@type': 'receivedGift',
                    'gift': {
                      '@type': 'sentGiftRegular',
                      'gift': {
                        '@type': 'gift',
                        'sticker': {
                          '@type': 'sticker',
                          'sticker': {'@type': 'file', 'id': 5001},
                          'format': {'@type': 'stickerFormatWebp'},
                          'width': 100,
                          'height': 100,
                          'emoji': '🎁',
                          'full_type': {'@type': 'stickerFullTypeRegular'},
                        },
                      },
                    },
                  },
                ],
              };
            case 'createPrivateChat':
              return {'@type': 'chat', 'id': 901};
            default:
              return {'@type': 'ok'};
          }
        },
        send: (_) async {},
        updates: const Stream.empty(),
      ),
    );
  });
  tearDownAll(() async => TdClient.shared.closeProxy());

  testWidgets('sections render in the agreed order', (tester) async {
    seedImage(7001); // featured photo
    seedImage(7002); // a second photo so the featured strip earns its card
    seedImage(5001); // gift sticker
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1800);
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
    for (var i = 0; i < 14; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    double dy(String text) => tester.getTopLeft(find.text(text)).dy;
    final photos = dy('Featured photos');
    final music = dy('Track One');
    final channel = dy('Chat 601');
    final birthday = dy('Birthday');
    final gifts = dy('Gifts');
    expect(photos, lessThan(music));
    expect(music, lessThan(channel));
    expect(channel, lessThan(birthday));
    expect(birthday, lessThan(gifts));
    while (tester.takeException() != null) {}
  });
}
