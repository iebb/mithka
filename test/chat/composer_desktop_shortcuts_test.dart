import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/chat_view_model.dart';
import 'package:mithka/chat/composer/chat_input_bar.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ViewModel extends ChatViewModel {
  _ViewModel() : super(chatId: 1, title: 'Test', markReadOnOpen: false);

  @override
  void sendTyping() {}
}

ChatMessage _message(int id, String text, {bool outgoing = true}) =>
    ChatMessage(
      id: id,
      text: text,
      isOutgoing: outgoing,
      date: 1,
      contentType: 'messageText',
    );

void main() {
  late _ViewModel vm;

  Future<TextEditingController> pump(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    vm = _ViewModel();
    addTearDown(vm.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: const [AppLocalizations.delegate],
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData(
          platform: defaultTargetPlatform,
          extensions: [AppColors.light],
        ),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: ListenableBuilder(
              listenable: vm,
              builder: (_, _) => ChatInputBar(
                vm: vm,
                enterToSend: true,
                quickRepliesEnabled: false,
                onStartCall: (_) {},
                onMessageSent: () {},
              ),
            ),
          ),
        ),
      ),
    );
    final field = find.byType(TextField);
    await tester.tap(field);
    await tester.pump();
    return tester.widget<TextField>(field).controller!;
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();
  }

  const mac = TargetPlatformVariant({TargetPlatform.macOS});

  testWidgets('Command-B formats the selection and only that', (tester) async {
    final controller = await pump(tester);
    await tester.enterText(find.byType(TextField), 'one two');
    controller.selection = const TextSelection.collapsed(offset: 3);
    await press(tester, LogicalKeyboardKey.keyB);
    expect((controller as dynamic).toFormatted().$2, isEmpty);

    controller.selection = const TextSelection(baseOffset: 4, extentOffset: 7);
    await press(tester, LogicalKeyboardKey.keyB);
    final entities = (controller as dynamic).toFormatted().$2 as List;
    expect(entities.single['offset'], 4);
    expect(entities.single['length'], 3);
    expect(entities.single['type']['@type'], 'textEntityTypeBold');
    expect(controller.text, 'one two');
    await tester.pump(const Duration(seconds: 2));
  }, variant: mac);

  testWidgets('Escape drops the reply and leaves the text', (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), 'draft');
    vm.setReply(_message(5, 'question', outgoing: false));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(vm.replyTo, isNull);
    expect(find.text('draft'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
  }, variant: mac);

  test('Up edits the newest text message of one\'s own', () {
    final model = _ViewModel();
    addTearDown(model.dispose);
    expect(model.newestOwnTextMessage, isNull);
    model.messages = [
      _message(1, 'old'),
      _message(3, 'mine'),
      _message(4, 'theirs', outgoing: false),
      _message(5, 'on its way')..isSending = true,
    ];
    expect(model.newestOwnTextMessage?.id, 3);
  });
}
