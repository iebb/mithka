// Returning to the bottom after a reply jump must not leave a scrollable gap
// below the newest message.
//
// Repro: stand at the newest edge, tap a reply marker that jumps far up, then
// tap the page-down arrow to come back. The restore re-pivots the window onto
// the origin row; when that row is the newest one, the newer arm is empty and
// its maxScrollExtent sits above the resting bottom, so the reader could still
// drag down into empty space. The return must re-anchor the tail and land flush
// with the newest message — dragging toward newer afterwards must not travel.
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/chat/chat_view.dart';
import 'package:mithka/chat/messages/message_bubble.dart';
import 'package:mithka/l10n/app_locale_controller.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/ai_translation/translation_controller.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _chatId = 77;
const _newest = 40;
const _arrowKey = ValueKey('chat-jump-to-bottom');

Map<String, dynamic> _message(int id, {int? replyTo}) => {
  '@type': 'message',
  'id': id,
  'chat_id': _chatId,
  'date': 1700000000 + id,
  'is_outgoing': false,
  if (replyTo != null)
    'reply_to': {
      '@type': 'messageReplyToMessage',
      'message_id': replyTo,
      'chat_id': _chatId,
    },
  'content': {
    '@type': 'messageText',
    'text': {'@type': 'formattedText', 'text': 'm $id'},
  },
};

// The newest message carries a reply pointing far up, so the reader can tap it
// while standing at the bottom.
const _replies = {40: 3, 30: 4, 8: 2};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async {
          switch (request['@type']) {
            case 'getChat':
              return {
                '@type': 'chat',
                'id': _chatId,
                'type': {'@type': 'chatTypePrivate', 'user_id': 77},
                'title': 'Chat',
                'unread_count': 0,
              };
            case 'getChatHistory':
              if ((request['offset'] as num? ?? 0) > 0) {
                return {'@type': 'messages', 'messages': []};
              }
              return {
                '@type': 'messages',
                'messages': [
                  for (var i = _newest; i >= 1; i--)
                    _message(i, replyTo: _replies[i]),
                ],
              };
            default:
              return {'@type': 'ok'};
          }
        },
        send: (_) async {},
        updates: const Stream.empty(),
      ),
    );
  });
  tearDownAll(() async {
    await TdClient.shared.closeProxy();
  });

  Future<ScrollPosition Function()> pumpChat(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    clearChatMemoryCaches();

    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    final accounts = AccountStore(prefs);
    final auth = AuthManager();
    final translation = TranslationController(prefs);
    addTearDown(theme.dispose);
    addTearDown(accounts.dispose);
    addTearDown(auth.dispose);
    addTearDown(translation.dispose);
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
          home: const ChatView(chatId: _chatId, title: 'Chat'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(seconds: 1));
    await tester.drag(
      find.byType(Scrollable).first,
      const Offset(0, 120),
      warnIfMissed: false,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(seconds: 1));
    return () {
      final vertical = tester
          .stateList<ScrollableState>(
            find.descendant(
              of: find.byType(ChatView),
              matching: find.byType(Scrollable),
            ),
          )
          .where((state) => state.position.axis == Axis.vertical)
          .toList();
      final scrolled = vertical
          .where((state) => state.position.maxScrollExtent > 0)
          .toList();
      return (scrolled.isNotEmpty ? scrolled : vertical).first.position;
    };
  }

  Finder replyQuoteOf(int messageId) => find.descendant(
    of: find.byWidgetPredicate(
      (widget) => widget is MessageBubble && widget.message.id == messageId,
    ),
    matching: find.byKey(const ValueKey('messageReplyOpenOriginal')),
  );

  Future<void> settleTranscript(
    WidgetTester tester,
    ScrollPosition Function() readPos,
  ) async {
    double? last;
    var stable = 0;
    for (var i = 0; i < 30 && stable < 3; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      final pixels = readPos().pixels;
      stable = pixels == last ? stable + 1 : 0;
      last = pixels;
    }
  }

  testWidgets('returning to the bottom leaves no scrollable gap below', (
    tester,
  ) async {
    final readPos = await pumpChat(tester);
    await settleTranscript(tester, readPos);

    // Stand at the newest edge and tap the reply marker on the newest message.
    await tester.tap(replyQuoteOf(_newest));
    await tester.pump();
    await settleTranscript(tester, readPos);
    expect(
      readPos().pixels,
      lessThan(readPos().maxScrollExtent - 100),
      reason: 'the reply jump left the newest edge',
    );
    expect(find.byKey(_arrowKey), findsOneWidget);

    // Come back with the arrow.
    await tester.tap(find.byKey(_arrowKey));
    await tester.pump();
    await settleTranscript(tester, readPos);
    await tester.pump(const Duration(seconds: 1));

    // The return landed flush with the newest edge, not above a gap.
    final pos = readPos();
    expect(
      pos.pixels,
      moreOrLessEquals(pos.maxScrollExtent, epsilon: 12),
      reason: 'the return landed at the newest edge, not above a gap',
    );

    // Dragging toward newer must not travel: already at the bottom.
    final before = readPos().pixels;
    await tester.drag(
      find.byType(Scrollable).first,
      const Offset(0, -220),
      warnIfMissed: false,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      readPos().pixels,
      moreOrLessEquals(before, epsilon: 12),
      reason: 'no downward overscroll past the newest message',
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
  });
}
