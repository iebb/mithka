// Folder tabs switch folders without a dark press overlay filling the tile.
// Selection is still shown by the capsule / rail highlight after the tap, and
// a long press still opens the folder menu. AppInteractiveSurface keeps its
// press feedback by default for other controls.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chats/chat_list_view.dart';
import 'package:mithka/chats/chat_list_view_model.dart';
import 'package:mithka/components/app_interactive_surface.dart';
import 'package:mithka/components/app_press_ripple.dart';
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
  StreamController<Map<String, dynamic>> updates,
) async {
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
  expect(finder, findsOneWidget);
  return tester.widget<Container>(finder).decoration! as BoxDecoration;
}

void _expectNoRipple(WidgetTester tester, Finder surface) {
  expect(
    find.descendant(of: surface, matching: find.byType(AppPressRipple)),
    findsNothing,
  );
  expect(
    find.descendant(
      of: surface,
      matching: find.byKey(AppPressRipple.rippleLayerKey),
    ),
    findsNothing,
  );
  for (final element
      in find
          .descendant(of: surface, matching: find.byType(AnimatedContainer))
          .evaluate()) {
    final decoration =
        (element.widget as AnimatedContainer).decoration as BoxDecoration?;
    expect(decoration?.color, isNot(AppColors.light.insetFill));
  }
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

  testWidgets('top folder tab press has no dark fill and still selects', (
    tester,
  ) async {
    await _pumpChatList(tester, updates);

    final hit = find.byKey(const ValueKey('chat-folder-tab-hit-2'));
    expect(hit, findsOneWidget);
    final surface = find
        .ancestor(of: hit, matching: find.byType(AppInteractiveSurface))
        .first;

    final gesture = await tester.startGesture(tester.getCenter(hit));
    for (final step in const [
      Duration(milliseconds: 50),
      Duration(milliseconds: 100),
      Duration(milliseconds: 150),
    ]) {
      await tester.pump(step);
      _expectNoRipple(tester, surface);
      expect(_capsuleDecoration(tester, '2').color!.a, closeTo(0, 0.001));
    }

    await gesture.up();
    await tester.pumpAndSettle();

    expect(_capsuleDecoration(tester, '2').color!.a, closeTo(50 / 255, 0.02));
    expect(_capsuleDecoration(tester, 'all').color!.a, closeTo(0, 0.001));

    await _dispose(tester);
  });

  testWidgets('top folder tab long press has no ripple and opens its menu', (
    tester,
  ) async {
    await _pumpChatList(tester, updates);

    final hit = find.byKey(const ValueKey('chat-folder-tab-hit-1'));
    final surface = find
        .ancestor(of: hit, matching: find.byType(AppInteractiveSurface))
        .first;
    final gesture = await tester.startGesture(tester.getCenter(hit));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    _expectNoRipple(tester, surface);
    expect(find.byKey(const ValueKey('app-anchored-menu')), findsOneWidget);

    await gesture.up();
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('app-anchored-menu')), findsNothing);

    await _dispose(tester);
  });

  testWidgets('side folder rail press has no dark fill and still selects', (
    tester,
  ) async {
    int? selectedId = 1;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData(extensions: [AppColors.light]),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 58,
              height: 400,
              child: StatefulBuilder(
                builder: (context, setState) => ChatFolderRail(
                  showUnreadBadges: true,
                  selectedFolderId: selectedId,
                  onSelect: (filter) => setState(() {
                    selectedId = filter.folderId;
                  }),
                  filters: const [
                    ChatFilterOption(title: 'All'),
                    ChatFilterOption(title: 'Business', folderId: 1),
                    ChatFilterOption(title: 'Unread', folderId: 2),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final row = find.byKey(const ValueKey('side-folder-2'));
    expect(row, findsOneWidget);
    final surface = find
        .ancestor(of: row, matching: find.byType(AppInteractiveSurface))
        .first;

    final gesture = await tester.startGesture(tester.getCenter(row));
    for (final step in const [
      Duration(milliseconds: 50),
      Duration(milliseconds: 100),
      Duration(milliseconds: 150),
    ]) {
      await tester.pump(step);
      _expectNoRipple(tester, surface);
      final deco = tester.widget<Container>(row).decoration! as BoxDecoration;
      expect(deco.color!.a, closeTo(0, 0.001));
    }

    await gesture.up();
    await tester.pumpAndSettle();

    expect(selectedId, 2);
    final selectedDeco =
        tester.widget<Container>(row).decoration! as BoxDecoration;
    expect(selectedDeco.color!.a, closeTo(0.10, 0.001));
  });

  testWidgets('AppInteractiveSurface keeps press ripple by default', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: [AppColors.light]),
        home: Scaffold(
          body: Center(
            child: AppInteractiveSurface(
              onTap: () => taps++,
              child: const SizedBox(width: 80, height: 40, child: Text('Go')),
            ),
          ),
        ),
      ),
    );

    final surface = find.byType(AppInteractiveSurface);
    expect(
      find.descendant(of: surface, matching: find.byType(AppPressRipple)),
      findsOneWidget,
    );

    final gesture = await tester.startGesture(tester.getCenter(surface));
    await tester.pump(const Duration(milliseconds: 50));
    expect(
      find.descendant(
        of: surface,
        matching: find.byKey(AppPressRipple.rippleLayerKey),
      ),
      findsOneWidget,
    );
    await gesture.up();
    await tester.pumpAndSettle();
    expect(taps, 1);
  });
}
