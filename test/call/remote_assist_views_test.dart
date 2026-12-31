import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/call/desktop_call_media.dart';
import 'package:mithka/call/remote_assist/remote_assist_controller.dart';
import 'package:mithka/call/remote_assist/remote_assist_input.dart';
import 'package:mithka/call/remote_assist/remote_assist_protocol.dart';
import 'package:mithka/call/remote_assist/remote_assist_views.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka_call/mithka_call.dart';

import 'remote_assist_fakes.dart';

class _FakeVideo extends DesktopCallVideo {
  _FakeVideo(this.picture);
  final DesktopCallPicture picture;
  @override
  DesktopCallPicture? get value => picture;
}

class _FakeMedia implements DesktopCallMedia {
  _FakeMedia(this._video);
  final DesktopCallVideo _video;
  @override
  DesktopCallVideo video(String role) => _video;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<ui.Image> _image(WidgetTester tester, int width, int height) async =>
    (await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(Colors.teal, BlendMode.src);
      return recorder.endRecording().toImage(width, height);
    }))!;

void main() {
  late FakeSide ann;
  late FakeSide ben;
  late DesktopCallVideo video;

  Future<void> pump(WidgetTester tester, FakeSide side) async {
    tester.view
      ..physicalSize = const Size(1200, 844)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    video = _FakeVideo(DesktopCallPicture(await _image(tester, 1200, 800), 0));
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
        // Above the navigator, as in the app: no overlay to lean on.
        builder: (_, _) => RemoteAssistLayer(
          controller: side.controller,
          media: _FakeMedia(video),
        ),
        home: const SizedBox(),
      ),
    );
  }

  /// Runs the peers' messages and timers, then draws.
  Future<void> settleUi(WidgetTester tester, [int ms = 60]) async {
    // Work hops between the test's fake clock and real isolates.
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(() => settle(ms ~/ 4));
      await tester.pump();
    }
  }

  setUp(() {
    (ann, ben) = fakePair();
  });
  tearDown(() {
    ann.dispose();
    ben.dispose();
  });

  Future<void> ask(WidgetTester tester, RemoteAssistMode mode) async {
    await tester.runAsync(() async {
      ann.controller.plan(2, mode);
      await settle();
    });
  }

  final allow = find.byKey(const ValueKey('remote-assist-allow'));
  final decline = find.byKey(const ValueKey('remote-assist-decline'));

  testWidgets('Allow ignores a click meant for what was underneath', (
    tester,
  ) async {
    await pump(tester, ben);
    await ask(tester, RemoteAssistMode.control);
    await settleUi(tester);
    expect(find.textContaining('Peer 1 wants to control'), findsOneWidget);
    await tester.tap(allow);
    await settleUi(tester);
    expect(ben.phase, RemoteAssistPhase.incoming);
    expect(ben.link.sharing, isFalse);

    await tester.pump(const Duration(seconds: 1));
    await tester.tap(allow);
    await settleUi(tester);
    expect(ben.phase, RemoteAssistPhase.active);
    expect(
      find.byKey(const ValueKey('remote-assist-host-banner')),
      findsOneWidget,
    );
    expect(find.text('Peer 1 is controlling this computer'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('remote-assist-bar-stop')));
    await settleUi(tester);
    expect(ben.session, isNull);
    expect(ben.link.sharing, isFalse);
  });

  testWidgets('Escape declines a request and cancels a wait', (tester) async {
    await pump(tester, ben);
    await ask(tester, RemoteAssistMode.control);
    await settleUi(tester);
    expect(allow, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleUi(tester);
    expect(ben.session, isNull);
    expect(ben.link.sharing, isFalse);

    await pump(tester, ann);
    await settleUi(tester);
    ann.controller.dismissFailure();
    await ask(tester, RemoteAssistMode.control);
    await settleUi(tester);
    expect(ann.phase, RemoteAssistPhase.waiting);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleUi(tester);
    expect(ann.session, isNull);
  });

  testWidgets('Decline always works and shares nothing', (tester) async {
    await pump(tester, ben);
    await ask(tester, RemoteAssistMode.control);
    await settleUi(tester);
    await tester.tap(decline);
    await settleUi(tester);
    expect(ben.session, isNull);
    expect(ann.controller.failure, RemoteAssistFailure.refused);
  });

  testWidgets('trusting a contact needs a real password, typed twice', (
    tester,
  ) async {
    await pump(tester, ben);
    await ask(tester, RemoteAssistMode.control);
    await settleUi(tester);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byKey(const ValueKey('remote-assist-always')));
    await tester.pump();
    Finder field(String key) => find.descendant(
      of: find.byKey(ValueKey(key)),
      matching: find.byType(TextField),
    );
    final first = field('remote-assist-new-password');
    final second = field('remote-assist-repeat-password');
    expect(tester.widget<TextField>(first).obscureText, isTrue);

    await tester.enterText(first, 'short');
    await tester.enterText(second, 'short');
    await tester.tap(allow);
    await tester.pump();
    expect(find.text('Use at least 8 characters.'), findsOneWidget);

    await tester.enterText(first, 'long enough');
    await tester.enterText(second, 'long enouth');
    await tester.tap(allow);
    await tester.pump();
    expect(find.text('The passwords don’t match.'), findsOneWidget);
    expect(ben.trust.find(2, 1), isNull);
    expect(ben.link.sharing, isFalse);

    await tester.enterText(second, 'long enough');
    await tester.tap(allow);
    await settleUi(tester, 300);
    expect(ben.phase, RemoteAssistPhase.active);
    expect(ben.trust.find(2, 1), isNotNull);
  });

  testWidgets('a password that cannot be stored allows nothing', (
    tester,
  ) async {
    ben.vault.broken = true;
    await pump(tester, ben);
    await ask(tester, RemoteAssistMode.control);
    await settleUi(tester);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byKey(const ValueKey('remote-assist-always')));
    await tester.pump();
    for (final field in tester.widgetList<TextField>(find.byType(TextField))) {
      field.controller!.text = 'long enough';
    }
    await tester.tap(allow);
    await settleUi(tester, 300);
    expect(find.byKey(const ValueKey('remote-assist-error')), findsOneWidget);
    expect(ben.phase, RemoteAssistPhase.incoming);
    expect(ben.link.sharing, isFalse);
  });

  testWidgets('without the screen permission there is nothing to allow', (
    tester,
  ) async {
    ben.link.permissions[CallPermission.screen] = CallPermissionState.denied;
    await pump(tester, ben);
    await ask(tester, RemoteAssistMode.control);
    await settleUi(tester);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(allow);
    await settleUi(tester);
    expect(ben.phase, RemoteAssistPhase.incoming);
    await tester.tap(find.text('Open System Settings'));
    expect(ben.link.requested, [CallPermission.screen]);
  });

  testWidgets('without the input permission it can still be watched', (
    tester,
  ) async {
    ben.link.permissions[CallPermission.input] = CallPermissionState.denied;
    await pump(tester, ben);
    await ask(tester, RemoteAssistMode.control);
    await settleUi(tester);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(allow);
    await settleUi(tester);
    expect(ben.phase, RemoteAssistPhase.active);
    expect(ann.session!.controlEnabled, isFalse);
    expect(find.text('Peer 1 is viewing this computer'), findsOneWidget);
  });

  testWidgets('says that the system asks too, where it does', (tester) async {
    const note = ValueKey('remote-assist-system-asks');
    await pump(tester, ben);
    await ask(tester, RemoteAssistMode.control);
    await settleUi(tester);
    expect(find.byKey(note), findsNothing);
    await tester.tap(find.byKey(const ValueKey('remote-assist-decline')));
    await settleUi(tester);
    ann.controller.dismissFailure();
    ben.link.systemPicksScreen = true;
    await ask(tester, RemoteAssistMode.control);
    await settleUi(tester);
    expect(find.byKey(note), findsOneWidget);
    // Watching needs no input, so there is nothing to add.
    await tester.tap(find.byKey(const ValueKey('remote-assist-allow-input')));
    await tester.pump();
    expect(find.byKey(note), findsNothing);
  });

  testWidgets('the asking side enters the password it was given', (
    tester,
  ) async {
    await tester.runAsync(
      () => ben.trust.setPassword(
        accountUserId: 2,
        peerUserId: 1,
        peerName: 'Ann',
        password: 'long enough',
      ),
    );
    await pump(tester, ann);
    await ask(tester, RemoteAssistMode.control);
    await settleUi(tester);
    final field = find.byType(TextField);
    await tester.enterText(field, 'not this one');
    await tester.tap(find.byKey(const ValueKey('remote-assist-connect')));
    await settleUi(tester, 300);
    expect(find.text('Wrong password. Attempts left: 4'), findsOneWidget);
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    await tester.enterText(field, 'long enough');
    await tester.tap(find.byKey(const ValueKey('remote-assist-connect')));
    await settleUi(tester, 300);
    expect(ann.phase, RemoteAssistPhase.active);
    expect(find.byType(RemoteScreenView), findsOneWidget);
  });

  testWidgets('mouse and keyboard reach the other computer in order', (
    tester,
  ) async {
    await pump(tester, ann);
    await ask(tester, RemoteAssistMode.control);
    await tester.runAsync(() async {
      await ben.controller.allow(control: true);
      await settle();
    });
    await tester.pump();
    await tester.pump();

    // The picture fills 1200x800 under a 44 pt toolbar.
    final mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await mouse.addPointer(location: const Offset(600, 444));
    await mouse.down(const Offset(600, 444));
    await tester.pump();
    await mouse.up();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyA);
    await settleUi(tester);

    final buttons = ben.input.events.whereType<RemotePointerButton>().toList();
    expect(buttons.map((event) => (event.button, event.down)), [
      (1, true),
      (1, false),
    ]);
    expect(buttons.first.x, closeTo(remoteAssistCoordinateScale / 2, 60));
    expect(buttons.first.y, closeTo(remoteAssistCoordinateScale / 2, 60));
    final keys = ben.input.events.whereType<RemoteKey>().toList();
    expect(keys.map((event) => (event.usage, event.down)), [
      (PhysicalKeyboardKey.keyA.usbHidUsage, true),
      (PhysicalKeyboardKey.keyA.usbHidUsage, false),
    ]);

    // A paused host says so here, and nothing more is sent.
    ben.input.events.clear();
    ben.controller.setControlEnabled(false);
    await settleUi(tester);
    expect(find.byKey(const ValueKey('remote-screen-note')), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyB);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyB);
    await settleUi(tester);
    expect(ben.input.events, isEmpty);
    await mouse.removePointer();
  });

  group('RemoteInputEncoder', () {
    late List<List<RemoteInputEvent>> sent;
    late RemoteInputEncoder encoder;
    setUp(() {
      sent = [];
      encoder = RemoteInputEncoder((events) {
        sent.add(events);
        return true;
      });
    });
    tearDown(() => encoder.dispose());
    List<Object?> flat() => [
      for (final batch in sent)
        for (final event in batch) event.toJson(),
    ];

    test('merges moves but never past a click', () {
      encoder
        ..pointer((1, 1), 0)
        ..pointer((2, 2), 0)
        ..pointer((3, 3), kPrimaryButton)
        ..pointer((4, 4), kPrimaryButton)
        ..pointer((5, 5), kPrimaryButton)
        ..pointer((6, 6), 0);
      expect(flat(), [
        ['m', 2, 2],
        ['b', 0, 1, 3, 3],
        ['m', 5, 5],
        ['b', 0, 0, 6, 6],
      ]);
    });

    test('letting go of Command lets go of the keys it hid', () {
      final meta = PhysicalKeyboardKey.metaLeft.usbHidUsage;
      final shift = PhysicalKeyboardKey.shiftLeft.usbHidUsage;
      final c = PhysicalKeyboardKey.keyC.usbHidUsage;
      encoder
        ..key(shift, true)
        ..key(meta, true)
        ..key(c, true)
        ..key(meta, false);
      expect(flat().skip(3), [
        ['k', c, 0],
        ['k', meta, 0],
      ]);
      // The real key-up, if one still comes, is not repeated.
      encoder.key(c, false);
      expect(flat(), hasLength(5));
    });

    test('releases everything once, and only when something is held', () {
      encoder.releaseAll();
      expect(sent, isEmpty);
      encoder
        ..key(PhysicalKeyboardKey.keyC.usbHidUsage, true)
        ..releaseAll()
        ..releaseAll();
      expect(flat().last, ['r']);
      expect(flat(), hasLength(2));
    });

    test('maps through the letterbox', () {
      // 200x100 in a 200x200 view: bars of 50 above and below.
      (int, int)? at(double x, double y, {bool clamp = false}) =>
          RemoteInputEncoder.project(
            Offset(x, y),
            const Size(200, 200),
            const Size(200, 100),
            clamp: clamp,
          );
      expect(at(0, 50), (0, 0));
      expect(at(200, 150), (65535, 65535));
      expect(at(100, 20), isNull);
      expect(at(100, 20, clamp: true), (32768, 0));
    });

    test('knows this system’s code for ordinary keys', () {
      for (final key in [
        PhysicalKeyboardKey.keyA,
        PhysicalKeyboardKey.enter,
        PhysicalKeyboardKey.arrowLeft,
        PhysicalKeyboardKey.metaLeft,
        PhysicalKeyboardKey.shiftRight,
      ]) {
        expect(hostKeyCode(key.usbHidUsage), isNotNull, reason: '$key');
      }
      expect(hostKeyCode(0x12345678), isNull);
      if (defaultTargetPlatform == TargetPlatform.macOS) {
        expect(hostKeyCode(PhysicalKeyboardKey.keyA.usbHidUsage), 0);
      }
    });
  });
}
