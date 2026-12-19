// Returning to a NEAR-BOTTOM origin after a reply jump must not leave a
// scrollable gap below the newest message.
//
// Repro: stand at the newest edge, tap a reply marker on a message a few rows
// above the newest (so the return origin is near, but not at, the latest edge),
// jump far up, then tap the page-down arrow to come back. The restore parks the
// pivot on the near-newest origin and keeps the viewport claimed, so the
// after-center arm holds only a few rows: the center sliver clamps
// maxScrollExtent ABOVE the resting bottom and the reader can still drag down
// into empty space below the newest message. The bottom-gap correction must
// rebuild a full tail so the scroll range itself stops at the newest message.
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
const _newest = 60;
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

// Message 58 (near the bottom, NOT the newest) replies far up to message 2.
const _replies = {58: 2, 60: 3, 30: 4};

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

  // The newest row's bottom edge in viewport-local pixels; null when unmounted.
  double? newestBottomInViewport(WidgetTester tester) {
    final bubble = find.byWidgetPredicate(
      (widget) => widget is MessageBubble && widget.message.id == _newest,
    );
    if (bubble.evaluate().isEmpty) return null;
    final viewportBox = tester.renderObject<RenderBox>(
      find
          .descendant(
            of: find.byType(ChatView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    final box = tester.renderObject<RenderBox>(bubble.first);
    return box.localToGlobal(Offset(0, box.size.height)).dy -
        viewportBox.localToGlobal(Offset.zero).dy;
  }

  testWidgets('return to a near-bottom origin leaves no gap below newest', (
    tester,
  ) async {
    final readPos = await pumpChat(tester);
    await settleTranscript(tester, readPos);

    // Tap the reply marker on message 58 (near bottom, not the newest).
    await tester.tap(replyQuoteOf(58));
    await tester.pump();
    await settleTranscript(tester, readPos);
    expect(find.byKey(_arrowKey), findsOneWidget);

    // Return with the arrow (origin = 58, a few rows above the newest).
    await tester.tap(find.byKey(_arrowKey));
    await tester.pump();
    await settleTranscript(tester, readPos);
    await tester.pump(const Duration(seconds: 1));

    // The scroll range itself stops at the newest message: no draggable band
    // below it (maxScrollExtent flush with the resting bottom).
    final pos = readPos();
    expect(
      pos.maxScrollExtent,
      moreOrLessEquals(pos.pixels, epsilon: 12),
      reason: 'no scrollable gap below the newest message after the return',
    );
    final bottom = newestBottomInViewport(tester);
    expect(bottom, isNotNull);
    expect(
      bottom!,
      moreOrLessEquals(pos.viewportDimension, epsilon: 12),
      reason: 'the newest message rests flush with the viewport bottom',
    );

    // Dragging toward newer must not travel: already at the bottom.
    final before = readPos().pixels;
    await tester.drag(
      find.byType(Scrollable).first,
      const Offset(0, -260),
      warnIfMissed: false,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await settleTranscript(tester, readPos);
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
