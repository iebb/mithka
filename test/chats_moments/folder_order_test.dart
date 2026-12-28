import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chats/chat_folder_tab_menu.dart';
import 'package:mithka/chats/chat_list_view_model.dart';
import 'package:mithka/chats/folder_muted_badge_store.dart';
import 'package:mithka/chats/local_folder_order_store.dart';
import 'package:mithka/components/app_icons.dart';
import 'package:mithka/components/chat_folder_icons.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/chat_folder_management_view.dart';
import 'package:mithka/settings/chat_folder_service.dart';
import 'package:mithka/settings/local_premium.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

// The folder order surfaces must stay usable with many folders, must only
// offer the main-list move when the account is entitled to it, and must show
// what Telegram actually stores: the main list's own position, the
// local-premium copy on this device, and each folder's icon.

ChatFolderRecord folderRecord(int id, String title, {String icon = 'Custom'}) =>
    ChatFolderRecord(
      id: id,
      title: title,
      raw: {
        '@type': 'chatFolder',
        'name': {
          '@type': 'chatFolderName',
          'text': {'@type': 'formattedText', 'text': title},
        },
        'icon': {'@type': 'chatFolderIcon', 'name': icon},
      },
      hasInviteLinks: false,
    );

ChatFolderService recordingService(List<Map<String, dynamic>> sent) =>
    ChatFolderService(
      query: (request) async {
        sent.add(request);
        return {'@type': 'ok'};
      },
    );

Widget appShell(Widget home) => MaterialApp(
  locale: const Locale('en'),
  localizationsDelegates: const [AppLocalizations.delegate],
  supportedLocales: AppLocalizations.supportedLocales,
  theme: ThemeData(extensions: [AppColors.light]),
  home: Scaffold(body: home),
);

Future<void> pumpSheet(
  WidgetTester tester,
  List<ChatFolderRecord> folders, {
  int mainListPosition = 0,
  bool canMoveMainList = true,
  ValueChanged<int>? onMainListPositionSaved,
  ChatFolderService? service,
}) => tester.pumpWidget(
  appShell(
    ChatFolderReorderSheet(
      folders: folders,
      mainListPosition: mainListPosition,
      service: service ?? recordingService(<Map<String, dynamic>>[]),
      canMoveMainList: canMoveMainList,
      onMainListPositionSaved: onMainListPositionSaved,
    ),
  ),
);

ChatFolderService settingsService() => ChatFolderService(
  query: (request) async {
    if (request['@type'] == 'getChatFolder') {
      final id = request['chat_folder_id'] as int;
      return {
        '@type': 'chatFolder',
        'id': id,
        'name': {
          '@type': 'chatFolderName',
          'text': {'@type': 'formattedText', 'text': 'Folder $id'},
        },
        'icon': {'@type': 'chatFolderIcon', 'name': id == 7 ? 'Cat' : 'Home'},
      };
    }
    if (request['@type'] == 'getRecommendedChatFolders') {
      return {'@type': 'chatFolders', 'chat_folders': <Object>[]};
    }
    return {'@type': 'ok'};
  },
);

Future<StreamController<Map<String, dynamic>>> pumpSettings(
  WidgetTester tester, {
  required ThemeController theme,
}) async {
  final updates = StreamController<Map<String, dynamic>>.broadcast();
  await tester.pumpWidget(
    ChangeNotifierProvider<ThemeController>.value(
      value: theme,
      child: MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: const [AppLocalizations.delegate],
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData(extensions: [AppColors.light]),
        home: ChatFolderManagementView(
          service: settingsService(),
          updates: updates.stream,
        ),
      ),
    ),
  );
  await tester.pump();
  updates.add({
    '@type': 'updateChatFolders',
    'chat_folders': [
      {'id': 7, 'title': 'Folder 7'},
      {'id': 8, 'title': 'Folder 8'},
    ],
    'main_chat_list_position': 0,
  });
  await tester.pumpAndSettle();
  return updates;
}

