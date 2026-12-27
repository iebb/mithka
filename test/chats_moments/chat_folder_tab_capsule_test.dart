// The folder tab strip marks the selected folder with a capsule behind its
// icon and label (the reference client's tab selector), not an underline bar.
// The pill is 28dp tall with a 14dp corner radius, the accent at ~20% alpha
// (50/255) and a 1dp accent stroke; fill and stroke follow the same highlight
// a folder swipe animates. The unread badge is coloured by selection (accent
// on the selected folder, grey elsewhere), not by mute state, and its fill
// lerps with that same highlight so it fades in step with the swipe.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chats/chat_list_view.dart';
import 'package:mithka/components/chat_folder_icons.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _chat(int id, {int order = 100}) => {
  '@type': 'chat',
  'id': id,
  'title': 'Chat $id',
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

Future<void> _pumpChatList(
  WidgetTester tester,
  StreamController<Map<String, dynamic>> updates, {
  double textScale = 1.0,
}) async {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);

  SharedPreferences.setMockInitialValues({
    'communitiesEnabled': false,
    'showChatListSearch': true,
  });
  final theme = ThemeController(await SharedPreferences.getInstance());
  addTearDown(theme.dispose);

  await tester.pumpWidget(
    ChangeNotifierProvider<ThemeController>.value(
      value: theme,
      child: MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: const [AppLocalizations.delegate],
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData(extensions: [AppColors.light]),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const Scaffold(body: ChatListView()),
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
      for (var i = 1; i <= 3; i++)
        {
          'id': i,
          'title': 'Folder $i',
          'pinned_chat_ids': <int>[],
          'included_chat_ids': [200 + i],
        },
    ],
  });
  for (var i = 1; i <= 10; i++) {
    updates.add({
      '@type': 'updateNewChat',
      'chat': _chat(1000 - i, order: 1000 - i),
    });
  }
  for (var i = 1; i <= 3; i++) {
    updates.add({
      '@type': 'updateNewChat',
      'chat': {
        ..._chat(200 + i),
        'title': 'Folder chat $i',
        // A muted unread chat: the badge must still take the accent when its
        // folder is selected (selection, not mute, drives the colour).
        'unread_count': 3,
        'notification_settings': {
          '@type': 'chatNotificationSettings',
          'use_default_mute_for': false,
          'mute_for': 2147483647,
        },
        'positions': [
          {
            '@type': 'chatPosition',
            'list': {'@type': 'chatListMain'},
            'order': 500 + i,
            'is_pinned': false,
          },
          {
            '@type': 'chatPosition',
            'list': {'@type': 'chatListFolder', 'chat_folder_id': i},
            'order': 500 + i,
            'is_pinned': false,
          },
        ],
      },
    });
  }
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 80));
  await tester.pumpAndSettle();
}

Future<void> _dispose(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 6));
}

BoxDecoration _capsuleDecoration(WidgetTester tester, String id) {
  final finder = find.byKey(ValueKey('chat-folder-tab-capsule-$id'));
  expect(finder, findsOneWidget, reason: 'folder $id has a capsule');
  return tester.widget<Container>(finder).decoration! as BoxDecoration;
}

BoxDecoration _capsuleForeground(WidgetTester tester, String id) {
  final finder = find.byKey(ValueKey('chat-folder-tab-capsule-$id'));
  expect(finder, findsOneWidget, reason: 'folder $id has a capsule');
  return tester.widget<Container>(finder).foregroundDecoration!
      as BoxDecoration;
}

