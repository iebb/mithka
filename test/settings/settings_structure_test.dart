//
//  settings_structure_test.dart
//
//  Pins the reorganized settings menu:
//  * one design language — every first-level entry draws the theme-coloured
//    SettingsLeadingIcon glyph, never a multicolour SettingsIconTile;
//  * intuitive grouping — 外观 is the single appearance hub (主题 lives inside
//    it), 聊天 collects behavior/folders/stickers, 数据与存储 collects storage
//    and account backup;
//  * a single entry per setting inside the settings menu — the shared unread
//    cap/round switches live only in the chat-list card, and the kept-message
//    hub no longer repeats ghost mode or the database reset.
//

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/auth/auth_manager.dart';
import 'package:mithka/components/ui_components.dart';
import 'package:mithka/config/build_flags.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/pro/mithka_pro_service.dart';
import 'package:mithka/settings/appearance/appearance_view.dart';
import 'package:mithka/settings/developer_mode_controller.dart';
import 'package:mithka/settings/privacy_security/kept_messages_settings_view.dart';
import 'package:mithka/settings/settings_view.dart';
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
  addTearDown(theme.dispose);
  addTearDown(accounts.dispose);
  addTearDown(auth.dispose);
  addTearDown(developer.dispose);
  addTearDown(pro.dispose);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<ThemeController>.value(value: theme),
        ChangeNotifierProvider<AccountStore>.value(value: accounts),
        ChangeNotifierProvider<AuthManager>.value(value: auth),
        ChangeNotifierProvider<DeveloperModeController>.value(value: developer),
        ChangeNotifierProvider<MithkaProService>.value(value: pro),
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

    testWidgets('appearance is the hub; theme and download location are not '
        'separate top-level entries', (tester) async {
      await _pump(tester, const SettingsView());
      expect(
        find.byKey(const ValueKey('settings-destination-mithka-appearance')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('settings-destination-mithka-theme')),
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
      await tester.pumpWidget(const SizedBox.shrink());

      await _pump(tester, const ChatFolderSettingsView());
      expect(
        find.text(AppStrings.t(AppStringKeys.appearanceRoundUnreadCounts)),
        findsNothing,
      );
      expect(
        find.text(AppStrings.t(AppStringKeys.appearanceCapUnreadCountAt99)),
        findsNothing,
      );
      // The folder-specific toggle stays.
      expect(
        find.text(AppStrings.t(AppStringKeys.appearanceShowFolderBadges)),
        findsOneWidget,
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

  group('chat view appearance', () {
    testWidgets('channel post counts have no toggle; rows are sectioned', (
      tester,
    ) async {
      await _pump(tester, const ChatViewAppearanceSettingsView());
      // The view/forward counts are always on — the switch was removed.
      expect(
        find.text(AppStrings.t(AppStringKeys.channelPostStats)),
        findsNothing,
      );
      expect(
        find.text(AppStrings.t(AppStringKeys.appearanceChatViewBubbles)),
        findsOneWidget,
      );
      expect(
        find.text(AppStrings.t(AppStringKeys.appearanceChatViewGestures)),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
