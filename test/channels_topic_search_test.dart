import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/channels/topic_search_view.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/l10n_fixtures.dart';

void main() {
  var fails = false;
  final asked = <int>[];

  Map<String, dynamic> message(int id) => {
    '@type': 'message',
    'id': id,
    'chat_id': -1001,
    'date': 1798150000,
    'sender_id': {'@type': 'messageSenderUser', 'user_id': 7},
    'content': {
      '@type': 'messageText',
      'text': {'@type': 'formattedText', 'text': 'Trail $id'},
    },
  };

  setUpAll(() {
    L10nFixtures.load().install();
    Future<Map<String, dynamic>> answer(Map<String, dynamic> request) async {
      switch (request['@type']) {
        case 'getForumTopics':
          return {
            '@type': 'forumTopics',
            'topics': [
              {
                'info': {'forum_topic_id': 5, 'name': 'Trail reports'},
              },
            ],
          };
        case 'searchChatMessages':
          if (fails) return {'@type': 'error', 'code': 500, 'message': 'X'};
          final from = request['from_message_id'] as int;
          asked.add(from);
          return {
            '@type': 'foundChatMessages',
            'messages': from == 0
                ? [for (var id = 40; id > 20; id--) message(id)]
                : [message(20)],
            'next_from_message_id': from == 0 ? 21 : 0,
          };
        case 'getUser':
          return {'@type': 'user', 'id': 7, 'first_name': 'Alex'};
      }
      return {'@type': 'ok'};
    }

    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        accountUserId: 1,
        query: answer,
        send: (_) async {},
        updates: const Stream.empty(),
        queryForSlot: (request, _) => answer(request),
      ),
    );
  });

  Future<void> open(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final theme = ThemeController(await SharedPreferences.getInstance());
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
        child: MaterialApp(
          theme: ThemeData(extensions: [AppColors.light]),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          home: TopicSearchView(
            chat: ChatSummary(
              id: -1001,
              title: 'Walking club',
              lastMessage: '',
              lastMessageId: 1,
              date: 1798150000,
              unreadCount: 0,
              order: 1,
              isMuted: false,
              kind: ChatKind.group,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('finds topics and messages, says who wrote, and loads more', (
    tester,
  ) async {
    fails = false;
    await open(tester);
    expect(find.text('No topics or messages found'), findsNothing);
    await tester.enterText(find.byType(EditableText), 'trail');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Trail reports'), findsOneWidget);
    expect(find.text('Trail 40'), findsOneWidget);
    expect(find.text('Alex'), findsWidgets);
    await tester.drag(find.byType(ListView), const Offset(0, -4000));
    await tester.pumpAndSettle();
    expect(asked, [0, 21]);
    await tester.drag(find.byType(ListView), const Offset(0, -4000));
    await tester.pumpAndSettle();
    expect(find.text('Trail 20'), findsOneWidget);
  });

  testWidgets('a failed search offers another try', (tester) async {
    fails = true;
    await open(tester);
    await tester.enterText(find.byType(EditableText), 'trail');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('No topics or messages found'), findsNothing);
    fails = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Trail 40'), findsOneWidget);
  });
}
