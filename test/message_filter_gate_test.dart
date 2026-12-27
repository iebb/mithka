//
//  message_filter_gate_test.dart
//
//  Compile-time gate contract for the message-filter rule packs. With
//  allowTelegramTosViolations off (the default), seeded filter prefs must
//  stay inert: no pref writes, no TDLib requests, no managed-chat probes, no
//  UI rows, and keyword filtering hides matches exactly like the manual
//  keyword blocker. With the flag on, the guarded UI rows, rule-pack flow,
//  placeholder state, exemptions and notifications work through the guarded
//  entry points.
//

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/chat/chat_view_model.dart';
import 'package:mithka/chats/chat_list_view_model.dart';
import 'package:mithka/chats/filter_preview_resolver.dart';
import 'package:mithka/chats/search_history_store.dart';
import 'package:mithka/chats/search_view.dart';
import 'package:mithka/config/build_flags.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/notifications/notification_controller.dart';
import 'package:mithka/settings/privacy_security/blocking_settings_view.dart';
import 'package:mithka/settings/privacy_security/filter_rule_channel_source.dart';
import 'package:mithka/settings/privacy_security/filter_rule_pack_store.dart';
import 'package:mithka/settings/privacy_security/hidden_sender_store.dart';
import 'package:mithka/settings/privacy_security/keyword_blocker.dart';
import 'package:mithka/settings/privacy_security/message_filter_settings.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/l10n_fixtures.dart';

const _seededPrefs = <String, Object>{
  'messageFilter.showFiltered': true,
  'messageFilter.exemptPrivate': false,
  'messageFilter.exemptManaged': false,
  'filterRulePacks.enabled': ['targeted-vpn'],
  'spamBlockKeywords': ['spam'],
};

Map<String, dynamic> _rawMessage(
  int id,
  int chatId,
  String text, {
  int senderId = 55,
}) => {
  '@type': 'message',
  'id': id,
  'chat_id': chatId,
  'date': 1700000000 + id,
  'is_outgoing': false,
  'sender_id': {'@type': 'messageSenderUser', 'user_id': senderId},
  'content': {
    '@type': 'messageText',
    'text': {'@type': 'formattedText', 'text': text, 'entities': []},
  },
};

Map<String, dynamic> _rawChat(
  int id,
  int lastMessageId,
  String lastText, {
  Map<String, dynamic>? type,
}) => {
  '@type': 'chat',
  'id': id,
  'title': 'Chat $id',
  'type': type ?? {'@type': 'chatTypePrivate', 'user_id': 55},
  'last_message': _rawMessage(lastMessageId, id, lastText),
  'positions': [
    {
      '@type': 'chatPosition',
      'list': {'@type': 'chatListMain'},
      'order': 100,
      'is_pinned': false,
    },
  ],
};

class _FakeSource extends FilterRuleChannelSource {
  _FakeSource(this.packs, this.rules);

  final List<FilterRulePack> packs;
  final Map<int, String> rules;
  int fetchCalls = 0;
  final List<int> downloads = [];

  @override
  Future<FilterRuleCatalog?> fetchCatalog() async {
    fetchCalls++;
    return FilterRuleCatalog(packs: packs);
  }

