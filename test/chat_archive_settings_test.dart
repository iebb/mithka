//
//  archive_settings_test.dart
//
//  The archive's own settings page — Telegram's `ArchiveSettingsActivity`: the
//  three switches that decide what the Archive keeps.
//
//  The page answers from its cache and refreshes in the background, so these
//  tests pin the three states it can be in: cached values that refresh, cached
//  values whose refresh fails, and no cache at all.
//

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/chats/archive_settings_view.dart';
import 'package:mithka/chats/archived_chats_view.dart';
import 'package:mithka/chats/chat_list_view_model.dart';
import 'package:mithka/chats/search_view.dart';
import 'package:mithka/components/ui_components.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/l10n_fixtures.dart';

/// The object the pinned TDLib actually returns: `archiveChatListSettings`.
Map<String, dynamic> _serverSettings({
  bool unmuted = true,
  bool folders = false,
  bool nonContacts = false,
}) => {
  '@type': 'archiveChatListSettings',
  'keep_unmuted_chats_archived': unmuted,
  'keep_chats_from_folders_archived': folders,
  'archive_and_mute_new_chats_from_unknown_users': nonContacts,
};

void main() {
  late StreamController<Map<String, dynamic>> updates;
  final writes = <Map<String, dynamic>>[];
  final methods = <String>[];
  var serverSettings = _serverSettings();
  var refuseWrites = false;
  var readFailures = 0;
  // Held open by the cache-first test so the first frame is observable
  // before the server's answer replaces it.
  Completer<void>? hold;

  setUpAll(() {
    L10nFixtures.load().install();
    updates = StreamController<Map<String, dynamic>>.broadcast();
    // The proxy is configured once; the handlers read the mutable state each
    // test resets.
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        accountUserId: 1,
        query: (request) async {
          final type = request['@type'] as String? ?? '';
          methods.add(type);
          switch (type) {
            case 'getMe':
              return {'@type': 'user', 'id': 1, 'first_name': 'Me'};
            case 'getArchiveChatListSettings':
              final gate = hold;
              if (gate != null) await gate.future;
              if (readFailures > 0) {
                readFailures--;
                throw StateError('archive settings unavailable');
              }
              return serverSettings;
            case 'setArchiveChatListSettings':
              if (refuseWrites) throw StateError('refused');
              writes.add(Map<String, dynamic>.from(request['settings'] as Map));
              return {'@type': 'ok'};
            default:
              return {'@type': 'ok'};
          }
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

  setUp(() {
    writes.clear();
    methods.clear();
    refuseWrites = false;
    readFailures = 0;
    hold = null;
    serverSettings = _serverSettings();
  });

  Future<void> pumpSettings(
    WidgetTester tester, {
    bool showFolderChats = true,
    Map<String, Object> cached = const {},
    bool settle = true,
  }) async {
    SharedPreferences.setMockInitialValues(cached);
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs, initialAccountUserId: 1);
    final accounts = AccountStore(prefs);
    addTearDown(theme.dispose);
    addTearDown(accounts.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AccountStore>.value(value: accounts),
          ChangeNotifierProvider<ThemeController>.value(value: theme),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: const [AppLocalizations.delegate],
          supportedLocales: AppLocalizations.supportedLocales,
          home: ArchiveSettingsView(showFolderChats: showFolderChats),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    if (settle) await tester.pumpAndSettle();
  }

  bool switchValue(WidgetTester tester, String key) =>
      tester.widget<SettingsSwitchRow>(find.byKey(ValueKey(key))).value;

  bool switchEnabled(WidgetTester tester, String key) =>
      tester.widget<SettingsSwitchRow>(find.byKey(ValueKey(key))).enabled;

  testWidgets('the page reads the archive chat list settings', (tester) async {
    await pumpSettings(tester);

    // The legacy object (`getGlobalPrivacySettings`) is gone from the pinned
    // TDLib: asking for it fails with "Unknown class", which is what a page
    // waiting on it reported forever.
    expect(methods, contains('getArchiveChatListSettings'));
    expect(methods, isNot(contains('getGlobalPrivacySettings')));

    expect(find.text('Unmuted chats'), findsOneWidget);
    expect(find.text('Chats from folders'), findsOneWidget);
    expect(find.text('New chats from unknown users'), findsOneWidget);
    expect(
      switchValue(tester, 'archive-settings-unmuted'),
      isTrue,
      reason: 'keep_unmuted_chats_archived came back true',
    );
    expect(switchValue(tester, 'archive-settings-folders'), isFalse);
    expect(switchValue(tester, 'archive-settings-non-contacts'), isFalse);
    expect(writes, isEmpty);
  });

  testWidgets('toggling one switch writes the whole settings object', (
    tester,
  ) async {
    await pumpSettings(tester);

    await tester.tap(
      find.byKey(const ValueKey('archive-settings-non-contacts')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(writes, hasLength(1));
    // The server object is echoed back field for field: a write must never
    // reset the switches this page did not touch.
    expect(writes.single['@type'], 'archiveChatListSettings');
    expect(
      writes.single['archive_and_mute_new_chats_from_unknown_users'],
      isTrue,
    );
    expect(writes.single['keep_unmuted_chats_archived'], isTrue);
    expect(writes.single['keep_chats_from_folders_archived'], isFalse);
    expect(
      switchValue(tester, 'archive-settings-non-contacts'),
      isTrue,
      reason: 'the switch answers the tap immediately',
    );
  });

  testWidgets('a rejected write puts the switch back', (tester) async {
    refuseWrites = true;
    await pumpSettings(tester);

    await tester.tap(find.byKey(const ValueKey('archive-settings-unmuted')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      switchValue(tester, 'archive-settings-unmuted'),
      isTrue,
      reason: 'the rejected toggle fell back to the server value',
    );
  });

  testWidgets('an account without folders hides the folder switch', (
    tester,
  ) async {
    await pumpSettings(tester, showFolderChats: false);

    expect(find.byKey(const ValueKey('archive-settings-unmuted')), findsOne);
    expect(
      find.byKey(const ValueKey('archive-settings-folders')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('archive-settings-non-contacts')),
      findsOne,
    );
  });

  testWidgets('the cache paints before the server answers', (tester) async {
    // A cached object from an earlier visit: the page draws these values on
    // its first frame, while the refresh is still in flight.
    hold = Completer<void>();
    serverSettings = _serverSettings();
    await pumpSettings(
      tester,
      cached: {
        'archive_chat_list_settings.0': jsonEncode(
          _serverSettings(unmuted: false, folders: true),
        ),
      },
      settle: false,
    );

    expect(
      switchValue(tester, 'archive-settings-unmuted'),
      isFalse,
      reason: 'the cached object said unmuted=false, folders=true',
    );
    expect(switchValue(tester, 'archive-settings-folders'), isTrue);
    expect(find.byKey(const ValueKey('archive-settings-retry')), findsNothing);

    // The server answers: the page adopts its state and drops the cache.
    hold!.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();

    expect(switchValue(tester, 'archive-settings-unmuted'), isTrue);
    expect(switchValue(tester, 'archive-settings-folders'), isFalse);
  });

  testWidgets('a failed refresh keeps the cache and says it is stale', (
    tester,
  ) async {
    readFailures = 1;
    await pumpSettings(
      tester,
      cached: {
        'archive_chat_list_settings.0': jsonEncode(
          _serverSettings(unmuted: false),
        ),
      },
    );

    expect(
      switchValue(tester, 'archive-settings-unmuted'),
      isFalse,
      reason: 'the switches still show the last known server state',
    );
    expect(
      switchEnabled(tester, 'archive-settings-unmuted'),
      isTrue,
      reason: 'a stale page still works — that is the point of the cache',
    );
    expect(find.textContaining('last known'), findsOneWidget);

    // The notice's retry reads again; this time the server answers.
    serverSettings = _serverSettings();
    await tester.tap(find.byKey(const ValueKey('archive-settings-retry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();

    expect(switchValue(tester, 'archive-settings-unmuted'), isTrue);
    expect(find.textContaining('last known'), findsNothing);
  });

  testWidgets('with no cache the switches wait instead of guessing', (
    tester,
  ) async {
    readFailures = 1;
    await pumpSettings(tester);

    // Nothing has ever answered for this account: the rows are drawn (so the
    // page still explains itself) but dimmed, and no value is claimed.
    expect(find.byKey(const ValueKey('archive-settings-unmuted')), findsOne);
    expect(switchEnabled(tester, 'archive-settings-unmuted'), isFalse);
    expect(
      find.byKey(const ValueKey('archive-settings-retry')),
      findsOneWidget,
    );
    expect(find.textContaining('last known'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('archive-settings-retry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();

    expect(switchEnabled(tester, 'archive-settings-unmuted'), isTrue);
    expect(switchValue(tester, 'archive-settings-unmuted'), isTrue);
    expect(find.byKey(const ValueKey('archive-settings-retry')), findsNothing);
  });

  testWidgets('the archive header keeps both the pill and its actions', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs, initialAccountUserId: 1);
    final accounts = AccountStore(prefs);
    final model = ChatListViewModel(accountSlot: 0);
    addTearDown(theme.dispose);
    addTearDown(accounts.dispose);
    addTearDown(model.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AccountStore>.value(value: accounts),
          ChangeNotifierProvider<ThemeController>.value(value: theme),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: const [AppLocalizations.delegate],
          supportedLocales: AppLocalizations.supportedLocales,
          home: ArchivedChatsView(model: model),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byKey(const ValueKey('archived-chats-search')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('archived-chats-inline-search')),
      findsOneWidget,
      reason: 'the archive carries the same search pill the main list does',
    );
    expect(
      find.byKey(const ValueKey('archived-chats-search-action')),
      findsOneWidget,
      reason: 'the action bar keeps its magnifier as well',
    );
    expect(
      find.byKey(const ValueKey('archived-chats-settings')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('archived-chats-search-hit')));
    await tester.pumpAndSettle();
    final search = tester.widget<SearchView>(find.byType(SearchView));
    expect(
      search.scope,
      ChatSearchScope.archive,
      reason: 'the archive opens its own scoped search',
    );
    expect(
      find.byKey(const ValueKey('search-archive-tag')),
      findsOneWidget,
      reason: 'the opened search names itself as the archive search',
    );

    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('archived-chats-settings')));
    await tester.pumpAndSettle();
    expect(find.byType(ArchiveSettingsView), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
  });
}
