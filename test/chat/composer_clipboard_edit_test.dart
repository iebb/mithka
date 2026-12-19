import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image_lib;
import 'package:mithka/app/desktop/desktop_image_preview_window.dart';
import 'package:mithka/chat/chat_view_model.dart';
import 'package:mithka/chat/composer/chat_input_bar.dart';
import 'package:mithka/chat/composer/message_send_options.dart';
import 'package:mithka/chat/composer/outgoing_attachment.dart';
import 'package:mithka/chat/media/image_edit_view.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/platform/desktop_clipboard_images.dart';
import 'package:mithka/platform/image_text_recognition.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ClipboardViewModel extends ChatViewModel {
  _ClipboardViewModel()
    : super(chatId: 1, title: 'Test', markReadOnOpen: false);

  List<OutgoingAttachment> sent = [];
  String sentCaption = '';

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
  Future<bool> sendAttachments(
    List<OutgoingAttachment> attachments, {
    String caption = '',
    List<Map<String, dynamic>> captionEntities = const [],
    MessageSendConfiguration sendConfiguration =
        const MessageSendConfiguration(),
  }) async {
    sent = attachments;
    sentCaption = caption;
    return true;
  }
}

void main() {
  late Directory directory;
  setUp(() {
    directory = Directory.systemTemp.createTempSync('mithka-masks-');
    addTearDown(() => directory.deleteSync(recursive: true));
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(paths, (_) async => directory.path);
    addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
  });

  if (const bool.fromEnvironment('MITHKA_OHOS')) {
    testWidgets(
      'HarmonyOS paste replaces selected text once and stages a bitmap',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final vm = _ClipboardViewModel();
        addTearDown(vm.dispose);
        const channel = MethodChannel('mithka/ohos_media');
        final messenger = tester.binding.defaultBinaryMessenger;
        final calls = <MethodCall>[];
        Object? value = '  pasted 雪  ';
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method != 'paste') return null;
          calls.add(call);
          if (value is PlatformException) throw value;
          return value;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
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
            theme: ThemeData(
              platform: TargetPlatform.android,
              extensions: [AppColors.light],
            ),
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: ChatInputBar(
                  vm: vm,
                  enterToSend: true,
                  quickRepliesEnabled: false,
                  onStartCall: (_) {},
                  onMessageSent: () {},
                ),
              ),
            ),
          ),
        );
        final field = find.byType(TextField);
        await tester.enterText(field, 'before OLD after');
        final controller = tester.widget<TextField>(field).controller!;
        controller.selection = const TextSelection(
          baseOffset: 7,
          extentOffset: 10,
        );
        expect(calls, isEmpty);
        Future<void> paste() async {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
          await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
          await tester.pump();
        }

        final editable = tester.state<EditableTextState>(
          find.byType(EditableText),
        );
        editable.showToolbar();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Paste'));
        await tester.pump();
        expect(calls.single.arguments, {'allowImage': true});
        expect(controller.text, 'before   pasted 雪   after');
        expect(controller.selection.isCollapsed, isTrue);
        value = null;
        await paste();
        expect(calls, hasLength(2));
        expect(controller.text, 'before   pasted 雪   after');
        value = PlatformException(code: 'unavailable');
        await paste();
        expect(controller.text, 'before   pasted 雪   after');
        value = image_lib.encodePng(image_lib.Image(width: 24, height: 12));
        await paste();
        final thumbnail = find.byKey(const ValueKey('clipboardAttachment-0'));
        await _pumpUntil(tester, () => thumbnail.evaluate().isNotEmpty);
        expect(calls, hasLength(4));
        expect(vm.sent, isEmpty);
        expect(controller.text, 'before   pasted 雪   after');
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'recognized private lines become undoable solid masks on export',
    (tester) async {
      const channel = MethodChannel('mithka/clipboard');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'recognizeText');
        return [
          {
            'text': 'user@example.com',
            'left': .1,
            'top': .2,
            'right': .9,
            'bottom': .3,
          },
          {'text': 'Hello', 'left': .1, 'top': .7, 'right': .9, 'bottom': .8},
        ];
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final file = File('${directory.path}/mask.png')
        ..writeAsBytesSync(
          image_lib.encodePng(
            image_lib.Image(width: 300, height: 300)
              ..clear(image_lib.ColorRgb8(255, 255, 255)),
          ),
        );
      await tester.pumpWidget(
        DesktopImagePreviewWindowApp(
          arguments: DesktopImagePreviewWindowArguments(
            title: 'Preview',
            localeTag: 'en',
            dark: true,
            items: [DesktopImagePreviewItemArguments(path: file.path)],
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('desktop-image-preview-ocr')));
      await _pumpUntil(
        tester,
        () => find.textContaining('user@example.com').evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Close window'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('desktop-image-preview-edit')),
      );
      final canvas = find.byKey(const ValueKey('imageEditCanvas'));
      await _pumpUntil(tester, () => canvas.evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Obscure'));
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('Mask sensitive text'));
      await tester.pump();
      await _pumpUntil(
        tester,
        () => find.textContaining('Check the masks').evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Undo'));
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('Redo'));
      await tester.pump();
      await tester.tap(find.text('Done'));
      await _pumpUntil(tester, () => canvas.evaluate().isEmpty);
      await tester.pumpAndSettle();
      final edited =
          tester.widget<Image>(find.byType(Image)).image as FileImage;
      final png = image_lib.decodePng(edited.file.readAsBytesSync())!;
      expect(png.getPixel(130, 75).r, 0);
      expect(png.getPixel(130, 225).r, 255);
    },
    skip: !ImageTextRecognition.supported,
  );

  testWidgets(
    'touch editor pinches, moves and resizes regions without painting controls',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(340, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final source = image_lib.Image(width: 340, height: 340)
        ..clear(image_lib.ColorRgb8(255, 255, 255));
      final file = File('${directory.path}/touch.png')
        ..writeAsBytesSync(image_lib.encodePng(source));
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          locale: const Locale('en'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          theme: ThemeData(extensions: [AppColors.light]),
          home: const SizedBox.shrink(),
        ),
      );
      final result = navigator.currentState!.push<ImageEditResult>(
        PageRouteBuilder(
          pageBuilder: (_, _, _) =>
              ImageEditView(sourcePath: file.path, initialCaption: 'Caption'),
        ),
      );
      final canvas = find.byKey(const ValueKey('imageEditCanvas'));
      await _pumpUntil(tester, () => canvas.evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      Future<void> tool(String name) async {
        await tester.tap(find.text(name));
        await tester.pump();
      }

      Future<void> action(String label) async {
        await tester.tap(find.bySemanticsLabel(label));
        await tester.pump();
      }

      final origin = tester.getCenter(canvas) - const Offset(170, 170);
      Offset point(double x, double y) => origin + Offset(x, y);
      await tool('Brush');
      final left = await tester.startGesture(point(120, 170), pointer: 10);
      final right = await tester.startGesture(point(220, 170), pointer: 11);
      await left.moveTo(point(70, 170));
      await right.moveTo(point(270, 170));
      await left.up();
      await right.up();
      await tester.pump();
      await tool('Move');
      expect(find.text('200%'), findsOneWidget);
      await tool('200%');
      await tool('Obscure');
      await action('Area');
      await tester.dragFrom(point(30, 30), const Offset(80, 60));
      await tester.pump();
      await tool('Move');
      await tester.dragFrom(point(70, 60), const Offset(80, 30));
      await tester.pump();
      await tester.dragFrom(point(190, 120), const Offset(60, 30));
      await tester.pump();
      await action('Remove');
      await action('Undo');
      await action('Redo');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      await tool('Number');
      await tester.tapAt(point(70, 240));
      await tester.pump();
      await tool('Box');
      await action('Ellipse');
      await tester.dragFrom(point(140, 205), const Offset(90, 80));
      await tester.pump();
      await tool('Brush');
      await action('Highlighter');
      await tester.dragFrom(point(30, 315), const Offset(230, 0));
      await tester.pump();
      await tool('Crop');
      await tester.dragFrom(point(2, 2), const Offset(12, 12));
      await tester.pump();
      await action('Undo');
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Done'));
      await _pumpUntil(tester, () => canvas.evaluate().isEmpty);
      final edit = (await result)!;
      expect(edit.caption, 'Caption');
      final output = image_lib.decodePng(File(edit.path).readAsBytesSync())!;
      expect((output.width, output.height), (340, 340));
      expect(
        output.getPixel(70, 60).r,
        greaterThan(240),
        reason: 'old mask position is clear',
      );
      expect(
        output.getPixel(230, 140).r,
        lessThan(10),
        reason: 'resized area survives history',
      );
      expect(
        output.getPixel(120, 170).g,
        greaterThan(245),
        reason: 'pinch did not draw a dot',
      );
      expect(
        [for (var x = 54; x <= 86; x++) output.getPixel(x, 240).g],
        contains(lessThan(160)),
        reason: 'numbered callout',
      );
      expect(
        output.getPixel(185, 205).g,
        lessThan(180),
        reason: 'ellipse outline',
      );
      expect(
        output.getPixel(185, 245).g,
        greaterThan(240),
        reason: 'ellipse is hollow',
      );
      expect(
        output.getPixel(180, 315).g,
        inInclusiveRange(145, 220),
        reason: 'translucent highlighter',
      );
    },
    variant: TargetPlatformVariant.mobile(),
  );

  testWidgets(
    'annotation and mask pixels survive rotation and PNG export',
    (tester) async {
      // An edge partway through an 8px mosaic cell distinguishes blocks from blur.
      final source = image_lib.Image(width: 512, height: 384);
      image_lib.fillRect(
        source,
        x1: 0,
        y1: 0,
        x2: 251,
        y2: 383,
        color: image_lib.ColorRgb8(255, 255, 255),
      );
      final file = File('${directory.path}/edge.png')
        ..writeAsBytesSync(image_lib.encodePng(source));
      await tester.pumpWidget(
        DesktopImagePreviewWindowApp(
          arguments: DesktopImagePreviewWindowArguments(
            title: 'Image preview',
            localeTag: 'en',
            dark: true,
            items: [DesktopImagePreviewItemArguments(path: file.path)],
          ),
        ),
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey('desktop-image-preview-edit')),
      );
      final canvas = find.byKey(const ValueKey('imageEditCanvas'));
      await _pumpUntil(tester, () => canvas.evaluate().isNotEmpty);
      await tester.pumpAndSettle();

      Future<void> select(String name) async {
        await tester.tap(find.text(name));
        await tester.pumpAndSettle();
      }

      Offset point(double x, double y) {
        final area = tester.getRect(canvas);
        final scale =
            applyBoxFit(
              BoxFit.contain,
              const Size(512, 384),
              area.size,
            ).destination.width /
            512;
        return area.center + Offset(x - 256, y - 192) * scale;
      }

      Future<void> mark(double y) async {
        final start = point(100, y);
        await tester.dragFrom(start, point(408, y) - start);
        await tester.pump();
      }

      await select('Obscure');
      await mark(48);
      await select('Mosaic');
      await mark(120);
      await select('Blur');
      await mark(192);
      await mark(48);
      await select('Arrow');
      await mark(264);
      await select('Box');
      await tester.dragFrom(point(100, 300), point(200, 360) - point(100, 300));
      await tester.pump();
      await select('Text');
      await tester.tapAt(point(300, 300));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Note');
      await select('Add');
      await select('Brush');
      await mark(80);
      await tester.tap(find.bySemanticsLabel('Undo'));
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('Rotate'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await _pumpUntil(tester, () => canvas.evaluate().isEmpty);
      await tester.pumpAndSettle();
      final edited =
          tester.widget<Image>(find.byType(Image)).image as FileImage;
      expect(edited.file.path, isNot(file.path));
      final png = image_lib.decodePng(edited.file.readAsBytesSync())!;
      expect((png.width, png.height), (384, 512));
      image_lib.Pixel pixel(int x, int y) => png.getPixel(383 - y, x);
      expect(
        pixel(150, 48).r,
        lessThan(10),
        reason: 'solid cannot be uncovered by a later blur',
      );
      expect(pixel(249, 120).r, inInclusiveRange(80, 180));
      expect(pixel(254, 120).r, closeTo(pixel(249, 120).r, 10));
      expect(pixel(244, 120).r, greaterThan(240));
      expect(pixel(244, 192).r, inInclusiveRange(155, 235));
      expect(pixel(259, 192).r, inInclusiveRange(20, 100));
      expect(pixel(150, 264).g, lessThan(180));
      expect(pixel(150, 300).g, lessThan(180));
      expect(
        pixel(150, 80).g,
        greaterThan(245),
        reason: 'undo removes the last brush stroke',
      );
      expect([
        for (var y = 300; y < 340; y++)
          for (var x = 300; x < 380; x++) pixel(x, y).r,
      ], contains(greaterThan(100)));
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets(
    'pasted photos can be edited in place before sending the batch',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final bytes = image_lib.encodePng(
        image_lib.Image(width: 240, height: 120),
      );
      final pasted = [
        for (var i = 0; i < 3; i++)
          OutgoingAttachment(
            path: (File(
              '${directory.path}/$i.png',
            )..writeAsBytesSync(bytes)).path,
            kind: i == 2
                ? OutgoingAttachmentKind.animation
                : OutgoingAttachmentKind.photo,
            width: 240,
            height: 120,
          ),
      ];
      final vm = _ClipboardViewModel();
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
          theme: ThemeData(
            platform: TargetPlatform.windows,
            extensions: [AppColors.light],
          ),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: ChatInputBar(
                vm: vm,
                enterToSend: true,
                quickRepliesEnabled: false,
                onStartCall: (_) {},
                onMessageSent: () {},
                desktopClipboardAttachmentReader: (_) async =>
                    DesktopClipboardImageReadResult(
                      attachments: pasted,
                      availableImageCount: pasted.length,
                    ),
              ),
            ),
          ),
        ),
      );
      final field = find.byType(TextField);
      await tester.enterText(field, 'batch caption');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      final editor = find.byType(ImageEditView);
      final second = find.byKey(const ValueKey('clipboardAttachment-1'));
      await tester.tap(find.byKey(const ValueKey('clipboardAttachment-2')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(editor, findsNothing);
      Future<void> openEditor() async {
        await tester.tap(second);
        await tester.pump();
        await _pumpUntil(
          tester,
          () => find
              .descendant(
                of: editor,
                matching: find.byKey(const ValueKey('imageEditCanvas')),
              )
              .evaluate()
              .isNotEmpty,
        );
        await tester.pumpAndSettle();
        expect(tester.widget<ImageEditView>(editor).sourcePath, pasted[1].path);
      }

      await openEditor();
      expect(field, findsNothing);
      Navigator.of(tester.element(editor)).pop();
      await tester.pumpAndSettle();
      expect(File(pasted[1].path).existsSync(), isTrue);
      expect(vm.sent, isEmpty);
      await openEditor();
      await tester.tap(find.bySemanticsLabel('Rotate'));
      await _pumpUntil(tester, () => find.text('Done').evaluate().isNotEmpty);
      await tester.tap(find.text('Done'));
      await _pumpUntil(tester, () => !File(pasted[1].path).existsSync());
      await tester.pumpAndSettle();
      expect(vm.sent, isEmpty);
      expect(tester.widget<TextField>(field).controller!.text, 'batch caption');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(vm.sentCaption, 'batch caption');
      expect(vm.sent, hasLength(3));
      expect(vm.sent.first, same(pasted.first));
      expect(vm.sent.last, same(pasted.last));
      final edited = vm.sent[1];
      expect((edited.width, edited.height), (120, 240));
      expect(edited.fileName, endsWith('.png'));
      expect(File(edited.path).existsSync(), isTrue);
      expect(second, findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}

// Decoding and writing the edit both need real I/O between frames.
Future<void> _pumpUntil(WidgetTester tester, bool Function() ready) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
    if (ready()) return;
  }
  fail('Image edit did not finish');
}
