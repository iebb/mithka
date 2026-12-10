//
//  wide_channel_posts_test.dart
//
//  The reference client ships a "wide channel posts" switch: a channel's post
//  uses the whole content width instead of the usual 75% bubble band. It is
//  opt-in (off by default) and only a channel's posts take it — groups and
//  private chats keep the band, and the setting survives a restart.
//

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/chat/messages/message_bubble.dart';
import 'package:mithka/components/ui_components.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/appearance/app_icon_controller.dart';
import 'package:mithka/settings/appearance/appearance_view.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Long enough that the bubble fills whatever width it is allowed.
const _longText =
    'A channel post long enough to wrap across several lines so the bubble '
    'stretches to the widest box its layout is given, which is the only way '
    'the width cap can be measured at all. '
    'More words to be sure it reaches the cap and keeps going past it.';

Future<ThemeController> _theme([Map<String, Object> prefs = const {}]) async {
  SharedPreferences.setMockInitialValues(prefs);
  final instance = await SharedPreferences.getInstance();
  final theme = ThemeController(instance);
  addTearDown(theme.dispose);
  return theme;
}

ChatMessage _post() => ChatMessage(
  id: 1,
  isOutgoing: false,
  text: _longText,
  date: 1700000000,
  chatId: -100,
  senderId: -100,
  senderName: 'Channel',
);

Widget _harness(
  ThemeController theme, {
  required bool isChannel,
  bool channelShowsAuthors = false,
}) => ChangeNotifierProvider<ThemeController>.value(
  value: theme,
  child: MaterialApp(
    theme: ThemeData(extensions: [AppColors.light]),
    locale: const Locale('en'),
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: MessageBubble(
          message: _post(),
          peerTitle: 'Channel',
          isGroup: !isChannel,
          isChannel: isChannel,
          channelShowsAuthors: channelShowsAuthors,
        ),
      ),
    ),
  ),
);

double _bubbleWidth(WidgetTester tester) =>
    tester.getSize(find.byKey(const ValueKey('messageTextBubble-1'))).width;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('off by default: a channel post keeps the 75% band', (
    tester,
  ) async {
    final theme = await _theme();
    expect(theme.wideChannelPosts, isFalse);
    await tester.pumpWidget(_harness(theme, isChannel: true));
    await tester.pumpAndSettle();
    final available = tester.getSize(find.byType(Scaffold)).width;
    expect(_bubbleWidth(tester), lessThanOrEqualTo(available * 0.75 + 1));
  });

  testWidgets('on: a channel post uses the whole width', (tester) async {
    final theme = await _theme();
    theme.wideChannelPosts = true;
    await tester.pumpWidget(_harness(theme, isChannel: true));
    await tester.pumpAndSettle();
    final available = tester.getSize(find.byType(Scaffold)).width;
    expect(
      _bubbleWidth(tester),
      greaterThan(available * 0.9),
      reason: 'the post stretches past the band to the full content width',
    );
  });

  testWidgets('on: a group message still keeps the band', (tester) async {
    final theme = await _theme();
    theme.wideChannelPosts = true;
    await tester.pumpWidget(_harness(theme, isChannel: false));
    await tester.pumpAndSettle();
    final available = tester.getSize(find.byType(Scaffold)).width;
    expect(
      _bubbleWidth(tester),
      lessThanOrEqualTo(available * 0.75 + 1),
      reason: 'only a channel takes the wide layout',
    );
  });

  testWidgets('a channel that shows author profiles keeps the band', (
    tester,
  ) async {
    // sign_messages: the author byline needs the narrower column, so the wide
    // layout must not take it even with the switch on.
    final theme = await _theme();
    theme.wideChannelPosts = true;
    await tester.pumpWidget(
      _harness(theme, isChannel: true, channelShowsAuthors: true),
    );
    await tester.pumpAndSettle();
    final available = tester.getSize(find.byType(Scaffold)).width;
    expect(_bubbleWidth(tester), lessThanOrEqualTo(available * 0.75 + 1));
  });

  testWidgets('flipping the switch relayouts the post live', (tester) async {
    final theme = await _theme();
    await tester.pumpWidget(_harness(theme, isChannel: true));
    await tester.pumpAndSettle();
    final narrow = _bubbleWidth(tester);
    theme.wideChannelPosts = true;
    await tester.pumpAndSettle();
    expect(_bubbleWidth(tester), greaterThan(narrow));
    theme.wideChannelPosts = false;
    await tester.pumpAndSettle();
    expect(_bubbleWidth(tester), narrow);
  });

  test('the choice survives a restart', () async {
    SharedPreferences.setMockInitialValues(const {'wideChannelPosts': true});
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    addTearDown(theme.dispose);
    expect(theme.wideChannelPosts, isTrue);
    theme.wideChannelPosts = false;
    expect(prefs.getBool('wideChannelPosts'), isFalse);
  });

  testWidgets('the settings row reads and writes the preference', (
    tester,
  ) async {
    final theme = await _theme();
    final prefs = await SharedPreferences.getInstance();
    final icons = AppIconController(prefs);
    final accounts = AccountStore(prefs);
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
          theme: ThemeData(extensions: [AppColors.light]),
          locale: const Locale('en'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: const ChatViewAppearanceSettingsView(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final row = find.byKey(const ValueKey('appearance-wide-channel-posts'));
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);
    final toggle = find.descendant(of: row, matching: find.byType(AppSwitch));
    expect(tester.widget<AppSwitch>(toggle).value, isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(theme.wideChannelPosts, isTrue);
  });
}
