// Regression tests for the filtered-message display: with
// MessageFilterSettings.showFilteredMessages ON a keyword-filtered message
// renders as a translucent (0.55) placeholder carrying ONLY the hint — no
// floating meta chips, and a filtered media album leaks none of its images.
// The revealing long-press ONLY reveals (still at 0.55, no action menu); a
// subsequent long-press opens the standard menu with every interaction
// intact. With the switch OFF the message stays hidden exactly as before;
// sender-blocked messages stay hidden regardless.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/chat/chat_view.dart';
import 'package:mithka/chat/chat_view_model.dart';
import 'package:mithka/chat/messages/image_media_album_bubble.dart';
import 'package:mithka/chat/messages/message_action_menu.dart';
import 'package:mithka/chat/messages/message_bubble.dart';
import 'package:mithka/config/build_flags.dart';
import 'package:mithka/l10n/app_locale_controller.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/ai_translation/translation_controller.dart';
import 'package:mithka/settings/privacy_security/keyword_blocker.dart';
import 'package:mithka/settings/privacy_security/message_filter_settings.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_image_loader.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _chatId = -10020260410;
const _supergroupId = 20260410;
const _senderId = 42;
const _filteredText = 'blocked-promo secret deal';
const _visibleText = 'Visible group post 100';

Map<String, dynamic> _rawPost(
  int id,
  String text, {
  int senderId = _senderId,
  bool edited = false,
  int replyCount = 0,
}) => {
  '@type': 'message',
  'id': id,
  'chat_id': _chatId,
  'date': 1700000000 + id,
  'is_outgoing': false,
  'sender_id': {'@type': 'messageSenderUser', 'user_id': senderId},
  if (edited) 'edit_date': 1700000500,
  if (replyCount > 0)
    'interaction_info': {
      '@type': 'messageInteractionInfo',
      'reply_info': {'@type': 'messageReplyInfo', 'reply_count': replyCount},
    },
  'content': {
    '@type': 'messageText',
    'text': {'@type': 'formattedText', 'text': text, 'entities': []},
  },
};

