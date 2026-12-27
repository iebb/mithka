//
//  root_tab_header_parity_test.dart
//
//  The four bottom-bar pages share one top bar: identical height, tint,
//  avatar footprint, title metrics and action target. Switching tabs keeps
//  that bar pinned while the outgoing page dissolves above the incoming one.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/app/chat_deep_link_controller.dart';
import 'package:mithka/app/main_tab_view.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/components/drawer_controller.dart' as dc;
import 'package:mithka/components/photo_avatar.dart';
import 'package:mithka/components/root_tab_header.dart';
import 'package:mithka/l10n/app_locale_controller.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/platform/system_ui.dart';
import 'package:mithka/settings/ai_translation/translation_controller.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _headers = <int, String>{
  0: 'messages-root-header',
  1: 'channels-root-header',
  2: 'contacts-root-header',
  3: 'moments-root-header',
};

void main() {
  final updates = StreamController<Map<String, dynamic>>.broadcast();
  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async => switch (request['@type']) {
          'getChats' => {'@type': 'chats', 'chat_ids': <int>[]},
          'getMe' => {'@type': 'user', 'id': 1, 'first_name': 'Tester'},
          'getConnectionState' => {'@type': 'connectionStateReady'},
          _ => {'@type': 'ok'},
        },
        send: (_) async {},
        updates: updates.stream,
      ),
    );
  });
  tearDownAll(() async {
    await TdClient.shared.closeProxy();
    await updates.close();
  });

  testWidgets('all four root headers share height, tint, avatar and title', (
    tester,
  ) async {
    // The drawer avatar only leads the Channels and Moments headers while
    // the bottom bar is hidden, so parity is measured in that mode.
    await _pumpShell(
      tester,
      disabledAnimations: true,
      extraPrefs: {'hideBottomBar': true},
    );
    Rect? headerRect;
    Color? headerColor;
    Rect? avatarRect;
    Rect? titleRect;
    TextStyle? titleStyle;

    for (final tab in [0, 1, 2, 3]) {
      if (tab != 0) {
        // With the bottom bar hidden the tab switcher lives in the profile
        // drawer; open it and pick the tab there.
        final drawer = Provider.of<dc.DrawerController>(
          tester.element(find.byType(MainSplitRootView)),
          listen: false,
        );
        drawer.open();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.byKey(ValueKey('drawer-tab-$tab')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
      }
      final header = find.byKey(ValueKey(_headers[tab]!));
      expect(header, findsOneWidget, reason: 'tab $tab header');
      final rect = tester.getRect(header);
      final color = tester
          .widget<ColoredBox>(
            find
                .descendant(of: header, matching: find.byType(ColoredBox))
                .first,
          )
          .color;

      final avatar = find.descendant(
        of: header,
        matching: find.byType(PhotoAvatar),
      );
      expect(avatar, findsOneWidget, reason: 'tab $tab avatar');
      final avatarBox = tester.getRect(avatar);

      final title = find.descendant(
        of: header,
        matching: find.text(
          const ['Tester', 'Channels', 'Contacts', 'Moments'][tab],
        ),
      );
      expect(title, findsOneWidget, reason: 'tab $tab title');
      final titleBox = tester.getRect(title);
      final style = tester.widget<Text>(title).style!;

      if (tab == 0) {
        headerRect = rect;
        headerColor = color;
        avatarRect = avatarBox;
        titleRect = titleBox;
        titleStyle = style;
        expect(style.fontSize, AppTextSize.title);
        expect(style.fontWeight, FontWeight.w600);
        expect(avatarBox.size, Size.square(AppMetric.chatHeaderAvatarSize()));
      } else {
        expect(rect.height, headerRect!.height, reason: 'tab $tab height');
        expect(rect.top, headerRect.top, reason: 'tab $tab top');
        expect(color, headerColor, reason: 'tab $tab tint');
        expect(avatarBox, avatarRect, reason: 'tab $tab avatar rect');
        expect(titleBox.left, titleRect!.left, reason: 'tab $tab title left');
        expect(style.fontSize, titleStyle!.fontSize, reason: 'tab $tab size');
        expect(
          style.fontWeight,
          titleStyle.fontWeight,
          reason: 'tab $tab weight',
        );
        expect(style.color, titleStyle.color, reason: 'tab $tab colour');
      }
      expect(tester.takeException(), isNull);
    }
    await _dispose(tester);
  });

  testWidgets('root headers pick status-bar icons from their own tint', (
    tester,
  ) async {
    for (final (tint, iconBrightness) in const [
      (Color(0xFF202324), Brightness.light),
      (Color(0xFFEFF5FF), Brightness.dark),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            extensions: [AppColors.light.copyWith(listHeaderTint: tint)],
          ),
          home: const Scaffold(body: RootTabHeader(title: 'Title')),
        ),
      );
      await tester.pumpAndSettle();
      final region = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
        find.descendant(
          of: find.byType(RootTabHeader),
          matching: find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
        ),
      );
      expect(
        region.value.statusBarIconBrightness,
        iconBrightness,
        reason: 'the status-bar icons contrast with the $tint header band',
      );
    }
  });

  testWidgets('Messages header picks status-bar icons from its own tint', (
    tester,
  ) async {
    // Imported themes can pair a header band and a nav bar of opposite
    // brightness. The app-level region follows the nav bar (main.dart); the
    // Messages header must override it with its own listHeaderTint, exactly
    // like RootTabHeader and the archived-chats header do.
    for (final (tint, navBar, iconBrightness) in const [
      (Color(0xFF202324), Color(0xFFFFFFFF), Brightness.light),
      (Color(0xFFEFF5FF), Color(0xFF2B2D2E), Brightness.dark),
    ]) {
      await _pumpShell(
        tester,
        disabledAnimations: true,
        colors: AppColors.light.copyWith(listHeaderTint: tint, navBar: navBar),
        navBarStatusRegion: true,
      );
      final header = find.byKey(const ValueKey('messages-root-header'));
      expect(header, findsOneWidget);
      final region = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
        find
            .ancestor(
              of: header,
              matching: find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
            )
            .first,
      );
      expect(
        region.value.statusBarIconBrightness,
        iconBrightness,
        reason:
            'the status-bar icons contrast with the $tint header band, '
            'not the $navBar nav bar',
      );
      expect(region.value, systemUiOverlayStyleForSurface(tint));
      expect(tester.takeException(), isNull);
      await _dispose(tester);
    }
  });

  testWidgets(
    'tab switching keeps the incoming header pinned in both directions',
    (tester) async {
      await _pumpShell(tester);
      final chatHeader = find.byKey(const ValueKey('messages-root-header'));
      final before = tester.getRect(chatHeader);

      // 0 -> 2 (later index): the departing page must paint above the incoming
      // one and fade, while the incoming header is already at its final rect.
      await tester.tap(find.byKey(const ValueKey('bottom-tab-2')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final contacts = find.byKey(const ValueKey('contacts-root-header'));
      expect(contacts, findsOneWidget);
      final midContacts = tester.getRect(contacts);
      final departingFade = tester.widget<FadeTransition>(
        find.byKey(const ValueKey('main-tab-fade-0')),
      );
      expect(departingFade.opacity.value, greaterThan(0));
      expect(departingFade.opacity.value, lessThan(1));
      // The departing page paints ABOVE the incoming one, or the fade is
      // invisible and the switch reads as a cut.
      final stack = tester.widget<Stack>(
        find.byKey(const ValueKey('main-tab-stack')),
      );
      expect(
        (stack.children.last as KeyedSubtree).key,
        const ValueKey('main-tab-layer-0'),
      );
      // No page-level slide/scale: the bar does not move.
      expect(
        find.byKey(const ValueKey('main-tab-translation-0')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('main-tab-scale-0')), findsNothing);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('messages-root-header')), findsNothing);
      final settledContacts = tester.getRect(
        find.byKey(const ValueKey('contacts-root-header')),
      );
      expect(midContacts, settledContacts);
      expect(settledContacts.top, before.top);

      // 2 -> 0 (earlier index): the old tab-order stack hid the departing page
      // underneath the selected one, which cut instead of fading. It must fade
      // now too.
      await tester.tap(find.byKey(const ValueKey('bottom-tab-0')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final departingFadeBack = tester.widget<FadeTransition>(
        find.byKey(const ValueKey('main-tab-fade-2')),
      );
      expect(departingFadeBack.opacity.value, greaterThan(0));
      expect(departingFadeBack.opacity.value, lessThan(1));
      final stackBack = tester.widget<Stack>(
        find.byKey(const ValueKey('main-tab-stack')),
      );
      expect(
        (stackBack.children.last as KeyedSubtree).key,
        const ValueKey('main-tab-layer-2'),
      );
      final midChat = tester.getRect(
        find.byKey(const ValueKey('messages-root-header')),
      );
      expect(midChat, before);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('contacts-root-header')), findsNothing);
      expect(tester.takeException(), isNull);
      await _dispose(tester);
    },
  );
}

