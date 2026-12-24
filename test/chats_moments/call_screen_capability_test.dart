import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/call/call_manager.dart';
import 'package:mithka/call/call_media_engine.dart';
import 'package:mithka/call/call_screen.dart';

/// Retained focused regression from the removed `call_screen_test.dart` suite
/// (master pruned it during the test reduction): the native video surface is a
/// tgcalls engine capability, not a property of the mobile form factor. On a
/// mobile host whose engine is unavailable (HarmonyOS today) the placeholder
/// glyph must stay instead of mounting a platform view nothing renders into.
void main() {
  testWidgets(
    'a mobile host without the call engine keeps the placeholder view',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final manager = CallManager(engine: NoopCallMediaEngine());
      addTearDown(manager.dispose);

      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        manager.call = ActiveCall(
          callId: 50,
          peerUserId: 13,
          peerName: 'Capability contact',
          isOutgoing: true,
          isVideo: true,
          phase: CallPhase.active,
          startedAt: DateTime.now(),
        );
        manager.isVideoEnabled = true;

        await tester.pumpWidget(
          MaterialApp(
            home: AnimatedBuilder(
              animation: manager,
              builder: (context, child) => CallScreen(manager: manager),
            ),
          ),
        );

        expect(manager.supportsMediaCalls, isFalse);
        // Local preview falls back to the glyph instead of a platform view.
        expect(find.byKey(const Key('callLocalPreview')), findsOneWidget);
        expect(find.byType(AndroidView), findsNothing);
        expect(find.byType(UiKitView), findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets('a screen reader can bring faded call controls back', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final manager = CallManager(engine: NoopCallMediaEngine());
    addTearDown(manager.dispose);
    manager
      ..call = ActiveCall(
        callId: 51,
        peerUserId: 13,
        peerName: 'Capability contact',
        isOutgoing: true,
        isVideo: true,
        phase: CallPhase.active,
        startedAt: DateTime.now(),
      )
      ..isVideoEnabled = true;

    Future<void> pump({required bool screenReader}) => tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(accessibleNavigation: screenReader),
          child: CallScreen(key: ValueKey(screenReader), manager: manager),
        ),
      ),
    );
    double opacity() => tester
        .widget<AnimatedOpacity>(find.byKey(const Key('callControlsOverlay')))
        .opacity;
    final showControls = find.semantics.byLabel('Show call controls');

    await pump(screenReader: false);
    expect(showControls, findsNothing);
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(seconds: 1));
    expect(opacity(), 0);
    expect(showControls, findsOneWidget);
    tester.semantics.tap(showControls);
    await tester.pump();
    expect(opacity(), 1);
    expect(showControls, findsNothing);

    await pump(screenReader: true);
    await tester.pump(const Duration(seconds: 4));
    expect(opacity(), 1);
    await tester.pumpWidget(const SizedBox());
    semantics.dispose();
  });
}
