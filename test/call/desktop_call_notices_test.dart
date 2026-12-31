import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/call/call_manager.dart';
import 'package:mithka/call/call_screen.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka_call/mithka_call.dart';

import 'desktop_call_manager_test.dart' show FakeDesktopEngine;

class _RefusedMicrophone extends FakeDesktopEngine {
  @override
  CallPermissionState permission(CallPermission kind) =>
      kind == CallPermission.microphone
      ? CallPermissionState.denied
      : CallPermissionState.granted;
}

void main() {
  Future<CallManager> pump(
    WidgetTester tester,
    FakeDesktopEngine engine,
  ) async {
    final calls = CallManager(engine: engine);
    addTearDown(calls.dispose);
    calls.call = ActiveCall(
      callId: 5,
      peerUserId: 9,
      isOutgoing: true,
      isVideo: false,
      phase: CallPhase.active,
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: const [AppLocalizations.delegate],
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData(extensions: [AppColors.light]),
        home: CallScreen(manager: calls),
      ),
    );
    return calls;
  }

  const mac = TargetPlatformVariant({TargetPlatform.macOS});
  final notice = find.byKey(const Key('callMicrophoneDenied'));

  testWidgets('a call without the microphone says so', (tester) async {
    final engine = _RefusedMicrophone();
    await pump(tester, engine);
    expect(notice, findsOneWidget);
    await tester.tap(notice);
    expect(engine.log, contains('settings microphone'));
    await tester.pumpWidget(const SizedBox());
  }, variant: mac);

  testWidgets('the camera button says why it stays off', (tester) async {
    final engine = FakeDesktopEngine()..cameraCount = 0;
    final calls = await pump(tester, engine);
    expect(notice, findsNothing);
    await tester.tap(find.text('Enable video'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Camera unavailable'), findsOneWidget);
    expect(calls.isVideoEnabled, isFalse);
    await tester.pumpWidget(const SizedBox());
  }, variant: mac);
}