Future<void> _pumpShell(
  WidgetTester tester, {
  bool disabledAnimations = false,
  AppColors? colors,
  bool navBarStatusRegion = false,
  Map<String, Object> extraPrefs = const {},
}) async {
  final palette = colors ?? AppColors.light;
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  SharedPreferences.setMockInitialValues({
    'showChannelsTab': true,
    'showMomentsTab': true,
    'communitiesEnabled': false,
    'liquidGlassBottomBar': false,
    ...extraPrefs,
  });
  final prefs = await SharedPreferences.getInstance();
  final theme = ThemeController(prefs);
  final accounts = AccountStore(prefs);
  final auth = AuthManager();
  final translation = TranslationController(prefs);
  final drawer = dc.DrawerController();
  final deepLinks = ChatDeepLinkController.shared;
  deepLinks.consumePending();
  addTearDown(theme.dispose);
  addTearDown(accounts.dispose);
  addTearDown(auth.dispose);
  addTearDown(translation.dispose);
  addTearDown(drawer.dispose);

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<ThemeController>.value(value: theme),
        ChangeNotifierProvider<AppLocaleController>.value(
          value: AppLocaleController(prefs),
        ),
        ChangeNotifierProvider<AccountStore>.value(value: accounts),
        ChangeNotifierProvider<AuthManager>.value(value: auth),
        ChangeNotifierProvider<TranslationController>.value(value: translation),
        ChangeNotifierProvider<ChatDeepLinkController>.value(value: deepLinks),
        ChangeNotifierProvider<dc.DrawerController>.value(value: drawer),
      ],
      child: MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData(brightness: Brightness.light, extensions: [palette]),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: disabledAnimations,
            textScaler: TextScaler.noScaling,
          ),
          child: child!,
        ),
        home: navBarStatusRegion
            ? AnnotatedRegion<SystemUiOverlayStyle>(
                value: systemUiOverlayStyleForSurface(palette.navBar),
                child: const MainSplitRootView(),
              )
            : const MainSplitRootView(),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

Future<void> _dispose(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  // Chat-list cache warming uses delayed no-op guards after disposal.
  await tester.pump(const Duration(seconds: 6));
}
