//
//  image_viewer_gesture_test.dart
//
//  The picture viewer owns one finger per job: a tap toggles the chrome
//  immediately, a double tap zooms, a horizontal drag pages the gallery, a
//  downward drag dismisses, and a drag pans the picture once it is zoomed.
//
//  Every one of those used to be arbitrated by the page's InteractiveViewer,
//  which sits deeper in the tree than the pager and the dismiss gesture. Its
//  scale recogniser needs 36 px before it accepts, so a slow horizontal drag
//  happened to escape it while a downward drag, a drifted tap or a fast flick
//  did not — the reported "opening a picture, swiping down and tapping do
//  nothing". These tests pin the arbitration, not the visuals.
//

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/app/desktop/desktop_image_preview_window.dart';
import 'package:mithka/chat/media/image_preview.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/tdlib/td_image_loader.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/app_motion.dart';
import 'package:mithka/theme/app_theme.dart';

import '../support/l10n_fixtures.dart';

/// A real 8×8 PNG, so a page resolves a file and takes the zoomable branch.
const _photoPng = <int>[
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x08,
  0x00,
  0x00,
  0x00,
  0x08,
  0x08,
  0x02,
  0x00,
  0x00,
  0x00,
  0x4B,
  0x6D,
  0x29,
  0xDC,
  0x00,
  0x00,
  0x00,
  0x11,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0xDA,
  0x63,
  0xD0,
  0x88,
  0x5A,
  0x80,
  0x15,
  0x31,
  0x0C,
  0x2D,
  0x09,
  0x00,
  0x36,
  0x6C,
  0x48,
  0x81,
  0x2F,
  0x6D,
  0xDB,
  0x8B,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
];

late String _photoPath;