  @override
  Future<int?> downloadPack({
    required int chatId,
    required int messageId,
    required String destPath,
    void Function(double progress)? onProgress,
  }) async {
    downloads.add(messageId);
    final body = rules[messageId];
    if (body == null) return null;
    final file = File(destPath);
    await file.parent.create(recursive: true);
    await file.writeAsString(body);
    onProgress?.call(1.0);
    return body.length;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const enabled = allowTelegramTosViolations;
  const expectedEnabled = bool.fromEnvironment('EXPECT_TOS_VIOLATIONS');

  test('Telegram Section 1.4 exceptions require compile-time opt-in', () {
    expect(enabled, expectedEnabled);
  });

  if (!enabled) {
    group('message filter gated off', () {
      late StreamController<Map<String, dynamic>> updates;
      late Future<Map<String, dynamic>> Function(Map<String, dynamic>)
      proxyQuery;
      final proxyRequests = <Map<String, dynamic>>[];

      setUpAll(() async {
        L10nFixtures.load().install();
        updates = StreamController<Map<String, dynamic>>.broadcast();
        proxyQuery = (_) async => {'@type': 'ok'};
        TdClient.shared.configureProxy(
          TdClientProxyTransport(
            accountSlot: 0,
            query: (request) async {
              proxyRequests.add(Map<String, dynamic>.from(request));
              return proxyQuery(request);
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

      setUp(() {
        proxyRequests.clear();
        proxyQuery = (_) async => {'@type': 'ok'};
      });

      test('seeded prefs stay inert and never write', () async {
        SharedPreferences.setMockInitialValues(
          Map<String, Object>.from(_seededPrefs),
        );
        final prefs = await SharedPreferences.getInstance();
        final saved = {for (final key in prefs.getKeys()) key: prefs.get(key)};

        var settingsNotifications = 0;
        var storeNotifications = 0;
        void onSettings() => settingsNotifications++;
        void onStore() => storeNotifications++;
        MessageFilterSettings.shared.addListener(onSettings);
        FilterRulePackStore.shared.addListener(onStore);
        addTearDown(() {
          MessageFilterSettings.shared.removeListener(onSettings);
          FilterRulePackStore.shared.removeListener(onStore);
        });

        KeywordBlocker.shared.initialize(prefs);
        MessageFilterSettings.shared.initialize(prefs);
        FilterRulePackStore.shared.initialize(prefs);
        HiddenSenderStore.shared.initialize(prefs);
        FilterPreviewResolver.shared.resetForTesting();

        final localStore = FilterRulePackStore();
        final source = _FakeSource(const [], const {});
        localStore.debugChannelSource = source;
        localStore.initialize(prefs);
        addTearDown(localStore.dispose);

        expect(MessageFilterSettings.shared.showFilteredMessages, isFalse);
        expect(MessageFilterSettings.shared.exemptPrivateChats, isTrue);
        expect(MessageFilterSettings.shared.exemptManagedChats, isTrue);
        expect(
          MessageFilterSettings.shared.textFilterApplies(
            kind: ChatKind.privateChat,
          ),
          isTrue,
        );
        expect(
          MessageFilterSettings.shared.textFilterApplies(
            kind: ChatKind.group,
            isManaged: true,
          ),
          isTrue,
        );
        expect(settingsNotifications, 0);

        expect(FilterRulePackStore.shared.enabledCount, 0);
        expect(FilterRulePackStore.shared.enabledPackIds, isEmpty);
        expect(FilterRulePackStore.shared.catalogLoaded, isFalse);
        expect(storeNotifications, 0);
        expect(
          await FilterRulePackStore.shared.setPackEnabled('targeted-vpn', true),
          isFalse,
        );
        expect(await FilterRulePackStore.shared.downloadAllPacks(), isFalse);
        await FilterRulePackStore.shared.loadCatalog();

        expect(localStore.enabledCount, 0);
        expect(localStore.catalogLoaded, isFalse);
        expect(await localStore.setPackEnabled('targeted-vpn', true), isFalse);
        expect(await localStore.downloadAllPacks(), isFalse);
        await localStore.loadCatalog();
        expect(source.fetchCalls, 0);
        expect(source.downloads, isEmpty);

        expect(KeywordBlocker.shared.packRules, isEmpty);
        expect(KeywordBlocker.shared.hasTextRules, isTrue);
        expect(KeywordBlocker.shared.isEnabled, isTrue);
        var blockerNotifications = 0;
        void onBlocker() => blockerNotifications++;
        KeywordBlocker.shared.addListener(onBlocker);
        addTearDown(() => KeywordBlocker.shared.removeListener(onBlocker));
        KeywordBlocker.shared.setPackRules(['re:packonly']);
        expect(KeywordBlocker.shared.packRules, isEmpty);
        expect(KeywordBlocker.shared.matches('a packonly message'), isFalse);
        expect(blockerNotifications, 0);
        expect(KeywordBlocker.shared.matches('buy spam now'), isTrue);

        var previewQueryCalls = 0;
        FilterPreviewResolver.shared.resolve(
          chatId: 1,
          lastMessageId: 2,
          isChannel: false,
          query: (request) async {
            previewQueryCalls++;
            return {'@type': 'messages', 'messages': const []};
          },
        );
        expect(previewQueryCalls, 0);

        MessageFilterSettings.shared.setShowFilteredMessages(true);
        MessageFilterSettings.shared.setExemptPrivateChats(false);
        MessageFilterSettings.shared.setExemptManagedChats(false);
        expect(settingsNotifications, 0);
        expect(MessageFilterSettings.shared.showFilteredMessages, isFalse);
        expect(
          MessageFilterSettings.shared.textFilterApplies(
            kind: ChatKind.privateChat,
          ),
          isTrue,
        );

        expect(prefs.getKeys().toSet(), saved.keys.toSet());
        for (final entry in saved.entries) {
          expect(prefs.get(entry.key), entry.value);
        }
        expect(proxyRequests, isEmpty);
      });

      test('transcript hides keyword matches without a placeholder', () async {
        SharedPreferences.setMockInitialValues(
          Map<String, Object>.from(_seededPrefs),
        );
        final prefs = await SharedPreferences.getInstance();
        KeywordBlocker.shared.initialize(prefs);
        MessageFilterSettings.shared.initialize(prefs);
        HiddenSenderStore.shared.initialize(prefs);

        final filtered = ChatMessage(
          id: 1,
          chatId: 999,
          isOutgoing: false,
          senderId: 7,
          text: 'buy spam now',
          date: 1700000001,
        );
        final visible = ChatMessage(
          id: 2,
          chatId: 999,
          isOutgoing: false,
          senderId: 7,
          text: 'clean message',
          date: 1700000002,
        );
        final vm = ChatViewModel(
          chatId: 999,
          title: 'Group',
          markReadOnOpen: false,
          sessionMessages: [filtered, visible],
        );
        addTearDown(vm.dispose);
        expect(vm.messages.map((m) => m.id), [2]);
        expect(filtered.isTextFiltered, isFalse);
        expect(visible.isTextFiltered, isFalse);
        expect(vm.isFilteredRevealed(1), isFalse);
        expect(proxyRequests, isEmpty);

        final privateVm = ChatViewModel(
          chatId: 998,
          title: 'Private',
          markReadOnOpen: false,
        )..chatKind = ChatKind.privateChat;
        addTearDown(privateVm.dispose);
        privateVm.debugMergeMessagesForTesting([
          ChatMessage(
            id: 3,
            chatId: 998,
            isOutgoing: false,
            senderId: 7,
            text: 'buy spam now',
            date: 1700000003,
          ),
        ]);
        expect(privateVm.messages, isEmpty);
        expect(proxyRequests, isEmpty);
      });

      test(
        'chat list previews show the placeholder without filter requests',
        () async {
          SharedPreferences.setMockInitialValues(
            Map<String, Object>.from(_seededPrefs),
          );
          final prefs = await SharedPreferences.getInstance();
          KeywordBlocker.shared.initialize(prefs);
          MessageFilterSettings.shared.initialize(prefs);
          HiddenSenderStore.shared.initialize(prefs);
          FilterPreviewResolver.shared.resetForTesting();

          final requests = <Map<String, dynamic>>[];
          final model = ChatListViewModel(
            queryForTesting: (request) async {
              requests.add(Map<String, dynamic>.from(request));
              return {'@type': 'ok'};
            },
          );
          addTearDown(model.dispose);
          await model.ingestRawChatForTesting(
            _rawChat(
              501,
              300,
              'buy spam now',
              type: {'@type': 'chatTypeSupergroup', 'supergroup_id': 777},
            ),
          );
          await Future<void>.delayed(const Duration(milliseconds: 80));
          expect(
            model.chats.single.lastMessage,
            AppStringKeys.chatListBlockedPlaceholder,
          );
          expect(
            requests.where(
              (r) =>
                  r['@type'] == 'getChatHistory' ||
                  r['@type'] == 'getBasicGroup' ||
                  r['@type'] == 'getSupergroup',
            ),
            isEmpty,
          );
        },
      );

      testWidgets(
        'search previews keep the raw last message without fallback or '
        'managed probes',
        (tester) async {
          SharedPreferences.setMockInitialValues(
            Map<String, Object>.from(_seededPrefs),
          );
          final prefs = await SharedPreferences.getInstance();
          KeywordBlocker.shared.initialize(prefs);
          MessageFilterSettings.shared.initialize(prefs);
          HiddenSenderStore.shared.initialize(prefs);
          FilterPreviewResolver.shared.resetForTesting();

          proxyQuery = (request) async {
            switch (request['@type']) {
              case 'getMe':
                return {'@type': 'user', 'id': 7, 'first_name': 'Me'};
              case 'searchChats':
                return {
                  '@type': 'chats',
                  'chat_ids': [501],
                };
              case 'getChat':
                return _rawChat(
                  501,
                  300,
                  'buy spam now',
                  type: {'@type': 'chatTypeSupergroup', 'supergroup_id': 777},
                );
              case 'searchContacts':
                return {'@type': 'users', 'user_ids': <int>[]};
              case 'searchPublicChats':
                return {'@type': 'chats', 'chat_ids': <int>[]};
              case 'getSupergroup':
                return {
                  '@type': 'supergroup',
                  'id': 777,
                  'status': {'@type': 'chatMemberStatusCreator'},
                };
              case 'getChatHistory':
                return {'@type': 'messages', 'messages': const []};
              default:
                return {'@type': 'ok'};
            }
          };

          final accounts = AccountStore(prefs);
          final theme = ThemeController(prefs, initialAccountUserId: 7);
          addTearDown(accounts.dispose);
          addTearDown(theme.dispose);

          await tester.pumpWidget(
            MultiProvider(
              providers: [
                ChangeNotifierProvider<AccountStore>.value(value: accounts),
                ChangeNotifierProvider<ThemeController>.value(value: theme),
              ],
              child: MaterialApp(
                locale: const Locale('en'),
                localizationsDelegates: const [AppLocalizations.delegate],
                supportedLocales: AppLocalizations.supportedLocales,
                home: Scaffold(
                  body: SearchView(
                    initialQuery: 'Chat',
                    historyStore: SearchHistoryStore.shared,
                  ),
                ),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 350));
          await tester.pumpAndSettle();

          expect(find.text('buy spam now'), findsOneWidget);
          expect(
            proxyRequests.where(
              (r) =>
                  r['@type'] == 'getChatHistory' ||
                  r['@type'] == 'getBasicGroup' ||
                  r['@type'] == 'getSupergroup',
            ),
            isEmpty,
          );
        },
      );

      test(
        'notifications keep keyword filtering without managed probes',
        () async {
          SharedPreferences.setMockInitialValues(
            Map<String, Object>.from(_seededPrefs),
          );
          final prefs = await SharedPreferences.getInstance();
          KeywordBlocker.shared.initialize(prefs);
          MessageFilterSettings.shared.initialize(prefs);
          HiddenSenderStore.shared.initialize(prefs);

          debugDefaultTargetPlatformOverride = TargetPlatform.android;
          addTearDown(() => debugDefaultTargetPlatformOverride = null);
          FlutterLocalNotificationsPlatform.instance =
              AndroidFlutterLocalNotificationsPlugin();

          const channel = MethodChannel(
            'dexterous.com/flutter/local_notifications',
          );
          final messenger =
              TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
          messenger.setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'initialize':
                return true;
              case 'requestNotificationsPermission':
                return true;
              default:
                return null;
            }
          });
          addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

          proxyQuery = (request) async {
            switch (request['@type']) {
              case 'getMe':
                return {'@type': 'user', 'id': 1, 'first_name': 'Me'};
              case 'getChat':
                return {
                  '@type': 'chat',
                  'id': 42,
                  'title': 'Group',
                  'type': {
                    '@type': 'chatTypeSupergroup',
                    'supergroup_id': 777,
                    'is_channel': false,
                  },
                  'unread_count': 0,
                  'last_read_inbox_message_id': 0,
                  'notification_settings': {
                    '@type': 'chatNotificationSettings',
                    'use_default_mute_for': true,
                    'mute_for': 0,
                  },
                };
              case 'getSupergroup':
                return {
                  '@type': 'supergroup',
                  'id': 777,
                  'is_channel': false,
                  'status': {'@type': 'chatMemberStatusMember'},
                };
              case 'getChatHistory':
                return {'@type': 'messages', 'messages': const []};
              default:
                return {'@type': 'ok'};
            }
          };

          final controller = NotificationController.shared;
          addTearDown(controller.resetSyncStateForTesting);
          await controller.start(prefs);
          updates.add({
            '@type': 'updateSupergroup',
            'supergroup': {
              '@type': 'supergroup',
              'id': 777,
              'status': {'@type': 'chatMemberStatusMember'},
            },
          });
          updates.add({
            '@type': 'updateConnectionState',
            'state': {'@type': 'connectionStateReady'},
          });
          await pumpEventQueue();
          proxyRequests.clear();

          updates.add({
            '@type': 'updateNewMessage',
            'message': _rawMessage(100, 42, 'buy spam now'),
          });
          await pumpEventQueue();

          expect(
            proxyRequests.where(
              (r) =>
                  r['@type'] == 'getSupergroup' ||
                  r['@type'] == 'getBasicGroup' ||
                  r['@type'] == 'getChatHistory',
            ),
            isEmpty,
          );
        },
      );
    });
    return;
  }

  group('message filter gated on', () {
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late Directory temporary;

    setUpAll(() {
      temporary = Directory.systemTemp.createTempSync('message_filter_gate');
      messenger.setMockMethodCallHandler(paths, (call) async => temporary.path);
      L10nFixtures.load().install();
    });

    tearDownAll(() {
      messenger.setMockMethodCallHandler(paths, null);
      if (temporary.existsSync()) temporary.deleteSync(recursive: true);
    });

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      KeywordBlocker.shared.initialize(prefs);
      KeywordBlocker.shared.setPackRules(const []);
      MessageFilterSettings.shared.initialize(prefs);
      MessageFilterSettings.shared.setShowFilteredMessages(false);
      MessageFilterSettings.shared.setExemptPrivateChats(true);
      MessageFilterSettings.shared.setExemptManagedChats(true);
      HiddenSenderStore.shared.initialize(prefs);
      FilterPreviewResolver.shared.resetForTesting();
    });

    testWidgets('guarded UI rows render in the enabled build', (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final theme = ThemeController(prefs);
      addTearDown(theme.dispose);
      tester.view.physicalSize = const Size(390, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<ThemeController>.value(value: theme),
          ],
          child: const MaterialApp(
            locale: Locale('en'),
            localizationsDelegates: [AppLocalizations.delegate],
            supportedLocales: AppLocalizations.supportedLocales,
            home: BlockingSettingsView(),
          ),
        ),
      );
      await tester.pump();

      expect(
        find.text(AppStrings.t(AppStringKeys.filterRulePacksTitle)),
        findsOneWidget,
      );
      expect(
        find.text(AppStrings.t(AppStringKeys.messageFilterShowFiltered)),
        findsOneWidget,
      );
      expect(
        find.text(AppStrings.t(AppStringKeys.messageFilterExemptPrivate)),
        findsOneWidget,
      );
      expect(
        find.text(AppStrings.t(AppStringKeys.messageFilterExemptManaged)),
        findsOneWidget,
      );
    });

    test('a rule pack downloaded and enabled filters text', () async {
      final prefs = await SharedPreferences.getInstance();
      const body = '# targeted-vpn\nre:vpn\nre:airport\n';
      const packs = [
        FilterRulePack(
          id: 'targeted-vpn',
          name: 'VPN',
          edition: 'targeted',
          risk: '低',
          riskCode: 'low',
          count: 2,
          recommended: true,
          channelMessageId: 64,
          sizeBytes: body.length,
          chatId: -100,
        ),
      ];
      final source = _FakeSource(packs, {64: body});
      final store = FilterRulePackStore()..debugChannelSource = source;
      addTearDown(store.dispose);
      store.initialize(prefs);
      await store.loadCatalog();
      expect(await store.downloadAllPacks(), isTrue);
      expect(await store.setPackEnabled('targeted-vpn', true), isTrue);
      expect(store.enabledCount, 1);
      expect(KeywordBlocker.shared.packRules, contains('re:vpn'));
      expect(KeywordBlocker.shared.matches('buy VPN now'), isTrue);
      expect(await store.setPackEnabled('targeted-vpn', false), isTrue);
      expect(KeywordBlocker.shared.matches('buy VPN now'), isFalse);
    });

    test(
      'placeholder state and exemptions follow the guarded policy',
      () async {
        final prefs = await SharedPreferences.getInstance();
        KeywordBlocker.shared.initialize(prefs);
        KeywordBlocker.shared.replaceAll(const ['spam']);
        MessageFilterSettings.shared.initialize(prefs);
        MessageFilterSettings.shared.setShowFilteredMessages(true);

        final groupVm = ChatViewModel(
          chatId: -1001,
          title: 'Group',
          markReadOnOpen: false,
        )..chatKind = ChatKind.group;
        addTearDown(groupVm.dispose);
        groupVm.canManageGroup = false;
        groupVm.debugMergeMessagesForTesting([
          ChatMessage(
            id: 1,
            chatId: -1001,
            isOutgoing: false,
            senderId: 7,
            text: 'buy spam now',
            date: 1700000001,
          ),
        ]);
        expect(groupVm.messages.map((m) => m.id), [1]);
        expect(groupVm.messages.single.isTextFiltered, isTrue);
        groupVm.revealFilteredMessage(1);
        expect(groupVm.isFilteredRevealed(1), isTrue);

        MessageFilterSettings.shared.setShowFilteredMessages(false);
        groupVm.debugRebuildTranscriptForTesting();
        expect(groupVm.messages, isEmpty);

        final privateVm = ChatViewModel(
          chatId: 999,
          title: 'Private',
          markReadOnOpen: false,
        )..chatKind = ChatKind.privateChat;
        addTearDown(privateVm.dispose);
        privateVm.debugMergeMessagesForTesting([
          ChatMessage(
            id: 2,
            chatId: 999,
            isOutgoing: false,
            senderId: 7,
            text: 'buy spam now',
            date: 1700000002,
          ),
        ]);
        expect(privateVm.messages.single.isTextFiltered, isFalse);

        MessageFilterSettings.shared.setExemptPrivateChats(false);
        final privateFiltered = ChatViewModel(
          chatId: 997,
          title: 'Private',
          markReadOnOpen: false,
        )..chatKind = ChatKind.privateChat;
        addTearDown(privateFiltered.dispose);
        privateFiltered.debugMergeMessagesForTesting([
          ChatMessage(
            id: 3,
            chatId: 997,
            isOutgoing: false,
            senderId: 7,
            text: 'buy spam now',
            date: 1700000003,
          ),
        ]);
        expect(privateFiltered.messages, isEmpty);
      },
    );
  });
}
