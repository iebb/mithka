//
//  window_caption_row_test.dart
//
//  A window that hides its title bar floats its own minimize / maximize /
//  close buttons over the page's top-right corner. A page that shares that row
//  has to line its own controls up with those buttons: the same cell, the same
//  centre line, and nothing underneath the buttons themselves.
//

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/app/desktop/desktop_window_controls.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/chat/composer/rich_text_composer_view.dart';
import 'package:mithka/chats/public_discovery_view.dart';
import 'package:mithka/chats/search_history_store.dart';
import 'package:mithka/chats/search_view.dart';
import 'package:mithka/components/settings_window_chrome.dart';
import 'package:mithka/components/ui_components.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/profile/profile_detail_view.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/l10n_fixtures.dart';

const _windowSize = Size(1080, 760);

/// The cell one caption button takes.
const _captionCell = Size(
  AppMetric.windowCaptionButtonWidth,
  AppMetric.windowCaptionButtonHeight,
);

/// The profile page under test belongs to this account's contact.
const _profileUserId = 2;

/// Answers TDLib's requests for the profile page, opened by [viewerId].
late Future<Map<String, dynamic>> Function(Map<String, dynamic>) serve;

Future<Map<String, dynamic>> _serveProfile(
  Map<String, dynamic> request, {
  required int viewerId,
}) async => switch (request['@type']) {
  'getMe' => {'@type': 'user', 'id': viewerId, 'first_name': 'Me'},
  'getUser' => {
    '@type': 'user',
    'id': _profileUserId,
    'first_name': 'Ada',
    'last_name': 'Lovelace',
    'type': {'@type': 'userTypeRegular'},
    'status': {'@type': 'userStatusOffline', 'was_online': 1},
  },
  'getUserProfilePhotos' => {
    '@type': 'photos',
    'total_count': 0,
    'photos': <dynamic>[],
  },
  'searchChats' => {'@type': 'chats', 'chat_ids': <int>[]},
  'searchContacts' => {'@type': 'users', 'user_ids': <int>[]},
  'searchPublicChats' => {'@type': 'chats', 'chat_ids': <int>[]},
  'getConnectionState' => {'@type': 'connectionStateReady'},
  _ => {'@type': 'ok'},
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final fixtures = L10nFixtures.load();

  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) => serve(request),
        send: (_) async {},
        updates: const Stream<Map<String, dynamic>>.empty(),
      ),
    );
  });

  tearDownAll(TdClient.shared.closeProxy);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    fixtures.install();
    AppStrings.setLocale(const Locale('en'));
    serve = (request) => _serveProfile(request, viewerId: 1);
  });

  testWidgets('a header can give its back button the caption cell', (
    tester,
  ) async {
    await _pump(
      tester,
      page: NavHeader(
        title: AppStringKeys.notificationNotifications,
        onBack: () {},
        captionSizedBackButton: true,
      ),
    );

    final back = find.byKey(const ValueKey('nav-header-back'));
    final minimize = find.byKey(const ValueKey('desktop-window-minimize'));
    expect(tester.getSize(back), _captionCell);
    // Same row as the caption buttons, not merely the same size.
    expect(tester.getCenter(back).dy, tester.getCenter(minimize).dy);
    expect(
      tester.getRect(back).right,
      lessThanOrEqualTo(tester.getRect(minimize).left),
    );
  });

  testWidgets('a header outside a chrome window keeps its compact chevron', (
    tester,
  ) async {
    await _pump(
      tester,
      chrome: false,
      page: NavHeader(
        title: AppStringKeys.notificationNotifications,
        onBack: () {},
        captionSizedBackButton: true,
      ),
    );

    // Nothing to line up with, so the chevron keeps its own size.
    expect(
      tester.getSize(find.byKey(const ValueKey('nav-header-back'))).width,
      lessThan(_captionCell.width),
    );
  });

  testWidgets('the search window names itself on the caption row', (
    tester,
  ) async {
    await _pump(
      tester,
      page: SearchView(
        historyStore: SearchHistoryStore(),
        showBackButton: false,
      ),
    );

    final title = find.byKey(const ValueKey('search-window-title'));
    final minimize = find.byKey(const ValueKey('desktop-window-minimize'));
    final field = find.byType(CupertinoTextField);
    expect(title, findsOneWidget);

    // The title leads at the header's own inset, on the caption row's centre
    // line, clear of the buttons, and the field sits below that row.
    expect(tester.getRect(title).left, AppSpacing.xl);
    expect(tester.getCenter(title).dy, tester.getCenter(minimize).dy);
    expect(
      tester.getRect(title).right,
      lessThanOrEqualTo(tester.getRect(minimize).left),
    );
    expect(
      tester.getRect(field).top,
      greaterThanOrEqualTo(tester.getRect(minimize).bottom),
    );
  });

  testWidgets('the discovery action shares the caption row', (tester) async {
    await _pump(
      tester,
      page: SearchView(
        historyStore: SearchHistoryStore(),
        showBackButton: false,
      ),
    );

    final discovery = find.byKey(const ValueKey('search-discovery-button'));
    final minimize = find.byKey(const ValueKey('desktop-window-minimize'));
    expect(discovery, findsOneWidget);

    // Same row and same centre line as the caption buttons, and it stops
    // short of the first of them.
    expect(tester.getCenter(discovery).dy, tester.getCenter(minimize).dy);
    expect(
      tester.getRect(discovery).right,
      lessThanOrEqualTo(tester.getRect(minimize).left),
    );
  });

  testWidgets('the search field follows the window edges', (tester) async {
    for (final size in [const Size(1080, 760), const Size(720, 760)]) {
      await _pump(
        tester,
        size: size,
        page: SearchView(
          historyStore: SearchHistoryStore(),
          showBackButton: false,
        ),
      );

      final field = tester.getRect(find.byKey(const ValueKey('search-field')));
      final minimize = tester.getRect(
        find.byKey(const ValueKey('desktop-window-minimize')),
      );

      // The field's row sits under the caption row, so it runs from the
      // window's leading inset to its trailing one at every width.
      expect(field.left, AppSpacing.xl);
      expect(field.right, size.width - AppSpacing.xl);
      expect(field.top, greaterThanOrEqualTo(minimize.bottom));
    }
  });

  testWidgets('the discovery action opens public discovery', (tester) async {
    await _pump(
      tester,
      page: SearchView(
        historyStore: SearchHistoryStore(),
        showBackButton: false,
      ),
    );

    await tester.tap(find.byKey(const ValueKey('search-discovery-button')));
    await tester.pumpAndSettle();

    expect(find.byType(PublicDiscoveryView), findsOneWidget);
  });

  testWidgets(
    'the discovery action stays beside the field outside a chrome window',
    (tester) async {
      await _pump(
        tester,
        chrome: false,
        page: SearchView(
          historyStore: SearchHistoryStore(),
          showBackButton: false,
        ),
      );

      // Nothing to line up with, so the action keeps its place at the field's
      // trailing end.
      expect(find.byKey(const ValueKey('search-window-title')), findsNothing);
      final field = tester.getRect(find.byKey(const ValueKey('search-field')));
      final discovery = tester.getRect(
        find.byKey(const ValueKey('search-discovery-button')),
      );
      expect(discovery.center.dy, field.center.dy);
      expect(discovery.right, _windowSize.width - AppSpacing.xl);
      expect(field.right, discovery.left - 10);
    },
  );

  testWidgets('the rich text window leads with its title on the caption row', (
    tester,
  ) async {
    await _pump(
      tester,
      page: const RichTextComposerView(
        initialText: '',
        title: AppStringKeys.composerRichTextMessageTitle,
        submitText: AppStringKeys.composerSend,
        showCloseAction: false,
      ),
    );

    final title = find.byKey(const ValueKey('richTextComposerTitle'));
    final submit = find.byKey(const ValueKey('richTextComposerSubmit'));
    final minimize = find.byKey(const ValueKey('desktop-window-minimize'));
    expect(find.byKey(const ValueKey('richTextComposerClose')), findsNothing);

    // Title, send button and caption buttons share one centre line, and the
    // send button stops short of the first caption button.
    expect(tester.getRect(title).left, AppSpacing.xl);
    expect(tester.getCenter(title).dy, tester.getCenter(minimize).dy);
    expect(tester.getCenter(submit).dy, tester.getCenter(minimize).dy);
    expect(
      tester.getRect(submit).right,
      lessThanOrEqualTo(tester.getRect(minimize).left),
    );
  });

  testWidgets('the profile window keeps its corner action on one bar', (
    tester,
  ) async {
    // Short enough that the page scrolls.
    const size = Size(1080, 420);
    await _pump(
      tester,
      size: size,
      page: const ProfileDetailView(
        userId: _profileUserId,
        showBackButton: false,
      ),
    );

    final minimize = tester.getRect(
      find.byKey(const ValueKey('desktop-window-minimize')),
    );
    final more = find.byKey(const ValueKey('profile-window-more'));

    // The page's own action takes the caption cell right beside the buttons.
    expect(tester.getRect(more).size, _captionCell);
    expect(tester.getRect(more).right, minimize.left);

    // The bar runs under the caption row and one cell further left.
    final bar = find.byKey(const ValueKey('profile-window-caption-bar'));
    expect(tester.getRect(bar).top, 0);
    expect(tester.getRect(bar).right, size.width);
    expect(
      tester.getRect(bar).size,
      Size(
        DesktopWindowControls.totalWidth + _captionCell.width,
        _captionCell.height,
      ),
    );

    // Scrolling moves the page under the bar, never the bar itself, so the
    // caption buttons keep a backdrop over the cover.
    final name = find.textContaining('Ada');
    final nameTop = tester.getRect(name).top;
    await tester.drag(find.byType(ListView).first, const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(tester.getRect(name).top, lessThan(nameTop));
    expect(tester.getRect(bar).top, 0);
    expect(tester.getRect(more).top, 0);
  });

  testWidgets('the profile window adds its edit action to the same bar', (
    tester,
  ) async {
    serve = (request) => _serveProfile(request, viewerId: _profileUserId);
    await _pump(
      tester,
      page: const ProfileDetailView(
        userId: _profileUserId,
        showBackButton: false,
      ),
    );

    final minimize = tester.getRect(
      find.byKey(const ValueKey('desktop-window-minimize')),
    );
    final edit = tester.getRect(
      find.byKey(const ValueKey('profile-window-edit')),
    );
    final more = tester.getRect(
      find.byKey(const ValueKey('profile-window-more')),
    );

    // One's own profile adds the edit action between the menu and the caption
    // buttons, and the bar grows by exactly one cell.
    expect(edit.size, _captionCell);
    expect(edit.right, minimize.left);
    expect(more.right, edit.left);
    expect(
      tester
          .getRect(find.byKey(const ValueKey('profile-window-caption-bar')))
          .size,
      Size(
        DesktopWindowControls.totalWidth + _captionCell.width * 2,
        _captionCell.height,
      ),
    );
  });
}

Future<void> _pump(
  WidgetTester tester, {
  required Widget page,
  bool chrome = true,
  Size size = _windowSize,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final prefs = await SharedPreferences.getInstance();
  final accounts = AccountStore(prefs);
  addTearDown(accounts.dispose);
  final theme = ThemeController(prefs);
  addTearDown(theme.dispose);

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AccountStore>.value(value: accounts),
        ChangeNotifierProvider<ThemeController>.value(value: theme),
      ],
      child: MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData(extensions: [AppColors.light]),
        home: Scaffold(
          body: Stack(
            children: [
              if (chrome) SettingsWindowChrome(child: page) else page,
              if (chrome)
                const Positioned(
                  top: 0,
                  right: 0,
                  child: DesktopWindowControls(),
                ),
            ],
          ),
        ),
      ),
    ),
  );
  // The search view asks for focus a quarter of a second after its first
  // frame.
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pumpAndSettle();
}
