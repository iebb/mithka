// Two routed ChatViews for two different topics bots can be mounted at the
// same time (a phone keeps the first route alive when a mention pushes a
// second bot; desktop panes show two chats side by side). The island card's
// measurement keys must be per-ChatView state: shared top-level GlobalKeys
// made debug builds throw "Multiple widgets used the same GlobalKey" and
// release builds measure the wrong view's card.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/chat/chat_view.dart';
import 'package:mithka/l10n/app_locale_controller.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/ai_translation/translation_controller.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _chatIdA = 777;
const _chatIdB = 888;
const _buttonKey = ValueKey('bot-topic-new-topic-button');
const _slotKey = ValueKey('bot-topic-card-badge-slot');

Map<String, dynamic> _message(int chatId, int id) => {
  '@type': 'message',
  'id': id,
  'chat_id': chatId,
  'date': 1700000000 + id * 21600,
  'is_outgoing': false,
  'sender_id': {'@type': 'messageSenderUser', 'user_id': chatId},
  'content': {
    '@type': 'messageText',
    'text': {'@type': 'formattedText', 'text': 'message $id'},
  },
};

Map<String, dynamic> _user(int id) => {
  '@type': 'user',
  'id': id,
  'first_name': 'Topics Bot $id',
  'type': id == _chatIdA || id == _chatIdB
      ? {
          '@type': 'userTypeBot',
          'has_topics': true,
          'allows_users_to_create_topics': true,
        }
      : {'@type': 'userTypeRegular'},
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final updates = StreamController<Map<String, dynamic>>.broadcast();

  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        // Every request is answered per requested id so two different bots
        // can be mounted at once; nothing is left pending against the
        // query timeout timer.
        query: (request) async => switch (request['@type']) {
          'getMe' => {'@type': 'user', 'id': 1, 'first_name': 'Me'},
          'getChat' => {
            '@type': 'chat',
            'id': request['chat_id'],
            'type': {'@type': 'chatTypePrivate', 'user_id': request['chat_id']},
            'title': 'Topics Bot ${request['chat_id']}',
            'unread_count': 0,
          },
          'getUser' => _user((request['user_id'] as num).toInt()),
          'getChatHistory' =>
            request['only_local'] == true
                ? <String, dynamic>{'@type': 'messages', 'messages': []}
                : {
                    '@type': 'messages',
                    'messages': [
                      for (var id = 12; id >= 1; id--)
                        _message((request['chat_id'] as num).toInt(), id),
                    ],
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

  testWidgets('two mounted bot-forum All views keep their island keys apart', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    tester.view.viewInsets = FakeViewPadding.zero;
    FocusManager.instance.primaryFocus?.unfocus();
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    final accounts = AccountStore(prefs);
    final auth = AuthManager();
    final translation = TranslationController(prefs);
    addTearDown(theme.dispose);
    addTearDown(accounts.dispose);
    addTearDown(auth.dispose);
    addTearDown(translation.dispose);
    // Both views stay mounted and laid out at once, each in its own half of
    // the screen — the desktop-pane shape of the reviewer's scenario.
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ThemeController>.value(value: theme),
          ChangeNotifierProvider<AppLocaleController>.value(
            value: AppLocaleController(prefs),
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
          home: const Column(
            children: [
              Expanded(
                child: ChatView(chatId: _chatIdA, title: 'Topics Bot A'),
              ),
              Expanded(
                child: ChatView(chatId: _chatIdB, title: 'Topics Bot B'),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }

    // The old shared top-level GlobalKeys threw "Multiple widgets used the
    // same GlobalKey" while building the second view; nothing may throw.
    expect(tester.takeException(), isNull);

    // Each view mounts its own island card and its own badge slot.
    final cards = find.byKey(_buttonKey);
    final slots = find.byKey(_slotKey);
    expect(cards, findsNWidgets(2));
    expect(slots, findsNWidgets(2));

    // The two slots resolve to two distinct render objects at different
    // global positions — never one shared box claimed by both views.
    final slotBoxes = slots
        .evaluate()
        .map((e) => e.renderObject! as RenderBox)
        .toList();
    expect(identical(slotBoxes[0], slotBoxes[1]), isFalse);
    final slotCenters = slotBoxes
        .map((box) => box.localToGlobal(box.size.center(Offset.zero)))
        .toList();
    expect(slotCenters[0], isNot(equals(slotCenters[1])));

    // Each view's island measures its OWN card: the top view's card and slot
    // live in the top half, the bottom view's in the bottom half, and each
    // slot sits inside its own card's footprint.
    final halfHeight =
        tester.view.physicalSize.height / tester.view.devicePixelRatio / 2;
    final cardRects = [
      tester.getRect(cards.at(0)),
      tester.getRect(cards.at(1)),
    ];
    expect(cardRects[0].bottom, lessThan(halfHeight));
    expect(cardRects[1].top, greaterThan(halfHeight));
    for (var i = 0; i < 2; i++) {
      expect(cardRects[i].contains(slotCenters[i]), isTrue);
    }
    expect(tester.takeException(), isNull);
  });
}
