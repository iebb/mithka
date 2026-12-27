import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/links_search/chat_message_search_bar.dart';
import 'package:mithka/chat/links_search/chat_message_search_controller.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';

const _chatId = 700;
const _senderId = 501;

Map<String, dynamic> _message(int id, String text) => {
  '@type': 'message',
  'id': id,
  'chat_id': _chatId,
  'date': 1700000000 + id,
  'is_outgoing': false,
  'sender_id': {'@type': 'messageSenderUser', 'user_id': _senderId},
  'content': {
    '@type': 'messageText',
    'text': {'@type': 'formattedText', 'text': text},
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late StreamController<Map<String, dynamic>> updates;
  late List<Map<String, dynamic>> history;

  setUpAll(() {
    updates = StreamController<Map<String, dynamic>>.broadcast();
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async {
          switch (request['@type']) {
            case 'searchChatMessages':
              return {
                '@type': 'messages',
                'total_count': history.length,
                'messages': history,
                'next_from_message_id': 0,
              };
            case 'getUser':
              final id = request['user_id'] as int? ?? _senderId;
              return {
                '@type': 'user',
                'id': id,
                'first_name': 'Sender $id',
                'type': {'@type': 'userTypeRegular'},
              };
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

  void usePhoneViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Widget harness(ChatMessageSearchController controller) => MaterialApp(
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
      body: Builder(
        builder: (context) => Center(
          child: TextButton(
            key: const ValueKey('openChatSearchResults'),
            onPressed: () {
              unawaited(
                showChatSearchResultsSheet(
                  context: context,
                  controller: controller,
                  peerTitle: 'Group',
                  onSelect: (_) {},
                ),
              );
            },
            child: const Text('Results'),
          ),
        ),
      ),
    ),
  );

  Future<ChatMessageSearchController> prepareController(
    WidgetTester tester, {
    required int count,
  }) async {
    history = List.generate(count, (index) {
      final id = 20000 - index;
      final text = index.isEven
          ? 'needle short hit $index'
          : 'needle longer hit $index with enough words to wrap the snippet onto a second line inside the results row';
      return _message(id, text);
    });

    final controller = ChatMessageSearchController(
      chatId: _chatId,
      autoActivateFirstResult: false,
    );
    addTearDown(controller.dispose);
    controller.open();
    await tester.pumpWidget(harness(controller));
    controller.updateQuery('needle');
    await tester.pump(const Duration(milliseconds: 320));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(controller.results, hasLength(count));
    return controller;
  }

  Future<void> openSheetAndSettle(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('openChatSearchResults')));
    await tester.pump();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  ListView sheetList(WidgetTester tester) => tester.widget<ListView>(
    find.byKey(const ValueKey('chatSearchResultsList')),
  );

  void expectInsideViewport(WidgetTester tester, int messageId) {
    final rowFinder = find.byKey(ValueKey('chatSearchResult-$messageId'));
    expect(rowFinder, findsOneWidget);
    final listRect = tester.getRect(
      find.byKey(const ValueKey('chatSearchResultsList')),
    );
    final rowRect = tester.getRect(rowFinder);
    expect(rowRect.top, greaterThanOrEqualTo(listRect.top - 2));
    expect(rowRect.bottom, lessThanOrEqualTo(listRect.bottom + 2));
    expect(rowRect.center.dy, inInclusiveRange(listRect.top, listRect.bottom));
  }

  testWidgets('results sheet opens on a very deep active result', (
    tester,
  ) async {
    usePhoneViewport(tester);
    final controller = await prepareController(tester, count: 240);
    controller.selectIndex(180);
    expect(controller.activeIndex, 180);
    final activeId = controller.activeMessageId!;

    await openSheetAndSettle(tester);

    expectInsideViewport(tester, activeId);
    final scroll = sheetList(tester).controller;
    expect(scroll, isNotNull);
    expect(scroll!.offset, greaterThan(0));
  });

  testWidgets('results sheet stays at top when nothing is selected', (
    tester,
  ) async {
    usePhoneViewport(tester);
    final controller = await prepareController(tester, count: 80);
    expect(controller.activeIndex, -1);

    await openSheetAndSettle(tester);

    expect(sheetList(tester).controller?.offset ?? -1, closeTo(0, 0.5));
    expectInsideViewport(tester, controller.results.first.id);
  });

  testWidgets(
    'controller updates after initial reveal do not yank user scroll',
    (tester) async {
      usePhoneViewport(tester);
      final controller = await prepareController(tester, count: 120);
      const activeIndex = 45;
      controller.selectIndex(activeIndex);

      await openSheetAndSettle(tester);

      final scroll = sheetList(tester).controller;
      expect(scroll, isNotNull);
      final initialOffset = scroll!.offset;
      expect(initialOffset, greaterThan(0));
      expectInsideViewport(tester, controller.results[activeIndex].id);

      scroll.jumpTo(0);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      controller.selectIndex(activeIndex);
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(scroll.offset, closeTo(0, 0.5));
    },
  );

  testWidgets('activeIndex 0 opens at the top of the sheet list', (
    tester,
  ) async {
    usePhoneViewport(tester);
    final controller = await prepareController(tester, count: 60);
    controller.selectIndex(0);

    await openSheetAndSettle(tester);

    expect(sheetList(tester).controller?.offset ?? -1, closeTo(0, 0.5));
    expectInsideViewport(tester, controller.results.first.id);
  });
}
