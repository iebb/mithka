// The edit-profile page consolidates the name into one editor and carries the
// previously-missing settings (emoji status, profile music, personal channel,
// multi-username management) with the colour pickers as one-tap sheets.
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/components/app_icons.dart';
import 'package:mithka/components/ui_components.dart';
import 'package:mithka/l10n/app_locale_controller.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/appearance/accent_color_picker_view.dart';
import 'package:mithka/settings/profile_account/edit_name_view.dart';
import 'package:mithka/settings/profile_account/edit_profile_view.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  var me = <String, dynamic>{};
  var full = <String, dynamic>{};
  var profileAudios = <Map<String, dynamic>>[];
  final requests = <Map<String, dynamic>>[];

  Map<String, dynamic> audio(int id, String title) => {
    '@type': 'audio',
    'duration': 200,
    'title': title,
    'performer': 'Artist',
    'audio': {'@type': 'file', 'id': id},
  };

  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        accountUserId: 4242,
        query: (request) async {
          requests.add(Map<String, dynamic>.from(request));
          switch (request['@type']) {
            case 'getMe':
              return Map<String, dynamic>.from(me);
            case 'getUser':
              return Map<String, dynamic>.from(me);
            case 'getUserFullInfo':
              return Map<String, dynamic>.from(full);
            case 'getChat':
              return {
                '@type': 'chat',
                'id': request['chat_id'],
                'title': 'My Channel',
              };
            case 'getUserProfileAudios':
              return {
                '@type': 'audios',
                'total_count': profileAudios.length,
                'audios': profileAudios,
              };
            case 'getSuitablePersonalChats':
              return {
                '@type': 'chats',
                'chat_ids': [8001],
              };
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
    me = {
      '@type': 'user',
      'id': 4242,
      'first_name': 'Empty',
      'last_name': 'User',
      'is_premium': true,
      'usernames': {
        '@type': 'usernames',
        'active_usernames': ['empty'],
        'editable_username': 'empty',
      },
    };
    full = {
      '@type': 'userFullInfo',
      'user_id': 4242,
      'bio': {'@type': 'formattedText', 'text': ''},
    };
    profileAudios = [];
    requests.clear();
  });

  Future<void> pumpEdit(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 2600);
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
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  testWidgets('name is one row opening a two-field editor, saved once', (
    tester,
  ) async {
    await pumpEdit(tester);
    // The name row (not the section header) carries the whole name.
    final nameRow = find.descendant(
      of: find.byType(SettingsRow),
      matching: find.text('Name'),
    );
    expect(nameRow, findsOneWidget);
    await tester.tap(nameRow);
    await settle(tester);
    expect(find.byType(EditNameView), findsOneWidget);
    // Both name parts live on the one editor.
    expect(find.byType(TextField), findsNWidgets(2));
    await tester.enterText(find.byType(TextField).first, 'New');
    await tester.enterText(find.byType(TextField).last, 'Person');
    await tester.tap(find.text('Save'));
    await settle(tester);
    final setName = requests.where((r) => r['@type'] == 'setName').toList();
    expect(setName, hasLength(1));
    expect(setName.single['first_name'], 'New');
    expect(setName.single['last_name'], 'Person');
    while (tester.takeException() != null) {}
  });

  testWidgets('emoji status row is present', (tester) async {
    await pumpEdit(tester);
    expect(find.text('Emoji status'), findsOneWidget);
    while (tester.takeException() != null) {}
  });

  testWidgets('profile music row opens the manager and removes a track', (
    tester,
  ) async {
    full['first_profile_audio'] = audio(9001, 'Saved Track');
    profileAudios = [audio(9001, 'Saved Track'), audio(9002, 'Second Track')];
    await pumpEdit(tester);
    expect(find.text('Profile music'), findsOneWidget);
    expect(find.text('Saved Track'), findsOneWidget);
    await tester.tap(find.text('Profile music'));
    await settle(tester);
    expect(find.text('Second Track'), findsOneWidget);
    // Two delete glyphs (one per track); remove the second track.
    final trash = find.byIcon(HeroAppIcons.trash.data);
    expect(trash, findsNWidgets(2));
    await tester.tap(trash.last);
    await settle(tester);
    final remove = requests.lastWhere(
      (r) => r['@type'] == 'removeProfileAudio',
    );
    expect(remove['file_id'], 9002);
    while (tester.takeException() != null) {}
  });

  testWidgets('personal channel row shows its title and can be removed', (
    tester,
  ) async {
    full['personal_chat_id'] = 7001;
    await pumpEdit(tester);
    expect(find.text('Personal channel'), findsOneWidget);
    expect(find.text('My Channel'), findsOneWidget);
    expect(find.text('Remove personal channel'), findsOneWidget);
    await tester.tap(find.text('Remove personal channel'));
    await settle(tester);
    final set = requests.lastWhere((r) => r['@type'] == 'setPersonalChat');
    expect(set['chat_id'], 0);
    while (tester.takeException() != null) {}
  });

  testWidgets('several usernames open the manager, not a single field', (
    tester,
  ) async {
    me['usernames'] = {
      '@type': 'usernames',
      'active_usernames': ['empty', 'second'],
      'disabled_usernames': ['parked'],
      'editable_username': 'empty',
    };
    await pumpEdit(tester);
    final usernameRow = find.descendant(
      of: find.byType(SettingsRow),
      matching: find.text('Username'),
    );
    await tester.tap(usernameRow);
    await settle(tester);
    expect(find.text('Usernames'), findsOneWidget);
    expect(find.text('@second'), findsOneWidget);
    expect(find.text('@parked'), findsOneWidget);
    // Turning the parked handle on sends toggleUsernameIsActive.
    final switches = find.byType(AppSwitch);
    expect(switches, findsNWidgets(3));
    await tester.tap(switches.last);
    await settle(tester);
    final toggle = requests.lastWhere(
      (r) => r['@type'] == 'toggleUsernameIsActive',
    );
    expect(toggle['username'], 'parked');
    expect(toggle['is_active'], true);
    while (tester.takeException() != null) {}
  });

  testWidgets('name colour is a one-tap sheet, not a pushed page', (
    tester,
  ) async {
    await pumpEdit(tester);
    await tester.ensureVisible(find.text('Name color'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Name color'));
    await settle(tester);
    // No full picker page was pushed.
    expect(find.byType(AccentColorPickerView), findsNothing);
    expect(find.byKey(const ValueKey('accent-swatch-3')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('accent-swatch-3')));
    await settle(tester);
    final set = requests.lastWhere((r) => r['@type'] == 'setAccentColor');
    expect(set['accent_color_id'], 3);
    while (tester.takeException() != null) {}
  });

  testWidgets('personal channel picks from suitable channels only', (
    tester,
  ) async {
    await pumpEdit(tester);
    await tester.ensureVisible(find.text('Personal channel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Personal channel'));
    await settle(tester);
    // The picker is fed by getSuitablePersonalChats, not the whole chat list.
    expect(
      requests.any((r) => r['@type'] == 'getSuitablePersonalChats'),
      isTrue,
    );
    expect(find.text('My Channel'), findsOneWidget);
    await tester.tap(find.text('My Channel'));
    await settle(tester);
    final set = requests.lastWhere((r) => r['@type'] == 'setPersonalChat');
    expect(set['chat_id'], 8001);
    while (tester.takeException() != null) {}
  });

  testWidgets('the bio row carries no inline preview of the text', (
    tester,
  ) async {
    full['bio'] = {'@type': 'formattedText', 'text': 'My secret bio'};
    await pumpEdit(tester);
    expect(find.text('Bio'), findsOneWidget);
    expect(find.text('My secret bio'), findsNothing);
    while (tester.takeException() != null) {}
  });

  testWidgets('profile icon sits right under emoji status', (tester) async {
    await pumpEdit(tester);
    await tester.ensureVisible(find.text('Profile icon'));
    await tester.pumpAndSettle();
    final status = tester.getTopLeft(find.text('Emoji status')).dy;
    final icon = tester.getTopLeft(find.text('Profile icon')).dy;
    final nameColor = tester.getTopLeft(find.text('Name color')).dy;
    expect(status, lessThan(icon));
    expect(icon, lessThan(nameColor));
    while (tester.takeException() != null) {}
  });

  testWidgets('the name colour previews an Aa sample in the hue', (
    tester,
  ) async {
    await pumpEdit(tester);
    await tester.ensureVisible(find.text('Name color'));
    await tester.pumpAndSettle();
    expect(find.text('Aa'), findsOneWidget);
    while (tester.takeException() != null) {}
  });
}