void main() {
  tearDown(() {
    LocalPremium.shared.setEnabled(false);
    LocalFolderOrderStore.shared.clearForTesting();
    FolderMutedBadgeStore.shared.clearForTesting();
  });

  test('a locked main list cannot be moved by a folder drop', () {
    final entries = [null, folderRecord(7, 'A'), folderRecord(8, 'B')];

    final locked = reorderFolderEntries(entries, 2, 0, moveMainList: false);
    expect(locked.folders.map((folder) => folder.id), [8, 7]);
    expect(locked.mainChatListPosition, 0);

    final free = reorderFolderEntries(entries, 2, 0);
    expect(free.folders.map((folder) => folder.id), [8, 7]);
    expect(free.mainChatListPosition, 1);
  });

  testWidgets('a long folder order sheet scrolls from the row body', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1170, 2100);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final folders = [
      for (var id = 1; id <= 24; id++) folderRecord(id, 'Folder $id'),
    ];
    await pumpSheet(tester, folders);

    expect(find.text('Folder 24'), findsNothing);
    // The row body must belong to the scroll view, not to a drag listener;
    // dragging it used to start a reorder instead of scrolling.
    expect(
      find.descendant(
        of: find.byType(ReorderableDragStartListener),
        matching: find.text('Folder 1'),
      ),
      findsNothing,
      reason: 'only the grip may start a reorder',
    );

    await tester.drag(
      find.byKey(const ValueKey('chat-folder-order-main')),
      const Offset(0, -1200),
    );
    await tester.pumpAndSettle();

    expect(find.text('Folder 24'), findsOneWidget);
  });

  testWidgets('without Premium the All row is locked and cannot start a drag', (
    tester,
  ) async {
    await pumpSheet(tester, [
      folderRecord(7, 'Business'),
    ], canMoveMainList: false);

    final mainRow = find.byKey(const ValueKey('chat-folder-order-main'));
    expect(
      find.descendant(
        of: mainRow,
        matching: find.byType(ReorderableDragStartListener),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: mainRow,
        matching: find.byWidgetPredicate(
          (widget) => widget is AppIcon && widget.icon == HeroAppIcons.lock,
        ),
      ),
      findsOneWidget,
    );
    // Real folders keep their grip.
    expect(find.byType(ReorderableDragStartListener), findsOneWidget);
  });

  testWidgets('a locked main list is saved at position 0 even when a folder '
      'is dropped above it', (tester) async {
    tester.view.physicalSize = const Size(1170, 1600);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final sent = <Map<String, dynamic>>[];
    await pumpSheet(
      tester,
      [folderRecord(7, 'Alpha'), folderRecord(8, 'Beta')],
      canMoveMainList: false,
      service: recordingService(sent),
    );

    final grip = find.byKey(const ValueKey('chat-folder-order-grip-8'));
    final gesture = await tester.startGesture(tester.getCenter(grip));
    await tester.pump();
    for (var step = 0; step < 12; step++) {
      await gesture.moveBy(const Offset(0, -10));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await gesture.up();
    await tester.pumpAndSettle();

    final reorder = sent.lastWhere(
      (request) => request['@type'] == 'reorderChatFolders',
    );
    expect(reorder['chat_folder_ids'], [8, 7]);
    expect(reorder['main_chat_list_position'], 0);
    expect(find.text('All chats'), findsOneWidget);
    expect(find.text('Beta'), findsOneWidget);
    expect(find.text('Alpha'), findsOneWidget);
  });

  testWidgets('an unlocked All row reports the position it was dropped at', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1170, 1600);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final positions = <int>[];
    await pumpSheet(tester, [
      folderRecord(7, 'Alpha'),
      folderRecord(8, 'Beta'),
    ], onMainListPositionSaved: positions.add);

    final grip = find.byKey(const ValueKey('chat-folder-order-grip-main'));
    final gesture = await tester.startGesture(tester.getCenter(grip));
    await tester.pump();
    for (var step = 0; step < 12; step++) {
      await gesture.moveBy(const Offset(0, 10));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await gesture.up();
    await tester.pumpAndSettle();

    expect(positions, isNotEmpty);
    expect(positions.last, greaterThan(0));
  });

  testWidgets('the order sheet draws each folder\'s own icon', (tester) async {
    await pumpSheet(tester, [
      folderRecord(7, 'Business', icon: 'Cat'),
      folderRecord(8, 'Home', icon: 'Home'),
    ]);

    final names = tester
        .widgetList<ChatFolderIcon>(find.byType(ChatFolderIcon))
        .map((icon) => icon.name)
        .toList();
    expect(names, ['All', 'Cat', 'Home']);
  });

  test('local premium keeps the moved All position on this device', () async {
    if (!LocalPremium.isAvailable) return;
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    LocalPremium.shared.initialize(prefs);
    LocalPremium.shared.setEnabled(true);
    LocalFolderOrderStore.shared.initialize(prefs);
    LocalFolderOrderStore.shared.clearForTesting();

    final model = ChatListViewModel();
    addTearDown(model.dispose);
    model.meId = 42;
    final update = {
      '@type': 'updateChatFolders',
      'chat_folders': [
        {'id': 7, 'title': 'A'},
        {'id': 8, 'title': 'B'},
      ],
      'main_chat_list_position': 0,
    };
    model.applyUpdateForTesting(update);
    expect(model.filters.map((filter) => filter.folderId), [null, 7, 8]);

    await LocalFolderOrderStore.shared.setPosition(42, 2);
    model.applyUpdateForTesting(update);
    expect(model.filters.map((filter) => filter.folderId), [7, 8, null]);

    // The store stops answering as soon as the switch is off, so the server
    // position is back.
    LocalPremium.shared.setEnabled(false);
    model.applyUpdateForTesting(update);
    expect(model.filters.map((filter) => filter.folderId), [null, 7, 8]);
  });

  testWidgets('settings rows draw each folder\'s own icon', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    addTearDown(theme.dispose);
    final updates = await pumpSettings(tester, theme: theme);
    addTearDown(updates.close);

    final names = tester
        .widgetList<ChatFolderIcon>(find.byType(ChatFolderIcon))
        .map((icon) => icon.name)
        .toList();
    expect(names, ['Cat', 'Home']);

    // Without Premium the main-list row is locked.
    final mainRow = find.byKey(const ValueKey('folder-main-list'));
    expect(
      find.descendant(
        of: mainRow,
        matching: find.byType(ReorderableDragStartListener),
      ),
      findsNothing,
    );
  });

  testWidgets('local premium unlocks the All row in settings', (tester) async {
    if (!LocalPremium.isAvailable) return;
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    LocalPremium.shared.initialize(prefs);
    LocalPremium.shared.setEnabled(true);
    final theme = ThemeController(prefs);
    addTearDown(theme.dispose);
    final updates = await pumpSettings(tester, theme: theme);
    addTearDown(updates.close);

    final mainRow = find.byKey(const ValueKey('folder-main-list'));
    expect(
      find.descendant(
        of: mainRow,
        matching: find.byType(ReorderableDragStartListener),
      ),
      findsOneWidget,
    );
  });

  // --- Hide muted unread badge (device display preference) ---

  Map<String, dynamic> badgeFoldersUpdate() => {
    '@type': 'updateChatFolders',
    'chat_folders': [
      {'id': 7, 'title': 'Work'},
    ],
    'main_chat_list_position': 0,
  };

  Map<String, dynamic> unreadChat(
    int id, {
    bool muted = true,
    int folderId = 7,
  }) => {
    '@type': 'chat',
    'id': id,
    'title': 'Chat $id',
    'type': {'@type': 'chatTypePrivate', 'user_id': id + 1000},
    'unread_count': 5,
    'is_marked_as_unread': false,
    'last_read_inbox_message_id': 0,
    'notification_settings': {
      '@type': 'chatNotificationSettings',
      'use_default_mute_for': false,
      'mute_for': muted ? 2147483647 : 0,
    },
    'last_message': {
      '@type': 'message',
      'id': 10,
      'date': 10,
      'content': {
        '@type': 'messageText',
        'text': {'@type': 'formattedText', 'text': 'hi'},
      },
    },
    'positions': [
      {
        '@type': 'chatPosition',
        'list': {'@type': 'chatListMain'},
        'order': 100,
        'is_pinned': false,
      },
      {
        '@type': 'chatPosition',
        'list': {'@type': 'chatListFolder', 'chat_folder_id': folderId},
        'order': 90,
        'is_pinned': false,
      },
    ],
  };

  ChatFilterOption folderFilter(ChatListViewModel model, int id) =>
      model.filters.firstWhere((filter) => filter.folderId == id);

  test('the folder badge counts muted unread chats by default', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    FolderMutedBadgeStore.shared.initialize(prefs);
    final model = ChatListViewModel();
    addTearDown(model.dispose);
    model.meId = 42;
    model.applyUpdateForTesting(badgeFoldersUpdate());
    await model.ingestRawChatForTesting(unreadChat(11));
    await Future<void>.delayed(const Duration(milliseconds: 120));

    expect(folderFilter(model, 7).unreadChatCount, 1);
    expect(folderFilter(model, 7).hasUnmutedUnread, isFalse);
  });

  test(
    'the global hide-muted switch drops muted chats from every folder',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      FolderMutedBadgeStore.shared.initialize(prefs);
      final model = ChatListViewModel();
      addTearDown(model.dispose);
      model.meId = 42;
      model.applyUpdateForTesting(badgeFoldersUpdate());
      await model.ingestRawChatForTesting(unreadChat(11));
      await model.ingestRawChatForTesting(unreadChat(12, muted: false));
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(folderFilter(model, 7).unreadChatCount, 2);

      await FolderMutedBadgeStore.shared.setHidesMutedUnread(true);
      expect(folderFilter(model, 7).unreadChatCount, 1);
      expect(folderFilter(model, 7).hasUnmutedUnread, isTrue);
      expect(
        prefs.getBool('mithka.folderBadge.hideMutedUnreadGlobal.v1'),
        isTrue,
      );

      await FolderMutedBadgeStore.shared.setHidesMutedUnread(false);
      expect(folderFilter(model, 7).unreadChatCount, 2);
      expect(
        prefs.getBool('mithka.folderBadge.hideMutedUnreadGlobal.v1'),
        isNull,
      );
    },
  );

  test('the global hide-muted switch applies to every folder badge', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    FolderMutedBadgeStore.shared.initialize(prefs);
    final model = ChatListViewModel();
    addTearDown(model.dispose);
    model.meId = 42;
    model.applyUpdateForTesting({
      '@type': 'updateChatFolders',
      'chat_folders': [
        {'id': 7, 'title': 'Work'},
        {'id': 8, 'title': 'Personal'},
      ],
      'main_chat_list_position': 0,
    });
    await model.ingestRawChatForTesting(unreadChat(11));
    await model.ingestRawChatForTesting(unreadChat(12, folderId: 8));
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(folderFilter(model, 7).unreadChatCount, 1);
    expect(folderFilter(model, 8).unreadChatCount, 1);

    // Switch on: muted chats drop out of EVERY folder's badge.
    await FolderMutedBadgeStore.shared.setHidesMutedUnread(true);
    expect(folderFilter(model, 7).unreadChatCount, 0);
    expect(folderFilter(model, 8).unreadChatCount, 0);
    expect(folderFilter(model, 7).hasUnmutedUnread, isFalse);
    expect(folderFilter(model, 8).hasUnmutedUnread, isFalse);

    // Switch off: they count again in every folder.
    await FolderMutedBadgeStore.shared.setHidesMutedUnread(false);
    expect(folderFilter(model, 7).unreadChatCount, 1);
    expect(folderFilter(model, 8).unreadChatCount, 1);
  });

  // --- Exclude-muted folder: a read mention must drop the muted chat ---

  ChatSummary mutedGroupChat(int id, {int unread = 0, int mentions = 0}) =>
      ChatSummary(
        id: id,
        title: 'Group $id',
        lastMessage: '@you',
        lastMessageId: 7 << 20,
        date: 1700000000,
        unreadCount: unread,
        order: 100,
        isMuted: true,
        kind: ChatKind.group,
        unreadMentionCount: mentions,
        useDefaultMuteFor: false,
        muteForOverride: 2147483647,
      );

  ChatListViewModel excludeMutedModel({bool includeChat = false}) =>
      ChatListViewModel(
        queryForTesting: (request) async {
          if (request['@type'] == 'getChatFolder') {
            return {
              '@type': 'chatFolder',
              'id': 7,
              'title': 'Alerts',
              'exclude_muted': true,
              if (includeChat) 'included_chat_ids': [11],
            };
          }
          return {'@type': 'ok'};
        },
      );

  void addChatToFolder(ChatListViewModel model, int id) =>
      model.applyUpdateForTesting({
        '@type': 'updateChatAddedToList',
        'chat_id': id,
        'chat_list': {'@type': 'chatListFolder', 'chat_folder_id': 7},
      });

  void readMention(ChatListViewModel model, int id) {
    model.applyUpdateForTesting({
      '@type': 'updateChatUnreadMentionCount',
      'chat_id': id,
      'unread_mention_count': 0,
    });
    model.applyUpdateForTesting({
      '@type': 'updateChatReadInbox',
      'chat_id': id,
      'last_read_inbox_message_id': 7 << 20,
      'unread_count': 0,
    });
  }

  test(
    'reading the mention drops a muted chat from an exclude_muted folder',
    () async {
      SharedPreferences.setMockInitialValues({});
      final model = excludeMutedModel();
      addTearDown(model.dispose);
      model.applyUpdateForTesting(badgeFoldersUpdate());
      model.seedChatForTesting(mutedGroupChat(11, unread: 1, mentions: 1));
      addChatToFolder(model, 11);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(model.chatsForFolder(7).map((c) => c.id), contains(11));
      expect(folderFilter(model, 7).unreadChatCount, 1);

      // The mention is read. TDLib's folder-removal update lags and is not
      // delivered here; the list must re-check the folder itself.
      readMention(model, 11);
      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(model.chatsForFolder(7).map((c) => c.id), isNot(contains(11)));
      expect(folderFilter(model, 7).unreadChatCount, 0);
    },
  );

  test(
    'an explicitly included muted chat stays after the mention is read',
    () async {
      SharedPreferences.setMockInitialValues({});
      final model = excludeMutedModel(includeChat: true);
      addTearDown(model.dispose);
      model.applyUpdateForTesting(badgeFoldersUpdate());
      model.seedChatForTesting(mutedGroupChat(11, unread: 1, mentions: 1));
      addChatToFolder(model, 11);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(model.chatsForFolder(7).map((c) => c.id), contains(11));

      readMention(model, 11);
      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(model.chatsForFolder(7).map((c) => c.id), contains(11));
    },
  );

  test(
    'an earlier rule read cannot remove a chat after a folder edit',
    () async {
      final first = Completer<Map<String, dynamic>>();
      var reads = 0;
      final model = ChatListViewModel(
        queryForTesting: (q) async {
          if (q['@type'] != 'getChatFolder') return {'@type': 'ok'};
          if (++reads == 1) return first.future;
          return {'@type': 'chatFolder', 'exclude_muted': false};
        },
      );
      addTearDown(model.dispose);
      model.applyUpdateForTesting(badgeFoldersUpdate());
      model.seedChatForTesting(mutedGroupChat(11, unread: 1, mentions: 1));
      addChatToFolder(model, 11);
      readMention(model, 11);
      expect(reads, 1);
      model.applyUpdateForTesting(badgeFoldersUpdate());
      first.complete({'@type': 'chatFolder', 'exclude_muted': true});
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(model.chatsForFolder(7).map((c) => c.id), contains(11));
      readMention(model, 11);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(reads, 2);
      expect(model.chatsForFolder(7).map((c) => c.id), contains(11));
    },
  );

  test(
    'desktop settings reload refreshes existing primary folder badges',
    () async {
      SharedPreferences.setMockInitialValues({});
      final primary = await SharedPreferences.getInstance();
      FolderMutedBadgeStore.shared.initialize(primary);
      final model = ChatListViewModel();
      addTearDown(model.dispose);
      model.meId = 42;
      model.applyUpdateForTesting(badgeFoldersUpdate());
      await model.ingestRawChatForTesting(unreadChat(11));
      await Future<void>.delayed(const Duration(milliseconds: 120));
      final settings = FolderMutedBadgeStore()..initialize(primary);
      addTearDown(settings.dispose);
      for (final hide in [true, false]) {
        await settings.setHidesMutedUnread(hide);
        expect(folderFilter(model, 7).unreadChatCount, hide ? 1 : 0);
        await primary.reload();
        FolderMutedBadgeStore.shared.initialize(primary);
        expect(folderFilter(model, 7).unreadChatCount, hide ? 0 : 1);
      }
    },
  );
}
