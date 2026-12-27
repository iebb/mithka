//
//  composer_panel_keyboard_height_test.dart
//
//  The composer's docked panels (the + tools sheet, the emoji/sticker picker
//  and the voice recorder) open as tall as the keyboard they replace, so
//  swapping between keyboard and panel never resizes the transcript, and
//  their contents lay themselves out against that height.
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
                    'messages': [for (var id = 12; id >= 1; id--) _message(id)],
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

  Future<void> pumpChat(
    WidgetTester tester, {
    Map<String, Object> prefs = const {},
    TargetPlatform platform = TargetPlatform.iOS,
  }) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    tester.view.viewInsets = FakeViewPadding.zero;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(prefs);
    final shared = await SharedPreferences.getInstance();
    ComposerPanelKeyboardMetrics.instance.initialize(shared);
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
            platform: platform,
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

  Future<void> showKeyboard(WidgetTester tester, double logicalHeight) async {
    tester.view.viewInsets = FakeViewPadding(
      bottom: logicalHeight * tester.view.devicePixelRatio,
    );
    tester.binding.handleMetricsChanged();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    tester.view.viewInsets = FakeViewPadding.zero;
    tester.binding.handleMetricsChanged();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
  }

  Future<void> openPanel(WidgetTester tester, String key) async {
    final button = find.byKey(ValueKey(key));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> closeAllPanels(WidgetTester tester) async {
    final function = find.byKey(const ValueKey('composerFunctionAction'));
    if (function.evaluate().isNotEmpty) {
      // The strip's trailing cell closes any open panel.
      await tester.tap(function);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }
  }

  testWidgets(
    'the first Android + panel after restart uses the last keyboard',
    (tester) async {
      await pumpChat(tester, platform: TargetPlatform.android);
      tester.view.viewInsets = const FakeViewPadding(bottom: 330 * 3);
      tester.binding.handleMetricsChanged();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 6));

      // Recreate both caches from what reached the preferences backend.
      final shared = await SharedPreferences.getInstance();
      await shared.reload();
      final saved = {for (final key in shared.getKeys()) key: shared.get(key)!};
      ComposerPanelKeyboardMetrics.instance.resetForTesting();
      await pumpChat(tester, prefs: saved, platform: TargetPlatform.android);
      await openPanel(tester, 'composerFunctionAction');
      final panel = find.byKey(const ValueKey('composerFunctionPanel'));
      expect(tester.getSize(panel).height, moreOrLessEquals(330, epsilon: 1));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 6));
    },
  );

  testWidgets('the saved keyboard height follows an account switch', (
    tester,
  ) async {
    // The account in slot 0 measures a keyboard.
    await pumpChat(tester, platform: TargetPlatform.android);
    await showKeyboard(tester, 330);
    expect(
      ComposerPanelKeyboardMetrics.instance.heightFor(Orientation.portrait),
      330,
    );

    // Switch the foreground account to another slot. The height record is
    // process-global — its preference key carries no account slot — so it
    // must survive the switch without a restart or a re-measure.
    TdClient.shared.debugSetActiveAccountForTesting(1, 1);
    addTearDown(() => TdClient.shared.debugSetActiveAccountForTesting(0, 1));

    // Open a chat under the new account and a panel: it still matches the
    // keyboard measured on the previous account.
    await pumpChat(tester, platform: TargetPlatform.android);
    await openPanel(tester, 'composerFunctionAction');
    final panel = find.byKey(const ValueKey('composerFunctionPanel'));
    expect(tester.getSize(panel).height, moreOrLessEquals(330, epsilon: 1));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('the first panel open defers its content build by a frame', (
    tester,
  ) async {
    await pumpChat(tester);
    await showKeyboard(tester, 300);

    // The tap frame starts the dock height animation (and the keyboard
    // slide); the panel grid itself mounts on the next frame so that busy
    // first frame only lays out the dock surface.
    await tester.tap(find.byKey(const ValueKey('composerFunctionAction')));
    await tester.pump();
    expect(find.byKey(const ValueKey('composerFunctionPanel')), findsNothing);
    await tester.pump();
    expect(find.byKey(const ValueKey('composerFunctionPanel')), findsOneWidget);
    while (tester.takeException() != null) {}
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets(
    'only settled keyboard heights survive, separately per orientation',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final metrics = ComposerPanelKeyboardMetrics.instance..initialize(prefs);
      const portrait = Orientation.portrait;
      const landscape = Orientation.landscape;
      const settle = Duration(milliseconds: 400);

      metrics.observe(0, portrait, bottomPadding: 34);
      metrics.observe(350, portrait);
      await tester.pump(settle);
      metrics.observe(0, portrait);
      // The next keyboard is shorter. A partial opening, a drag down and
      // a floating toolbar must not replace its settled measurement.
      metrics.observe(275, portrait);
      await tester.pump(settle);
      metrics.observe(180, portrait);
      await tester.pump(settle);
      metrics.observe(0, portrait);
      metrics.observe(150, portrait);
      await tester.pump(const Duration(milliseconds: 16));
      metrics.observe(0, portrait);
      metrics.observe(60, portrait);
      await tester.pump(settle);
      metrics.observe(190, landscape);
      await tester.pump(settle);

      await prefs.reload();
      metrics
        ..resetForTesting()
        ..initialize(prefs);
      expect(metrics.heightFor(portrait), 275);
      expect(metrics.heightFor(landscape), 190);
      expect(metrics.restingBottomInsetFor(portrait), isNull);
    },
  );

  testWidgets('every docked panel opens at the keyboard height', (
    tester,
  ) async {
    await pumpChat(tester);
    await showKeyboard(tester, 300);

    await openPanel(tester, 'composerFunctionAction');
    final function = tester.getRect(
      find.byKey(const ValueKey('composerFunctionPanel')),
    );
    expect(function.height, moreOrLessEquals(300, epsilon: 1));
    await closeAllPanels(tester);

    await openPanel(tester, 'composerMediaAction');
    final media = tester.getRect(
      find.byKey(const ValueKey('composerMediaPanel')),
    );
    expect(media.height, moreOrLessEquals(300, epsilon: 1));
    await closeAllPanels(tester);

    await openPanel(tester, 'composerVoiceAction');
    final voice = tester.getRect(
      find.byKey(const ValueKey('composerMobileVoicePanel')),
    );
    expect(voice.height, moreOrLessEquals(300, epsilon: 1));

    while (tester.takeException() != null) {}
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('a taller keyboard grows the panels with it', (tester) async {
    await pumpChat(tester);
    await showKeyboard(tester, 360);
    await openPanel(tester, 'composerMediaAction');
    final media = tester.getRect(
      find.byKey(const ValueKey('composerMediaPanel')),
    );
    expect(media.height, moreOrLessEquals(360, epsilon: 1));
    while (tester.takeException() != null) {}
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('before any keyboard the panels keep their designed heights', (
    tester,
  ) async {
    await pumpChat(tester);
    await openPanel(tester, 'composerMediaAction');
    final media = tester.getRect(
      find.byKey(const ValueKey('composerMediaPanel')),
    );
    expect(media.height, moreOrLessEquals(376, epsilon: 1));
    while (tester.takeException() != null) {}
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('the function panel spreads its tiles over the taller sheet', (
    tester,
  ) async {
    await pumpChat(tester);
    await showKeyboard(tester, 320);
    await openPanel(tester, 'composerFunctionAction');
    final panel = tester.getRect(
      find.byKey(const ValueKey('composerFunctionPanel')),
    );
    final tiles = find.descendant(
      of: find.byKey(const ValueKey('composerFunctionPanel')),
      matching: find.byType(GestureDetector),
    );
    expect(tiles.evaluate().length, greaterThanOrEqualTo(6));
    final first = tester.getRect(tiles.first);
    final last = tester.getRect(tiles.last);
    // The rows share the panel: the last row is not stacked directly under
    // the first one at its natural height, and nothing overflows the sheet.
    expect(last.center.dy - first.center.dy, greaterThan(90));
    expect(panel.bottom, moreOrLessEquals(844, epsilon: 1));
    expect(last.bottom, lessThanOrEqualTo(panel.bottom + 0.5));
    while (tester.takeException() != null) {}
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets(
    'simple composer: closing a panel for the keyboard keeps the row anchored',
    (tester) async {
      await pumpChat(tester, prefs: const {'simpleMode': true});
      await showKeyboard(tester, 300);
      await openPanel(tester, 'composerSimpleEmojiButton');
      final bar = find.byKey(const ValueKey('chat-input-safe-area-background'));
      final anchoredTop = tester.getRect(bar).top;
      expect(
        find.byKey(const ValueKey('composerSimpleKeyboardGlyph')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey('composerSimpleKeyboardGlyph')),
      );
      await tester.pump();
      // The keyboard slides up after focus lands; the input row must stay
      // where it was instead of dropping to the bottom for the slide.
      for (final inset in [100.0, 200.0, 300.0]) {
        tester.view.viewInsets = FakeViewPadding(
          bottom: inset * tester.view.devicePixelRatio,
        );
        tester.binding.handleMetricsChanged();
        await tester.pump();
        expect(
          tester.getRect(bar).top,
          moreOrLessEquals(anchoredTop, epsilon: 1),
          reason: 'the composer stays anchored at inset $inset',
        );
      }
      await tester.pump(const Duration(milliseconds: 600));
      expect(
        tester.getRect(bar).top,
        moreOrLessEquals(anchoredTop, epsilon: 1),
      );
      while (tester.takeException() != null) {}
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 6));
    },
  );

  testWidgets('the metrics keep the settled height and ignore the closing', (
    tester,
  ) async {
    final metrics = ComposerPanelKeyboardMetrics.instance..resetForTesting();
    // Opening animation: the inset climbs to the settled height.
    metrics.observe(90, Orientation.portrait);
    metrics.observe(210, Orientation.portrait);
    metrics.observe(300, Orientation.portrait);
    expect(metrics.heightFor(Orientation.portrait), 300);
    // Closing animation: descending values must not lower the record.
    metrics.observe(180, Orientation.portrait);
    metrics.observe(40, Orientation.portrait);
    metrics.observe(0, Orientation.portrait);
    expect(metrics.heightFor(Orientation.portrait), 300);
    // Narrow strips never count as a keyboard.
    metrics.observe(60, Orientation.landscape);
    expect(metrics.heightFor(Orientation.landscape), isNull);
    // Orientation is tracked separately.
    metrics.observe(180, Orientation.landscape);
    expect(metrics.heightFor(Orientation.landscape), 180);
    expect(metrics.heightFor(Orientation.portrait), 300);
    // The panel sits above the home indicator, which the keyboard covered.
    expect(
      metrics.panelHeightFor(
        keyboardHeight: 300,
        bottomSafeArea: 24,
        screenHeight: 844,
      ),
      276,
    );
    // A short screen caps the sheet instead of pushing the composer out.
    expect(
      metrics.panelHeightFor(
        keyboardHeight: 700,
        bottomSafeArea: 0,
        screenHeight: 600,
      ),
      lessThanOrEqualTo(
        600 * ComposerPanelKeyboardMetrics.maxPanelScreenFraction,
      ),
    );
  });
}