/// Pumps the viewer over a chat-like host and returns after the route settled.
Future<void> _openViewer(
  WidgetTester tester, {
  List<TdFileRef?> animations = const [],
  int itemCount = 3,
  bool settleRoute = true,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(extensions: [AppColors.light]),
      locale: const Locale('en'),
      localizationsDelegates: const [AppLocalizations.delegate],
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(
                PageRouteBuilder<void>(
                  pageBuilder: (_, _, _) => FullImageViewer(
                    items: [
                      for (var i = 0; i < itemCount; i++) TdFileRef(id: 41 + i),
                    ],
                    animations: animations,
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pump();
  // A quarter of a second is enough for the pushed page to be laid out; the
  // route's own 300 ms slide keeps running, exactly like a real open.
  await tester.pump(Duration(milliseconds: settleRoute ? 400 : 1));
}

String _counter(WidgetTester tester) {
  final finder = find.descendant(
    of: find.byKey(const ValueKey('image-viewer-counter')),
    matching: find.byType(Text),
  );
  return tester.widget<Text>(finder.first).data!;
}

double _chromeOpacity(WidgetTester tester) {
  final opacity = find.ancestor(
    of: find.byKey(const ValueKey('image-viewer-close')),
    matching: find.byType(Opacity),
  );
  return tester.widget<Opacity>(opacity.first).opacity;
}

/// One frame, then the ballistic settle a released drag needs.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  await tester.pump();
}

void main() {
  setUpAll(() async {
    L10nFixtures.load().install();
    final file = File('${Directory.systemTemp.path}/viewer-gesture.png');
    await file.writeAsBytes(Uint8List.fromList(_photoPng));
    _photoPath = file.path;
  });

  setUp(() {
    // Gallery pages ask TDLib for their files; without a transport those waits
    // outlive the test. A resolved path keeps the zoomable branch mounted.
    TdFileCenter.pathWaitTimeout = const Duration(milliseconds: 1);
    for (var id = 41; id <= 43; id++) {
      TdFileCenter.shared.rememberForTest(0, id, _photoPath);
    }
    TdFileCenter.shared.rememberForTest(0, 99, _photoPath);
  });

  tearDown(() {
    TdFileCenter.pathWaitTimeout = const Duration(seconds: 180);
  });

  Future<void> disposeViewer(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
    await tester.pump();
  }

  testWidgets('the viewer route is live from its first frame', (tester) async {
    // Android's zoom transition animates a SNAPSHOT of the entering route when
    // snapshotting is allowed, so the first taps/swipes hit a frozen picture.
    // The host is Linux, where the desktop window implementation claims
    // support but its plugin never answers a widget test.
    DesktopImagePreviewWindowService.instance.debugSupportedOverride = false;
    addTearDown(
      () => DesktopImagePreviewWindowService.instance.debugSupportedOverride =
          null,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: [AppColors.light]),
        locale: const Locale('en'),
        localizationsDelegates: const [AppLocalizations.delegate],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () =>
                    openImagePreview(context, items: [TdFileRef(id: 41)]),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    // openImagePreview resolves the desktop-window probe before it pushes.
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
    final route = ModalRoute.of(tester.element(find.byType(FullImageViewer)));
    expect(route, isA<AppPageRoute<void>>());
    expect(
      (route! as AppPageRoute<void>).allowSnapshotting,
      isFalse,
      reason: 'a snapshot freezes every gesture until the route settles',
    );
    await disposeViewer(tester);
  });

  testWidgets('a tap toggles the chrome on the very next frame', (
    tester,
  ) async {
    await _openViewer(tester, itemCount: 1, settleRoute: false);
    expect(_chromeOpacity(tester), 1);

    await tester.tapAt(tester.getCenter(find.byType(FullImageViewer)));
    await tester.pump();
    // No double-tap window: the first frame after the finger lifts already
    // shows the hidden chrome.
    expect(_chromeOpacity(tester), 0);

    // Past the double-tap window, so this is a second single tap and not a
    // zoom request.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tapAt(tester.getCenter(find.byType(FullImageViewer)));
    await tester.pump();
    expect(_chromeOpacity(tester), 1);

    await disposeViewer(tester);
  });

  testWidgets('a tap that drifts still toggles the chrome', (tester) async {
    await _openViewer(tester, itemCount: 1);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(FullImageViewer)),
    );
    // A real finger rarely lands still; this drift used to be claimed by the
    // page's pan recogniser and the tap was cancelled.
    await gesture.moveBy(const Offset(0, 12));
    await gesture.up();
    await tester.pump();
    expect(_chromeOpacity(tester), 0);
    await disposeViewer(tester);
  });

  testWidgets('a slow tap still toggles the chrome', (tester) async {
    await _openViewer(tester, itemCount: 1);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(FullImageViewer)),
    );
    // Held past the double-tap window, never moved: still a tap.
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.up();
    await tester.pump();
    expect(_chromeOpacity(tester), 0);
    await disposeViewer(tester);
  });

  testWidgets('a horizontal drag pages to the next picture', (tester) async {
    await _openViewer(tester);
    expect(_counter(tester), '1 / 3');
    await tester.timedDrag(
      find.byType(FullImageViewer),
      const Offset(-520, 0),
      const Duration(milliseconds: 500),
    );
    await _settle(tester);
    expect(_counter(tester), '2 / 3');
    await disposeViewer(tester);
  });

  testWidgets('a horizontal fling pages over a video page', (tester) async {
    await _openViewer(tester, animations: [TdFileRef(id: 99), null, null]);
    expect(_counter(tester), '1 / 3');
    await tester.fling(
      find.byType(FullImageViewer),
      const Offset(-300, 0),
      1200,
    );
    await _settle(tester);
    expect(_counter(tester), '2 / 3');
    await disposeViewer(tester);
  });

  testWidgets('a downward drag dismisses the viewer', (tester) async {
    // One item: the pager has nothing to scroll, which is the shape in which
    // the page's zoom recogniser used to own every drag on the screen.
    await _openViewer(tester, itemCount: 1);
    await tester.timedDrag(
      find.byType(FullImageViewer),
      const Offset(0, 240),
      const Duration(milliseconds: 300),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(FullImageViewer), findsNothing);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('a quick downward flick dismisses the viewer', (tester) async {
    // A fast flick can arrive as one large move; the page's zoom recogniser
    // used to claim that move before the dismiss drag saw it.
    await _openViewer(tester, itemCount: 1);
    await tester.drag(
      find.byType(FullImageViewer),
      const Offset(0, 260),
      touchSlopY: 0,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(FullImageViewer), findsNothing);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('a double tap zooms, and a zoomed drag pans instead of paging', (
    tester,
  ) async {
    await _openViewer(tester);
    final centre = tester.getCenter(find.byType(FullImageViewer));

    await tester.tapAt(centre);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(centre);
    // The zoom is animated: one frame starts the ticker, the next runs it out.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(_counter(tester), '1 / 3');

    // The page is zoomed now: a horizontal drag must pan the picture and leave
    // the gallery on its page.
    await tester.timedDrag(
      find.byType(FullImageViewer),
      const Offset(-420, 0),
      const Duration(milliseconds: 500),
    );
    await _settle(tester);
    expect(_counter(tester), '1 / 3');

    await disposeViewer(tester);
  });

  testWidgets('a double tap zooms onto the point under the finger', (
    tester,
  ) async {
    await _openViewer(tester);
    final box = tester.getRect(find.byType(FullImageViewer));
    final focal = box.topLeft + Offset(box.width * 0.75, box.height * 0.3);

    await tester.tapAt(focal);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(focal);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final zoom = tester
        .widgetList<Transform>(find.byType(Transform))
        .firstWhere((t) => t.transform.getMaxScaleOnAxis() > 1.01);
    expect(
      zoom.transform.getMaxScaleOnAxis(),
      moreOrLessEquals(3.0, epsilon: 0.01),
      reason: 'Nagram zooms to 3x on a double tap',
    );
    final render = tester.renderObject<RenderBox>(find.byWidget(zoom).first);
    final local = render.globalToLocal(focal);
    final mapped = MatrixUtils.transformPoint(zoom.transform, local);
    expect(mapped.dx, moreOrLessEquals(local.dx, epsilon: 0.5));
    expect(mapped.dy, moreOrLessEquals(local.dy, epsilon: 0.5));

    // A second double tap returns to fit, centred again.
    await tester.tapAt(focal);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(focal);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final fit = tester
        .widgetList<Transform>(find.byType(Transform))
        .firstWhere((t) => t.transform.getMaxScaleOnAxis() > 0.99);
    expect(fit.transform.getMaxScaleOnAxis(), moreOrLessEquals(1.0));
    expect(_counter(tester), '1 / 3');
    await disposeViewer(tester);
  });

  testWidgets('a double tap leaves the chrome the way it found it', (
    tester,
  ) async {
    await _openViewer(tester, itemCount: 1);
    expect(_chromeOpacity(tester), 1);
    final centre = tester.getCenter(find.byType(FullImageViewer));

    await tester.tapAt(centre);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(centre);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      _chromeOpacity(tester),
      1,
      reason: 'the first tap of a pair toggles, the zoom must put it back',
    );
    await disposeViewer(tester);
  });

  testWidgets('pinching zooms and releasing at fit scale restores paging', (
    tester,
  ) async {
    await _openViewer(tester);
    final centre = tester.getCenter(find.byType(FullImageViewer));
    final first = await tester.startGesture(centre - const Offset(20, 0));
    final second = await tester.startGesture(centre + const Offset(20, 0));
    await tester.pump();
    await first.moveBy(const Offset(-80, 0));
    await second.moveBy(const Offset(80, 0));
    await tester.pump();
    await first.up();
    await second.up();
    await tester.pump();

    // Still zoomed: paging stays locked.
    await tester.timedDrag(
      find.byType(FullImageViewer),
      const Offset(-520, 0),
      const Duration(milliseconds: 500),
    );
    await _settle(tester);
    expect(_counter(tester), '1 / 3');

    await disposeViewer(tester);
  });
}
