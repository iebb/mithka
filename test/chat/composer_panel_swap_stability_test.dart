//
//  composer_panel_swap_stability_test.dart
//
//  Swapping between the keyboard and a docked composer panel (the + tools
//  sheet, the emoji/sticker picker, the voice recorder) must keep the input
//  row on the keyboard's top edge for the whole slide: the panel only claims
//  the area the keyboard has already given up, and a panel that closes to
//  bring the keyboard back holds its space until the IME arrives.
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
const _peerId = 555;
const _restInsetPhysical = 102.0; // 34pt home indicator at DPR 3
const _keyboardLogical = 300.0;

Map<String, dynamic> _message(int id) => {
  '@type': 'message',
  'id': id,
  'chat_id': _chatId,
  'date': 1700000000 + id * 100,
  'is_outgoing': false,
  'sender_id': {'@type': 'messageSenderUser', 'user_id': _peerId},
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
            'type': {'@type': 'chatTypePrivate', 'user_id': _peerId},
            'title': 'Alice',
          },
          'getUser' => {
            '@type': 'user',
            'id': _peerId,
            'first_name': 'Alice',
            'type': {'@type': 'userTypeRegular'},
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

  Future<void> pumpChat(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    tester.view.viewInsets = FakeViewPadding.zero;
    tester.view.padding = const FakeViewPadding(bottom: _restInsetPhysical);
    tester.view.viewPadding = const FakeViewPadding(bottom: _restInsetPhysical);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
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
          home: const ChatView(chatId: _chatId, title: 'Alice'),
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

  /// Applies an IME inset the way Android reports it: the inset counts the
  /// area from the screen's bottom edge, and the layout's bottom padding is
  /// whatever the inset does not cover (the home indicator drops to zero as
  /// soon as the keyboard is up). With [latePadding] the platform instead
  /// keeps reporting zero padding until the keyboard is fully gone — the
  /// composer must line up on that path too.
  void applyInset(
    WidgetTester tester,
    double logicalInset, {
    bool latePadding = false,
  }) {
    tester.view.viewInsets = FakeViewPadding(bottom: logicalInset * 3);
    final padding = latePadding
        ? (logicalInset > 0 ? 0.0 : _restInsetPhysical)
        : (_restInsetPhysical - logicalInset * 3).clamp(
            0.0,
            _restInsetPhysical,
          );
    tester.view.padding = FakeViewPadding(bottom: padding);
    tester.binding.handleMetricsChanged();
  }

  Future<void> raiseKeyboard(
    WidgetTester tester, {
    double height = _keyboardLogical,
    bool latePadding = false,
  }) async {
    for (var i = 1; i <= 10; i++) {
      applyInset(tester, height * i / 10, latePadding: latePadding);
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pump(const Duration(milliseconds: 120));
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
  }

  Future<void> lowerKeyboard(
    WidgetTester tester, {
    double height = _keyboardLogical,
    bool latePadding = false,
  }) async {
    for (var i = 9; i >= 0; i--) {
      applyInset(tester, height * i / 10, latePadding: latePadding);
      await tester.pump(const Duration(milliseconds: 20));
    }
    await settle(tester);
  }

  Future<void> teardownChat(WidgetTester tester) async {
    while (tester.takeException() != null) {}
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
  }

  testWidgets('keyboard to panel keeps the input row on the keyboard edge', (
    tester,
  ) async {
    await pumpChat(tester);
    await raiseKeyboard(tester);
    final keyboardTop = fieldTop(tester);
    expect(keyboardTop, lessThan(500));

    await tester.tap(find.byKey(const ValueKey('composerMediaAction')));
    await tester.pump();
    // The keyboard slides away over ten frames while the panel takes over.
    final tops = <double>[];
    for (var i = 9; i >= 0; i--) {
      applyInset(tester, _keyboardLogical * i / 10);
      await tester.pump(const Duration(milliseconds: 20));
      tops.add(fieldTop(tester));
    }
    await settle(tester);
    for (final top in tops) {
      expect(
        top,
        moreOrLessEquals(keyboardTop, epsilon: 0.6),
        reason: 'the composer moved during the keyboard-to-panel slide: $tops',
      );
    }
    expect(fieldTop(tester), moreOrLessEquals(keyboardTop, epsilon: 0.6));
    await teardownChat(tester);
  });

  testWidgets('panel to keyboard keeps the input row on the keyboard edge', (
    tester,
  ) async {
    await pumpChat(tester);
    await raiseKeyboard(tester);
    final keyboardTop = fieldTop(tester);
    await tester.tap(find.byKey(const ValueKey('composerMediaAction')));
    await tester.pump();
    for (var i = 9; i >= 0; i--) {
      applyInset(tester, _keyboardLogical * i / 10);
      await tester.pump(const Duration(milliseconds: 20));
    }
    await settle(tester);
    expect(fieldTop(tester), moreOrLessEquals(keyboardTop, epsilon: 0.6));

    // Tap the field: the panel closes and the keyboard slides back up.
    await tester.tap(find.byType(TextField).first);
    final tops = <double>[];
    for (var i = 1; i <= 10; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      applyInset(tester, _keyboardLogical * i / 10);
      await tester.pump(const Duration(milliseconds: 16));
      tops.add(fieldTop(tester));
    }
    await settle(tester);
    for (final top in tops) {
      expect(
        top,
        moreOrLessEquals(keyboardTop, epsilon: 0.6),
        reason: 'the composer moved during the panel-to-keyboard slide: $tops',
      );
    }
    expect(fieldTop(tester), moreOrLessEquals(keyboardTop, epsilon: 0.6));
    await teardownChat(tester);
  });

  testWidgets('a panel opened after the keyboard has come and gone eases open', (
    tester,
  ) async {
    await pumpChat(tester);
    await raiseKeyboard(tester);
    await lowerKeyboard(tester);
    final restTop = fieldTop(tester);
    expect(restTop, greaterThan(500));

    // No keyboard on screen now: the panel opens into its full height. A
    // keyboard slide that ended on the same height must not leave the dock
    // in "follow" mode, which turned this opening into a snap.
    await tester.tap(find.byKey(const ValueKey('composerMediaAction')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    final early = fieldTop(tester);
    await settle(tester);
    final openTop = fieldTop(tester);
    expect(openTop, lessThan(restTop - 100));
    expect(
      early,
      greaterThan(openTop + 5),
      reason:
          'the panel snapped open instead of easing: early=$early open=$openTop',
    );
    await teardownChat(tester);
  });

  testWidgets('a panel replacing a panel keeps the input row still', (
    tester,
  ) async {
    await pumpChat(tester);
    await raiseKeyboard(tester);
    await tester.tap(find.byKey(const ValueKey('composerMediaAction')));
    await tester.pump();
    for (var i = 9; i >= 0; i--) {
      applyInset(tester, _keyboardLogical * i / 10);
      await tester.pump(const Duration(milliseconds: 20));
    }
    await settle(tester);
    final openTop = fieldTop(tester);
    expect(openTop, lessThan(500));

    Future<void> expectStill(Key key, String label) async {
      await tester.tap(find.byKey(key));
      await tester.pump();
      final tops = <double>[fieldTop(tester)];
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 30));
        tops.add(fieldTop(tester));
      }
      await settle(tester);
      tops.add(fieldTop(tester));
      for (final top in tops) {
        expect(
          top,
          moreOrLessEquals(openTop, epsilon: 0.6),
          reason: '$label moved the composer: $tops',
        );
      }
    }

    await expectStill(
      const ValueKey('composerFunctionAction'),
      'emoji -> tools',
    );
    await expectStill(const ValueKey('composerVoiceAction'), 'tools -> voice');
    await expectStill(const ValueKey('composerMediaAction'), 'voice -> emoji');
    await expectStill(const ValueKey('composerVoiceAction'), 'emoji -> voice');
    await expectStill(
      const ValueKey('composerFunctionAction'),
      'voice -> tools',
    );
    await expectStill(const ValueKey('composerMediaAction'), 'tools -> emoji');
    expect(find.byKey(const ValueKey('composerMediaPanel')), findsOneWidget);
    expect(find.byKey(const ValueKey('composerFunctionPanel')), findsNothing);
    expect(
      find.byKey(const ValueKey('composerMobileVoicePanel')),
      findsNothing,
    );
    await teardownChat(tester);
  });

  testWidgets('a panel replaced by a keyboard that never shows still settles', (
    tester,
  ) async {
    await pumpChat(tester);
    await raiseKeyboard(tester);
    final restTop = fieldTop(tester) + 0; // value below replaced after dismiss
    expect(restTop, lessThan(500));
    await tester.tap(find.byKey(const ValueKey('composerMediaAction')));
    await tester.pump();
    // Keyboard fully gone, panel open.
    applyInset(tester, 0);
    await settle(tester);
    final openTop = fieldTop(tester);
    expect(openTop, moreOrLessEquals(restTop, epsilon: 0.6));

    // Tap the field but no IME ever arrives: the held space times out and
    // collapses, and the composer rests back at the bottom.
    await tester.tap(find.byType(TextField).first);
    await tester.pump(const Duration(milliseconds: 500));
    await settle(tester);
    // With the keyboard absent and nothing focused the row sits above the
    // home indicator: well below the docked position.
    final resting = tester.getRect(find.byType(TextField).first).top;
    expect(resting, greaterThan(openTop + 150));
    // And no space is stuck above it: the composer bar ends at the bottom.
    expect(resting, lessThan(844 - 34 - 24));
    await teardownChat(tester);
  });

  testWidgets('a panel opened with no keyboard still animates both ways', (
    tester,
  ) async {
    await pumpChat(tester);
    final restTop = fieldTop(tester);
    await tester.tap(find.byKey(const ValueKey('composerMediaAction')));
    await tester.pump();
    await settle(tester);
    final openTop = fieldTop(tester);
    expect(openTop, lessThan(restTop - 150));
    await tester.tap(find.byKey(const ValueKey('composerMediaAction')));
    await tester.pump();
    await settle(tester);
    expect(fieldTop(tester), moreOrLessEquals(restTop, epsilon: 0.6));
    await teardownChat(tester);
  });

  testWidgets('platforms that report the home indicator late still line up', (
    tester,
  ) async {
    await pumpChat(tester);
    await raiseKeyboard(tester, latePadding: true);
    final keyboardTop = fieldTop(tester);
    await tester.tap(find.byKey(const ValueKey('composerMediaAction')));
    await tester.pump();
    final tops = <double>[];
    for (var i = 9; i >= 0; i--) {
      applyInset(tester, _keyboardLogical * i / 10, latePadding: true);
      await tester.pump(const Duration(milliseconds: 20));
      tops.add(fieldTop(tester));
    }
    await settle(tester);
    for (final top in tops) {
      expect(
        top,
        moreOrLessEquals(keyboardTop, epsilon: 0.6),
        reason: 'the composer moved while the panel opened: $tops',
      );
    }
    expect(fieldTop(tester), moreOrLessEquals(keyboardTop, epsilon: 0.6));
    // And back to the keyboard.
    await tester.tap(find.byType(TextField).first);
    final back = <double>[];
    for (var i = 1; i <= 10; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      applyInset(tester, _keyboardLogical * i / 10, latePadding: true);
      await tester.pump(const Duration(milliseconds: 16));
      back.add(fieldTop(tester));
    }
    await settle(tester);
    for (final top in back) {
      expect(
        top,
        moreOrLessEquals(keyboardTop, epsilon: 0.6),
        reason: 'the composer moved while the keyboard returned: $back',
      );
    }
    expect(fieldTop(tester), moreOrLessEquals(keyboardTop, epsilon: 0.6));
    await teardownChat(tester);
  });

  testWidgets('a keyboard shorter than the last one still matches the panel', (
    tester,
  ) async {
    await pumpChat(tester);
    // A tall keyboard shows once (a suggestion bar, another IME) ...
    await raiseKeyboard(tester, height: 340);
    await lowerKeyboard(tester, height: 340);
    // ... and later the keyboard is back at a shorter height.
    await raiseKeyboard(tester);
    final keyboardTop = fieldTop(tester);
    await tester.tap(find.byKey(const ValueKey('composerMediaAction')));
    await tester.pump();
    final tops = <double>[];
    for (var i = 9; i >= 0; i--) {
      applyInset(tester, 300 * i / 10);
      await tester.pump(const Duration(milliseconds: 20));
      tops.add(fieldTop(tester));
    }
    await settle(tester);
    for (final top in tops) {
      expect(
        top,
        moreOrLessEquals(keyboardTop, epsilon: 0.6),
        reason: 'a stale taller keyboard height shifted the panel: $tops',
      );
    }
    expect(fieldTop(tester), moreOrLessEquals(keyboardTop, epsilon: 0.6));
    await teardownChat(tester);
  });
}