void main() {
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

  testWidgets('the selected folder wears a capsule, not an underline', (
    tester,
  ) async {
    await _pumpChatList(tester, updates);

    // "All" is selected on open: its capsule is a 28dp pill at the accent's
    // ~20% fill (50/255), with a stadium (14dp) corner radius and a 1dp accent
    // stroke.
    final all = find.byKey(const ValueKey('chat-folder-tab-capsule-all'));
    expect(all, findsOneWidget);
    expect(tester.getSize(all).height, 28);
    final deco = _capsuleDecoration(tester, 'all');
    expect(deco.borderRadius, BorderRadius.circular(14));
    expect(deco.color!.a, closeTo(50 / 255, 0.02));
    final rim = _capsuleForeground(tester, 'all');
    expect(rim.borderRadius, BorderRadius.circular(14));
    expect(rim.border!.top.width, 1);
    expect(rim.border!.top.color.a, closeTo(1, 0.02));

    // An unselected folder's capsule is transparent with no visible stroke.
    final other = _capsuleDecoration(tester, '1');
    expect(other.color!.a, closeTo(0, 0.001));
    final otherRim = _capsuleForeground(tester, '1');
    expect(otherRim.border!.top.color.a, closeTo(0, 0.001));

    // The capsule wraps the folder's icon and label (a pill behind the
    // content), rather than sitting below it as an underline bar.
    expect(find.descendant(of: all, matching: find.byType(Text)), findsWidgets);

    await _dispose(tester);
  });

  testWidgets('tapping a folder moves the capsule highlight', (tester) async {
    await _pumpChatList(tester, updates);

    expect(_capsuleDecoration(tester, 'all').color!.a, closeTo(50 / 255, 0.02));
    await tester.tap(find.text('Folder 2'));
    await tester.pumpAndSettle();

    expect(_capsuleDecoration(tester, '2').color!.a, closeTo(50 / 255, 0.02));
    expect(_capsuleDecoration(tester, 'all').color!.a, closeTo(0, 0.001));
    expect(
      _capsuleForeground(tester, '2').border!.top.color.a,
      closeTo(1, 0.02),
    );

    await _dispose(tester);
  });

  Color badgeColor(WidgetTester tester, String id) {
    final badge = find.descendant(
      of: find.byKey(ValueKey('chat-folder-tab-capsule-$id')),
      matching: find.byType(FolderUnreadBadge),
    );
    expect(badge, findsOneWidget, reason: 'folder $id shows an unread badge');
    final container = find
        .descendant(of: badge, matching: find.byType(Container))
        .first;
    return (tester.widget<Container>(container).decoration! as BoxDecoration)
        .color!;
  }

  testWidgets('the unread badge is coloured by selection, not mute', (
    tester,
  ) async {
    await _pumpChatList(tester, updates);
    final grey = AppColors.light.textTertiary;

    // Every folder holds a MUTED unread chat. The old mute-based colour left
    // all of them grey forever; the badge must follow the selected folder.
    await tester.tap(find.text('Folder 1'));
    await tester.pumpAndSettle();
    expect(badgeColor(tester, '1'), AppTheme.brand);
    expect(badgeColor(tester, '2'), grey);

    await tester.tap(find.text('Folder 2'));
    await tester.pumpAndSettle();
    expect(badgeColor(tester, '2'), AppTheme.brand);
    expect(badgeColor(tester, '1'), grey);

    await _dispose(tester);
  });

  testWidgets('the unread badge fades with the swipe, not snaps at landing', (
    tester,
  ) async {
    await _pumpChatList(tester, updates);
    final grey = AppColors.light.textTertiary;

    // "All" is selected on open, so Folder 1's badge starts grey.
    expect(badgeColor(tester, '1'), grey);

    await tester.tap(find.text('Folder 1'));
    await tester.pump(); // start the settle slide
    await tester.pump(const Duration(milliseconds: 80)); // mid-flight

    // Mid-swipe the badge sits between grey and the accent: it lerps with the
    // capsule highlight while the list is still travelling. A boolean
    // `accent: selected` would keep it grey until the switch commits.
    final mid = badgeColor(tester, '1');
    expect(mid, isNot(grey));
    expect(mid, isNot(AppTheme.brand));

    await tester.pumpAndSettle();
    expect(badgeColor(tester, '1'), AppTheme.brand);

    await _dispose(tester);
  });

  testWidgets('FolderUnreadBadge lerps its fill with the highlight', (
    tester,
  ) async {
    Future<Color> pumpBadge(double? highlight, {bool accent = false}) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(extensions: [AppColors.light]),
          home: Scaffold(
            body: Center(
              child: FolderUnreadBadge(
                label: '3',
                accent: accent,
                highlight: highlight,
              ),
            ),
          ),
        ),
      );
      final container = find
          .descendant(
            of: find.byType(FolderUnreadBadge),
            matching: find.byType(Container),
          )
          .first;
      return (tester.widget<Container>(container).decoration! as BoxDecoration)
          .color!;
    }

    final grey = AppColors.light.textTertiary;
    expect(await pumpBadge(0), grey);
    expect(await pumpBadge(1), AppTheme.brand);
    expect(await pumpBadge(0.5), Color.lerp(grey, AppTheme.brand, 0.5));
    // The continuous highlight wins over the static accent bool.
    expect(await pumpBadge(0, accent: true), grey);
  });

  testWidgets('a folder tab keeps a 44pt hit target around its capsule', (
    tester,
  ) async {
    await _pumpChatList(tester, updates);
    final hit = find.byKey(const ValueKey('chat-folder-tab-hit-2'));
    expect(hit, findsOneWidget);
    final hitRect = tester.getRect(hit);
    expect(hitRect.height, greaterThanOrEqualTo(44));
    // A tap near the top edge of the hit surface still selects the folder.
    await tester.tapAt(Offset(hitRect.center.dx, hitRect.top + 1));
    await tester.pumpAndSettle();
    expect(_capsuleDecoration(tester, '2').color!.a, closeTo(50 / 255, 0.02));
    await _dispose(tester);
  });

  testWidgets(
    'the tab lane is one painted surface with its bottom divider and a compact 4pt search gap',
    (tester) async {
      await _pumpChatList(tester, updates);
      final lane = tester.getRect(
        find.byKey(const ValueKey('chat-folder-tabs-lane')),
      );
      final visual = tester.getRect(
        find.byKey(const ValueKey('chat-folder-tabs-visual')),
      );
      expect(lane.height, greaterThanOrEqualTo(44));
      expect(visual.height, closeTo(lane.height, 0.5));
      expect(visual.bottom, moreOrLessEquals(lane.bottom));
      expect(visual.top, moreOrLessEquals(lane.top));
      // One DecoratedBox paints the whole lane's header wash with the single
      // hairline divider at the lane bottom — no divider floating above a
      // background-coloured tail.
      final laneBox = tester.widget<SizedBox>(
        find.byKey(const ValueKey('chat-folder-tabs-lane')),
      );
      expect(laneBox.height, greaterThanOrEqualTo(44));
      final visualBox = tester.widget<DecoratedBox>(
        find.byKey(const ValueKey('chat-folder-tabs-visual')),
      );
      final visualDeco = visualBox.decoration as BoxDecoration;
      expect(visualDeco.color, AppColors.light.listHeaderTint);
      expect(visualDeco.border!.bottom.color, AppColors.light.divider);
      expect(visualDeco.border!.bottom.width, 0.5);
      final searchBox = tester.widget<Container>(
        find.byKey(const ValueKey('chat-list-inline-search')),
      );
      expect(searchBox.color, AppColors.light.listHeaderTint);
      final searchHit = tester.getRect(
        find.byKey(const ValueKey('chat-list-search-hit')),
      );
      // Compact uniform breathing room below the single lane divider.
      expect(searchHit.top - visual.bottom, closeTo(4, 0.5));
      expect(searchHit.top - visual.bottom, lessThan(6));
      await _dispose(tester);
    },
  );

  testWidgets('the capsule grows with accessibility text instead of clipping', (
    tester,
  ) async {
    await _pumpChatList(tester, updates, textScale: 2.0);
    final all = find.byKey(const ValueKey('chat-folder-tab-capsule-all'));
    expect(all, findsOneWidget);
    expect(tester.getSize(all).height, greaterThan(28));
    expect(tester.takeException(), isNull);
    await _dispose(tester);
  });
}
