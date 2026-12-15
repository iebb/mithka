//
//  settings_structure_test.dart
//
//  Pins the reorganized settings menu:
//  * one design language — every first-level entry draws the theme-coloured
//    SettingsLeadingIcon glyph, never a multicolour SettingsIconTile;
//  * intuitive grouping — 外观 is the single appearance hub with the theme
//    controls INLINE (no theme submenu), 聊天 collects behavior/folders/
//    stickers, 数据与存储 collects storage and account backup;
//  * a single entry per setting inside the settings menu — the shared unread
//    cap/round switches live only in the chat-list card, the app lock lives
//    inside 隐私与安全, and both deletion timers share one menu;
//  * gestures and message actions belong to chat behavior, not appearance.
//

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/chat/messages/message_action_menu.dart';
import 'package:mithka/components/ui_components.dart';
import 'package:mithka/config/build_flags.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/pro/mithka_pro_service.dart';
import 'package:mithka/settings/appearance/app_icon_controller.dart';
import 'package:mithka/settings/appearance/appearance_view.dart';
import 'package:mithka/settings/developer_mode_controller.dart';
import 'package:mithka/settings/general_settings_view.dart';
import 'package:mithka/settings/privacy_security/kept_messages_settings_view.dart';
import 'package:mithka/settings/privacy_security/privacy_security_view.dart';
import 'package:mithka/settings/privacy_security/sensitive_content_controller.dart';
import 'package:mithka/settings/settings_view.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<ThemeController> _pump(WidgetTester tester, Widget home) async {
  final prefs = await SharedPreferences.getInstance();
  final theme = ThemeController(prefs);
  final accounts = AccountStore(prefs);
  final auth = AuthManager();
  final developer = DeveloperModeController(prefs);
  // The upstream menu keeps the Pro/supporter entry; the index watches its
  // service. An uninitialized service hides the entry, which is what these
  // structural assertions expect.
  final pro = MithkaProService();
  final icons = AppIconController(prefs);
  addTearDown(theme.dispose);
  addTearDown(accounts.dispose);
  addTearDown(auth.dispose);
  addTearDown(developer.dispose);
  addTearDown(pro.dispose);
  addTearDown(icons.dispose);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<ThemeController>.value(value: theme),
        ChangeNotifierProvider<AccountStore>.value(value: accounts),
        ChangeNotifierProvider<AuthManager>.value(value: auth),
        ChangeNotifierProvider<DeveloperModeController>.value(value: developer),
        ChangeNotifierProvider<MithkaProService>.value(value: pro),
        ChangeNotifierProvider<AppIconController>.value(value: icons),
      ],
      child: MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData(extensions: [AppColors.light]),
        home: home,
      ),
    ),
  );
  // Tall phone surface: compact layout, every index row mounted.
  tester.view.physicalSize = const Size(420, 3200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpAndSettle();
  return theme;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(const {});
  });

  group('first-level index', () {
    testWidgets('entries use the theme glyph, not multicolour tiles', (
      tester,
    ) async {
      await _pump(tester, const SettingsView());
      expect(find.byType(SettingsIconTile), findsNothing);
      expect(find.byType(SettingsLeadingIcon), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('appearance is the hub; theme, app lock and download location '
        'are not separate top-level entries', (tester) async {
      await _pump(tester, const SettingsView());
      expect(
        find.byKey(const ValueKey('settings-destination-mithka-appearance')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('settings-destination-mithka-theme')),
        findsNothing,
      );
      // The app lock moved inside 隐私与安全.
      expect(
        find.byKey(const ValueKey('settings-destination-mithka-app-lock')),
        findsNothing,
      );
      expect(
        find.byKey(
          const ValueKey('settings-destination-mithka-download-location'),
        ),
        findsNothing,
      );
      // Sticker finder is reachable from the index on every host.
      expect(
        find.byKey(
          const ValueKey('settings-destination-telegram-sticker-finder'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    if (const bool.fromEnvironment('MITHKA_OHOS')) {
      testWidgets(
        'HarmonyOS Settings lists device backups without billing or cloud controls',
        (tester) async {
          const channel = MethodChannel('mithka/account_backup');
          final messenger = tester.binding.defaultBinaryMessenger;
          final calls = <String>[];
          messenger.setMockMethodCallHandler(channel, (call) async {
            calls.add(call.method);
            if (call.method == 'isLocalStorageSupported') return true;
            if (call.method == 'getAllSessions') {
              expect(call.arguments, {'storage': 'local'});
              return [
                Uint8List.fromList(
                  utf8.encode(
                    jsonEncode({
                      'format':
                          'mithka.tdlib.session_string.v2.explicit_consent',
                      'id': '101',
                      'name': 'Local Account',
                      'sessionString': 'fixture',
                    }),
                  ),
                ),
              ];
            }
            return null;
          });
          addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
          await _pump(tester, const SettingsView());
          await tester.tap(
            find.byKey(
              const ValueKey('settings-destination-mithka-account-backup'),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('Local Account'), findsOneWidget);
          expect(find.text('Save a backup on this device'), findsOneWidget);
          expect(find.text('Load session'), findsOneWidget);
          expect(
            find.text(AppStrings.t(AppStringKeys.accountBackupLoginAndroid)),
            findsNothing,
          );
          expect(
            find.text(
              AppStrings.t(AppStringKeys.accountBackupCopyGramJsSession),
            ),
            findsNothing,
          );
          var reads = 0;
          messenger.setMockMethodCallHandler(SystemChannels.platform, (
            call,
          ) async {
            if (call.method == 'Clipboard.getData') {
              reads++;
              return {'text': '  example input  '};
            }
            return null;
          });
          addTearDown(
            () => messenger.setMockMethodCallHandler(
              SystemChannels.platform,
              null,
            ),
          );
          await tester.tap(find.text('Load session'));
          await tester.pumpAndSettle();
          expect(reads, 0);
          await tester.tap(find.text('Paste'));
          await tester.pumpAndSettle();
          expect(reads, 1);
          expect(
            tester
                .widget<EditableText>(find.byType(EditableText))
                .controller
                .text,
            'example input',
          );
          expect(calls, contains('getAllSessions'));
          expect(calls, isNot(contains('isSupported')));
          expect(calls, isNot(contains('saveSession')));
        },
      );
    }

    testWidgets('Settings order and HarmonyOS backup availability', (
      tester,
    ) async {
      await _pump(tester, const SettingsView());
      double y(String id) => tester
          .getTopLeft(find.byKey(ValueKey('settings-destination-$id')))
          .dy;
      expect(y('telegram-privacy'), lessThan(y('mithka-appearance')));
      expect(y('mithka-appearance'), lessThan(y('mithka-chat-behavior')));
      expect(y('mithka-chat-behavior'), lessThan(y('mithka-data-storage')));
      expect(y('mithka-data-storage'), lessThan(y('telegram-language')));
      expect(y('telegram-language'), lessThan(y('mithka-features')));
      expect(y('mithka-features'), lessThan(y('mithka-about')));
      // Account backup sits with data & storage, not with privacy.
      if (const bool.fromEnvironment('MITHKA_OHOS')) {
        expect(
          find.byKey(
            const ValueKey('settings-destination-mithka-account-backup'),
          ),
          findsNothing,
        );
      } else {
        expect(y('mithka-data-storage'), lessThan(y('mithka-account-backup')));
        expect(y('mithka-account-backup'), lessThan(y('telegram-language')));
      }
      expect(tester.takeException(), isNull);
    });
  });

  group('single entry per setting', () {
    testWidgets('shared unread cap/round live only in the chat-list card', (
      tester,
    ) async {
      await _pump(tester, const ChatListAppearanceSettingsView());
      expect(
        find.text(AppStrings.t(AppStringKeys.appearanceRoundUnreadCounts)),
        findsOneWidget,
      );
      expect(
        find.text(AppStrings.t(AppStringKeys.appearanceCapUnreadCountAt99)),
        findsOneWidget,
      );
      // The folder-specific toggle shares the chat-list page now; the folder
      // display choices are a selection row, not a pushed page.
      expect(
        find.text(AppStrings.t(AppStringKeys.appearanceShowFolderBadges)),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('chat-folder-display-mode-row')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());

      // The chat-view page does not repeat the unread switches.
      await _pump(tester, const ChatViewAppearanceSettingsView());
      expect(
        find.text(AppStrings.t(AppStringKeys.appearanceRoundUnreadCounts)),
        findsNothing,
      );
      expect(
        find.text(AppStrings.t(AppStringKeys.appearanceCapUnreadCountAt99)),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'kept hub hosts ghost mode; the database reset lives elsewhere',
      (tester) async {
        if (!allowTelegramTosViolations) return;
        await _pump(tester, const KeptMessagesSettingsView());
        // Ghost mode's single home is the experimental hub.
        expect(find.byKey(const ValueKey('kept-ghost-mode')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('kept-messages-reset-database')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('settings-reset-database')),
          findsNothing,
        );
        // The mirror-only clear and the premium knob remain.
        expect(
          find.byKey(const ValueKey('kept-clear-database')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('kept-local-premium')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('privacy & security', () {
    testWidgets('app lock and one merged auto-delete menu live inside', (
      tester,
    ) async {
      final updates = StreamController<Map<String, dynamic>>.broadcast();
      addTearDown(updates.close);
      TdClient.shared.configureProxy(
        TdClientProxyTransport(
          accountSlot: 0,
          query: (_) async => <String, dynamic>{'@type': 'error'},
          send: (_) async {},
          updates: updates.stream,
        ),
      );
      addTearDown(TdClient.shared.closeProxy);
      final prefs = await SharedPreferences.getInstance();
      final theme = ThemeController(prefs);
      addTearDown(theme.dispose);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<ThemeController>.value(value: theme),
            ChangeNotifierProvider<SensitiveContentController>.value(
              value: SensitiveContentController.shared,
            ),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            theme: ThemeData(extensions: [AppColors.light]),
            home: const PrivacySecurityView(),
          ),
        ),
      );
      tester.view.physicalSize = const Size(900, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpAndSettle();
      expect(
        find.text(AppStrings.t(AppStringKeys.appLockTitle)),
        findsOneWidget,
      );
      // One row for both deletion timers; the separate scheduled-deletion
      // row is gone.
      expect(
        find.text(AppStrings.t(AppStringKeys.chatInfoAutoDeleteMessages)),
        findsOneWidget,
      );
      expect(
        find.text(AppStrings.t(AppStringKeys.scheduledDeleteTitle)),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('settings search', () {
    Future<void> search(WidgetTester tester, String query) async {
      await tester.enterText(
        find.byKey(const ValueKey('settings-search-field')),
        query,
      );
      await tester.pumpAndSettle();
    }

    testWidgets('finds an individual setting, not just its page', (
      tester,
    ) async {
      await _pump(tester, const SettingsView());
      await search(tester, 'unlimited pins');
      expect(
        find.byKey(
          const ValueKey(
            'settings-search-entry-mithka-chat-behavior-chatListLocalPinEnabled',
          ),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('a setting result opens its page on the matched row', (
      tester,
    ) async {
      await _pump(tester, const SettingsView());
      await search(tester, 'unlimited pins');
      await tester.tap(
        find.byKey(
          const ValueKey(
            'settings-search-entry-mithka-chat-behavior-chatListLocalPinEnabled',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('local-pins-unlimited')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('a multi-word query matches every token', (tester) async {
      await _pump(tester, const SettingsView());
      await search(tester, 'sticker favorites');
      expect(
        find.byKey(
          const ValueKey(
            'settings-search-entry-mithka-chat-behavior-advancedUnlimitedFavorites',
          ),
        ),
        findsOneWidget,
      );
      // A token that matches nothing yields no results.
      await search(tester, 'sticker zzzznotaword');
      expect(
        find.byKey(const ValueKey('settings-search-empty')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'a second-level setting opens its sub-page and reveals the row',
      (tester) async {
        await _pump(tester, const SettingsView());
        await search(tester, 'simple mode');
        final result = find.byKey(
          const ValueKey(
            'settings-search-entry-mithka-appearance-appearanceSimpleMode',
          ),
        );
        expect(result, findsOneWidget);
        await tester.tap(result);
        await tester.pumpAndSettle();
        // The chat-view appearance sub-page opened on the simple-mode row.
        expect(
          find.byKey(const ValueKey('settings-simple-mode')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('appearance hub', () {
    testWidgets('theme controls are inline — no theme submenu', (tester) async {
      final theme = await _pump(tester, const AppearanceView());
      // The mode choice and the theming toggles sit on the hub itself.
      expect(
        find.text(AppStrings.t(AppStringKeys.appearanceEnableTheming)),
        findsOneWidget,
      );
      for (final mode in AppearanceMode.values) {
        expect(find.text(AppStrings.t(mode.label)), findsOneWidget);
      }
      // Tapping a mode changes it right there — no navigation.
      final navigator = tester.state<NavigatorState>(
        find.byType(Navigator).first,
      );
      expect(navigator.canPop(), isFalse);
      await tester.tap(find.text(AppStrings.t(AppearanceMode.dark.label)));
      await tester.pumpAndSettle();
      expect(theme.mode, AppearanceMode.dark);
      expect(tester.takeException(), isNull);
    });

    testWidgets('simple mode moved to the chat-view page', (tester) async {
      await _pump(tester, const AppearanceView());
      expect(find.byKey(const ValueKey('settings-simple-mode')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await _pump(tester, const ChatViewAppearanceSettingsView());
      expect(
        find.byKey(const ValueKey('settings-simple-mode')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('the app icon leads the appearance page', (tester) async {
      await _pump(tester, const AppearanceView());
      final icon = find.text(AppStrings.t(AppStringKeys.appIconTitle));
      final theming = find.text(
        AppStrings.t(AppStringKeys.appearanceEnableTheming),
      );
      expect(icon, findsOneWidget);
      expect(theming, findsOneWidget);
      expect(
        tester.getTopLeft(icon).dy,
        lessThan(tester.getTopLeft(theming).dy),
        reason: 'the app icon sits above the theme block',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('saved-messages identity lives in avatars & sidebar, not '
        'chat behavior', (tester) async {
      await _pump(tester, const AppearanceView());
      expect(
        find.byKey(const ValueKey('appearance-saved-messages-identity')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await _pump(tester, const ChatBehaviorSettingsView());
      expect(
        find.byKey(const ValueKey('appearance-saved-messages-identity')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('chat-behavior-saved-messages-identity')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('chat view appearance', () {
    testWidgets('channel post counts have a toggle; rows are sectioned', (
      tester,
    ) async {
      final theme = await _pump(tester, const ChatViewAppearanceSettingsView());
      // The view/forward counts switch is back, in the channel section.
      expect(
        find.text(AppStrings.t(AppStringKeys.channelPostStats)),
        findsOneWidget,
      );
      expect(theme.showChannelPostStats, isTrue);
      await tester.tap(
        find.byKey(const ValueKey('appearance-channel-post-stats')),
      );
      await tester.pump();
      expect(theme.showChannelPostStats, isFalse);
      expect(
        find.text(AppStrings.t(AppStringKeys.appearanceChatViewBubbles)),
        findsOneWidget,
      );
      // Gestures moved out to chat behavior.
      expect(
        find.text(AppStrings.t(AppStringKeys.appearanceChatViewGestures)),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('double-tap-incoming-row')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('the preview shows the reply marker, hugs its content and '
        'ignores long press', (tester) async {
      await _pump(tester, const ChatViewAppearanceSettingsView());
      // The first preview message replies to an older one: the marker is
      // part of the preview so the reply-style toggle has something to show.
      expect(
        find.byKey(const ValueKey('messageAlbumReplyQuote--9101')),
        findsOneWidget,
      );
      // No dead strip under the content: the box ends where the album ends
      // (plus the preview's own padding), not at a fixed height.
      final previewBottom = tester
          .getBottomRight(find.byKey(const ValueKey('chat-view-preview')))
          .dy;
      final albumBottom = tester
          .getBottomRight(find.byKey(const ValueKey('chat-view-preview-album')))
          .dy;
      expect(previewBottom - albumBottom, lessThanOrEqualTo(12));

      // A long press on the preview must not open the reaction picker.
      await tester.longPress(
        find.byKey(const ValueKey('chat-view-preview-album')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(QuickReactionBar), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('chat behavior', () {
    testWidgets('gestures and message actions live here', (tester) async {
      await _pump(tester, const ChatBehaviorSettingsView());
      expect(
        find.text(AppStrings.t(AppStringKeys.appearanceChatViewGestures)),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('double-tap-incoming-row')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('double-tap-outgoing-row')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('mobile-message-action-menu-style-row')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('chat-behavior-quick-reactions')),
        findsOneWidget,
      );
      // Video playback choices are inline too.
      expect(
        find.byKey(const ValueKey('video-playback-completion')),
        findsOneWidget,
      );
      // Unlimited pins and sticker favorites moved here from 高级.
      expect(
        find.byKey(const ValueKey('local-pins-unlimited')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('fave-stickers-unlimited')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
