// The profile detail page surfaces the full peer picture: common groups,
// the contact note, a personal channel, a bot's community, the per-chat
// notification switch, bot actions, the verified badge and unblock.
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/components/app_icons.dart';
import 'package:mithka/l10n/app_locale_controller.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/profile/profile_common_groups_view.dart';
import 'package:mithka/profile/profile_detail_view.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  var user = <String, dynamic>{};
  var fullInfo = <String, dynamic>{};
  var muteFor = 0;
  var commonChatIds = <int>[];
  var meId = 33;
  final requests = <Map<String, dynamic>>[];

  Map<String, dynamic> baseUser() => {
    '@type': 'user',
    'id': 901,
    'first_name': 'Peer',
    'type': {'@type': 'userTypeRegular'},
    'status': {'@type': 'userStatusOffline'},
  };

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
              return {'@type': 'user', 'id': meId};
            case 'getUser':
              return Map<String, dynamic>.from(user);
            case 'getUserFullInfo':
              return Map<String, dynamic>.from(fullInfo);
            case 'createPrivateChat':
              return {'@type': 'chat', 'id': 901};
            case 'getChatNotificationSettings':
              return {'@type': 'chatNotificationSettings', 'mute_for': muteFor};
            case 'getChat':
              return {
                '@type': 'chat',
                'id': request['chat_id'],
                'title': 'Chat ${request['chat_id']}',
                'type': {'@type': 'chatTypeSupergroup', 'supergroup_id': 77},
              };
            case 'getSupergroup':
              return {'@type': 'supergroup', 'id': 77, 'member_count': 42};
            case 'getGroupsInCommon':
              return {'@type': 'chats', 'chat_ids': commonChatIds};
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
    user = baseUser();
    fullInfo = {'@type': 'userFullInfo', 'user_id': 901};
    muteFor = 0;
    commonChatIds = [];
    meId = 33;
    requests.clear();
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
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  testWidgets('common groups row opens the shared-group list', (tester) async {
    fullInfo['group_in_common_count'] = 2;
    commonChatIds = [501, 502];
    await pumpProfile(tester);
    expect(find.text('Groups in common'), findsOneWidget);
    await tester.tap(find.text('Groups in common'));
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byType(ProfileCommonGroupsView), findsOneWidget);
    expect(find.text('Chat 501'), findsOneWidget);
    expect(find.text('Chat 502'), findsOneWidget);
    expect(find.text('42 members'), findsNWidgets(2));
    while (tester.takeException() != null) {}
  });

  testWidgets('no common groups row when the count is zero', (tester) async {
    await pumpProfile(tester);
    expect(find.text('Groups in common'), findsNothing);
    while (tester.takeException() != null) {}
  });

  testWidgets('contact note row is shown and editable in place', (
    tester,
  ) async {
    user['is_contact'] = true;
    fullInfo['note'] = {'@type': 'formattedText', 'text': 'met at conf'};
    await pumpProfile(tester);
    expect(find.text('Note'), findsOneWidget);
    expect(find.text('met at conf'), findsOneWidget);
    await tester.tap(find.text('met at conf'));
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    // The field editor is on top; save a new note through it.
    final field = find.byType(TextField);
    expect(field, findsOneWidget);
    await tester.enterText(field, 'new note');
    await tester.tap(find.text('Save'));
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    final noteRequest = requests.lastWhere((r) => r['@type'] == 'setUserNote');
    expect(noteRequest['user_id'], 901);
    expect((noteRequest['note'] as Map)['text'], 'new note');
    expect(find.text('new note'), findsOneWidget);
    while (tester.takeException() != null) {}
  });

  testWidgets('personal channel and community rows open their chats', (
    tester,
  ) async {
    fullInfo['personal_chat_id'] = 601;
    fullInfo['community_id'] = 602;
    await pumpProfile(tester);
    expect(find.text('Channel'), findsOneWidget);
    expect(find.text('Chat 601'), findsOneWidget);
    expect(find.text('Community'), findsOneWidget);
    expect(find.text('Chat 602'), findsOneWidget);
    while (tester.takeException() != null) {}
  });

  testWidgets('the tools card carries no notification switch', (tester) async {
    await pumpProfile(tester);
    expect(find.text('Notifications'), findsNothing);
    while (tester.takeException() != null) {}
  });

  testWidgets('bot with a main app and group access shows both actions', (
    tester,
  ) async {
    user['type'] = {
      '@type': 'userTypeBot',
      'has_main_web_app': true,
      'can_join_groups': true,
    };
    await pumpProfile(tester);
    expect(find.text('Open app'), findsOneWidget);
    expect(find.text('Add to group'), findsOneWidget);
    while (tester.takeException() != null) {}
  });

  testWidgets('bot without chats access hides Add to group', (tester) async {
    user['type'] = {'@type': 'userTypeBot', 'can_join_groups': false};
    await pumpProfile(tester);
    expect(find.text('Add to group'), findsNothing);
    expect(find.text('Open app'), findsNothing);
    while (tester.takeException() != null) {}
  });

  testWidgets('verified user carries the badge', (tester) async {
    user['verification_status'] = {
      '@type': 'verificationStatus',
      'is_verified': true,
    };
    await pumpProfile(tester);
    expect(find.byKey(const ValueKey('profileVerifiedBadge')), findsOneWidget);
    while (tester.takeException() != null) {}
  });

  testWidgets('unverified user has no badge', (tester) async {
    await pumpProfile(tester);
    expect(find.byKey(const ValueKey('profileVerifiedBadge')), findsNothing);
    while (tester.takeException() != null) {}
  });

  testWidgets('bot-verified user does not carry the Telegram verified badge', (
    tester,
  ) async {
    fullInfo['bot_verification'] = {
      '@type': 'botVerification',
      'bot_user_id': 700,
      'custom_description': {
        '@type': 'formattedText',
        'text': 'verified by a bot',
      },
    };
    await pumpProfile(tester);
    expect(find.byKey(const ValueKey('profileVerifiedBadge')), findsNothing);
    while (tester.takeException() != null) {}
  });

  testWidgets('the eye toggle hides and restores the info-card phone row', (
    tester,
  ) async {
    user['phone_number'] = '+1234567890';
    await pumpProfile(tester);
    final phoneValue = find.byWidgetPredicate(
      (w) =>
          w is Text &&
          (w.data ?? '').contains('234') &&
          (w.data ?? '').contains('567'),
    );
    expect(find.text('Phone'), findsOneWidget);
    expect(phoneValue, findsOneWidget);
    // Hidden: the whole row goes absent, so its long-press copy affordance
    // disappears with it — the same semantics the header's hidePhone uses.
    await tester.tap(find.byIcon(HeroAppIcons.eyeSlash.data));
    await tester.pump();
    expect(find.text('Phone'), findsNothing);
    expect(phoneValue, findsNothing);
    // Toggled back: the row returns.
    await tester.tap(find.byIcon(HeroAppIcons.eye.data));
    await tester.pump();
    expect(find.text('Phone'), findsOneWidget);
    expect(phoneValue, findsOneWidget);
    while (tester.takeException() != null) {}
  });

  testWidgets('a profile without a phone number renders no eye toggle', (
    tester,
  ) async {
    // ID/username identity lines still render, but there is no phone row to
    // hide, so the eye must be absent.
    user['usernames'] = {
      '@type': 'usernames',
      'active_usernames': ['peerhandle'],
    };
    await pumpProfile(tester);
    expect(find.byKey(const ValueKey('profileUsernamePill')), findsOneWidget);
    expect(find.text('Phone'), findsNothing);
    expect(find.byIcon(HeroAppIcons.eyeSlash.data), findsNothing);
    expect(find.byIcon(HeroAppIcons.eye.data), findsNothing);
    while (tester.takeException() != null) {}
  });

  testWidgets('blocked user offers unblock, which clears the block list', (
    tester,
  ) async {
    fullInfo['block_list'] = {'@type': 'blockListMain'};
    await pumpProfile(tester);
    expect(find.text('Unblock'), findsOneWidget);
    await tester.tap(find.text('Unblock'));
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    final unblock = requests.lastWhere(
      (r) => r['@type'] == 'setMessageSenderBlockList',
    );
    expect(unblock['block_list'], isNull);
    expect((unblock['sender_id'] as Map)['user_id'], 901);
    expect(find.text('Unblock'), findsNothing);
    while (tester.takeException() != null) {}
  });

  testWidgets('a contact who cannot be called gets no call button', (
    tester,
  ) async {
    user['is_contact'] = true;
    fullInfo['can_be_called'] = false;
    await pumpProfile(tester);
    expect(find.text('Audio/video call'), findsNothing);
    expect(find.text('Send message'), findsOneWidget);
    while (tester.takeException() != null) {}
  });

  testWidgets('a callable contact keeps the call button', (tester) async {
    user['is_contact'] = true;
    fullInfo['can_be_called'] = true;
    await pumpProfile(tester);
    expect(find.text('Audio/video call'), findsOneWidget);
    while (tester.takeException() != null) {}
  });

  testWidgets('your own profile has no call or add-friend button', (
    tester,
  ) async {
    meId = 901; // viewing yourself
    user['is_contact'] = true;
    await pumpProfile(tester);
    expect(find.text('Audio/video call'), findsNothing);
    expect(find.text('Add friend'), findsNothing);
    expect(find.text('Send message'), findsOneWidget);
    while (tester.takeException() != null) {}
  });
}
