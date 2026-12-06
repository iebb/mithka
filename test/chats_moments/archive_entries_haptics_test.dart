//
//  archive_entries_haptics_test.dart
//
//  The archive's pull-down reveal keeps the reference client's tick, but the
//  search and settings entries behind it are plain navigation surfaces and
//  must stay silent.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chats/archived_chats_view.dart';
import 'package:mithka/chats/chat_list_view_model.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _archivedChat(int id) => {
  'id': id,
  'title': 'Archived $id',
  'type': {'@type': 'chatTypePrivate', 'user_id': 2000 + id},
  'last_message': {
    '@type': 'message',
    'id': id * 10,
    'chat_id': id,
    'date': 1700000000,
    'is_outgoing': false,
    'content': {
      '@type': 'messageText',
      'text': {'@type': 'formattedText', 'text': 'hi', 'entities': <Object>[]},
    },
  },
  'positions': [
    {
      '@type': 'chatPosition',
      'list': {'@type': 'chatListArchive'},
      'order': 100,
      'is_pinned': false,
    },
  ],
};

void main() {
  final updates = StreamController<Map<String, dynamic>>.broadcast();
  final haptics = <MethodCall>[];
  const appHaptics = MethodChannel('mithka/haptics');
  final appTicks = <MethodCall>[];

  TestWidgetsFlutterBinding.ensureInitialized();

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
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          haptics.add(call);
          return null;
        });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(appHaptics, (call) async {
          appTicks.add(call);
          return true;
        });
  });

  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(appHaptics, null);
    await TdClient.shared.closeProxy();
    await updates.close();
  });

  testWidgets('archive search and settings entries fire no haptic', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({
      'communitiesEnabled': false,
      'showChatListSearch': true,
      'archivedChatsDisplayMode': 'pullDown',
    });
    final theme = ThemeController(await SharedPreferences.getInstance());
    addTearDown(theme.dispose);
    final model = ChatListViewModel(selectFirstFilterOnLoad: true);
    addTearDown(model.dispose);
    model.applyUpdateForTesting({
      '@type': 'updateNewChat',
      'chat': _archivedChat(7001),
    });
    await tester.pump();

    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: const [AppLocalizations.delegate],
          supportedLocales: AppLocalizations.supportedLocales,
          theme: ThemeData(extensions: [AppColors.light]),
          home: Scaffold(
            body: ArchivedChatsView(model: model, onBack: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('archived-chats-search')), findsOneWidget);

    int ticks() =>
        appTicks.where((c) => c.method == 'vibrate').length +
        haptics.where((c) => c.method == 'HapticFeedback.vibrate').length;

    haptics.clear();
    appTicks.clear();

    await tester.tap(
      find.byKey(const ValueKey('archived-chats-search-action')),
    );
    await tester.pumpAndSettle();
    expect(ticks(), 0, reason: 'opening archive search must not vibrate');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('archived-chats-settings')));
    await tester.pumpAndSettle();
    expect(ticks(), 0, reason: 'opening archive settings must not vibrate');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
  });
}
