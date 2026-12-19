// A music message offers "Add to profile music" for Premium accounts (the
// track is saved through addProfileAudio); non-Premium keeps only the
// playlist action.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/messages/message_action_menu.dart';
import 'package:mithka/chat/stickers/emoji_store.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/ai_translation/translation_controller.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/l10n_fixtures.dart';

void main() {
  setUpAll(() => L10nFixtures.load().install());

  ChatMessage musicMessage() => ChatMessage(
    id: 1,
    isOutgoing: false,
    text: '',
    date: 1700000000,
    chatId: 100,
    contentType: 'messageAudio',
    music: MessageMusic(
      title: 'Track',
      performer: 'Artist',
      file: TdFileRef(id: 9001),
      duration: 200,
    ),
  );

  Future<void> pumpMenu(WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({});
    final translation = TranslationController(
      await SharedPreferences.getInstance(),
    );
    addTearDown(translation.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<TranslationController>.value(
        value: translation,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          theme: ThemeData(extensions: [AppColors.light]),
          home: Scaffold(
            body: Center(
              child: MessageActionMenu(
                message: musicMessage(),
                isPinned: false,
                layout: MessageActionMenuLayout.vertical,
                onSelect: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    debugDefaultTargetPlatformOverride = null;
  }

  testWidgets('Premium music message offers add-to-profile-music', (
    tester,
  ) async {
    EmojiStore.shared.isPremium = true;
    addTearDown(() => EmojiStore.shared.isPremium = false);
    await pumpMenu(tester);
    expect(
      find.byKey(const ValueKey('message-action-addToProfileMusic')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('message-action-addToPlaylist')),
      findsOneWidget,
    );
    while (tester.takeException() != null) {}
  });

  testWidgets('non-Premium music message hides add-to-profile-music', (
    tester,
  ) async {
    EmojiStore.shared.isPremium = false;
    await pumpMenu(tester);
    expect(
      find.byKey(const ValueKey('message-action-addToProfileMusic')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('message-action-addToPlaylist')),
      findsOneWidget,
    );
    while (tester.takeException() != null) {}
  });
}
