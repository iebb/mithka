//
//  chat_wheel_scroll_claim_test.dart
//
//  On desktop the reader scrolls the transcript with the wheel. A wheel
//  scroll arrives as a pointer signal: its ScrollStartNotification carries no
//  dragDetails, so the drag flag the session used to gate viewport claiming
//  stayed false and the wheel never claimed the viewport. A chat reopened on
//  its cached latest window arms the restored-bottom correction while media
//  lays out; with the viewport unclaimed that correction snapped the reader
//  back to the bottom after every wheel-up. The wheel must claim the viewport
//  exactly like a drag.
//
import 'dart:async';

import 'package:flutter/gestures.dart';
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

const _chatId = 77;
const _newest = 40;

Map<String, dynamic> _message(int id) => {
  '@type': 'message',
  'id': id,
  'chat_id': _chatId,
  'date': 1700000000 + id,
  'is_outgoing': false,
  'content': {
    '@type': 'messageText',
    'text': {'@type': 'formattedText', 'text': 'm $id'},
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final updates = StreamController<Map<String, dynamic>>.broadcast();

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
                'messages': [for (var i = _newest; i >= 1; i--) _message(i)],
              };
            default:
              return {'@type': 'ok'};
          }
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

  Future<ScrollPosition Function()> pumpChat(
    WidgetTester tester, {
    required bool clearCache,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    if (clearCache) clearChatMemoryCaches();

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
            platform: TargetPlatform.macOS,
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
    if (clearCache) {
      // A real finger scroll finishes the entrance on a cold open.
      await tester.drag(
        find
            .descendant(
              of: find.byType(ChatView),
              matching: find.byType(CustomScrollView),
            )
            .first,
        const Offset(0, 120),
        warnIfMissed: false,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(seconds: 1));
    }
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

  testWidgets('a wheel-up claims the viewport against the bottom correction', (
    tester,
  ) async {
    // First visit settles at the latest edge, so the session snapshot says
    // "was at bottom" and the reopen arms the restored-bottom correction.
    final firstPos = await pumpChat(tester, clearCache: true);
    await settleTranscript(tester, firstPos);
    expect(
      firstPos().pixels,
      moreOrLessEquals(firstPos().maxScrollExtent, epsilon: 1),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();

    // Reopen on the cached transcript.
    final readPos = await pumpChat(tester, clearCache: false);
    await tester.pump(const Duration(milliseconds: 100));

    // The reader wheels up while the reopened window is still laying out.
    // Target the transcript's own vertical scrollable, not the first
    // Scrollable in the tree (strips and panels have their own).
    final scrollableStates = tester
        .stateList<ScrollableState>(
          find.descendant(
            of: find.byType(ChatView),
            matching: find.byType(Scrollable),
          ),
        )
        .where((state) => state.position.axis == Axis.vertical)
        .toList();
    final transcriptState = scrollableStates.firstWhere(
      (state) => state.position.maxScrollExtent > 0,
      orElse: () => scrollableStates.first,
    );
    final target = find.byWidget(transcriptState.widget);
    final location = tester.getCenter(target);
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    // The hover only gives the pointer a location for the scroll event.
    pointer.hover(location);
    await tester.pump();
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, -250)));
    await tester.pump();
    expect(
      readPos().pixels,
      lessThan(readPos().maxScrollExtent - 50),
      reason: 'the wheel moved the transcript up',
    );

    // A live arrival runs the model pass that schedules the restored-bottom
    // correction. An unclaimed viewport would be snapped back to the latest
    // edge; the wheel is the reader's hand and must keep its place.
    updates.add({
      '@type': 'updateNewMessage',
      'message': _message(_newest + 1),
    });
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(
      readPos().pixels,
      lessThan(readPos().maxScrollExtent - 50),
      reason: 'the wheel claimed the viewport; no correction may snap back',
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
  });

  testWidgets('a smaller window keeps the newest message in view', (
    tester,
  ) async {
    final readPos = await pumpChat(tester, clearCache: true);
    await settleTranscript(tester, readPos);
    double gap() {
      final list = find.descendant(
        of: find.byType(ChatView),
        matching: find.byType(CustomScrollView),
      );
      return tester.getRect(list.first).bottom -
          tester
              .getRect(find.byKey(const ValueKey('messageTextBubble-$_newest')))
              .bottom;
    }

    final before = gap();
    for (final size in const [
      Size(390, 640),
      Size(390, 500),
      Size(390, 844),
      Size(520, 700),
      Size(340, 700),
    ]) {
      tester.view.physicalSize = size;
      for (var frame = 0; frame < 6; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(gap(), moreOrLessEquals(before, epsilon: 2), reason: '$size');
    }

    // Someone reading further up stays where they are.
    readPos().jumpTo(readPos().maxScrollExtent - 300);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final reading = readPos().pixels;
    tester.view.physicalSize = const Size(340, 600);
    for (var frame = 0; frame < 6; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(readPos().pixels, moreOrLessEquals(reading, epsilon: 2));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
