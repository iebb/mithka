// The edit-profile hero avatar carries the only "change photo" affordance on
// the phone: a camera disc on the avatar's bottom-right corner. It must read as
// part of the avatar, not as a picture frame around it.
import 'package:flutter/material.dart';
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
}