/// One photo member of a media album; [caption] rides the first member the
/// way TDLib delivers an album's shared caption.
Map<String, dynamic> _rawAlbumPhoto(int id, {String caption = ''}) => {
  '@type': 'message',
  'id': id,
  'chat_id': _chatId,
  'date': 1700000000 + id,
  'is_outgoing': false,
  'sender_id': {'@type': 'messageSenderUser', 'user_id': _senderId},
  'media_album_id': 55,
  'content': {
    '@type': 'messagePhoto',
    'photo': {
      '@type': 'photo',
      'sizes': [
        {
          '@type': 'photoSize',
          'type': 'x',
          'width': 320,
          'height': 240,
          'photo': {
            '@type': 'file',
            'id': 9000 + id,
            'unique_id': 'u${9000 + id}',
          },
        },
      ],
    },
    'caption': {'@type': 'formattedText', 'text': caption, 'entities': []},
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  if (!allowTelegramTosViolations) {
    test('message-filter feature requires the compile-time opt-in', () {
      expect(allowTelegramTosViolations, isFalse);
    });
    return;
  }

  final updates = StreamController<Map<String, dynamic>>.broadcast();
  late FutureOr<Map<String, dynamic>> Function(Map<String, dynamic> request)
  historyHandler;
  late Map<String, dynamic> chatResponse;
  late String hint;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    KeywordBlocker.shared.initialize(prefs);
    MessageFilterSettings.shared.initialize(prefs);
    await AppStrings.ensureLoaded(const Locale('zh', 'CN'));
    AppStrings.setLocale(const Locale('zh', 'CN'));
    hint = AppStrings.t(AppStringKeys.filteredMessageHint);
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async {
          switch (request['@type']) {
            case 'getMe':
              return {'@type': 'user', 'id': 1, 'first_name': 'Test'};
            case 'getChat':
              return chatResponse;
            case 'getSupergroup':
              return {
                '@type': 'supergroup',
                'id': _supergroupId,
                'is_channel': false,
                'member_count': 12,
                'status': {'@type': 'chatMemberStatusMember'},
              };
            case 'getSupergroupFullInfo':
              return {'@type': 'supergroupFullInfo', 'member_count': 12};
            case 'getChatHistory':
              return historyHandler(request);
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
    KeywordBlocker.shared.replaceAll(const []);
    await TdClient.shared.closeProxy();
    await updates.close();
  });

  setUp(() {
    clearChatMemoryCaches();
    KeywordBlocker.shared.replaceAll(const ['blocked-promo']);
    KeywordBlocker.shared.removeBlockedSender(_senderId);
    MessageFilterSettings.shared.setShowFilteredMessages(false);
    MessageFilterSettings.shared.setExemptPrivateChats(true);
    MessageFilterSettings.shared.setExemptManagedChats(true);
    chatResponse = {
      '@type': 'chat',
      'id': _chatId,
      'title': 'Group',
      'type': {
        '@type': 'chatTypeSupergroup',
        'supergroup_id': _supergroupId,
        'is_channel': false,
      },
      'unread_count': 0,
      'last_read_inbox_message_id': 101,
      'last_message': _rawPost(101, _filteredText),
    };
    historyHandler = (request) {
      final fromId = request['from_message_id'] as int? ?? 0;
      if (fromId == 0) {
        return {
          '@type': 'messages',
          'total_count': 2,
          'messages': [
            _rawPost(101, _filteredText),
            _rawPost(100, _visibleText),
          ],
        };
      }
      return {
        '@type': 'messages',
        'total_count': 0,
        'messages': const <Map<String, dynamic>>[],
      };
    };
  });

  tearDown(() {
    KeywordBlocker.shared.replaceAll(const []);
    KeywordBlocker.shared.removeBlockedSender(_senderId);
    MessageFilterSettings.shared.setShowFilteredMessages(false);
  });

  Future<void> pumpChatView(
    WidgetTester tester, {
    TargetPlatform platform = TargetPlatform.iOS,
    Widget? home,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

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
            brightness: Brightness.dark,
            extensions: [AppColors.dark],
            platform: platform,
          ),
          locale: const Locale('zh', 'CN'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: home ?? const ChatView(chatId: _chatId, title: 'Group'),
        ),
      ),
    );
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> endChatView(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
    await tester.pump();
  }

  // The hint is a plain Text line; the real bubble content is rich spans, so
  // its presence/absence is read with findRichText.
  Finder hintFinder() => find.text(hint);
  Finder contentFinder() =>
      find.textContaining(_filteredText, findRichText: true);

  double closestOpacity(WidgetTester tester, Finder of) {
    final opacities = tester
        .widgetList<Opacity>(
          find.ancestor(of: of, matching: find.byType(Opacity)),
        )
        .map((o) => o.opacity)
        .toList();
    expect(opacities, isNotEmpty, reason: 'expected an Opacity ancestor');
    return opacities.first;
  }

  testWidgets('showFiltered ON renders a 0.55 placeholder with only the hint', (
    tester,
  ) async {
    MessageFilterSettings.shared.setShowFilteredMessages(true);
    await pumpChatView(tester);

    expect(find.byKey(const ValueKey('message-101')), findsOneWidget);
    expect(hintFinder(), findsOneWidget);
    // None of the filtered content leaks into the placeholder.
    expect(contentFinder(), findsNothing);
    expect(closestOpacity(tester, hintFinder()), 0.55);
    // The unfiltered neighbour renders normally at full opacity.
    expect(
      find.textContaining(_visibleText, findRichText: true),
      findsOneWidget,
    );

    await endChatView(tester);
  });

  for (final platform in [TargetPlatform.windows, TargetPlatform.linux]) {
    testWidgets('$platform touch hold reveals once before opening the menu', (
      tester,
    ) async {
      MessageFilterSettings.shared.setShowFilteredMessages(true);
      final message = ChatMessage(
        id: 101,
        chatId: _chatId,
        isOutgoing: false,
        text: _filteredText,
        date: 1,
      )..isTextFiltered = true;
      final actions = <String>[];
      await pumpChatView(
        tester,
        platform: platform,
        home: Scaffold(
          body: Center(
            child: StatefulBuilder(
              builder: (_, setState) => MessageBubble(
                message: message,
                peerTitle: 'Group',
                isGroup: false,
                filteredRevealed: actions.isNotEmpty,
                onRevealFiltered: (_) => setState(() => actions.add('reveal')),
                onLongPress: (_, _, _) => actions.add('menu'),
              ),
            ),
          ),
        ),
      );
      await tester.longPress(hintFinder());
      await tester.pump();
      expect(actions, ['reveal']);
      expect(contentFinder(), findsOneWidget);
      await tester.longPress(contentFinder());
      await tester.pump();
      expect(actions, ['reveal', 'menu']);
      await endChatView(tester);
    });
  }

  testWidgets(
    'the revealing long-press reveals at 0.55 WITHOUT the menu; a second '
    'long-press opens it',
    (tester) async {
      MessageFilterSettings.shared.setShowFilteredMessages(true);
      await pumpChatView(tester);
      expect(hintFinder(), findsOneWidget);

      await tester.longPress(hintFinder());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // Real content is back, still translucent — but the revealing press
      // must NOT also open the action menu.
      expect(contentFinder(), findsOneWidget);
      expect(hintFinder(), findsNothing);
      expect(find.byType(MessageActionMenu), findsNothing);
      expect(closestOpacity(tester, contentFinder()), 0.55);

      // A subsequent long-press on the revealed message opens the normal menu.
      await tester.longPress(contentFinder());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(MessageActionMenu), findsOneWidget);

      await endChatView(tester);
    },
  );

  testWidgets(
    'the placeholder carries no floating meta chips; the reveal restores them',
    (tester) async {
      MessageFilterSettings.shared.setShowFilteredMessages(true);
      // The filtered post is edited and has replies: both chips ride the
      // floating meta strip of a normal bubble.
      historyHandler = (request) {
        final fromId = request['from_message_id'] as int? ?? 0;
        if (fromId == 0) {
          return {
            '@type': 'messages',
            'total_count': 2,
            'messages': [
              _rawPost(101, _filteredText, edited: true, replyCount: 3),
              _rawPost(100, _visibleText),
            ],
          };
        }
        return {
          '@type': 'messages',
          'total_count': 0,
          'messages': const <Map<String, dynamic>>[],
        };
      };
      await pumpChatView(tester);
      expect(hintFinder(), findsOneWidget);

      // Nothing attached to the hidden content shows on the placeholder.
      expect(find.byKey(const ValueKey('messageDeliveryEdited')), findsNothing);
      expect(
        find.byKey(const ValueKey('messageCompactReplies-101')),
        findsNothing,
      );

      await tester.longPress(hintFinder());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(contentFinder(), findsOneWidget);
      expect(
        find.byKey(const ValueKey('messageDeliveryEdited')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('messageCompactReplies-101')),
        findsOneWidget,
      );

      await endChatView(tester);
    },
  );

  testWidgets(
    'a filtered unrevealed album leaks no images; the reveal restores the grid',
    (tester) async {
      MessageFilterSettings.shared.setShowFilteredMessages(true);
      // A real 1x1 PNG per member, so the revealed tiles resolve a local path
      // instead of arming download timers this fixture's transport cannot serve.
      const pngBase64 =
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';
      for (final id in const [101, 102]) {
        final file = File('/tmp/mithka-filtered-album-$id.png')
          ..writeAsBytesSync(base64Decode(pngBase64));
        addTearDown(() {
          if (file.existsSync()) file.deleteSync();
        });
        TdFileCenter.shared.rememberForTest(0, 9000 + id, file.path);
      }
      historyHandler = (request) {
        final fromId = request['from_message_id'] as int? ?? 0;
        if (fromId == 0) {
          return {
            '@type': 'messages',
            'total_count': 3,
            'messages': [
              _rawAlbumPhoto(102),
              _rawAlbumPhoto(101, caption: _filteredText),
              _rawPost(100, _visibleText),
            ],
          };
        }
        return {
          '@type': 'messages',
          'total_count': 0,
          'messages': const <Map<String, dynamic>>[],
        };
      };
      await pumpChatView(tester);

      // The whole album stands in as the hint-only placeholder: no grid, no
      // tiles, no caption text.
      expect(hintFinder(), findsOneWidget);
      expect(find.byType(ImageMediaAlbumBubble), findsNothing);
      expect(
        find.byKey(const ValueKey('messageImageAlbumTile-101')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('messageImageAlbumTile-102')),
        findsNothing,
      );
      expect(contentFinder(), findsNothing);
      expect(closestOpacity(tester, hintFinder()), 0.55);

      // The revealing press shows the full album, still translucent, and does
      // not open the action menu.
      await tester.longPress(hintFinder());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(hintFinder(), findsNothing);
      expect(find.byType(MessageActionMenu), findsNothing);
      expect(find.byType(ImageMediaAlbumBubble), findsOneWidget);
      expect(
        find.byKey(const ValueKey('messageImageAlbumTile-101')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('messageImageAlbumTile-102')),
        findsOneWidget,
      );
      expect(contentFinder(), findsOneWidget);
      final tileOpacities = tester
          .widgetList<Opacity>(
            find.ancestor(
              of: find.byKey(const ValueKey('messageImageAlbumTile-101')),
              matching: find.byType(Opacity),
            ),
          )
          .map((o) => o.opacity);
      expect(
        tileOpacities,
        contains(0.55),
        reason: 'the revealed album keeps the ghost-family translucency',
      );

      await endChatView(tester);
    },
  );

  testWidgets('showFiltered OFF keeps the filtered message hidden', (
    tester,
  ) async {
    await pumpChatView(tester);

    expect(find.byKey(const ValueKey('message-101')), findsNothing);
    expect(hintFinder(), findsNothing);
    expect(contentFinder(), findsNothing);
    expect(
      find.textContaining(_visibleText, findRichText: true),
      findsOneWidget,
    );

    await endChatView(tester);
  });

  testWidgets('a sender-blocked message stays hidden even with showFiltered ON', (
    tester,
  ) async {
    MessageFilterSettings.shared.setShowFilteredMessages(true);
    KeywordBlocker.shared.addBlockedSender(_senderId);
    // A plain-text post from the blocked sender: no keyword match, so only the
    // sender block can hide it — and it must, regardless of the display switch.
    historyHandler = (request) {
      final fromId = request['from_message_id'] as int? ?? 0;
      if (fromId == 0) {
        return {
          '@type': 'messages',
          'total_count': 2,
          'messages': [
            _rawPost(101, 'plain blocked sender text'),
            _rawPost(100, _visibleText, senderId: 7),
          ],
        };
      }
      return {
        '@type': 'messages',
        'total_count': 0,
        'messages': const <Map<String, dynamic>>[],
      };
    };
    await pumpChatView(tester);

    expect(find.byKey(const ValueKey('message-101')), findsNothing);
    expect(
      find.textContaining('plain blocked sender text', findRichText: true),
      findsNothing,
    );
    expect(hintFinder(), findsNothing);
    expect(
      find.textContaining(_visibleText, findRichText: true),
      findsOneWidget,
    );

    await endChatView(tester);
  });

  testWidgets('a reveal survives a transcript rebuild from a live arrival', (
    tester,
  ) async {
    MessageFilterSettings.shared.setShowFilteredMessages(true);
    await pumpChatView(tester);
    await tester.longPress(hintFinder());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(contentFinder(), findsOneWidget);

    // A new message arrives: the fast append path reassigns `messages`, which
    // rebuilds the transcript. The revealed message must stay revealed.
    updates.add({
      '@type': 'updateNewMessage',
      'message': _rawPost(103, 'Fresh group post 103', senderId: 7),
    });
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(
      find.textContaining('Fresh group post 103', findRichText: true),
      findsOneWidget,
    );
    expect(contentFinder(), findsOneWidget);
    expect(hintFinder(), findsNothing);
    expect(closestOpacity(tester, contentFinder()), 0.55);

    await endChatView(tester);
  });

  testWidgets('toggling showFiltered live re-renders the transcript', (
    tester,
  ) async {
    await pumpChatView(tester);
    expect(find.byKey(const ValueKey('message-101')), findsNothing);

    MessageFilterSettings.shared.setShowFilteredMessages(true);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byKey(const ValueKey('message-101')), findsOneWidget);
    expect(hintFinder(), findsOneWidget);

    MessageFilterSettings.shared.setShowFilteredMessages(false);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byKey(const ValueKey('message-101')), findsNothing);
    expect(hintFinder(), findsNothing);

    await endChatView(tester);
  });

  test('an exempt private chat never produces a text-filtered placeholder', () {
    MessageFilterSettings.shared.setShowFilteredMessages(true);
    final vm = ChatViewModel(
      chatId: 999,
      title: 'Private',
      markReadOnOpen: false,
    );
    vm.chatKind = ChatKind.privateChat;
    vm.debugMergeMessagesForTesting([
      ChatMessage(
        id: 1,
        chatId: 999,
        isOutgoing: false,
        senderId: _senderId,
        text: _filteredText,
        date: 1700000001,
      ),
    ]);
    expect(vm.messages.map((m) => m.id), [1]);
    expect(vm.messages.single.isTextFiltered, isFalse);
    vm.dispose();
  });
}
