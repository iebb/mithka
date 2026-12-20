//
//  double_tap_settings_test.dart
//
//  The double-tap choices (incoming / outgoing) live in chat behavior as
//  selection rows — a sheet, not a pushed page — and the avatar presence
//  switch stays in the chat-view appearance with its default off.
//

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/chat/messages/message_double_tap_action.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/appearance/app_icon_controller.dart';
import 'package:mithka/settings/appearance/appearance_view.dart';
import 'package:mithka/settings/general_settings_view.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<(ThemeController, SharedPreferences)> _pump(
  WidgetTester tester,
  Widget home,
) async {
  SharedPreferences.setMockInitialValues(const {});
  final prefs = await SharedPreferences.getInstance();
  final theme = ThemeController(prefs);
  final icons = AppIconController(prefs);
  final accounts = AccountStore(prefs);
  addTearDown(theme.dispose);
  addTearDown(icons.dispose);
  addTearDown(accounts.dispose);
  tester.view.physicalSize = const Size(900, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<ThemeController>.value(value: theme),
        ChangeNotifierProvider<AppIconController>.value(value: icons),
        ChangeNotifierProvider<AccountStore>.value(value: accounts),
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
        home: home,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (theme, prefs);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('double-tap actions default to sending a reaction', (
    tester,
  ) async {
    final (theme, _) = await _pump(tester, const ChatBehaviorSettingsView());
    expect(theme.doubleTapIncoming, MessageDoubleTapAction.sendReaction);
    expect(theme.doubleTapOutgoing, MessageDoubleTapAction.sendReaction);
  });

  testWidgets('the incoming action row picks and persists an action', (
    tester,
  ) async {
    final (theme, prefs) = await _pump(
      tester,
      const ChatBehaviorSettingsView(),
    );
    final row = find.byKey(const ValueKey('double-tap-incoming-row'));
    expect(row, findsOneWidget);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();

    // A selection sheet, not a pushed page.
    expect(
      find.byKey(const ValueKey('double-tap-incoming-menu')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('double-tap-in-reply')));
    await tester.pumpAndSettle();

    expect(theme.doubleTapIncoming, MessageDoubleTapAction.reply);
    expect(prefs.getString('doubleTapAction.incoming.v1'), 'reply');
    expect(
      theme.doubleTapOutgoing,
      MessageDoubleTapAction.sendReaction,
      reason: 'the two directions are independent',
    );
  });

  testWidgets('the outgoing action row picks independently', (tester) async {
    final (theme, prefs) = await _pump(
      tester,
      const ChatBehaviorSettingsView(),
    );
    final row = find.byKey(const ValueKey('double-tap-outgoing-row'));
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('double-tap-out-translate')));
    await tester.pumpAndSettle();
    expect(theme.doubleTapOutgoing, MessageDoubleTapAction.translate);
    expect(prefs.getString('doubleTapAction.outgoing.v1'), 'translate');
    expect(theme.doubleTapIncoming, MessageDoubleTapAction.sendReaction);
  });

  testWidgets('the avatar preview menu switch is off by default and persists', (
    tester,
  ) async {
    final (theme, prefs) = await _pump(
      tester,
      const ChatViewAppearanceSettingsView(),
    );
    expect(theme.avatarPreviewMenuEnabled, isFalse);
    final row = find.byKey(const ValueKey('appearance-avatar-preview-menu'));
    expect(row, findsOneWidget);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(theme.avatarPreviewMenuEnabled, isTrue);
    expect(prefs.getBool('avatarPreviewMenu.v1'), isTrue);
  });

  testWidgets('the avatar presence switch is off by default and persists', (
    tester,
  ) async {
    final (theme, prefs) = await _pump(
      tester,
      const ChatViewAppearanceSettingsView(),
    );
    expect(theme.showAvatarOnlineStatus, isFalse);
    final row = find.text('Online status on avatars');
    expect(row, findsOneWidget);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(theme.showAvatarOnlineStatus, isTrue);
    expect(prefs.getBool('avatarOnlineStatus.v1'), isTrue);
  });
}
