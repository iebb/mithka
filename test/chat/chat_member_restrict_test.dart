import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/admin/chat_administrator_edit_view.dart';
import 'package:mithka/chat/admin/chat_members_view.dart';
import 'package:mithka/components/ui_components.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/profile/profile_detail_view.dart';
import 'package:mithka/settings/profile_account/edit_field_view.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final requests = <Map<String, dynamic>>[];
  final Map<String, dynamic> selfStatus = {'@type': 'chatMemberStatusCreator'};
  Map<String, dynamic> memberStatus = {'@type': 'chatMemberStatusMember'};
  Completer<Map<String, dynamic>>? userGate;
  int selfId = 1;
  List<Map<String, dynamic>>? membersOverride;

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
                'type': {'@type': 'chatTypeSupergroup', 'supergroup_id': 20},
              };
            case 'getMe':
              return {'@type': 'user', 'id': selfId, 'first_name': 'Me'};
            case 'getChatMember':
              return {'@type': 'chatMember', 'status': selfStatus};
            case 'getSupergroupFullInfo':
              return {
                '@type': 'supergroupFullInfo',
                'member_count': membersOverride?.length ?? 2,
              };
            case 'getSupergroupMembers':
              if (membersOverride != null) {
                return {
                  '@type': 'chatMembers',
                  'member_count': membersOverride!.length,
                  'members': membersOverride,
                };
              }
              return {
                '@type': 'chatMembers',
                'member_count': 2,
                'members': [
                  {
                    '@type': 'chatMember',
                    'member_id': {'@type': 'messageSenderUser', 'user_id': 42},
                    'status': memberStatus,
                  },
                  if (userGate != null)
                    {
                      '@type': 'chatMember',
                      'member_id': {
                        '@type': 'messageSenderUser',
                        'user_id': 43,
                      },
                      'status': memberStatus,
                    },
                ],
              };
            case 'getUser':
              if (request['user_id'] == 42 && userGate != null) {
                return userGate!.future;
              }
              final uid = request['user_id'];
              return {
                '@type': 'user',
                'id': uid,
                'first_name': uid == 42 ? 'Bob' : 'User$uid',
                'last_name': '',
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
    userGate = null;
    requests.clear();
    memberStatus = {'@type': 'chatMemberStatusMember'};
    selfStatus.clear();
    selfStatus['@type'] = 'chatMemberStatusCreator';
    selfId = 1;
    membersOverride = null;
  });

  Map<String, dynamic> memberEntry(int id, Map<String, dynamic> status) => {
    '@type': 'chatMember',
    'member_id': {'@type': 'messageSenderUser', 'user_id': id},
    'status': status,
  };

  Map<String, dynamic> adminStatus({
    bool canBeEdited = true,
    Map<String, dynamic> rights = const {},
  }) => {
    '@type': 'chatMemberStatusAdministrator',
    'can_be_edited': canBeEdited,
    'rights': {'@type': 'chatAdministratorRights', ...rights},
  };

  void selfAdmin(Map<String, dynamic> rights) {
    selfStatus.clear();
    selfStatus['@type'] = 'chatMemberStatusAdministrator';
    selfStatus['rights'] = {'@type': 'chatAdministratorRights', ...rights};
  }

  Future<void> pumpView(
    WidgetTester tester, {
    bool settle = true,
    ChatMembersMode mode = ChatMembersMode.members,
  }) async {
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
          home: ChatMembersView(chatId: 10, title: 'Group', mode: mode),
        ),
      ),
    );
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  testWidgets(
    'a disposed member view never falls back to active-account reads',
    (tester) async {
      userGate = Completer<Map<String, dynamic>>();
      await pumpView(tester, settle: false);
      expect(
        requests.where((r) => r['@type'] == 'getUser' && r['user_id'] == 42),
        isNotEmpty,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      requests.clear();
      userGate!.complete({'@type': 'user', 'id': 42, 'first_name': 'Held'});
      userGate = null;
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        requests.where((r) => r['@type'] == 'getUser'),
        isEmpty,
        reason: 'released view ownership must not resume on the active account',
      );
    },
  );

  testWidgets('unrestricting a member who left keeps them out of the group', (
    tester,
  ) async {
    memberStatus = {
      '@type': 'chatMemberStatusRestricted',
      'is_member': false,
      'restricted_until_date': 0,
      'permissions': {
        '@type': 'chatPermissions',
        'can_send_basic_messages': false,
      },
    };
    await pumpView(tester);
    await tester.drag(find.text('Bob'), const Offset(-120, 0));
    await tester.pumpAndSettle();

    requests.clear();
    await tester.tap(find.text('Remove restrictions'));
    await tester.pumpAndSettle();

    final set = requests
        .where((r) => r['@type'] == 'setChatMemberStatus')
        .toList();
    expect(set, hasLength(1));
    // Left lifts the restrictions without re-adding the user; Member
    // would invite them back into the group.
    expect(set.single['status']['@type'], 'chatMemberStatusLeft');
  });

  testWidgets(
    'moderation queries stay pinned to the account that opened the view',
    (tester) async {
      // The view must retain the slot that was active when it opened (the
      // proxy pins slot 0) and route every query through that lease, so a
      // later foreground switch cannot retarget in-flight or
      // post-confirmation mutations.
      await pumpView(tester);
      expect(TdClient.shared.activeSlot, 0);

      await tester.drag(find.text('Bob'), const Offset(-120, 0));
      await tester.pumpAndSettle();

      requests.clear();
      await tester.tap(find.text('Restrict'));
      await tester.pumpAndSettle();
      final sheet = find.byType(Scrollable).last;
      final sheetState = tester.state<ScrollableState>(sheet);
      for (
        var i = 0;
        i < 40 && find.text('Apply').hitTestable().evaluate().isEmpty;
        i++
      ) {
        sheetState.position.jumpTo(
          (sheetState.position.pixels + 250).clamp(
            0.0,
            sheetState.position.maxScrollExtent,
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();

      final set = requests
          .where((r) => r['@type'] == 'setChatMemberStatus')
          .toList();
      expect(set, hasLength(1));
    },
  );

  testWidgets(
    'a restriction confirmation that outlives its view sends nothing',
    (tester) async {
      // Confirmation-lifecycle regression: the modal sheet stays open while
      // the underlying view is disposed (e.g. the account switcher replaced
      // the page). Applying the sheet must not send any mutation.
      await pumpView(tester);
      await tester.drag(find.text('Bob'), const Offset(-120, 0));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Restrict'));
      await tester.pumpAndSettle();
      final sheet = find.byType(Scrollable).last;
      final sheetState = tester.state<ScrollableState>(sheet);
      for (
        var i = 0;
        i < 40 && find.text('Apply').hitTestable().evaluate().isEmpty;
        i++
      ) {
        sheetState.position.jumpTo(
          (sheetState.position.pixels + 250).clamp(
            0.0,
            sheetState.position.maxScrollExtent,
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }

      // Replace the page under the sheet, then apply.
      final applyCenter = tester.getCenter(find.text('Apply').hitTestable());
      final element = find.byType(ChatMembersView).evaluate().single;
      final navigator = element.findAncestorStateOfType<NavigatorState>()!;
      unawaited(
        navigator.pushReplacement(
          MaterialPageRoute(builder: (_) => const Scaffold(body: SizedBox())),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ChatMembersView), findsNothing);

      requests.clear();
      await tester.tapAt(applyCenter);
      await tester.pumpAndSettle();
      expect(
        requests.where((r) => r['@type'] == 'setChatMemberStatus'),
        isEmpty,
      );
    },
  );

  // --- Action -> right gating (pinned TDLib 1.8.71) -----------------------
  // In 1.8.71 an administrator's custom title lives in `chatMember.tag` and
  // is changed with `setChatMemberTag`, which requires `can_manage_tags`
  // (NOT can_promote_members — that was the pre-1.8.x setChatMemberStatus
  // custom_title API). The Set Name Tag action therefore stays gated on
  // can_manage_tags; these tests pin that contract.

  testWidgets('admin title action is absent without can_manage_tags', (
    tester,
  ) async {
    membersOverride = [memberEntry(42, adminStatus())];
    selfAdmin({'can_promote_members': true, 'can_manage_tags': false});
    await pumpView(tester);
    await tester.drag(find.text('Bob'), const Offset(120, 0));
    await tester.pumpAndSettle();
    expect(find.text('Member tag'), findsNothing);
  });

  testWidgets('admin title action is present with can_manage_tags even without '
      'can_promote_members', (tester) async {
    membersOverride = [memberEntry(42, adminStatus())];
    selfAdmin({'can_promote_members': false, 'can_manage_tags': true});
    await pumpView(tester);
    await tester.drag(find.text('Bob'), const Offset(120, 0));
    await tester.pumpAndSettle();
    expect(find.text('Member tag'), findsOneWidget);
  });

  testWidgets('restrict and remove are absent without can_restrict_members', (
    tester,
  ) async {
    membersOverride = [
      memberEntry(42, {'@type': 'chatMemberStatusMember'}),
    ];
    selfAdmin({'can_restrict_members': false, 'can_promote_members': true});
    await pumpView(tester);
    await tester.drag(find.text('Bob'), const Offset(-120, 0));
    await tester.pumpAndSettle();
    expect(find.text('Restrict'), findsNothing);
    expect(find.text('Remove'), findsNothing);
  });

  testWidgets('restrict and remove are present with can_restrict_members', (
    tester,
  ) async {
    membersOverride = [
      memberEntry(42, {'@type': 'chatMemberStatusMember'}),
    ];
    selfAdmin({'can_restrict_members': true});
    await pumpView(tester);
    await tester.drag(find.text('Bob'), const Offset(-120, 0));
    await tester.pumpAndSettle();
    expect(find.text('Restrict'), findsOneWidget);
    expect(find.text('Remove'), findsOneWidget);
  });

  testWidgets('destructive actions are absent on self', (tester) async {
    selfId = 1;
    membersOverride = [memberEntry(1, adminStatus())];
    selfAdmin({'can_restrict_members': true, 'can_promote_members': true});
    await pumpView(tester);
    await tester.drag(find.text('User1'), const Offset(-120, 0));
    await tester.pumpAndSettle();
    expect(find.text('Restrict'), findsNothing);
    expect(find.text('Remove'), findsNothing);
  });

  testWidgets('self admin can edit own title without can_manage_tags', (
    tester,
  ) async {
    selfId = 1;
    membersOverride = [memberEntry(1, adminStatus(canBeEdited: false))];
    selfAdmin({'can_manage_tags': false, 'can_promote_members': false});
    await pumpView(tester);
    await tester.drag(find.text('User1'), const Offset(120, 0));
    await tester.pumpAndSettle();
    expect(find.text('Member tag'), findsOneWidget);
  });

  testWidgets('destructive actions are absent on a non-editable admin', (
    tester,
  ) async {
    membersOverride = [memberEntry(43, adminStatus(canBeEdited: false))];
    selfAdmin({'can_restrict_members': true, 'can_promote_members': true});
    await pumpView(tester);
    await tester.drag(find.text('User43'), const Offset(-120, 0));
    await tester.pumpAndSettle();
    expect(find.text('Restrict'), findsNothing);
    expect(find.text('Remove'), findsNothing);
  });

  testWidgets('destructive actions are present on an editable admin', (
    tester,
  ) async {
    membersOverride = [memberEntry(43, adminStatus())];
    selfAdmin({'can_restrict_members': true, 'can_promote_members': true});
    await pumpView(tester);
    await tester.drag(find.text('User43'), const Offset(-120, 0));
    await tester.pumpAndSettle();
    expect(find.text('Restrict'), findsOneWidget);
    expect(find.text('Remove'), findsOneWidget);
  });

  testWidgets('destructive actions are absent on the owner', (tester) async {
    membersOverride = [
      memberEntry(45, {'@type': 'chatMemberStatusCreator', 'is_member': true}),
    ];
    selfAdmin({'can_restrict_members': true});
    await pumpView(tester);
    await tester.drag(find.text('User45'), const Offset(-120, 0));
    await tester.pumpAndSettle();
    expect(find.text('Restrict'), findsNothing);
    expect(find.text('Remove'), findsNothing);
  });

  testWidgets('demote is absent on self', (tester) async {
    selfId = 1;
    membersOverride = [memberEntry(1, adminStatus())];
    selfAdmin({'can_promote_members': true});
    await pumpView(tester, mode: ChatMembersMode.administrators);
    await tester.drag(find.text('User1'), const Offset(-120, 0));
    await tester.pumpAndSettle();
    expect(find.text('Remove admin'), findsNothing);
  });

  testWidgets('demote is absent on a non-editable admin', (tester) async {
    membersOverride = [memberEntry(43, adminStatus(canBeEdited: false))];
    selfAdmin({'can_promote_members': true});
    await pumpView(tester, mode: ChatMembersMode.administrators);
    await tester.drag(find.text('User43'), const Offset(-120, 0));
    await tester.pumpAndSettle();
    expect(find.text('Remove admin'), findsNothing);
  });

  testWidgets('demote is present on an editable admin', (tester) async {
    membersOverride = [memberEntry(44, adminStatus())];
    selfAdmin({'can_promote_members': true});
    await pumpView(tester, mode: ChatMembersMode.administrators);
    await tester.drag(find.text('User44'), const Offset(-120, 0));
    await tester.pumpAndSettle();
    expect(find.text('Remove admin'), findsOneWidget);
  });

  // --- Row-tap routing in the administrators list (report 3) ---------
  // Every administrator row opens ChatAdministratorEditView so permissions
  // can always be inspected: rights switches are gated on canEdit
  // (can_promote_members + target can_be_edited / creator), and the
  // nameplate row is visible but editable only when target-effective
  // _canEditNameplate (or self) allows it. The owner row keeps the profile.

  testWidgets(
    'an admin without tag or promote rights opens their own editor row',
    (tester) async {
      selfId = 1;
      membersOverride = [memberEntry(1, adminStatus(canBeEdited: false))];
      selfAdmin({'can_manage_tags': false, 'can_promote_members': false});
      await pumpView(tester, mode: ChatMembersMode.administrators);

      await tester.tap(find.text('User1'));
      await tester.pumpAndSettle();

      // Self always opens the editor; canManageTags is target-effective
      // (already true for self) and the title row is enabled.
      final editor = tester.widget<ChatAdministratorEditView>(
        find.byType(ChatAdministratorEditView),
      );
      expect(editor.userId, 1);
      expect(editor.canManageTags, isTrue);
      expect(editor.canEdit, isFalse);
      final titleRow = tester
          .widgetList<SettingsRow>(find.byType(SettingsRow))
          .first;
      expect(titleRow.enabled, isTrue);
      expect(titleRow.showChevron, isTrue);
      final switches = tester
          .widgetList<SettingsSwitchRow>(find.byType(SettingsSwitchRow))
          .toList();
      expect(switches.every((row) => !row.enabled), isTrue);
    },
  );

  testWidgets(
    'a non-editable other admin opens the read-only permissions editor',
    (tester) async {
      // No can_manage_tags, no can_promote_members, and TDLib marks the
      // target non-editable: row tap must still open the permissions screen
      // showing THAT administrator's rights and nameplate read-only, never
      // redirecting to ProfileDetailView and never offering Save.
      membersOverride = [memberEntry(43, adminStatus(canBeEdited: false))];
      selfAdmin({'can_manage_tags': false, 'can_promote_members': false});
      await pumpView(tester, mode: ChatMembersMode.administrators);

      await tester.tap(find.text('User43'));
      await tester.pumpAndSettle();

      expect(find.byType(ProfileDetailView), findsNothing);
      final editor = tester.widget<ChatAdministratorEditView>(
        find.byType(ChatAdministratorEditView),
      );
      expect(editor.userId, 43);
      expect(editor.canEdit, isFalse);
      expect(editor.canManageTags, isFalse);
      expect(editor.canTransferOwnership, isFalse);
      expect(find.text('Save'), findsNothing);

      final titleRow = tester.widget<SettingsRow>(
        find.byType(SettingsRow).first,
      );
      expect(titleRow.enabled, isFalse);
      expect(titleRow.showChevron, isFalse);
      final switches = tester
          .widgetList<SettingsSwitchRow>(find.byType(SettingsSwitchRow))
          .toList();
      expect(switches, isNotEmpty);
      expect(switches.every((row) => !row.enabled), isTrue);

      final firstSwitch = find.byType(SettingsSwitchRow).first;
      expect(find.text('Member tag'), findsOneWidget);
      expect(firstSwitch, findsOneWidget);

      requests.clear();
      await tester.tap(firstSwitch);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SettingsSwitchRow>(find.byType(SettingsSwitchRow).first)
            .value,
        switches.first.value,
      );

      await tester.tap(find.text('Member tag'));
      await tester.pumpAndSettle();

      expect(find.byType(EditFieldView), findsNothing);
      expect(
        requests.where((r) => r['@type'] == 'setChatMemberStatus'),
        isEmpty,
      );
      expect(requests.where((r) => r['@type'] == 'setChatMemberTag'), isEmpty);
    },
  );

  testWidgets(
    'an editable-admin tap with only promote rights opens rights editor with '
    'read-only nameplate',
    (tester) async {
      // A plain admin (can_promote_members, no can_manage_tags) tapping an
      // editable admin opens the editor with rights switches enabled and
      // the nameplate visible but read-only (no tag permission).
      membersOverride = [memberEntry(44, adminStatus())];
      selfAdmin({'can_manage_tags': false, 'can_promote_members': true});
      await pumpView(tester, mode: ChatMembersMode.administrators);

      await tester.tap(find.text('User44'));
      await tester.pumpAndSettle();

      expect(find.byType(ProfileDetailView), findsNothing);
      final editor = tester.widget<ChatAdministratorEditView>(
        find.byType(ChatAdministratorEditView),
      );
      expect(editor.userId, 44);
      expect(editor.canEdit, isTrue);
      expect(editor.canManageTags, isFalse);
      expect(editor.canTransferOwnership, isFalse);

      final titleRow = tester.widget<SettingsRow>(
        find.byType(SettingsRow).first,
      );
      expect(titleRow.enabled, isFalse);
      expect(titleRow.showChevron, isFalse);
      final switches = tester
          .widgetList<SettingsSwitchRow>(find.byType(SettingsSwitchRow))
          .toList();
      expect(switches.every((row) => row.enabled), isTrue);

      await tester.tap(find.text('Member tag'));
      await tester.pumpAndSettle();
      expect(find.byType(EditFieldView), findsNothing);

      requests.clear();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(
        requests.where((r) => r['@type'] == 'setChatMemberStatus'),
        hasLength(1),
      );
      expect(requests.where((r) => r['@type'] == 'setChatMemberTag'), isEmpty);
    },
  );

  testWidgets(
    'the promote swipe action still opens the editor for a plain member',
    (tester) async {
      // The promote flow (granting admin rights to a plain member) is about
      // rights, not an existing admin's nameplate; it keeps its own gate.
      membersOverride = [
        memberEntry(42, {'@type': 'chatMemberStatusMember'}),
      ];
      selfAdmin({'can_manage_tags': false, 'can_promote_members': true});
      await pumpView(tester);

      await tester.drag(find.text('Bob'), const Offset(120, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Promote'));
      await tester.pumpAndSettle();

      final editor = tester.widget<ChatAdministratorEditView>(
        find.byType(ChatAdministratorEditView),
      );
      expect(editor.userId, 42);
      expect(editor.canEdit, isTrue);
      expect(editor.canManageTags, isFalse);
    },
  );

  testWidgets(
    'promote-only actor opens the rights editor with no nameplate row',
    (tester) async {
      // A can_promote_members-only actor may grant rights, but must reach no
      // nameplate surface for another member: the title row is absent, not
      // merely disabled, so there is nothing to edit and nothing to save.
      membersOverride = [
        memberEntry(42, {'@type': 'chatMemberStatusMember'}),
      ];
      selfAdmin({'can_manage_tags': false, 'can_promote_members': true});
      await pumpView(tester);

      await tester.drag(find.text('Bob'), const Offset(120, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Promote'));
      await tester.pumpAndSettle();

      final editor = tester.widget<ChatAdministratorEditView>(
        find.byType(ChatAdministratorEditView),
      );
      expect(editor.userId, 42);
      expect(editor.canEdit, isTrue);
      expect(editor.canManageTags, isFalse);
      expect(find.text('Member tag'), findsNothing);
      expect(find.byType(EditFieldView), findsNothing);
    },
  );

  testWidgets(
    'a can_manage_tags admin opens the editor for an editable administrator',
    (tester) async {
      // With the target-editability gate, only an editable administrator
      // opens the nameplate editor; can_manage_tags alone is not enough.
      membersOverride = [memberEntry(43, adminStatus())];
      selfAdmin({'can_manage_tags': true, 'can_promote_members': false});
      await pumpView(tester, mode: ChatMembersMode.administrators);

      await tester.tap(find.text('User43'));
      await tester.pumpAndSettle();

      final editor = tester.widget<ChatAdministratorEditView>(
        find.byType(ChatAdministratorEditView),
      );
      expect(editor.userId, 43);
      expect(editor.canManageTags, isTrue);
      expect(find.byType(ProfileDetailView), findsNothing);
    },
  );

  testWidgets(
    'can_manage_tags without promote rights opens tag-editable rights-locked editor',
    (tester) async {
      // Quadrant (canEdit=F, nameplate=T) for a non-self target admin.
      membersOverride = [memberEntry(43, adminStatus())];
      selfAdmin({'can_manage_tags': true, 'can_promote_members': false});
      await pumpView(tester, mode: ChatMembersMode.administrators);

      await tester.tap(find.text('User43'));
      await tester.pumpAndSettle();

      final editor = tester.widget<ChatAdministratorEditView>(
        find.byType(ChatAdministratorEditView),
      );
      expect(editor.canEdit, isFalse);
      expect(editor.canManageTags, isTrue);
      final switches = tester
          .widgetList<SettingsSwitchRow>(find.byType(SettingsSwitchRow))
          .toList();
      expect(switches.every((row) => !row.enabled), isTrue);

      requests.clear();
      await tester.tap(find.text('Member tag'));
      await tester.pumpAndSettle();
      expect(find.byType(EditFieldView), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Tag43');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(
        requests.where((r) => r['@type'] == 'setChatMemberStatus'),
        isEmpty,
      );
      final tags = requests
          .where((r) => r['@type'] == 'setChatMemberTag')
          .toList();
      expect(tags, hasLength(1));
      expect(tags.single['tag'], 'Tag43');
      expect(tags.single['user_id'], 43);
    },
  );

  testWidgets(
    'promote and tag rights together allow editing and saving both from list',
    (tester) async {
      // Quadrant (canEdit=T, nameplate=T) for a non-self target admin.
      membersOverride = [memberEntry(43, adminStatus())];
      selfAdmin({'can_manage_tags': true, 'can_promote_members': true});
      await pumpView(tester, mode: ChatMembersMode.administrators);

      await tester.tap(find.text('User43'));
      await tester.pumpAndSettle();

      final editor = tester.widget<ChatAdministratorEditView>(
        find.byType(ChatAdministratorEditView),
      );
      expect(editor.canEdit, isTrue);
      expect(editor.canManageTags, isTrue);
      final switches = tester
          .widgetList<SettingsSwitchRow>(find.byType(SettingsSwitchRow))
          .toList();
      expect(switches.every((row) => row.enabled), isTrue);
      expect(
        tester.widget<SettingsRow>(find.byType(SettingsRow).first).enabled,
        isTrue,
      );

      requests.clear();
      await tester.tap(find.text('Member tag'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'TagBoth');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(
        requests.where((r) => r['@type'] == 'setChatMemberStatus'),
        hasLength(1),
      );
      final tags = requests
          .where((r) => r['@type'] == 'setChatMemberTag')
          .toList();
      expect(tags, hasLength(1));
      expect(tags.single['tag'], 'TagBoth');
    },
  );

  testWidgets(
    'can_manage_tags does not expose the nameplate on a non-editable admin',
    (tester) async {
      // Report: can_manage_tags (the actor right) and the target's
      // editability (can_be_edited) are two different questions. A
      // non-editable administrator must never offer a dead nameplate tap,
      // and no setChatMemberTag may be fired for them.
      membersOverride = [memberEntry(43, adminStatus(canBeEdited: false))];
      selfAdmin({'can_manage_tags': true, 'can_promote_members': false});
      await pumpView(tester, mode: ChatMembersMode.administrators);

      await tester.drag(find.text('User43'), const Offset(120, 0));
      await tester.pumpAndSettle();
      expect(find.text('Member tag'), findsNothing);

      // Tapping the row opens the read-only permissions editor with the
      // nameplate visible but locked (can_be_edited=false blocks retitling
      // despite the actor's can_manage_tags).
      await tester.tap(find.text('User43'));
      await tester.pumpAndSettle();
      expect(find.byType(ProfileDetailView), findsNothing);
      final editor = tester.widget<ChatAdministratorEditView>(
        find.byType(ChatAdministratorEditView),
      );
      expect(editor.userId, 43);
      expect(editor.canEdit, isFalse);
      expect(editor.canManageTags, isFalse);
      expect(find.text('Save'), findsNothing);
      final titleRow = tester.widget<SettingsRow>(
        find.byType(SettingsRow).first,
      );
      expect(titleRow.enabled, isFalse);
      expect(titleRow.showChevron, isFalse);
      final switches = tester
          .widgetList<SettingsSwitchRow>(find.byType(SettingsSwitchRow))
          .toList();
      expect(switches.every((row) => !row.enabled), isTrue);

      requests.clear();
      await tester.tap(find.text('Member tag'));
      await tester.pumpAndSettle();
      expect(find.byType(EditFieldView), findsNothing);
      expect(
        requests.where((r) => r['@type'] == 'setChatMemberStatus'),
        isEmpty,
      );
      expect(requests.where((r) => r['@type'] == 'setChatMemberTag'), isEmpty);
    },
  );

  testWidgets(
    'the members list omits the nameplate action on a non-editable admin',
    (tester) async {
      // The member list surface applies the same target-editability gate:
      // can_manage_tags alone does not expose Set Name Tag on a target that
      // TDLib does not mark editable.
      membersOverride = [memberEntry(43, adminStatus(canBeEdited: false))];
      selfAdmin({'can_manage_tags': true, 'can_promote_members': false});
      await pumpView(tester);

      await tester.drag(find.text('User43'), const Offset(120, 0));
      await tester.pumpAndSettle();
      expect(find.text('Member tag'), findsNothing);
    },
  );

  testWidgets('the owner row opens the profile, never the nameplate editor', (
    tester,
  ) async {
    // The owner is untouchable: can_manage_tags must not expose the
    // nameplate for them either.
    membersOverride = [
      memberEntry(45, {'@type': 'chatMemberStatusCreator', 'is_member': true}),
    ];
    selfAdmin({'can_manage_tags': true, 'can_promote_members': false});
    await pumpView(tester, mode: ChatMembersMode.administrators);

    await tester.drag(find.text('User45'), const Offset(120, 0));
    await tester.pumpAndSettle();
    expect(find.text('Member tag'), findsNothing);

    await tester.tap(find.text('User45'));
    await tester.pumpAndSettle();
    expect(find.byType(ChatAdministratorEditView), findsNothing);
    final profile = tester.widget<ProfileDetailView>(
      find.byType(ProfileDetailView),
    );
    expect(profile.userId, 45);
  });

  testWidgets(
    'administrators row avatar tap opens profile, body tap opens admin editor',
    (tester) async {
      membersOverride = [memberEntry(43, adminStatus(canBeEdited: false))];
      selfAdmin({'can_manage_tags': false, 'can_promote_members': false});
      await pumpView(tester, mode: ChatMembersMode.administrators);

      final avatarFinder = find.byKey(
        const ValueKey('member-row-avatar-tap-43'),
      );
      expect(avatarFinder, findsOneWidget);

      await tester.tap(avatarFinder);
      await tester.pumpAndSettle();

      final profile = tester.widget<ProfileDetailView>(
        find.byType(ProfileDetailView),
      );
      expect(profile.userId, 43);
      expect(find.byType(ProfileDetailView), findsOneWidget);
      expect(find.byType(ChatAdministratorEditView), findsNothing);

      Navigator.of(tester.element(find.byType(ProfileDetailView))).pop();
      await tester.pumpAndSettle();
      expect(find.text('User43'), findsOneWidget);

      await tester.tap(find.text('User43'));
      await tester.pumpAndSettle();

      final editor = tester.widget<ChatAdministratorEditView>(
        find.byType(ChatAdministratorEditView),
      );
      expect(editor.userId, 43);
      expect(find.byType(ChatAdministratorEditView), findsOneWidget);
      expect(find.byType(ProfileDetailView), findsNothing);
      expect(editor.canEdit, isFalse);
      expect(
        tester.widget<SettingsRow>(find.byType(SettingsRow).first).enabled,
        isFalse,
      );
      expect(find.text('Save'), findsNothing);
    },
  );

  testWidgets(
    'self row avatar opens profile while row body opens self title editor',
    (tester) async {
      selfId = 1;
      membersOverride = [memberEntry(1, adminStatus(canBeEdited: false))];
      selfAdmin({'can_manage_tags': false, 'can_promote_members': false});
      await pumpView(tester, mode: ChatMembersMode.administrators);

      final avatarFinder = find.byKey(
        const ValueKey('member-row-avatar-tap-1'),
      );
      expect(avatarFinder, findsOneWidget);

      await tester.tap(avatarFinder);
      await tester.pumpAndSettle();

      final profile = tester.widget<ProfileDetailView>(
        find.byType(ProfileDetailView),
      );
      expect(profile.userId, 1);
      expect(find.byType(ProfileDetailView), findsOneWidget);
      expect(find.byType(ChatAdministratorEditView), findsNothing);

      Navigator.of(tester.element(find.byType(ProfileDetailView))).pop();
      await tester.pumpAndSettle();
      expect(find.text('User1'), findsOneWidget);

      await tester.tap(find.text('User1'));
      await tester.pumpAndSettle();

      final editor = tester.widget<ChatAdministratorEditView>(
        find.byType(ChatAdministratorEditView),
      );
      expect(editor.userId, 1);
      expect(find.byType(ProfileDetailView), findsNothing);
      expect(editor.canEdit, isFalse);
      expect(editor.canManageTags, isTrue);
      final titleRow = tester.widget<SettingsRow>(
        find.byType(SettingsRow).first,
      );
      expect(titleRow.enabled, isTrue);
      expect(titleRow.showChevron, isTrue);
      final switches = tester
          .widgetList<SettingsSwitchRow>(find.byType(SettingsSwitchRow))
          .toList();
      expect(switches, isNotEmpty);
      expect(switches.every((row) => !row.enabled), isTrue);
    },
  );
}
