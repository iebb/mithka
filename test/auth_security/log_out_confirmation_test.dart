import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/log_out_confirmation.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/theme/app_theme.dart';

void main() {
  Future<List<bool>> open(WidgetTester tester) async {
    final results = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: [AppColors.light]),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => results.add(
              await confirmLogOut(
                context,
                AccountSummary(slot: 0, userId: 1, name: 'Ada', phone: '+100'),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return results;
  }

  testWidgets('names the account and waits for an answer', (tester) async {
    final results = await open(tester);
    expect(find.textContaining('Ada (+100)'), findsOneWidget);
    expect(results, isEmpty);
  });

  testWidgets('cancel keeps the account signed in', (tester) async {
    final results = await open(tester);
    await tester.tap(
      find.text(AppStrings.t(AppStringKeys.countryPickerCancel)),
    );
    await tester.pumpAndSettle();
    expect(results, [false]);
  });

  testWidgets('only the explicit button confirms', (tester) async {
    final results = await open(tester);
    await tester.tap(find.text(AppStrings.t(AppStringKeys.settingsLogOut)));
    await tester.pumpAndSettle();
    expect(results, [true]);
  });

  test('no screen logs out without going through the confirmation', () {
    final callers = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'))
        .where((file) => !file.path.endsWith('auth/account_store.dart'))
        .where(
          (file) => RegExp(
            r'\.logOut(Active|Account)\(',
          ).hasMatch(file.readAsStringSync()),
        );
    expect(callers, isNotEmpty);
    for (final file in callers) {
      expect(
        file.readAsStringSync(),
        contains('confirmLogOut('),
        reason: '${file.path} logs out without asking first',
      );
    }
  });
}
