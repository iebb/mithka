//
//  composer_icon_strip_gap_test.dart
//
//  The icon strip under the input field keeps a tight, intentional gap to
//  the field above it: the input row's own bottom inset plus the strip's
//  hair-thin top inset. The strip must never float far from the field it
//  belongs to.
//

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/chat_view_model.dart';
import 'package:mithka/chat/composer/chat_input_bar.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/tdlib/td_bindings.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues(const {});
    final prefs = await SharedPreferences.getInstance();
    final supportDir = await Directory.systemTemp.createTemp(
      'mithka_strip_gap',
    );
    addTearDown(() {
      if (supportDir.existsSync()) supportDir.deleteSync(recursive: true);
    });
    TdClient.shared.prepareForTesting(
      prefs: prefs,
      supportDir: supportDir.path,
      bindings: _FakeBindings(),
      queryOverride: (request, clientId) async => const {'@type': 'ok'},
    );
  });

  testWidgets('the icon strip hugs the input field above it', (tester) async {
    final vm = ChatViewModel(chatId: 1, title: 'Test', markReadOnOpen: false);
    addTearDown(vm.dispose);
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData(
          platform: TargetPlatform.android,
          extensions: [AppColors.light],
        ),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: ChatInputBar(
              vm: vm,
              quickRepliesEnabled: false,
              onStartCall: (_) {},
              onMessageSent: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // The strip's first icon cell and the editor's field surface.
    final editor = find.byType(TextField);
    expect(editor, findsOneWidget);
    final editorRect = tester.getRect(editor);
    final mediaIcon = find.byKey(const ValueKey('composerMediaAction'));
    expect(mediaIcon, findsOneWidget);
    final iconRect = tester.getRect(mediaIcon);

    // The toolbar sits below the field with only the designed inset —
    // never a wide moat. The field's own bottom padding (6) plus the
    // strip's top hair (2) is field's whole story.
    expect(iconRect.top, greaterThanOrEqualTo(editorRect.bottom));
    expect(
      iconRect.top - editorRect.bottom,
      lessThan(14),
      reason: 'the toolbar must hug the input field, not float below it',
    );

    // And the strip's last row must hug the screen's bottom edge: on a
    // phone without a home indicator inset, only the strip's own bottom
    // padding (8) may remain between the icon cells and the edge.
    final scaffoldRect = tester.getRect(find.byType(Scaffold));
    expect(
      scaffoldRect.bottom - iconRect.bottom,
      lessThan(12),
      reason: 'the toolbar must sit close to the bottom edge, not moat',
    );
    while (tester.takeException() != null) {}
  });
}

class _FakeBindings implements TdBindings {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
