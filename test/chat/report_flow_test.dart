import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/report_flow.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/theme/app_theme.dart';

void main() {
  late List<(String, String)> asked;
  late BuildContext page;

  Future<void> show(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(extensions: [AppColors.light]),
      home: Builder(
        builder: (context) {
          page = context;
          return const Scaffold();
        },
      ),
    ),
  );

  Future<Map<String, dynamic>> telegram(String option, String text) async {
    asked.add((option, text));
    return switch (option) {
      '' => {
        '@type': 'reportChatResultOptionRequired',
        'title': 'Why?',
        'options': [
          {'@type': 'reportOption', 'id': 'spam', 'text': 'Spam'},
          {'@type': 'reportOption', 'id': 'other', 'text': 'Something else'},
        ],
      },
      'other' when text.isEmpty => {
        '@type': 'reportChatResultTextRequired',
        'option_id': 'other',
        'is_optional': false,
      },
      _ => {'@type': 'reportChatResultOk'},
    };
  }

  setUp(() => asked = []);

  testWidgets('the reason is the one the user picked', (tester) async {
    await show(tester);
    final done = runReportFlow(page, telegram);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Something else'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Sells my address');
    await tester.tap(
      find.text(AppStrings.t(AppStringKeys.chatReportConfirm)).last,
    );
    await tester.pumpAndSettle();
    expect(await done, isTrue);
    expect(asked, [('', ''), ('other', ''), ('other', 'Sells my address')]);
  });

  testWidgets('closing the reasons sends no report', (tester) async {
    await show(tester);
    final done = runReportFlow(page, telegram);
    await tester.pumpAndSettle();
    Navigator.of(page).pop();
    await tester.pumpAndSettle();
    expect(await done, isFalse);
    expect(asked, [('', '')]);
  });
}
