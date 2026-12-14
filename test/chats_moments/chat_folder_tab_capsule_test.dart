// The folder tab strip marks the selected folder with a capsule behind its
// icon and label (the reference client's tab selector), not an underline bar.
// The pill is 28dp tall with a 14dp corner radius and the accent at ~12% alpha,
// and its fill follows the same highlight a folder swipe animates.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chats/chat_list_view.dart';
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
      'chat': {..._chat(200 + i), 'title': 'Folder chat $i'},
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
    // ~12% fill, with a stadium (14dp) corner radius.
    final all = find.byKey(const ValueKey('chat-folder-tab-capsule-all'));
    expect(all, findsOneWidget);
    expect(tester.getSize(all).height, 28);
    final deco = _capsuleDecoration(tester, 'all');
    expect(deco.borderRadius, BorderRadius.circular(14));
    expect(deco.color!.a, closeTo(0.12, 0.02));

    // An unselected folder's capsule is transparent.
    final other = _capsuleDecoration(tester, '1');
    expect(other.color!.a, closeTo(0, 0.001));

    // The capsule wraps the folder's icon and label (a pill behind the
    // content), rather than sitting below it as an underline bar.
    expect(find.descendant(of: all, matching: find.byType(Text)), findsWidgets);

    await _dispose(tester);
  });

  testWidgets('tapping a folder moves the capsule highlight', (tester) async {
    await _pumpChatList(tester, updates);

    expect(_capsuleDecoration(tester, 'all').color!.a, closeTo(0.12, 0.02));
    await tester.tap(find.text('Folder 2'));
    await tester.pumpAndSettle();

    expect(_capsuleDecoration(tester, '2').color!.a, closeTo(0.12, 0.02));
    expect(_capsuleDecoration(tester, 'all').color!.a, closeTo(0, 0.001));

    await _dispose(tester);
  });
}
