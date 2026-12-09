//
//  settings_window_chrome_test.dart
//
//  The settings window asks the platform for no title bar and floats its own
//  caption buttons over the page area. A header that hosts the window chrome
//  has to keep its own trailing action clear of those buttons, a header inside
//  a page body must not reserve that corner twice, and a header outside that
//  window has to stay exactly where it was.
//

import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/app/desktop/desktop_window_controls.dart';
import 'package:mithka/components/settings_window_chrome.dart';
import 'package:mithka/components/ui_components.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:multi_window_manager/multi_window_manager.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _windowSize = Size(1080, 760);

Future<void> _pump(
  WidgetTester tester, {
  required bool chrome,
  bool inPageBody = false,
}) async {
  tester.view.physicalSize = _windowSize;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final prefs = await SharedPreferences.getInstance();
  final theme = ThemeController(prefs);
  addTearDown(theme.dispose);

  const header = NavHeader(
    title: AppStringKeys.notificationNotifications,
    trailing: SizedBox(
      key: ValueKey('header-trailing-action'),
      width: 40,
      height: 24,
    ),
  );
  final page = inPageBody
      ? const SettingsPageScaffold(
          title: AppStringKeys.notificationNotifications,
          constrainContent: false,
          child: Column(children: [header]),
        )
      : header;

  await tester.pumpWidget(
    ChangeNotifierProvider<ThemeController>.value(
      value: theme,
      child: MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Stack(
            children: [
              if (chrome) SettingsWindowChrome(child: page) else page,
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
}

/// A chrome window's drag region wrapped around a surface that answers its
/// own clicks, the way the chat title does.
Future<void> _pumpClickableDragRegion(
  WidgetTester tester, {
  required VoidCallback onTap,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: SettingsWindowChrome(
        child: Builder(
          builder: (context) => Center(
            child: settingsWindowDragRegion(
              context,
              GestureDetector(
                key: const ValueKey('clickable-title'),
                behavior: HitTestBehavior.opaque,
                onTap: onTap,
                child: const SizedBox(width: 200, height: 40),
              ),
              answersClicks: true,
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues(const {}));

  testWidgets('window chrome keeps the header action clear of the buttons', (
    tester,
  ) async {
    await _pump(tester, chrome: true);

    final minimize = find.byKey(const ValueKey('desktop-window-minimize'));
    final close = find.byKey(const ValueKey('desktop-window-close'));
    final action = find.byKey(const ValueKey('header-trailing-action'));
    expect(minimize, findsOneWidget);
    expect(close, findsOneWidget);

    // The caption row runs flush into the window's top-right corner.
    expect(tester.getRect(close).right, _windowSize.width);
    expect(tester.getRect(minimize).top, 0);

    // The header's own action stops short of the first button.
    expect(
      tester.getRect(action).right,
      lessThanOrEqualTo(tester.getRect(minimize).left),
    );
  });

  testWidgets('a header inside a settings page body keeps its own corner', (
    tester,
  ) async {
    await _pump(tester, chrome: true, inPageBody: true);

    final action = find.byKey(const ValueKey('header-trailing-action'));
    expect(action, findsOneWidget);

    // The page's own header already cleared the caption corner, so the header
    // below it reaches the edge the caption buttons would otherwise occupy.
    expect(
      tester.getRect(action).right,
      greaterThan(_windowSize.width - DesktopWindowControls.totalWidth),
    );
  });

  testWidgets('a header outside the settings window is untouched', (
    tester,
  ) async {
    await _pump(tester, chrome: false);

    expect(find.byKey(const ValueKey('desktop-window-close')), findsNothing);

    // Without the chrome the action keeps the header's own trailing inset,
    // in the corner the caption buttons would otherwise occupy.
    final action = find.byKey(const ValueKey('header-trailing-action'));
    expect(
      tester.getRect(action).right,
      greaterThan(_windowSize.width - DesktopWindowControls.totalWidth),
    );
  });

  testWidgets('a drag region that answers clicks keeps a shaky click', (
    tester,
  ) async {
    var taps = 0;
    await _pumpClickableDragRegion(tester, onTap: () => taps++);

    // A mouse that travels a few pixels between press and release still
    // clicks, and it clicks at once rather than after the double-tap
    // timeout the window drag would otherwise wait out.
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('clickable-title'))),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveBy(const Offset(3, 0));
    await gesture.up();

    expect(taps, 1);
  });

  testWidgets(
    'a right click on the drag region opens the window menu',
    (tester) async {
      final calls = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const initChannel = MethodChannel('multi_window_manager');
      const windowChannel = MethodChannel('multi_window_manager_0');
      for (final channel in [initChannel, windowChannel]) {
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      }
      await MultiWindowManager.ensureInitialized(0);

      var taps = 0;
      await _pumpClickableDragRegion(tester, onTap: () => taps++);

      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('clickable-title'))),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await gesture.up();
      await tester.pump();

      // The window drag keeps the system menu a title bar would have offered,
      // and the surface's own click stays out of it.
      expect(calls, contains('popUpWindowMenu'));
      expect(taps, 0);
    },
    // macOS keeps its native title bar, which already carries the menu.
    // macOS keeps its native title bar, which already carries the menu.
    skip: Platform.isMacOS,
  );
}
