import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/app/main_tab_view.dart';
import 'package:mithka/app/native_tab_bar.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/chats/chat_list_view.dart';
import 'package:mithka/chats/chat_list_view_model.dart';
import 'package:mithka/components/app_icons.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/native_tab_bar_mock.dart';

Map<String, dynamic> _chat(
  int id, {
  required String title,
  int order = 100,
}) => {
  '@type': 'chat',
  'id': id,
  'title': title,
  'type': {'@type': 'chatTypePrivate', 'user_id': 1000 + id},
  'last_message': {
    '@type': 'message',
    'id': id * 10,
    'chat_id': id,
    'date': order,
    'is_outgoing': false,
    'content': {
      '@type': 'messageText',
      'text': {'@type': 'formattedText', 'text': 'hi', 'entities': <Object>[]},
    },
  },
  'positions': [
    {
      '@type': 'chatPosition',
      'list': {'@type': 'chatListMain'},
      'order': order,
      'is_pinned': false,
    },
  ],
};

class _Harness {
  final controller = ChatListController();
  final selections = <int>[];
  int reads = 0;
}

/// The real chat list and the real bottom bar sharing one controller, as the
/// main shell wires them: the list owns the folders, the bar's Messages
/// long-press menu mirrors and switches them.
Future<_Harness> _pumpShell(
  WidgetTester tester,
  StreamController<Map<String, dynamic>> updates, {
  required int selection,
  Map<String, Object> prefs = const {},
}) async {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({
    'communitiesEnabled': false,
    'liquidGlassBottomBar': false,
    ...prefs,
  });
  final preferences = await SharedPreferences.getInstance();
  final theme = ThemeController(preferences);
  final accounts = AccountStore(preferences);
  final harness = _Harness();
  addTearDown(theme.dispose);
  addTearDown(accounts.dispose);
  addTearDown(harness.controller.dispose);

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<ThemeController>.value(value: theme),
        ChangeNotifierProvider<AccountStore>.value(value: accounts),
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
        theme: ThemeData(extensions: [AppColors.light]),
        home: Scaffold(
          body: Column(
            children: [
              Expanded(child: ChatListView(controller: harness.controller)),
              Builder(
                builder: (context) => ListenableBuilder(
                  listenable: harness.controller.folderChoices,
                  builder: (context, _) => mainBottomBarForTesting(
                    selection: selection,
                    onSelect: harness.selections.add,
                    onClearUnread: () => harness.reads++,
                    chatListController: harness.controller,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  updates.add({
    '@type': 'updateConnectionState',
    'state': {'@type': 'connectionStateReady'},
  });
  updates.add({
    '@type': 'updateChatFolders',
    'chat_folders': [
      {
        'id': 1,
        'title': 'Work',
        'pinned_chat_ids': [201],
        'included_chat_ids': [201],
      },
    ],
  });
  updates.add({
    '@type': 'updateNewChat',
    'chat': _chat(101, title: 'Home chat', order: 900),
  });
  updates.add({
    '@type': 'updateNewChat',
    'chat': {
      ..._chat(201, title: 'Work chat', order: 800),
      'positions': [
        for (final list in [
          {'@type': 'chatListMain'},
          {'@type': 'chatListFolder', 'chat_folder_id': 1},
        ])
          {
            '@type': 'chatPosition',
            'list': list,
            'order': 800,
            'is_pinned': false,
          },
      ],
    },
  });
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 80));
  await tester.pumpAndSettle();
  return harness;
}

Future<void> _dispose(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 6));
}

Finder _inMenu(Finder finder) => find.descendant(
  of: find.byKey(const ValueKey('tab-read-menu')),
  matching: finder,
);

void main() {
  final android = TargetPlatformVariant.only(TargetPlatform.android);
  final updates = StreamController<Map<String, dynamic>>.broadcast();
  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async => switch (request['@type']) {
          'getMe' => {'@type': 'user', 'id': 1, 'first_name': 'Test'},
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

  testWidgets(
    'Messages long-press lists the folders and closes with mark-all-read, '
    'switching the chat list to the picked one',
    (tester) async {
      final harness = await _pumpShell(tester, updates, selection: 0);
      expect(
        harness.controller.folderChoices.value,
        isA<ChatFolderChoices>()
            .having(
              (choices) => choices.filters.map((filter) => filter.folderId),
              'folder ids',
              [null, 1],
            )
            .having((choices) => choices.selectedFolderId, 'selected', null),
      );

      await tester.longPress(find.byKey(const ValueKey('bottom-tab-0')));
      await tester.pumpAndSettle();
      expect(
        _inMenu(find.byKey(const ValueKey('tab-mark-all-read'))),
        findsOneWidget,
      );
      expect(_inMenu(find.text('Folders')), findsOneWidget);
      final all = _inMenu(find.byKey(const ValueKey('tab-folder-all')));
      final work = _inMenu(find.byKey(const ValueKey('tab-folder-1')));
      expect(all, findsOneWidget);
      expect(work, findsOneWidget);
      expect(
        find.descendant(of: work, matching: find.text('Work')),
        findsOneWidget,
      );
      // Only the folder on screen carries the check mark.
      bool checked(Finder row) => find
          .descendant(of: row, matching: find.byType(AppIcon))
          .evaluate()
          .any((e) => (e.widget as AppIcon).icon == HeroAppIcons.check);
      expect(checked(all), isTrue);
      expect(checked(work), isFalse);
      // The reference client closes the folder menu with mark-all-read: the folders
      // pick a list, the action below them acts on it.
      final readRow = _inMenu(find.byKey(const ValueKey('tab-mark-all-read')));
      expect(
        tester.getTopLeft(readRow).dy,
        greaterThanOrEqualTo(
          tester
              .getBottomLeft(
                _inMenu(find.byKey(const ValueKey('tab-folder-section'))),
              )
              .dy,
        ),
        reason: 'mark-all-read sits below the folder list',
      );

      await tester.tap(work);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('tab-read-menu')), findsNothing);
      expect(harness.controller.folderChoices.value.selectedFolderId, 1);
      expect(find.text('Work chat'), findsOneWidget);
      expect(find.text('Home chat'), findsNothing);
      // Already on Messages: no reselect (that would also jump the list).
      expect(harness.selections, isEmpty);
      expect(harness.reads, 0);

      await tester.longPress(find.byKey(const ValueKey('bottom-tab-0')));
      await tester.pumpAndSettle();
      expect(
        checked(_inMenu(find.byKey(const ValueKey('tab-folder-1')))),
        isTrue,
      );
      expect(
        checked(_inMenu(find.byKey(const ValueKey('tab-folder-all')))),
        isFalse,
      );
      await tester.tap(_inMenu(find.byKey(const ValueKey('tab-folder-all'))));
      await tester.pumpAndSettle();
      expect(harness.controller.folderChoices.value.selectedFolderId, isNull);
      expect(find.text('Home chat'), findsOneWidget);

      // The existing action still works alongside the folders.
      await tester.longPress(find.byKey(const ValueKey('bottom-tab-0')));
      await tester.pumpAndSettle();
      await tester.tap(
        _inMenu(find.byKey(const ValueKey('tab-mark-all-read'))),
      );
      await tester.pumpAndSettle();
      expect(harness.reads, 1);
      expect(harness.controller.folderChoices.value.selectedFolderId, isNull);
      expect(tester.takeException(), isNull);
      await _dispose(tester);
    },
    variant: android,
  );

  testWidgets(
    'picking a folder from another tab opens Messages on that folder',
    (tester) async {
      final harness = await _pumpShell(tester, updates, selection: 2);
      await tester.longPress(find.byKey(const ValueKey('bottom-tab-0')));
      await tester.pumpAndSettle();
      await tester.tap(_inMenu(find.byKey(const ValueKey('tab-folder-1'))));
      await tester.pumpAndSettle();
      expect(harness.selections, [0]);
      expect(harness.controller.folderChoices.value.selectedFolderId, 1);
      expect(harness.reads, 0);
      await _dispose(tester);
    },
    variant: android,
  );

  testWidgets(
    'with folders not displayed the menu keeps only mark-all-read',
    (tester) async {
      await _pumpShell(
        tester,
        updates,
        selection: 0,
        prefs: {'chatFolderDisplayMode': 'hidden'},
      );
      await tester.longPress(find.byKey(const ValueKey('bottom-tab-0')));
      await tester.pumpAndSettle();
      expect(
        _inMenu(find.byKey(const ValueKey('tab-mark-all-read'))),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('tab-folder-section')), findsNothing);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await _dispose(tester);
    },
    variant: android,
  );

  testWidgets(
    'iOS native menu receives the folders and its pick switches the list',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        final native = NativeTabBarMock(tester.binding.defaultBinaryMessenger)
          ..install();
        addTearDown(native.dispose);
        await tester.runAsync(() async {
          await Future.wait([
            for (final icon in [
              HeroAppIcons.message,
              HeroAppIcons.solidMessage,
              HeroAppIcons.hashtag,
              HeroAppIcons.solidHashtag,
              HeroAppIcons.users,
              HeroAppIcons.solidUsers,
              HeroAppIcons.star,
              HeroAppIcons.solidStar,
              HeroAppIcons.circleCheck,
            ])
              NativeTabIconRasterizer.png(icon.data, 3, TextDirection.ltr),
          ]);
        });
        final harness = await _pumpShell(
          tester,
          updates,
          selection: 0,
          prefs: {'liquidGlassBottomBar': true},
        );
        // Icon artwork is rasterized in the real async zone; under full-suite
        // load that can take more than a few turns, so wait for the native
        // configuration itself rather than a fixed number of pumps.
        bool configured() =>
            (native.updates.isNotEmpty || native.created.isNotEmpty) &&
            ((native.latest['items'] as List?)?.firstOrNull
                    as Map?)?['folders'] !=
                null;
        for (var phase = 0; phase < 200 && !configured(); phase++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump();
        }
        expect(configured(), isTrue, reason: 'native bar was configured');
        final bar = tester.widget<NativeTabBar>(find.byType(NativeTabBar));
        expect(bar.foldersLabel, 'Folders');
        final messages = (native.latest['items'] as List).first as Map;
        expect(messages['folders'], [
          {'folderId': null, 'title': 'All', 'selected': true},
          {'folderId': 1, 'title': 'Work', 'selected': false},
        ]);
        expect(native.latest['foldersLabel'], 'Folders');
        final others = (native.latest['items'] as List).skip(1);
        expect(
          others.every((item) => (item as Map)['folders'] == null),
          isTrue,
        );

        final epoch = native.latest['actionEpoch'];
        // A folder the menu does not offer, or a stale epoch, is dropped.
        await native.send('selectFolder', {
          'id': 0,
          'folderId': 42,
          'actionEpoch': epoch,
        });
        await native.send('selectFolder', {
          'id': 0,
          'folderId': 1,
          'actionEpoch': (epoch as int) + 1,
        });
        await tester.pumpAndSettle();
        expect(harness.controller.folderChoices.value.selectedFolderId, isNull);

        await native.send('selectFolder', {
          'id': 0,
          'folderId': 1,
          'actionEpoch': epoch,
        });
        await tester.pumpAndSettle();
        expect(harness.controller.folderChoices.value.selectedFolderId, 1);
        expect(find.text('Work chat'), findsOneWidget);
        expect(find.text('Home chat'), findsNothing);
        expect(harness.selections, isEmpty);
        expect(harness.reads, 0);

        // Re-picking the open folder changes nothing and does not use up the
        // bar's callback: the next menu still switches.
        final next = native.latest['actionEpoch'];
        await native.send('selectFolder', {
          'id': 0,
          'folderId': 1,
          'actionEpoch': next,
        });
        await tester.pumpAndSettle();
        await native.send('selectFolder', {
          'id': 0,
          'folderId': null,
          'actionEpoch': next,
        });
        await tester.pumpAndSettle();
        expect(harness.controller.folderChoices.value.selectedFolderId, isNull);
        expect(find.text('Home chat'), findsOneWidget);
        await _dispose(tester);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );
}
