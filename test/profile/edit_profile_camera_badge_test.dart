// The edit-profile hero avatar carries the only "change photo" affordance on
// the phone: a camera disc on the avatar's bottom-right corner. It must read as
// part of the avatar, not as a picture frame around it.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/components/app_icons.dart';
import 'package:mithka/components/photo_avatar.dart';
import 'package:mithka/l10n/app_locale_controller.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/profile_account/edit_profile_view.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _heroAvatarSize = 92.0;
const _cameraBadgeSize = 28.0;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async {
          switch (request['@type']) {
            case 'getMe':
              return {
                '@type': 'user',
                'id': 4242,
                'first_name': 'Empty',
                'usernames': {
                  '@type': 'usernames',
                  'active_usernames': ['empty'],
                },
              };
            case 'getUserFullInfo':
              return {'@type': 'userFullInfo', 'user_id': 4242};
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

  testWidgets('the camera badge sits inside the hero avatar without a ring', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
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
            platform: TargetPlatform.iOS,
          ),
          locale: const Locale('en'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: const EditProfileView(showBackButton: false),
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }

    final avatar = tester.getRect(find.byType(PhotoAvatar).first);
    expect(avatar.width, _heroAvatarSize);

    // The camera disc is the small circle inside the avatar's stack.
    final cameraIcon = find.byWidgetPredicate(
      (widget) => widget is AppIcon && widget.icon == HeroAppIcons.camera,
    );
    expect(cameraIcon, findsOneWidget);
    // The disc's OWN decoration is what read as a frame: a 2dp ring in the
    // card colour around a 28dp badge eats most of its rim.
    final disc = tester.widget<Container>(
      find.ancestor(of: cameraIcon, matching: find.byType(Container)).first,
    );
    final decoration = disc.decoration! as BoxDecoration;
    expect(
      decoration.border,
      isNull,
      reason: 'the camera disc is not framed by a ring',
    );
    expect(decoration.shape, BoxShape.circle);

    final badge = tester.getRect(
      find.ancestor(of: cameraIcon, matching: find.byType(Container)).first,
    );
    expect(badge.width, _cameraBadgeSize);
    expect(
      badge.right,
      lessThanOrEqualTo(avatar.right + 1),
      reason: 'the badge stays on the avatar, not past its rim',
    );
    expect(
      badge.bottom,
      lessThanOrEqualTo(avatar.bottom + 1),
      reason: 'the badge stays on the avatar, not past its rim',
    );
  });

  testWidgets('the camera disc is painted whole outside the avatar clip', (
    tester,
  ) async {
    // The avatar's press surface wraps its child in a pill-radius ClipRRect.
    // With the badge inside that surface, the circular clip sliced the half of
    // the disc that hangs beyond the avatar's rim — visually "wrapped in a
    // frame". A geometry-only test cannot see a clip, so this one reads the
    // painted pixels: the disc's outer 45° point must carry the disc's own
    // colour, and that point must lie outside the avatar's circle.
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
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
            platform: TargetPlatform.iOS,
          ),
          locale: const Locale('en'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: const RepaintBoundary(
            key: ValueKey('edit-profile-page'),
            child: EditProfileView(showBackButton: false),
          ),
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }

    final avatar = tester.getRect(find.byType(PhotoAvatar).first);
    final cameraIcon = find.byWidgetPredicate(
      (widget) => widget is AppIcon && widget.icon == HeroAppIcons.camera,
    );
    final discFinder = find
        .ancestor(of: cameraIcon, matching: find.byType(Container))
        .first;
    final badge = tester.getRect(discFinder);
    final discColor =
        (tester.widget<Container>(discFinder).decoration! as BoxDecoration)
            .color!;
    final radius = badge.width / 2;
    // 45° toward the avatar's bottom-right corona: inside the disc, outside the
    // avatar's circle. A circular clip removes exactly this region.
    final outer = badge.center + Offset(radius - 3, radius - 3) * 0.7071;
    final inner = badge.center - Offset(radius - 3, radius - 3) * 0.7071;
    expect(
      (outer - avatar.center).distance,
      greaterThan(avatar.width / 2),
      reason: 'the sampled point must sit outside the avatar circle',
    );

    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('edit-profile-page')),
    );
    late final ui.Image image;
    late final ByteData pixels;
    await tester.runAsync(() async {
      image = await boundary.toImage();
      pixels = (await image.toByteData())!;
    });
    int pixelAt(Offset point) {
      final index = (point.dy.floor() * image.width + point.dx.floor()) * 4;
      return (pixels.getUint8(index) << 16) |
          (pixels.getUint8(index + 1) << 8) |
          pixels.getUint8(index + 2);
    }

    int channelDelta(int a, int b) =>
        ((a >> 16 & 0xFF) - (b >> 16 & 0xFF)).abs() +
        ((a >> 8 & 0xFF) - (b >> 8 & 0xFF)).abs() +
        ((a & 0xFF) - (b & 0xFF)).abs();

    final disc =
        (discColor.r * 255).round() << 16 |
        (discColor.g * 255).round() << 8 |
        (discColor.b * 255).round();
    expect(
      channelDelta(pixelAt(inner), disc),
      lessThan(24),
      reason: 'the control point inside the avatar carries the disc colour',
    );
    expect(
      channelDelta(pixelAt(outer), disc),
      lessThan(24),
      reason: 'the disc is painted whole past the avatar rim',
    );
    image.dispose();
  });
}
