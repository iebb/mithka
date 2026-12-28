import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/admin/group_administration_view.dart';
import 'package:mithka/chat/admin/group_management_view.dart';
import 'package:mithka/components/app_icons.dart';
import 'package:mithka/components/ui_components.dart' show AppSwitch;
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/profile_account/edit_field_view.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> adminStatus({
  bool changeInfo = false,
  bool restrict = false,
  bool delete = false,
  bool post = false,
  bool invite = false,
  bool manageTopics = false,
}) => {
  '@type': 'chatMemberStatusAdministrator',
  'rights': {
    '@type': 'chatAdministratorRights',
    'can_change_info': changeInfo,
    'can_restrict_members': restrict,
    'can_delete_messages': delete,
    'can_post_messages': post,
    'can_invite_users': invite,
    'can_manage_topics': manageTopics,
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Map<String, dynamic> selfStatus = adminStatus();
  final requests = <Map<String, dynamic>>[];

  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async {
          requests.add(Map.of(request));
          switch (request['@type']) {
            case 'getChat':
              return {
                '@type': 'chat',
                'id': 10,
                'title': 'Test Group',
                'type': {
                  '@type': 'chatTypeSupergroup',
                  'supergroup_id': 20,
                  'is_channel': false,
                },
              };
            case 'getMe':
              return {'@type': 'user', 'id': 1, 'first_name': 'Me'};
            case 'getChatMember':
              return {'@type': 'chatMember', 'status': selfStatus};
            case 'getSupergroup':
              return {'@type': 'supergroup', 'id': 20, 'is_channel': false};
            case 'getSupergroupFullInfo':
              return {
                '@type': 'supergroupFullInfo',
                'member_count': 1,
                'can_get_statistics': false,
              };
            case 'getForumTopics':
              return {
                '@type': 'forumTopics',
                'topics': [
                  {
                    '@type': 'forumTopic',
                    'is_pinned': false,
                    'info': {
                      '@type': 'forumTopicInfo',
                      'forum_topic_id': 7,
                      'name': 'Announcements',
                      'is_general': false,
                      'icon': {
                        '@type': 'forumTopicIcon',
                        'color': 0x6FB9F0,
                        'custom_emoji_id': 0,
                      },
                    },
                  },
                ],
              };
            default:
              return {'@type': 'ok'};
          }
        },
        send: (_) async {},
        updates: const Stream<Map<String, dynamic>>.empty(),
      ),
    );
  });

  tearDownAll(TdClient.shared.closeProxy);

  setUp(() {
    selfStatus = adminStatus();
    requests.clear();
  });

  Future<void> pumpPage(WidgetTester tester, Widget page) async {
    SharedPreferences.setMockInitialValues({});
    final theme = ThemeController(await SharedPreferences.getInstance());
    addTearDown(theme.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
        child: MaterialApp(
          theme: ThemeData(extensions: [AppColors.light]),
          locale: const Locale('en'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: page,
        ),
      ),
    );
  }

  Future<void> pumpAdvanced(WidgetTester tester) => pumpPage(
    tester,
    GroupAdvancedAdministrationView(
      chatId: 10,
      supergroupId: 20,
      fullInfoQuery: (_) async => {
        '@type': 'supergroupFullInfo',
        'description': 'A description',
        'slow_mode_delay': 0,
        'linked_chat_id': 0,
        'is_all_history_available': true,
        'can_hide_members': false,
        'can_toggle_aggressive_anti_spam': false,
      },
    ),
  );

  // The admin switch rows only make the toggle itself tappable.
  //
  // The refactored view renders each switch through [_AdminSwitchRow]
  // ([SettingsSwitchRow]): the title text lives in the row and the [AppSwitch]
  // is the trailing control. When the page lacks the matching right,
  // `onChanged` is `null`, so neither the row surface nor the switch answers
  // to taps — the row still renders, it is just inert.
  Finder switchRow(String title) => find.descendant(
    of: find.ancestor(of: find.text(title), matching: find.byType(Row)).first,
    matching: find.byType(AppSwitch),
  );

  /// Tap the switch of the row titled [title] by position.
  ///
  /// A finder-based `tap` on this switch resolves to a stale off-screen render
  /// object (the same pitfall worked around in
  /// group_management_permissions_test), so the rect where the switch
  /// actually paints is used instead.
  Future<void> tapSwitch(WidgetTester tester, String title) async {
    final rect = tester.getRect(switchRow(title).first);
    await tester.tapAt(rect.center);
  }

  testWidgets('advanced controls stay inert without the matching rights', (
    tester,
  ) async {
    selfStatus = adminStatus(); // every right false
    await pumpAdvanced(tester);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Description'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.byType(EditFieldView), findsNothing);

    final protectContent = switchRow('Protect content');
    expect(
      tester.widget<AppSwitch>(protectContent.first).enabled,
      isFalse,
      reason:
          'without can_change_info and can_delete_messages the switch is disabled',
    );
    await tapSwitch(tester, 'Protect content');
    await tester.pumpAndSettle();
    expect(
      requests.where((r) => r['@type'] == 'toggleChatHasProtectedContent'),
      isEmpty,
    );

    await tester.tap(find.text('Available reactions'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.byType(ReactionConfigurationView), findsNothing);

    await tester.tap(find.text('Slow mode'), warnIfMissed: false);
    await tester.pumpAndSettle();
    // The slow-mode sheet is the only place "1 minute" appears.
    expect(find.text('1 minute'), findsNothing);
  });

  testWidgets('the creator can edit the description and protect content', (
    tester,
  ) async {
    selfStatus = {'@type': 'chatMemberStatusCreator'};
    await pumpAdvanced(tester);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Description'));
    await tester.pumpAndSettle();
    expect(find.byType(EditFieldView), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();

    await tapSwitch(tester, 'Protect content');
    await tester.pumpAndSettle();
    expect(
      requests.where((r) => r['@type'] == 'toggleChatHasProtectedContent'),
      hasLength(1),
    );
  });

  testWidgets('forum topic mutations are hidden without can_manage_topics', (
    tester,
  ) async {
    selfStatus = adminStatus();
    await pumpPage(tester, const ForumTopicsAdministrationView(chatId: 10));
    await tester.pumpAndSettle();

    expect(find.text('Announcements'), findsOneWidget);
    final plus = find.byWidgetPredicate(
      (w) => w is AppIcon && w.icon == HeroAppIcons.plus,
    );
    expect(plus, findsOneWidget);
    expect(
      tester
          .widget<GestureDetector>(
            find
                .ancestor(of: plus, matching: find.byType(GestureDetector))
                .first,
          )
          .onTap,
      isNull,
      reason: 'creating a topic needs can_manage_topics',
    );
    expect(
      find.byWidgetPredicate(
        (w) => w is AppIcon && w.icon == HeroAppIcons.trash,
      ),
      findsNothing,
    );
  });

  testWidgets('forum topic mutations appear with can_manage_topics', (
    tester,
  ) async {
    selfStatus = adminStatus(manageTopics: true);
    await pumpPage(tester, const ForumTopicsAdministrationView(chatId: 10));
    await tester.pumpAndSettle();

    final plus = find.byWidgetPredicate(
      (w) => w is AppIcon && w.icon == HeroAppIcons.plus,
    );
    expect(plus, findsOneWidget);
    expect(
      tester
          .widget<GestureDetector>(
            find
                .ancestor(of: plus, matching: find.byType(GestureDetector))
                .first,
          )
          .onTap,
      isNotNull,
    );
    expect(
      find.byWidgetPredicate(
        (w) => w is AppIcon && w.icon == HeroAppIcons.trash,
      ),
      findsOneWidget,
    );
  });

  testWidgets('hub hides invite links and join requests without the right', (
    tester,
  ) async {
    selfStatus = adminStatus();
    await pumpPage(
      tester,
      const GroupManagementView(chatId: 10, title: 'Test Group'),
    );
    await tester.pumpAndSettle();

    expect(find.text('Invite links'), findsNothing);
    expect(find.text('Join requests'), findsNothing);
    expect(find.text('Advanced controls'), findsOneWidget);
  });

  testWidgets('hub shows invite links and join requests with the right', (
    tester,
  ) async {
    selfStatus = adminStatus(invite: true);
    await pumpPage(
      tester,
      const GroupManagementView(chatId: 10, title: 'Test Group'),
    );
    await tester.pumpAndSettle();

    expect(find.text('Invite links'), findsOneWidget);
    expect(find.text('Join requests'), findsOneWidget);
  });
}
