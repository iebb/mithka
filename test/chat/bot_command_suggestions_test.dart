//
//  bot_command_suggestions_test.dart
//
//  A bot's `/` command picker: every row carries the bot that owns the
//  command (avatar and name), a tap sends the command and clears the
//  half-typed `/query` from the field, and a long press drops the command in
//  the field without sending. The bot menu behind the leading button does the
//  same: tap sends, long press inserts the command without eating the draft.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/chat/chat_view.dart';
import 'package:mithka/components/app_icons.dart';
import 'package:mithka/components/photo_avatar.dart';
import 'package:mithka/l10n/app_locale_controller.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/ai_translation/translation_controller.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _chatId = 901;
const _botId = 901;

Map<String, dynamic> _message(
  int id, {
  int chatId = _chatId,
  int sender = _botId,
}) => {
  '@type': 'message',
  'id': id,
  'chat_id': chatId,
  'date': 1700000000 + id * 60,
  'is_outgoing': false,
  'sender_id': {'@type': 'messageSenderUser', 'user_id': sender},
  'content': {
    '@type': 'messageText',
    'text': {'@type': 'formattedText', 'text': 'message $id'},
  },
};

Map<String, dynamic> _botUser(int id, String name, String username) => {
  '@type': 'user',
  'id': id,
  'first_name': name,
  'type': {
    '@type': 'userTypeBot',
    'can_join_groups': true,
    'can_read_all_group_messages': false,
    'has_main_web_app': false,
  },
  'profile_photo': {
    '@type': 'chatPhoto',
    'small': {
      '@type': 'file',
      'id': id * 10,
      'size': 1600,
      'expected_size': 1600,
      'local': {
        'path': 'assets/app_icon.png',
        'is_downloading_completed': true,
      },
    },
    'big': {
      '@type': 'file',
      'id': id * 10 + 1,
      'size': 1600,
      'expected_size': 1600,
      'local': {
        'path': 'assets/app_icon.png',
        'is_downloading_completed': true,
      },
    },
  },
  'usernames': {
    '@type': 'usernames',
    'active_usernames': [username],
    'editable_username': username,
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final updates = StreamController<Map<String, dynamic>>.broadcast();
  final sent = <String>[];
  const groupId = 950;
  const soloCommandGroupId = 960;

  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async {
          switch (request['@type']) {
            case 'getMe':
              return {'@type': 'user', 'id': 1, 'first_name': 'Me'};
            case 'getChat':
              if (request['chat_id'] == soloCommandGroupId) {
                return {
                  '@type': 'chat',
                  'id': soloCommandGroupId,
                  'type': {
                    '@type': 'chatTypeSupergroup',
                    'supergroup_id': 9600,
                  },
                  'title': 'One Command Bot Group',
                  'last_message': _message(
                    3,
                    chatId: soloCommandGroupId,
                    sender: 7001,
                  ),
                };
              }
              if (request['chat_id'] == groupId) {
                return {
                  '@type': 'chat',
                  'id': groupId,
                  'type': {
                    '@type': 'chatTypeSupergroup',
                    'supergroup_id': 9500,
                  },
                  'title': 'Two Bots Group',
                  'last_message': _message(3, chatId: groupId, sender: 7001),
                };
              }
              return {
                '@type': 'chat',
                'id': _chatId,
                'type': {'@type': 'chatTypePrivate', 'user_id': _botId},
                'title': 'Helper Bot',
                'last_message': _message(3),
              };
            case 'getUser':
              if (request['user_id'] == 7001) {
                return _botUser(7001, 'Alpha Bot', 'alpha_bot');
              }
              if (request['user_id'] == 7002) {
                return _botUser(7002, 'Beta Bot', 'beta_bot');
              }
              return _botUser(_botId, 'Helper Bot', 'helper_bot');
            case 'getSupergroup':
              if (request['supergroup_id'] == 9600) {
                return {
                  '@type': 'supergroup',
                  'id': 9600,
                  'title': 'One Command Bot Group',
                  'member_count': 5,
                  'status': {'@type': 'chatMemberStatusMember'},
                  'permissions': {'can_send_messages': true},
                };
              }
              return {
                '@type': 'supergroup',
                'id': 9500,
                'title': 'Two Bots Group',
                'member_count': 5,
                'status': {'@type': 'chatMemberStatusMember'},
                'permissions': {'can_send_messages': true},
              };
            case 'getSupergroupFullInfo':
              if (request['supergroup_id'] == 9600) {
                return {
                  '@type': 'supergroupFullInfo',
                  'can_send_messages': true,
                  'bot_commands': [
                    {
                      '@type': 'botCommands',
                      'bot_user_id': 7001,
                      'commands': [
                        {
                          '@type': 'botCommand',
                          'command': 'start',
                          'description': 'Start the bot',
                        },
                      ],
                    },
                    // Beta Bot is a member but advertises no commands.
                    {
                      '@type': 'botCommands',
                      'bot_user_id': 7002,
                      'commands': <Map<String, dynamic>>[],
                    },
                  ],
                };
              }
              return {
                '@type': 'supergroupFullInfo',
                'can_send_messages': true,
                'bot_commands': [
                  {
                    '@type': 'botCommands',
                    'bot_user_id': 7001,
                    'commands': [
                      {
                        '@type': 'botCommand',
                        'command': 'start',
                        'description': 'Start the bot',
                      },
                      {
                        '@type': 'botCommand',
                        'command': 'status',
                        'description': 'Show status',
                      },
                    ],
                  },
                  {
                    '@type': 'botCommands',
                    'bot_user_id': 7002,
                    'commands': [
                      {
                        '@type': 'botCommand',
                        'command': 'status',
                        'description': 'Show status',
                      },
                    ],
                  },
                ],
              };
            case 'getUserFullInfo':
              return {
                '@type': 'userFullInfo',
                'user_id': _botId,
                'bot_info': {
                  '@type': 'botInfo',
                  'short_description': 'Helps',
                  'description': 'Helps with things',
                  'menu_button': {'@type': 'botMenuButtonCommands'},
                  'commands': [
                    {
                      '@type': 'botCommand',
                      'command': 'start',
                      'description': 'Start the bot',
                    },
                    {
                      '@type': 'botCommand',
                      'command': 'status',
                      'description': 'Show status',
                    },
                  ],
                },
              };
            case 'getChatHistory':
              final chat = request['chat_id'] ?? _chatId;
              final sender = chat == _chatId ? _botId : 7001;
              return {
                '@type': 'messages',
                'messages': [
                  for (var id = 3; id >= 1; id--)
                    _message(id, chatId: chat as int, sender: sender),
                ],
              };
            case 'getConnectionState':
              return {'@type': 'connectionStateReady'};
            case 'sendMessage':
              final content = request['input_message_content'] as Map?;
              final text = content?['text'];
              sent.add(
                text is Map
                    ? (text['text'] as String? ?? '')
                    : (text as String? ?? ''),
              );
              return _message(100);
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

  setUp(sent.clear);

  Future<void> pumpChat(
    WidgetTester tester, {
    required int chatId,
    TargetPlatform platform = TargetPlatform.iOS,
    Size logicalSize = const Size(390, 844),
  }) async {
    tester.view.physicalSize = logicalSize * 3;
    tester.view.devicePixelRatio = 3;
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
          home: ChatView(
            chatId: chatId,
            title: chatId == groupId
                ? 'Two Bots Group'
                : chatId == soloCommandGroupId
                ? 'One Command Bot Group'
                : 'Helper Bot',
          ),
        ),
      ),
    );
    await tester.pump();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
  }

  Future<void> typeQuery(WidgetTester tester, String text) async {
    final field = find.byType(TextField).first;
    await tester.tap(field);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.enterText(field, text);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 200));
  }

  String fieldText(WidgetTester tester) {
    final field = tester.widget<TextField>(find.byType(TextField).first);
    return field.controller!.text;
  }

  Future<void> teardownChat(WidgetTester tester) async {
    while (tester.takeException() != null) {}
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
  }

  testWidgets('the / picker shows the bot avatar beside each command', (
    tester,
  ) async {
    await pumpChat(tester, chatId: _chatId);
    await typeQuery(tester, '/');
    final menu = find.byKey(const ValueKey('groupBotCommandHints'));
    expect(menu, findsOneWidget);
    final avatars = find.descendant(
      of: menu,
      matching: find.byType(PhotoAvatar),
    );
    expect(avatars, findsNWidgets(2));
    for (final avatar in avatars.evaluate()) {
      final widget = avatar.widget as PhotoAvatar;
      expect(widget.title, 'Helper Bot');
      expect(widget.photo, isNotNull);
      expect(widget.photo!.id, _botId * 10);
    }
    expect(
      find.byKey(const ValueKey('groupBotCommand-$_botId-status')),
      findsOneWidget,
    );
    await teardownChat(tester);
  });

  testWidgets('tapping a command sends it and clears the half-typed text', (
    tester,
  ) async {
    await pumpChat(tester, chatId: _chatId);
    await typeQuery(tester, '/st');
    expect(
      find.byKey(const ValueKey('groupBotCommand-$_botId-status')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('groupBotCommand-$_botId-status')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(sent, ['/status']);
    expect(fieldText(tester), '', reason: 'the typed /st must be cleared');
    expect(find.byKey(const ValueKey('groupBotCommandHints')), findsNothing);
    await teardownChat(tester);
  });

  testWidgets('long-pressing a suggestion fills the field without sending', (
    tester,
  ) async {
    await pumpChat(tester, chatId: _chatId);
    await typeQuery(tester, '/st');
    await tester.longPress(
      find.byKey(const ValueKey('groupBotCommand-$_botId-status')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(sent, isEmpty, reason: 'long press only fills the field');
    expect(fieldText(tester), '/status ');
    expect(find.byKey(const ValueKey('groupBotCommandHints')), findsNothing);
    await teardownChat(tester);
  });

  testWidgets('the bot menu sends on tap and fills the field on long press', (
    tester,
  ) async {
    await pumpChat(tester, chatId: _chatId);
    final menuButton = find.byIcon(HeroAppIcons.bot.data).first;

    await tester.tap(menuButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.longPress(find.text('/status'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(sent, isEmpty);
    expect(fieldText(tester), '/status ');
    final field = tester.widget<TextField>(find.byType(TextField).first);
    expect(
      field.controller!.selection,
      const TextSelection.collapsed(offset: 8),
      reason: 'the cursor lands right after the inserted command',
    );

    // Clear the field, open the menu again and tap a command: it is sent and
    // the field is left empty.
    await tester.enterText(find.byType(TextField).first, '');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(menuButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('/start'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(sent, ['/start']);
    expect(fieldText(tester), '');
    await teardownChat(tester);
  });

  testWidgets('a command tap in the bot menu keeps an unrelated draft', (
    tester,
  ) async {
    await pumpChat(tester, chatId: _chatId);
    await typeQuery(tester, 'unfinished notes');
    final menuButton = find.byIcon(HeroAppIcons.bot.data).first;
    await tester.tap(menuButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('/start'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(sent, ['/start']);
    expect(fieldText(tester), 'unfinished notes');
    await teardownChat(tester);
  });

  testWidgets('a command long-press in the bot menu keeps an unrelated draft', (
    tester,
  ) async {
    await pumpChat(tester, chatId: _chatId);
    await typeQuery(tester, 'unfinished notes');
    final menuButton = find.byIcon(HeroAppIcons.bot.data).first;
    await tester.tap(menuButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.longPress(find.text('/start'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(sent, isEmpty, reason: 'long press only fills the field');
    expect(fieldText(tester), '/start unfinished notes');
    final field = tester.widget<TextField>(find.byType(TextField).first);
    expect(
      field.controller!.selection,
      const TextSelection.collapsed(offset: 7),
      reason: 'the cursor lands right after the inserted command',
    );
    await teardownChat(tester);
  });

  testWidgets('a menu long-press replaces only the half-typed query', (
    tester,
  ) async {
    await pumpChat(tester, chatId: _chatId);
    await typeQuery(tester, '/sta');
    final menuButton = find.byIcon(HeroAppIcons.bot.data).first;
    await tester.tap(menuButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.longPress(find.text('/start'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(sent, isEmpty);
    expect(fieldText(tester), '/start ');
    await teardownChat(tester);
  });

  testWidgets(
    'the desktop group menu names the bot behind duplicate commands',
    (tester) async {
      await pumpChat(
        tester,
        chatId: groupId,
        platform: TargetPlatform.macOS,
        logicalSize: const Size(1280, 900),
      );
      final menuButton = find.byKey(
        const ValueKey('desktopComposerBotMenuAction'),
      );
      expect(menuButton, findsOneWidget);
      await tester.tap(menuButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      // Both bots advertise the same /status row; the menu shows the target
      // username so the two rows stay distinguishable.
      expect(find.text('/status@alpha_bot'), findsOneWidget);
      expect(find.text('/status@beta_bot'), findsOneWidget);
      await tester.tap(find.text('/status@beta_bot'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(sent, ['/status@beta_bot']);
      await teardownChat(tester);
    },
  );

  testWidgets('a multi-bot group addresses the command to its bot', (
    tester,
  ) async {
    await pumpChat(tester, chatId: groupId);
    await typeQuery(tester, '/stat');
    final menu = find.byKey(const ValueKey('groupBotCommandHints'));
    expect(menu, findsOneWidget);
    // One row per bot that offers the command, each with its own avatar.
    final avatars = find.descendant(
      of: menu,
      matching: find.byType(PhotoAvatar),
    );
    expect(avatars, findsNWidgets(2));
    final titles = [
      for (final avatar in avatars.evaluate())
        (avatar.widget as PhotoAvatar).title,
    ];
    expect(titles, containsAll(['Alpha Bot', 'Beta Bot']));

    await tester.tap(find.byKey(const ValueKey('groupBotCommand-7001-status')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(sent, ['/status@alpha_bot']);
    expect(fieldText(tester), '');

    // Long press inserts the same addressed form.
    await typeQuery(tester, '/stat');
    await tester.longPress(
      find.byKey(const ValueKey('groupBotCommand-7002-status')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(sent, ['/status@alpha_bot']);
    expect(fieldText(tester), '/status@beta_bot ');
    await teardownChat(tester);
  });

  testWidgets('a group with one command bot still addresses its commands', (
    tester,
  ) async {
    await pumpChat(
      tester,
      chatId: soloCommandGroupId,
      platform: TargetPlatform.macOS,
      logicalSize: const Size(1280, 900),
    );
    final menuButton = find.byKey(
      const ValueKey('desktopComposerBotMenuAction'),
    );
    expect(menuButton, findsOneWidget);
    await tester.tap(menuButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    // Beta Bot is in the group but advertises no commands; the lone command
    // bot's row must still carry its username so a privacy-mode bot receives
    // the command.
    expect(find.text('/start@alpha_bot'), findsOneWidget);
    await tester.tap(find.text('/start@alpha_bot'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(sent, ['/start@alpha_bot']);
    await teardownChat(tester);
  });
}
