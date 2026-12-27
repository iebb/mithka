//
//  bot_chat_simple_voice_panel_test.dart
//
//  A bot chat's simple composer keeps the Mic slot for the bot menu, so the
//  voice recorder opens from the More (tools) panel instead. Opening it from
//  there must hand the dock over in one step: if the panel is closed before
//  the voice panel opens, the two dock slots animate separately and the input
//  row bobs while their summed height dips.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/chat/chat_view.dart';
import 'package:mithka/chat/composer/composer_panel_metrics.dart';
import 'package:mithka/l10n/app_locale_controller.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/ai_translation/translation_controller.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _chatId = 555;
const _botId = 555;
const _restInsetPhysical = 102.0; // 34pt home indicator at DPR 3
const _keyboardLogical = 300.0;

Map<String, dynamic> _message(int id) => {
  '@type': 'message',
  'id': id,
  'chat_id': _chatId,
  'date': 1700000000 + id * 100,
  'is_outgoing': false,
  'sender_id': {'@type': 'messageSenderUser', 'user_id': _botId},
  'content': {
    '@type': 'messageText',
    'text': {'@type': 'formattedText', 'text': 'message $id'},
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final updates = StreamController<Map<String, dynamic>>.broadcast();

  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async => switch (request['@type']) {
          'getMe' => {'@type': 'user', 'id': 1, 'first_name': 'Me'},
          'getChat' => {
            '@type': 'chat',
            'id': _chatId,
            'type': {'@type': 'chatTypePrivate', 'user_id': _botId},
            'title': 'Helper Bot',
          },
          'getUser' => {
            '@type': 'user',
            'id': _botId,
            'first_name': 'Helper Bot',
            'usernames': {
              '@type': 'usernames',
              'active_usernames': ['helper_bot'],
              'editable_username': 'helper_bot',
            },
            'type': {
              '@type': 'userTypeBot',
              'can_join_groups': true,
              'can_read_all_group_messages': false,
              'has_main_web_app': false,
            },
          },
          'getChatHistory' =>
            request['only_local'] == true
                ? <String, dynamic>{'@type': 'messages', 'messages': []}
                : {
                    '@type': 'messages',
                    'messages': [for (var id = 20; id >= 1; id--) _message(id)],
                  },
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

  setUp(ComposerPanelKeyboardMetrics.instance.resetForTesting);

  Future<void> pumpBotChat(
    WidgetTester tester, {
    bool simpleMode = true,
  }) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    tester.view.viewInsets = FakeViewPadding.zero;
    tester.view.padding = const FakeViewPadding(bottom: _restInsetPhysical);
    tester.view.viewPadding = const FakeViewPadding(bottom: _restInsetPhysical);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'simpleMode': simpleMode});
    final shared = await SharedPreferences.getInstance();
    final theme = ThemeController(shared);
    final accounts = AccountStore(shared);
    final auth = AuthManager();
    final translation = TranslationController(shared);
    addTearDown(theme.dispose);
    addTearDown(accounts.dispose);
    addTearDown(auth.dispose);
    addTearDown(translation.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ThemeController>.value(value: theme),
          ChangeNotifierProvider<AppLocaleController>.value(
            value: AppLocaleController(shared),
          ),
          ChangeNotifierProvider<AccountStore>.value(value: accounts),
          ChangeNotifierProvider<AuthManager>.value(value: auth),
          ChangeNotifierProvider<TranslationController>.value(
            value: translation,
          ),
        ],
        child: MaterialApp(
          theme: ThemeData(
            brightness: Brightness.light,
            extensions: [AppColors.light],
            platform: TargetPlatform.iOS,
          ),
          locale: const Locale('en'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: const ChatView(chatId: _chatId, title: 'Helper Bot'),
        ),
      ),
    );
    await tester.pump();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
  }

  double fieldTop(WidgetTester tester) =>
      tester.getRect(find.byType(TextField).first).top;

  void applyInset(WidgetTester tester, double logicalInset) {
    tester.view.viewInsets = FakeViewPadding(bottom: logicalInset * 3);
    // Android keeps reporting zero bottom padding until the IME is fully
    // gone, then restores the home-indicator inset in one step.
    final padding = logicalInset > 0 ? 0.0 : _restInsetPhysical;
    tester.view.padding = FakeViewPadding(bottom: padding);
    tester.binding.handleMetricsChanged();
  }

  Future<void> raiseKeyboard(WidgetTester tester) async {
    for (var i = 1; i <= 10; i++) {
      applyInset(tester, _keyboardLogical * i / 10);
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pump(const Duration(milliseconds: 120));
  }

  Future<void> lowerKeyboard(WidgetTester tester) async {
    for (var i = 9; i >= 0; i--) {
      applyInset(tester, _keyboardLogical * i / 10);
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
  }

  Future<void> teardownChat(WidgetTester tester) async {
    while (tester.takeException() != null) {}
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
  }

  testWidgets(
    'a bot chat opens voice from the tools panel without moving the input row',
    (tester) async {
      await pumpBotChat(tester);
      expect(
        find.byKey(const ValueKey('composerSimpleMoreButton')),
        findsOneWidget,
      );
      await raiseKeyboard(tester);
      final keyboardTop = fieldTop(tester);

      // Open the tools panel; the keyboard slides away while the panel takes
      // the dock over, as on a device.
      await tester.tap(find.byKey(const ValueKey('composerSimpleMoreButton')));
      await tester.pump();
      await lowerKeyboard(tester);
      await settle(tester);
      expect(
        find.byKey(const ValueKey('composerSimpleMorePanel')),
        findsOneWidget,
      );
      final panelTop = fieldTop(tester);
      expect(panelTop, moreOrLessEquals(keyboardTop, epsilon: 0.6));

      // The voice tile hands the dock to the voice recorder.
      final voiceTile = find.descendant(
        of: find.byKey(const ValueKey('composerSimpleMorePanel')),
        matching: find.text('Voice message'),
      );
      expect(voiceTile, findsOneWidget);
      await tester.tap(voiceTile);
      await tester.pump();
      final tops = <double>[fieldTop(tester)];
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 30));
        tops.add(fieldTop(tester));
      }
      await settle(tester);
      tops.add(fieldTop(tester));
      expect(
        find.byKey(const ValueKey('composerMobileVoicePanel')),
        findsOneWidget,
      );
      for (final top in tops) {
        expect(
          top,
          moreOrLessEquals(panelTop, epsilon: 0.6),
          reason:
              'the composer bobbed opening voice from the tools panel: $tops',
        );
      }
      expect(
        find.byKey(const ValueKey('composerSimpleMorePanel')),
        findsNothing,
      );
      await teardownChat(tester);
    },
  );

  testWidgets(
    'without a measured keyboard the tools panel and voice panel share a height',
    (tester) async {
      await pumpBotChat(tester);
      await tester.tap(find.byKey(const ValueKey('composerSimpleMoreButton')));
      await tester.pump();
      await settle(tester);
      expect(
        find.byKey(const ValueKey('composerSimpleMorePanel')),
        findsOneWidget,
      );
      final panelTop = fieldTop(tester);

      final voiceTile = find.descendant(
        of: find.byKey(const ValueKey('composerSimpleMorePanel')),
        matching: find.text('Voice message'),
      );
      await tester.tap(voiceTile);
      await tester.pump();
      final tops = <double>[fieldTop(tester)];
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 30));
        tops.add(fieldTop(tester));
      }
      await settle(tester);
      tops.add(fieldTop(tester));
      expect(
        find.byKey(const ValueKey('composerMobileVoicePanel')),
        findsOneWidget,
      );
      for (final top in tops) {
        expect(
          top,
          moreOrLessEquals(panelTop, epsilon: 0.6),
          reason:
              'the composer jumped opening voice from the tools panel: $tops',
        );
      }
      await teardownChat(tester);
    },
  );
}
