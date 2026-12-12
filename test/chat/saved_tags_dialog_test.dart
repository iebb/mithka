import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/messages/saved_tags_dialog.dart';
import 'package:mithka/l10n/app_localizations.dart';

import '../support/l10n_fixtures.dart';

void main() {
  testWidgets('rename, filter and open a saved message on a later tag page', (
    tester,
  ) async {
    L10nFixtures.load().install();
    const tag = <String, dynamic>{'@type': 'reactionTypeEmoji', 'emoji': '🍎'};
    var label = 'Shopping';
    final requests = <Map<String, dynamic>>[];
    Future<Map<String, dynamic>> query(Map<String, dynamic> request) async {
      requests.add(request);
      switch (request['@type']) {
        case 'getSavedMessagesTags':
          return {
            'tags': [
              <String, dynamic>{'tag': tag, 'label': label, 'count': 2},
            ],
          };
        case 'setSavedMessagesTagLabel':
          label = request['label'] as String;
          return {'@type': 'ok'};
        case 'searchSavedMessages':
          final first = request['from_message_id'] == 0;
          return {
            'messages': [
              <String, dynamic>{
                'id': first ? 43 : 42,
                'content': <String, dynamic>{
                  '@type': 'messageText',
                  'text': <String, dynamic>{'text': first ? 'Apples' : 'Pears'},
                },
              },
            ],
            'next_from_message_id': first ? 42 : 0,
          };
        default:
          throw StateError('Unexpected request');
      }
    }

    await tester.pumpWidget(
      const MaterialApp(
        locale: Locale('en'),
        localizationsDelegates: [AppLocalizations.delegate],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: SizedBox()),
      ),
    );
    final selected = showSavedTagsDialog(
      tester.element(find.byType(Scaffold)),
      query: query,
    );
    await tester.pumpAndSettle();
    expect(find.text('Shopping'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Edit'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'Groceries');
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(requests[1]['tag'], tag);
    await tester.tap(find.text('Groceries'));
    await tester.pumpAndSettle();
    expect(requests.last['tag'], tag);
    expect(find.text('Apples'), findsOneWidget);
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    expect(requests.last['from_message_id'], 42);
    await tester.tap(find.text('Pears'));
    await tester.pumpAndSettle();
    expect(await selected, 42);
  });
}
