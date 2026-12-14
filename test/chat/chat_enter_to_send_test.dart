import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/chat_view_model.dart';
import 'package:mithka/chat/composer/chat_input_bar.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/theme/app_theme.dart';

class _EnterToSendViewModel extends ChatViewModel {
  _EnterToSendViewModel()
    : super(chatId: 1, title: 'Test', markReadOnOpen: false);

  final sentTexts = <String>[];

  @override
  void sendTyping() {}

  @override
  void setDraft(
    String value, {
    String? formattedText,
    List<Map<String, dynamic>> entities = const [],
  }) {
    draft = value;
  }

  @override
  Future<bool> prepareMessageSend() async => true;

  @override
  Future<bool> currentUserIsPremium() async => true;

  @override
  Future<bool> sendFormatted(
    String text,
    List<Map<String, dynamic>> entities,
  ) async {
    sentTexts.add(text);
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Android IME fallback accepts only an unmodified terminal newline', () {
    const oldValue = TextEditingValue(
      text: 'hello',
      selection: TextSelection.collapsed(offset: 5),
    );
    const terminalNewline = TextEditingValue(
      text: 'hello\n',
      selection: TextSelection.collapsed(offset: 6),
    );

    for (final altPressed in [true, false]) {
      expect(
        isComposerImeEnterFallback(
          oldValue,
          terminalNewline,
          shiftPressed: false,
          controlPressed: false,
          altPressed: altPressed,
          metaPressed: !altPressed,
        ),
        isFalse,
      );
    }

    expect(
      isComposerImeEnterFallback(
        oldValue,
        terminalNewline,
        shiftPressed: false,
        controlPressed: false,
      ),
      isTrue,
    );
    expect(
      isComposerImeEnterFallback(
        oldValue,
        terminalNewline,
        shiftPressed: true,
        controlPressed: false,
      ),
      isFalse,
    );
    expect(
      isComposerImeEnterFallback(
        oldValue,
        terminalNewline,
        shiftPressed: false,
        controlPressed: true,
      ),
      isFalse,
    );
    expect(
      isComposerImeEnterFallback(
        oldValue,
        const TextEditingValue(
          text: 'hello\nworld',
          selection: TextSelection.collapsed(offset: 11),
        ),
        shiftPressed: false,
        controlPressed: false,
      ),
      isFalse,
    );
  });

  testWidgets('enabled Android composer handles an IME newline fallback once', (
    tester,
  ) async {
    final vm = await _pumpComposer(tester, enterToSend: true);
    final field = find.byType(TextField);

    await tester.tap(field);
    await tester.enterText(field, 'hello');
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'hello\n',
        selection: TextSelection.collapsed(offset: 6),
      ),
    );
    await tester.pump();

    expect(vm.sentTexts, ['hello']);
    expect(tester.widget<TextField>(field).controller?.text, isEmpty);
  });

  testWidgets('enabled physical Enter sends but Ctrl-Enter does not', (
    tester,
  ) async {
    final vm = await _pumpComposer(tester, enterToSend: true);
    final field = find.byType(TextField);

    await tester.tap(field);
    await tester.enterText(field, 'first');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(vm.sentTexts, ['first']);

    await tester.enterText(field, 'second');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(vm.sentTexts, ['first']);
    expect(tester.widget<TextField>(field).controller?.text, 'second\n');
  });

  final macOS = TargetPlatformVariant.only(TargetPlatform.macOS);
  for (final enterToSend in [false, true]) {
    testWidgets('macOS send and newline keys with enterToSend=$enterToSend', (
      tester,
    ) async {
      final vm = await _pumpComposer(tester, enterToSend: enterToSend);
      final field = find.byType(TextField);
      final input = tester.widget<TextField>(field);

      await tester.enterText(field, 'right');
      await _pressEnter(tester, [LogicalKeyboardKey.metaRight]);
      expect(vm.sentTexts, ['right']);
      expect(input.controller!.text, isEmpty);
      expect(input.focusNode!.hasFocus, isTrue);

      await tester.enterText(field, 'left');
      await _pressEnter(tester, [LogicalKeyboardKey.metaLeft]);
      expect(vm.sentTexts, ['right', 'left']);

      await tester.enterText(field, 'keypad');
      await _pressEnter(tester, [
        LogicalKeyboardKey.metaRight,
      ], key: LogicalKeyboardKey.numpadEnter);
      expect(vm.sentTexts, ['right', 'left', 'keypad']);

      await tester.enterText(field, 'line');
      await _pressEnter(tester, [
        if (enterToSend) LogicalKeyboardKey.controlLeft,
      ]);
      expect(input.controller!.text, 'line\n');
      expect(vm.sentTexts, ['right', 'left', 'keypad']);
      await tester.enterText(field, 'send');
      await _pressEnter(tester, [
        if (!enterToSend) LogicalKeyboardKey.controlLeft,
      ]);
      expect(vm.sentTexts, ['right', 'left', 'keypad', 'send']);
    }, variant: macOS);
  }

  testWidgets('macOS Command-Enter ignores repeats and empty drafts', (
    tester,
  ) async {
    final vm = await _pumpComposer(tester, enterToSend: false);
    final field = find.byType(TextField);
    await tester.enterText(field, '  ');
    await _pressEnter(tester, [LogicalKeyboardKey.metaRight]);
    expect(vm.sentTexts, isEmpty);

    await tester.enterText(field, 'first');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaRight);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.enterText(field, 'next');
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaRight);
    await tester.pump();
    expect(vm.sentTexts, ['first']);
    expect(tester.widget<TextField>(field).controller!.text, 'next');
  }, variant: macOS);

  testWidgets('macOS Command-Enter requires focus and no extra modifiers', (
    tester,
  ) async {
    final vm = await _pumpComposer(tester, enterToSend: true);
    final field = find.byType(TextField);
    await tester.enterText(field, 'draft');
    for (final extra in [
      LogicalKeyboardKey.shiftLeft,
      LogicalKeyboardKey.altLeft,
      LogicalKeyboardKey.controlLeft,
    ]) {
      await _pressEnter(tester, [LogicalKeyboardKey.metaRight, extra]);
      expect(vm.sentTexts, isEmpty);
    }
    final input = tester.widget<TextField>(field);
    input.focusNode!.unfocus();
    await tester.pump();
    await _pressEnter(tester, [LogicalKeyboardKey.metaRight]);
    expect(input.focusNode!.hasFocus, isFalse);
    expect(input.controller!.text, 'draft');
    expect(vm.sentTexts, isEmpty);
  }, variant: macOS);

  testWidgets(
    'Meta-Enter does not send outside macOS',
    (tester) async {
      final vm = await _pumpComposer(tester, enterToSend: true);
      final field = find.byType(TextField);
      await tester.enterText(field, 'draft');
      await _pressEnter(tester, [LogicalKeyboardKey.metaRight]);
      expect(vm.sentTexts, isEmpty);
      expect(tester.widget<TextField>(field).controller!.text, 'draft');
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets('desktop Enter never sends an active IME composition', (
    tester,
  ) async {
    final vm = await _pumpComposer(tester, enterToSend: true);
    final field = find.byType(TextField);
    final controller = tester.widget<TextField>(field).controller!;

    await tester.tap(field);
    controller.value = const TextEditingValue(
      text: '候補',
      selection: TextSelection.collapsed(offset: 2),
      composing: TextRange(start: 0, end: 2),
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await _pressEnter(tester, [LogicalKeyboardKey.metaRight]);
    expect(vm.sentTexts, isEmpty);
    expect(controller.text, '候補');

    controller.value = const TextEditingValue(
      text: '候補',
      selection: TextSelection.collapsed(offset: 2),
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(vm.sentTexts, ['候補']);
  }, variant: macOS);
}

Future<void> _pressEnter(
  WidgetTester tester,
  List<LogicalKeyboardKey> modifiers, {
  LogicalKeyboardKey key = LogicalKeyboardKey.enter,
}) async {
  for (final modifier in modifiers) {
    await tester.sendKeyDownEvent(modifier);
  }
  await tester.sendKeyEvent(key);
  for (final modifier in modifiers.reversed) {
    await tester.sendKeyUpEvent(modifier);
  }
  await tester.pump();
}

Future<_EnterToSendViewModel> _pumpComposer(
  WidgetTester tester, {
  required bool enterToSend,
}) async {
  final vm = _EnterToSendViewModel();
  addTearDown(vm.dispose);
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      theme: ThemeData(extensions: [AppColors.light]),
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: ChatInputBar(
            vm: vm,
            enterToSend: enterToSend,
            quickRepliesEnabled: false,
            onStartCall: (_) {},
            onMessageSent: () {},
          ),
        ),
      ),
    ),
  );
  return vm;
}
