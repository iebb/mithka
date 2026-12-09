//
//  call_overlay_chrome_test.dart
//
//  A window that hides its native title bar floats its own caption buttons
//  over the page area, and the call overlay is painted underneath them. A
//  minimized group call's restore bubble therefore has to stay clear of that
//  row, so tapping the bubble restores the call instead of closing the window.
//

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/app/desktop/desktop_window_controls.dart';
import 'package:mithka/call/call_manager.dart';
import 'package:mithka/call/call_overlay_host.dart';
import 'package:mithka/call/group_call_controller.dart';
import 'package:mithka/components/settings_window_chrome.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:provider/provider.dart';

const _windowSize = Size(1080, 760);

Future<GroupCallController> _pump(
  WidgetTester tester, {
  required bool chrome,
}) async {
  tester.view.physicalSize = _windowSize;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final groups = GroupCallController();
  groups.session = ActiveGroupCall(
    chatId: 1,
    groupCallId: 2,
    title: 'Standup',
    isVideo: false,
    phase: GroupCallPhase.active,
    systemUuid: 'uuid',
  );
  groups.isMinimized = true;
  final calls = CallManager(groups: groups);
  addTearDown(calls.dispose);

  await tester.pumpWidget(
    ChangeNotifierProvider<CallManager>.value(
      value: calls,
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
        home: Scaffold(
          body: Stack(
            children: [
              if (chrome)
                const SettingsWindowChrome(child: GlobalCallOverlayHost())
              else
                const GlobalCallOverlayHost(),
              if (chrome)
                const Positioned(
                  top: 0,
                  right: 0,
                  child: DesktopWindowControls(),
                ),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return groups;
}

Finder get _bubble => find.byKey(const ValueKey('call-restore-bubble'));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the minimized call bubble clears the caption buttons', (
    tester,
  ) async {
    final groups = await _pump(tester, chrome: true);

    final minimize = tester.getRect(
      find.byKey(const ValueKey('desktop-window-minimize')),
    );
    final bubble = tester.getRect(_bubble);

    // The bubble starts under the caption row, so the buttons painted over
    // the overlay neither cover it nor take a tap meant to restore the call.
    expect(bubble.top, greaterThanOrEqualTo(minimize.bottom));
    expect(bubble.right, _windowSize.width - 16);

    // A tap on the part the caption buttons used to cover reaches the bubble.
    await tester.tapAt(Offset(bubble.center.dx, bubble.top + 8));
    await tester.pump();
    expect(groups.isMinimized, isFalse);
  });

  testWidgets('the group call bar keeps its actions clear of the buttons', (
    tester,
  ) async {
    final groups = await _pump(tester, chrome: true);
    groups.restore();
    await tester.pump();

    final minimize = tester.getRect(
      find.byKey(const ValueKey('desktop-window-minimize')),
    );
    final toggle = tester.getRect(
      find.byKey(const ValueKey('groupCallVideoToggle')),
    );

    // The live call's own trailing action stops short of the first caption
    // button, which the window paints over the call.
    expect(toggle.right, lessThanOrEqualTo(minimize.left));
  });

  testWidgets('the bubble keeps its own corner outside a chrome window', (
    tester,
  ) async {
    await _pump(tester, chrome: false);

    final bubble = tester.getRect(_bubble);

    // Nothing floats over this window, so the bubble stays where it was.
    expect(bubble.top, 12);
    expect(bubble.right, _windowSize.width - 16);
  });
}
