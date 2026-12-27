import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/admin/chat_administrator_edit_view.dart';
import 'package:mithka/components/ui_components.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/profile_account/edit_field_view.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final savedStatuses = <Map<String, dynamic>>[];
  final savedTags = <Map<String, dynamic>>[];
  Map<String, dynamic>? existingRights;
  var meId = 33;
  String? memberTag;
  Completer<void>? prefill;

  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async {
          switch (request['@type']) {
            case 'getMe':
              return {'@type': 'user', 'id': meId};
            case 'getChatMember':
              await prefill?.future;
              return {
                '@type': 'chatMember',
                'member_id': {'@type': 'messageSenderUser', 'user_id': 42},
                'tag': memberTag ?? '',
                'status': {
                  '@type': 'chatMemberStatusAdministrator',
                  'can_be_edited': true,
                  'rights': {'@type': 'chatAdministratorRights'},
                },
              };
            case 'setChatMemberStatus':
              savedStatuses.add(request['status'] as Map<String, dynamic>);
              return {'@type': 'ok'};
            case 'setChatMemberTag':
              savedTags.add(Map<String, dynamic>.of(request));
              return {'@type': 'ok'};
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
    meId = 33;
    memberTag = null;
    prefill = null;
    savedStatuses.clear();
    savedTags.clear();
  });

  Future<void> pumpEditor(
    WidgetTester tester, {
    Map<String, dynamic>? status,
    bool canEdit = true,
    bool canManageTags = false,
    int userId = 42,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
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
          home: ChatAdministratorEditView(
            chatId: 10,
            userId: userId,
            name: 'Admin',
            status: status,
            canEdit: canEdit,
            canManageTags: canManageTags,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('saving preserves an existing welcome-messages right', (
    tester,
  ) async {
    existingRights = {
      '@type': 'chatAdministratorRights',
      'can_manage_chat': true,
      'can_send_welcome_messages': true,
    };
    savedStatuses.clear();
    await pumpEditor(
      tester,
      status: {
        '@type': 'chatMemberStatusAdministrator',
        'custom_title': '',
        'rights': existingRights,
      },
    );

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(savedStatuses, hasLength(1));
    final rights = savedStatuses.single['rights'] as Map<String, dynamic>;
    expect(rights['can_send_welcome_messages'], isTrue);
  });

  testWidgets('saving a fresh admin includes the welcome-messages switch', (
    tester,
  ) async {
    savedStatuses.clear();
    await pumpEditor(tester, status: {'@type': 'chatMemberStatusMember'});

    expect(find.text('Send welcome messages'), findsOneWidget);

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(savedStatuses, hasLength(1));
    final rights = savedStatuses.single['rights'] as Map<String, dynamic>;
    expect(rights.containsKey('can_send_welcome_messages'), isTrue);
    expect(rights['can_send_welcome_messages'], isFalse);
  });

  testWidgets('an admin without canEdit can still set their own title', (
    tester,
  ) async {
    meId = 42; // editing yourself
    savedStatuses.clear();
    await pumpEditor(
      tester,
      canEdit: false,
      status: {
        '@type': 'chatMemberStatusAdministrator',
        'custom_title': '',
        'can_be_edited': false,
        'rights': {
          '@type': 'chatAdministratorRights',
          'can_manage_chat': true,
          'can_send_welcome_messages': true,
        },
      },
    );

    // The save action and the title row stay available for self even though
    // canEdit (can_promote_members) is false.
    expect(find.text('Save'), findsOneWidget);
    await tester.tap(find.text('Member tag'));
    await tester.pumpAndSettle();
    expect(find.byType(EditFieldView), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Boss');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    // Back on the editor with the new title; save it.
    expect(find.text('Boss'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    // A self retitle persists only the tag (setChatMemberTag in TDLib
    // 1.8.71); it never sends setChatMemberStatus, so the member's rights
    // and editability are left untouched.
    expect(savedStatuses, isEmpty);
    expect(savedTags, hasLength(1));
    expect(savedTags.single['user_id'], 42);
    expect(savedTags.single['tag'], 'Boss');
  });

  testWidgets('editing another member without canEdit stays locked', (
    tester,
  ) async {
    meId = 33; // not the member being edited
    savedStatuses.clear();
    await pumpEditor(
      tester,
      canEdit: false,
      status: {
        '@type': 'chatMemberStatusAdministrator',
        'custom_title': '',
        'rights': {'@type': 'chatAdministratorRights', 'can_manage_chat': true},
      },
    );

    expect(find.text('Save'), findsNothing);
    // The nameplate row stays visible for inspection but is read-only:
    // disabled, no chevron, and tapping it never opens EditFieldView.
    expect(find.text('Member tag'), findsOneWidget);
    final titleRow = tester.widget<SettingsRow>(find.byType(SettingsRow).first);
    expect(titleRow.enabled, isFalse);
    expect(titleRow.showChevron, isFalse);
    await tester.tap(find.text('Member tag'));
    await tester.pumpAndSettle();
    expect(find.byType(EditFieldView), findsNothing);

    // Rights switches render disabled and ignore taps entirely.
    final switches = tester
        .widgetList<SettingsSwitchRow>(find.byType(SettingsSwitchRow))
        .toList();
    expect(switches, isNotEmpty);
    expect(switches.every((row) => !row.enabled), isTrue);
    final beforeValues = switches.map((row) => row.value).toList();
    final firstSwitch = find.byType(SettingsSwitchRow).first;
    await tester.ensureVisible(firstSwitch);
    await tester.pumpAndSettle();
    await tester.tap(firstSwitch);
    await tester.pumpAndSettle();
    final afterValues = tester
        .widgetList<SettingsSwitchRow>(find.byType(SettingsSwitchRow))
        .map((row) => row.value)
        .toList();
    expect(afterValues, beforeValues);
    expect(savedStatuses, isEmpty);
    expect(savedTags, isEmpty);
  });

  // --- Existing-title preview (pinned TDLib 1.8.71) -----------------------
  // chatMemberStatusAdministrator has no custom_title field in 1.8.71; the
  // title lives in chatMember.tag. The editor must prefill from the
  // authoritative member object when the passed status lacks it.

  testWidgets('prefills a custom title carried by the passed status', (
    tester,
  ) async {
    await pumpEditor(
      tester,
      canManageTags: true,
      status: {
        '@type': 'chatMemberStatusAdministrator',
        'custom_title': 'Boss',
        'rights': {'@type': 'chatAdministratorRights'},
      },
    );
    expect(find.text('Boss'), findsOneWidget);
    expect(find.text('Not set'), findsNothing);
  });

  testWidgets(
    'prefills the title from the member tag when the status lacks it',
    (tester) async {
      memberTag = 'Chief';
      await pumpEditor(
        tester,
        canManageTags: true,
        status: {
          '@type': 'chatMemberStatusAdministrator',
          'can_be_edited': true,
          'rights': {'@type': 'chatAdministratorRights'},
        },
      );
      expect(find.text('Chief'), findsOneWidget);
      expect(find.text('Not set'), findsNothing);
    },
  );

  testWidgets('the title edit field opens prefilled from the member tag', (
    tester,
  ) async {
    memberTag = 'Chief';
    await pumpEditor(
      tester,
      canManageTags: true,
      status: {
        '@type': 'chatMemberStatusAdministrator',
        'can_be_edited': true,
        'rights': {'@type': 'chatAdministratorRights'},
      },
    );
    await tester.tap(find.text('Member tag'));
    await tester.pumpAndSettle();
    expect(find.byType(EditFieldView), findsOneWidget);
    expect(find.text('Chief'), findsOneWidget);
  });

  // --- Title persistence (pinned TDLib 1.8.71) ----------------------------
  // The admin custom title is a member tag: setChatMemberTag persists it
  // (can_manage_tags for others, self always). setChatMemberStatus carries
  // only the rights and must not include the ignored custom_title field.

  testWidgets(
    'saving a changed title calls setChatMemberTag with the new tag',
    (tester) async {
      memberTag = 'Old';
      await pumpEditor(
        tester,
        canEdit: false,
        canManageTags: true,
        status: {
          '@type': 'chatMemberStatusAdministrator',
          'can_be_edited': true,
          'rights': {'@type': 'chatAdministratorRights'},
        },
      );
      await tester.tap(find.text('Member tag'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'New');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(savedTags, hasLength(1));
      expect(savedTags.single['user_id'], 42);
      expect(savedTags.single['tag'], 'New');
      // No rights edit rights -> no setChatMemberStatus.
      expect(savedStatuses, isEmpty);
    },
  );

  testWidgets('a late member tag cannot overwrite a confirmed edit', (
    tester,
  ) async {
    memberTag = 'Previous';
    prefill = Completer<void>();
    await pumpEditor(tester, canEdit: false, canManageTags: true);
    await tester.tap(find.text('Member tag'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Draft');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    prefill!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Draft'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(savedTags.single['tag'], 'Draft');
  });

  testWidgets('rights save calls setChatMemberStatus without custom_title', (
    tester,
  ) async {
    await pumpEditor(
      tester,
      status: {
        '@type': 'chatMemberStatusAdministrator',
        'rights': {'@type': 'chatAdministratorRights', 'can_manage_chat': true},
      },
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(savedStatuses, hasLength(1));
    expect(savedStatuses.single.containsKey('custom_title'), isFalse);
    expect(savedStatuses.single['rights'], isA<Map<String, dynamic>>());
    // Title unchanged -> no tag mutation.
    expect(savedTags, isEmpty);
  });

  testWidgets(
    'canEdit without canManageTags cannot edit the title and saves no tag',
    (tester) async {
      meId = 33; // not self
      await pumpEditor(
        tester,
        status: {
          '@type': 'chatMemberStatusAdministrator',
          'can_be_edited': true,
          'rights': {'@type': 'chatAdministratorRights'},
        },
      );
      // can_promote_members gates the rights switches only: the nameplate
      // row is visible but read-only and never opens the title editor.
      final titleRow = tester.widget<SettingsRow>(
        find.byType(SettingsRow).first,
      );
      expect(titleRow.enabled, isFalse);
      expect(titleRow.showChevron, isFalse);
      expect(find.text('Member tag'), findsOneWidget);
      await tester.tap(find.text('Member tag'));
      await tester.pumpAndSettle();
      expect(find.byType(EditFieldView), findsNothing);

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(savedStatuses, hasLength(1));
      expect(savedTags, isEmpty);
    },
  );

  testWidgets(
    'an actor with canEdit but no canManageTags cannot retitle another admin',
    (tester) async {
      // An admin with can_promote_members (canEdit) but without
      // can_manage_tags opens another admin from the administrators list and
      // the nameplate stays locked (visible read-only, no tag mutation) —
      // can_promote_members gates the rights switches only, never the tag.
      meId = 33; // not the member being edited
      await pumpEditor(
        tester,
        status: {
          '@type': 'chatMemberStatusAdministrator',
          'can_be_edited': true,
          'rights': {'@type': 'chatAdministratorRights'},
        },
      );

      final titleRow = tester.widget<SettingsRow>(
        find.byType(SettingsRow).first,
      );
      expect(titleRow.enabled, isFalse);
      expect(titleRow.showChevron, isFalse);
      expect(find.text('Member tag'), findsOneWidget);
      await tester.tap(find.text('Member tag'));
      await tester.pumpAndSettle();
      expect(find.byType(EditFieldView), findsNothing);

      // Saving persists the rights only; no setChatMemberTag is ever sent for
      // the other user's nameplate.
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(savedStatuses, hasLength(1));
      expect(savedTags, isEmpty);
    },
  );

  testWidgets('saving rights and a changed title sends both mutations', (
    tester,
  ) async {
    memberTag = 'Old';
    await pumpEditor(
      tester,
      canManageTags: true,
      status: {
        '@type': 'chatMemberStatusAdministrator',
        'can_be_edited': true,
        'rights': {'@type': 'chatAdministratorRights'},
      },
    );
    await tester.tap(find.text('Member tag'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'New');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(savedStatuses, hasLength(1));
    expect(savedStatuses.single.containsKey('custom_title'), isFalse);
    expect(savedTags, hasLength(1));
    expect(savedTags.single['tag'], 'New');
  });

  // --- Capability matrix (canEdit rights x effective nameplate) -----------

  testWidgets('matrix (canEdit=F, nameplate=F): everything read-only', (
    tester,
  ) async {
    meId = 33;
    await pumpEditor(
      tester,
      canEdit: false,
      status: {
        '@type': 'chatMemberStatusAdministrator',
        'rights': {'@type': 'chatAdministratorRights', 'can_manage_chat': true},
      },
    );

    final titleText = find.text('Member tag');
    final firstSwitch = find.byType(SettingsSwitchRow).first;
    // At initial scroll offset 0 on the 800x600 test surface both the
    // nameplate row and the first switch are already mounted and visible,
    // so no scrolling (which could dispose the lazy nameplate row) is needed.
    expect(titleText, findsOneWidget);
    expect(firstSwitch, findsOneWidget);
    expect(find.text('Save'), findsNothing);

    final titleRow = tester.widget<SettingsRow>(
      find.widgetWithText(SettingsRow, 'Member tag'),
    );
    expect(titleRow.enabled, isFalse);
    expect(titleRow.showChevron, isFalse);

    final before = tester.widget<SettingsSwitchRow>(firstSwitch).value;
    await tester.tap(firstSwitch);
    await tester.pumpAndSettle();
    expect(tester.widget<SettingsSwitchRow>(firstSwitch).value, before);

    await tester.tap(titleText);
    await tester.pumpAndSettle();
    expect(find.byType(EditFieldView), findsNothing);
    expect(savedStatuses, isEmpty);
    expect(savedTags, isEmpty);
  });

  testWidgets('matrix (canEdit=T, nameplate=F): rights editable, tag locked', (
    tester,
  ) async {
    meId = 33;
    memberTag = 'Keep';
    await pumpEditor(
      tester,
      status: {
        '@type': 'chatMemberStatusAdministrator',
        'rights': {'@type': 'chatAdministratorRights', 'can_manage_chat': true},
      },
    );

    final titleText = find.text('Member tag');
    final firstSwitch = find.byType(SettingsSwitchRow).first;
    expect(titleText, findsOneWidget);
    expect(firstSwitch, findsOneWidget);
    expect(find.text('Save'), findsOneWidget);

    final titleRow = tester.widget<SettingsRow>(
      find.widgetWithText(SettingsRow, 'Member tag'),
    );
    expect(titleRow.enabled, isFalse);
    expect(titleRow.showChevron, isFalse);
    expect(find.text('Keep'), findsOneWidget);

    expect(tester.widget<SettingsSwitchRow>(firstSwitch).enabled, isTrue);
    final before = tester.widget<SettingsSwitchRow>(firstSwitch).value;
    await tester.tap(firstSwitch);
    await tester.pumpAndSettle();
    final toggled = tester.widget<SettingsSwitchRow>(firstSwitch).value;
    expect(toggled, isNot(before));

    await tester.tap(titleText);
    await tester.pumpAndSettle();
    expect(find.byType(EditFieldView), findsNothing);

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(savedStatuses, hasLength(1));
    expect(
      (savedStatuses.single['rights']
          as Map<String, dynamic>)['can_manage_chat'],
      toggled,
    );
    expect(savedTags, isEmpty);
  });

  testWidgets('matrix (canEdit=F, nameplate=T): tag editable, rights locked', (
    tester,
  ) async {
    meId = 33;
    memberTag = 'Old';
    await pumpEditor(
      tester,
      canEdit: false,
      canManageTags: true,
      status: {
        '@type': 'chatMemberStatusAdministrator',
        'rights': {'@type': 'chatAdministratorRights', 'can_manage_chat': true},
      },
    );

    final titleText = find.text('Member tag');
    final firstSwitch = find.byType(SettingsSwitchRow).first;
    expect(titleText, findsOneWidget);
    expect(firstSwitch, findsOneWidget);
    expect(find.text('Save'), findsOneWidget);

    final titleRow = tester.widget<SettingsRow>(
      find.widgetWithText(SettingsRow, 'Member tag'),
    );
    expect(titleRow.enabled, isTrue);
    expect(titleRow.showChevron, isTrue);

    expect(tester.widget<SettingsSwitchRow>(firstSwitch).enabled, isFalse);
    final before = tester.widget<SettingsSwitchRow>(firstSwitch).value;
    await tester.tap(firstSwitch);
    await tester.pumpAndSettle();
    expect(tester.widget<SettingsSwitchRow>(firstSwitch).value, before);

    await tester.tap(titleText);
    await tester.pumpAndSettle();
    expect(find.byType(EditFieldView), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'OnlyTag');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(savedStatuses, isEmpty);
    expect(savedTags, hasLength(1));
    expect(savedTags.single['tag'], 'OnlyTag');
  });

  testWidgets('matrix (canEdit=T, nameplate=T): both editable and saved', (
    tester,
  ) async {
    meId = 33;
    memberTag = 'Old';
    await pumpEditor(
      tester,
      canManageTags: true,
      status: {
        '@type': 'chatMemberStatusAdministrator',
        'rights': {'@type': 'chatAdministratorRights', 'can_manage_chat': true},
      },
    );

    final titleText = find.text('Member tag');
    final firstSwitch = find.byType(SettingsSwitchRow).first;
    expect(titleText, findsOneWidget);
    expect(firstSwitch, findsOneWidget);
    expect(find.text('Save'), findsOneWidget);

    final titleRow = tester.widget<SettingsRow>(
      find.widgetWithText(SettingsRow, 'Member tag'),
    );
    expect(titleRow.enabled, isTrue);
    expect(titleRow.showChevron, isTrue);

    expect(tester.widget<SettingsSwitchRow>(firstSwitch).enabled, isTrue);
    await tester.tap(firstSwitch);
    await tester.pumpAndSettle();
    final toggled = tester.widget<SettingsSwitchRow>(firstSwitch).value;

    await tester.tap(titleText);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Both');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(savedStatuses, hasLength(1));
    expect(
      (savedStatuses.single['rights']
          as Map<String, dynamic>)['can_manage_chat'],
      toggled,
    );
    expect(savedTags, hasLength(1));
    expect(savedTags.single['tag'], 'Both');
  });

  testWidgets('matrix self with canEdit=F: switches locked, own tag editable', (
    tester,
  ) async {
    meId = 42;
    await pumpEditor(
      tester,
      canEdit: false,
      status: {
        '@type': 'chatMemberStatusAdministrator',
        'can_be_edited': false,
        'rights': {'@type': 'chatAdministratorRights', 'can_manage_chat': true},
      },
    );

    final titleText = find.text('Member tag');
    final firstSwitch = find.byType(SettingsSwitchRow).first;
    expect(titleText, findsOneWidget);
    expect(firstSwitch, findsOneWidget);
    expect(find.text('Save'), findsOneWidget);

    expect(tester.widget<SettingsSwitchRow>(firstSwitch).enabled, isFalse);
    final before = tester.widget<SettingsSwitchRow>(firstSwitch).value;
    await tester.tap(firstSwitch);
    await tester.pumpAndSettle();
    expect(tester.widget<SettingsSwitchRow>(firstSwitch).value, before);

    final titleRow = tester.widget<SettingsRow>(
      find.widgetWithText(SettingsRow, 'Member tag'),
    );
    expect(titleRow.enabled, isTrue);
    expect(titleRow.showChevron, isTrue);
    await tester.tap(titleText);
    await tester.pumpAndSettle();
    expect(find.byType(EditFieldView), findsOneWidget);
    expect(savedStatuses, isEmpty);
    expect(savedTags, isEmpty);
  });
}
