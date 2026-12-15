//
//  gallery_video_page_test.dart
//
//  A video inside the picture viewer used to be a silent loop that waited for
//  the WHOLE file before it played (TdFileCenter.pathFor), so paging from a
//  photo onto a video showed the poster — the reader saw "the picture viewer
//  with the video's cover" — and there was nothing to pause or seek. The page
//  is now the app's real player (VideoPlayerView), and it is told whether it is
//  the page on screen.
//
//  These tests pin the gallery's side of that contract: a video page is a
//  player page, a looping clip is still a silent preview, and an off-screen
//  page is deactivated. The player's own playback is covered by
//  test/media/mobile_fullscreen_video_player_*.
//

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/media/full_image_viewer.dart';
import 'package:mithka/chat/media/looping_video_view.dart';
import 'package:mithka/chat/media/video_gallery_routing.dart';
import 'package:mithka/chat/media/video_player_view.dart';
import 'package:mithka/components/app_icons.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/tdlib/td_image_loader.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Used only to install a deterministic fake for the public video_player API.
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import '../support/l10n_fixtures.dart';

/// A player that initializes, plays and reports a position without a decoder.
class _FakeVideoPlatform extends VideoPlayerPlatform {
  static const duration = Duration(minutes: 2);

  final Map<int, StreamController<VideoEvent>> _events = {};
  var _nextPlayerId = 1;
  var createCalls = 0;
  var playCalls = 0;
  var pauseCalls = 0;
  var disposeCalls = 0;

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    createCalls++;
    final playerId = _nextPlayerId++;
    _events[playerId] = StreamController<VideoEvent>.broadcast();
    return playerId;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    // The map owns this controller; dispose() closes it.
    // ignore: close_sinks
    final controller = _events[playerId]!;
    scheduleMicrotask(() {
      if (!controller.isClosed) {
        controller.add(
          VideoEvent(
            eventType: VideoEventType.initialized,
            duration: duration,
            size: const Size(1280, 720),
          ),
        );
      }
    });
    return controller.stream;
  }

  @override
  Future<void> play(int playerId) async => playCalls++;

  @override
  Future<void> pause(int playerId) async => pauseCalls++;

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}

  @override
  Future<void> seekTo(int playerId, Duration position) async {}

  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;

  @override
  Future<void> dispose(int playerId) async {
    disposeCalls++;
    await _events.remove(playerId)?.close();
  }

  @override
  Widget buildView(int playerId) => const ColoredBox(color: Color(0xFF000000));

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      buildView(options.playerId);
}

/// TDLib's answer for a file that is already on disk, so the player opens it
/// directly instead of asking an unregistered client to download it. The
/// response echoes the requested id: the player rejects a mismatched file and
/// would fall back to a real loopback stream server inside the test.
Future<Map<String, dynamic>> _completedVideoQuery(
  Map<String, dynamic> request,
) async => {
  '@type': 'file',
  'id': request['file_id'] ?? 77,
  'size': 1024,
  'expected_size': 1024,
  'local': {
    '@type': 'localFile',
    'path': _mediaPath,
    'download_offset': 0,
    'downloaded_prefix_size': 1024,
    'downloaded_size': 1024,
    'is_downloading_active': false,
    'is_downloading_completed': true,
  },
};

late String _mediaPath;

/// Pumps the viewer and returns after the pushed route settled.
Future<void> _openViewer(
  WidgetTester tester, {
  required List<TdFileRef?> animations,
  required List<bool> videoPages,
  int itemCount = 3,
  TdVideoStreamQuery? videoStreamQuery,
  Future<void> Function(int index)? onOpenPlayer,
  int? accountSlot,
  List<String?> videoTitles = const [],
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
                MaterialPageRoute<void>(
                  builder: (_) => FullImageViewer(
                    items: [
                      for (var i = 0; i < itemCount; i++) TdFileRef(id: 41 + i),
                    ],
                    animations: animations,
                    videoPages: videoPages,
                    videoStreamQuery: videoStreamQuery,
                    accountSlot: accountSlot,
                    videoTitles: videoTitles,
                    onOpenPlayer: onOpenPlayer,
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
  await tester.pump(const Duration(milliseconds: 400));
}

String _counter(WidgetTester tester) {
  final finder = find.descendant(
    of: find.byKey(const ValueKey('image-viewer-counter')),
    matching: find.byType(Text),
  );
  return tester.widget<Text>(finder.first).data!;
}

/// One frame, then the ballistic settle a released drag needs.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  await tester.pump();
}

/// Pumps until the player's chrome is on screen (the loading placeholder also
/// carries the key, so this waits for the real transport row).
Future<void> _awaitChrome(WidgetTester tester) async {
  for (var attempt = 0; attempt < 60; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 25));
    if (find
        .byKey(const ValueKey('mithka-video-player-chrome'))
        .evaluate()
        .isNotEmpty) {
      break;
    }
  }
}

Future<void> _toSecondPage(WidgetTester tester) async {
  await tester.timedDrag(
    find.byType(PageView),
    const Offset(-520, 0),
    const Duration(milliseconds: 500),
  );
  await _settle(tester);
}

void main() {
  setUpAll(() async {
    L10nFixtures.load().install();
    SharedPreferences.setMockInitialValues(const {});
    _mediaPath = File('pubspec.yaml').absolute.path;
  });

  setUp(() {
    // Gallery pages ask TDLib for their files; without a transport those waits
    // outlive the test. A resolved path keeps the page's own still visible.
    TdFileCenter.pathWaitTimeout = const Duration(milliseconds: 1);
    for (var id = 41; id <= 43; id++) {
      TdFileCenter.shared.rememberForTest(0, id, _mediaPath);
    }
  });

  tearDown(() {
    TdFileCenter.pathWaitTimeout = const Duration(seconds: 180);
  });

  Future<void> disposeViewer(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
    await tester.pump();
  }

  testWidgets('a video page is a player page, not a still', (tester) async {
    await _openViewer(
      tester,
      animations: [null, TdFileRef(id: 77), null],
      videoPages: [false, true, false],
    );
    await _toSecondPage(tester);

    // The viewer's counter belongs to its chrome, which steps aside on a
    // video page; the pager itself is still on the second page.
    final pager = tester.widget<PageView>(find.byType(PageView));
    expect(pager.controller!.page, 1);
    final player = tester.widget<VideoPlayerView>(find.byType(VideoPlayerView));
    expect(player.video.id, 77);
    // One player: the gallery page is the full-screen presentation itself,
    // not a compact embedded variant wearing its chrome.
    expect(player.presentation, VideoPlayerPresentation.fullscreen);
    expect(player.compactControls, isFalse);
    expect(
      player.hostOwnsRoute,
      isTrue,
      reason: 'the pager and the dismiss drag own the surface, not the player',
    );
    expect(
      player.active,
      isTrue,
      reason: 'the page on screen is the one that may play',
    );
    expect(
      find.byType(LoopingVideoView),
      findsNothing,
      reason: 'a video is played, not looped as a silent preview',
    );
    await disposeViewer(tester);
  });

  testWidgets('the video page is the player, chrome and all', (tester) async {
    final previous = VideoPlayerPlatform.instance;
    final platform = _FakeVideoPlatform();
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    await _openViewer(
      tester,
      animations: [
        null,
        TdFileRef(id: 77, localPath: _mediaPath, mimeType: 'video/mp4'),
        null,
      ],
      videoPages: [false, true, false],
      videoStreamQuery: _completedVideoQuery,
    );
    await _toSecondPage(tester);
    for (var attempt = 0; attempt < 60; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 25));
      if (find
          .byKey(const ValueKey('mithka-video-player-chrome'))
          .evaluate()
          .isNotEmpty) {
        break;
      }
    }

    expect(
      find.byKey(const ValueKey('mithka-video-player-chrome')),
      findsOneWidget,
      reason: 'the gallery page paints the app player chrome, not cineplay\'s',
    );
    expect(
      find.byIcon(HeroAppIcons.xmark.data),
      findsOneWidget,
      reason: 'the player paints its own title bar, exactly like the route',
    );
    expect(
      find.byIcon(HeroAppIcons.ellipsisVertical.data),
      findsOneWidget,
      reason: 'the player More menu stays in the title bar',
    );
    expect(
      find.byKey(const ValueKey('image-viewer-close')),
      findsNothing,
      reason: 'the viewer chrome steps aside on a video page, no double bar',
    );

    // Back on a photo the viewer owns the chrome again.
    await tester.fling(find.byType(PageView), const Offset(600, 0), 1200);
    // The video page is kept alive as a neighbour now, and its loading surface
    // animates off stage, so the tree never "settles"; pump the fling out.
    for (var frame = 0; frame < 40; frame++) {
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(find.byKey(const ValueKey('image-viewer-close')), findsOneWidget);
    await disposeViewer(tester);
  });

  testWidgets('a swipe on the video surface pages the gallery', (tester) async {
    // One player, but the viewer owns the horizontal swipe: a drag that starts
    // on the video itself pages to the neighbouring picture instead of seeking
    // or jumping the player's queue.
    final previous = VideoPlayerPlatform.instance;
    final platform = _FakeVideoPlatform();
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    await _openViewer(
      tester,
      animations: [
        null,
        TdFileRef(id: 77, localPath: _mediaPath, mimeType: 'video/mp4'),
        null,
      ],
      videoPages: [false, true, false],
      videoStreamQuery: _completedVideoQuery,
    );
    await _toSecondPage(tester);
    await _awaitChrome(tester);
    // 1:1 with the full-screen player: it keeps every gesture, including the
    // pan that carries vertical brightness/volume and hold-to-speed. The swipe
    // belongs to the pager; the queue keys answer for the gallery's VIDEOS,
    // and this gallery carries only one, so neither key has a target.
    expect(
      videoPlaybackSurfaceUsesPanGestures(
        presentation: VideoPlayerPresentation.fullscreen,
        platform: TargetPlatform.android,
      ),
      isTrue,
    );
    final player = tester.widget<VideoPlayerView>(find.byType(VideoPlayerView));
    expect(player.hostOwnsRoute, isTrue);
    expect(player.onNavigate, isNotNull);
    expect(player.canNavigate, isNotNull);
    expect(player.canNavigate!(-1), isFalse);
    expect(player.canNavigate!(1), isFalse);
    expect(player.previousVideo, isNull);
    expect(player.nextVideo, isNull);

    final surface = find.byKey(const ValueKey('gallery-video-77'));
    expect(surface, findsOneWidget);
    await tester.timedDrag(
      surface,
      const Offset(300, 0),
      const Duration(milliseconds: 400),
    );
    await _settle(tester);
    expect(
      tester.widget<PageView>(find.byType(PageView)).controller!.page,
      0,
      reason: 'the swipe moved the gallery, not the playback position',
    );
    expect(find.byKey(const ValueKey('image-viewer-close')), findsOneWidget);
    await disposeViewer(tester);
  });

  testWidgets('the queue keys step the gallery\'s videos, skipping pictures', (
    tester,
  ) async {
    // The player's prev/next keys are the video list's, not the pager's: they
    // jump from one video page to the next over any pictures between them,
    // exactly as they step the queue on the player route.
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final previous = VideoPlayerPlatform.instance;
    final platform = _FakeVideoPlatform();
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    await _openViewer(
      tester,
      animations: [
        TdFileRef(id: 77, localPath: _mediaPath, mimeType: 'video/mp4'),
        null,
        TdFileRef(id: 78, localPath: _mediaPath, mimeType: 'video/mp4'),
      ],
      videoPages: [true, false, true],
      videoStreamQuery: _completedVideoQuery,
    );
    await _awaitChrome(tester);

    final player = tester.widget<VideoPlayerView>(
      find.byKey(const ValueKey('gallery-video-77')),
    );
    expect(player.previousVideo, isNull);
    expect(player.nextVideo, isNotNull);
    expect(player.canNavigate!(-1), isFalse);
    expect(player.canNavigate!(1), isTrue);
    expect(player.onDemandQueue?.items.length, 2);
    expect(player.onDemandQueue?.index, 0);

    final chrome = find.byKey(const ValueKey('mithka-video-player-chrome'));
    final nextKey = find.descendant(
      of: chrome,
      matching: find.byIcon(HeroAppIcons.chevronRight.data),
    );
    expect(nextKey, findsOneWidget);
    expect(
      find.descendant(
        of: chrome,
        matching: find.byIcon(HeroAppIcons.chevronLeft.data),
      ),
      findsNothing,
      reason: 'the first video has no previous key',
    );

    await tester.tap(nextKey);
    await _settle(tester);
    expect(
      tester.widget<PageView>(find.byType(PageView)).controller!.page,
      2,
      reason: 'the next key jumps over the picture to the next video',
    );

    final arrived = tester.widget<VideoPlayerView>(
      find.byKey(const ValueKey('gallery-video-78')),
    );
    expect(arrived.previousVideo, isNotNull);
    expect(arrived.nextVideo, isNull);
    expect(arrived.onDemandQueue?.index, 1);
    final prevKey = find.descendant(
      of: chrome,
      matching: find.byIcon(HeroAppIcons.chevronLeft.data),
    );
    expect(prevKey, findsOneWidget);
    await tester.tap(prevKey);
    await _settle(tester);
    expect(
      tester.widget<PageView>(find.byType(PageView)).controller!.page,
      0,
      reason: 'the previous key steps back to the first video',
    );
    await disposeViewer(tester);
  });

  testWidgets('the episode list lists the gallery\'s videos and jumps', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final previous = VideoPlayerPlatform.instance;
    final platform = _FakeVideoPlatform();
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    await _openViewer(
      tester,
      animations: [
        TdFileRef(id: 77, localPath: _mediaPath, mimeType: 'video/mp4'),
        null,
        TdFileRef(id: 78, localPath: _mediaPath, mimeType: 'video/mp4'),
      ],
      videoPages: [true, false, true],
      videoStreamQuery: _completedVideoQuery,
    );
    await _awaitChrome(tester);

    final toggle = find.byKey(const ValueKey('video-on-demand-toggle'));
    expect(toggle, findsOneWidget);
    await tester.tap(toggle);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('video-on-demand-panel')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('video-on-demand-item-77')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('video-on-demand-item-78')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('video-on-demand-item-78')));
    await _settle(tester);
    expect(
      tester.widget<PageView>(find.byType(PageView)).controller!.page,
      2,
      reason: 'picking an episode lands on that video page',
    );
    await disposeViewer(tester);
  });

  testWidgets('the video page wears the player route\'s title and account', (
    tester,
  ) async {
    final previous = VideoPlayerPlatform.instance;
    final platform = _FakeVideoPlatform();
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    await _openViewer(
      tester,
      animations: [
        TdFileRef(id: 77, localPath: _mediaPath, mimeType: 'video/mp4'),
        null,
        TdFileRef(id: 78, localPath: _mediaPath, mimeType: 'video/mp4'),
      ],
      videoPages: [true, false, true],
      videoStreamQuery: _completedVideoQuery,
      accountSlot: 7,
      videoTitles: ['The caption', null, ''],
    );
    await _awaitChrome(tester);

    final player = tester.widget<VideoPlayerView>(
      find.byKey(const ValueKey('gallery-video-77')),
    );
    // The caption the player route shows, not the file name, and the account
    // the queue items stream from.
    expect(player.title, 'The caption');
    expect(player.accountSlot, 7);
    expect(player.onDemandQueue?.items.first.title, 'The caption');
    expect(player.onDemandQueue?.items.first.accountSlot, 7);
    // An empty explicit title falls back to the file name (none here).
    expect(player.onDemandQueue?.items[1].title, '');
    expect(player.onDemandQueue?.items[1].accountSlot, 7);
    await disposeViewer(tester);
  });

  testWidgets('the control row starts with play at the bottom-left', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final previous = VideoPlayerPlatform.instance;
    final platform = _FakeVideoPlatform();
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    await _openViewer(
      tester,
      animations: [
        null,
        TdFileRef(id: 77, localPath: _mediaPath, mimeType: 'video/mp4'),
        null,
      ],
      videoPages: [false, true, false],
      videoStreamQuery: _completedVideoQuery,
      onOpenPlayer: (_) async {},
    );
    await tester.timedDrag(
      find.byType(PageView),
      const Offset(-250, 0),
      const Duration(milliseconds: 400),
    );
    await _settle(tester);
    for (var attempt = 0; attempt < 60; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 25));
      if (find
          .byKey(const ValueKey('mithka-video-player-chrome'))
          .evaluate()
          .isNotEmpty) {
        break;
      }
    }

    // The app chrome owns the transport; scope to it so a package gesture
    // indicator or a cached neighbour page cannot stand in for the control.
    final chrome = find.byKey(const ValueKey('mithka-video-player-chrome'));
    final glyphs = find
        .descendant(
          of: chrome,
          matching: find.byWidgetPredicate(
            (w) =>
                w is Icon &&
                (w.icon == HeroAppIcons.play.data ||
                    w.icon == HeroAppIcons.pause.data),
          ),
        )
        .evaluate()
        .map((e) => e.renderObject as RenderBox)
        .toList();
    // The centre transport stays hidden while the player initializes, so the
    // row's own control is the one measurable here.
    expect(glyphs, isNotEmpty);
    final row = glyphs.reduce(
      (a, b) =>
          a.localToGlobal(Offset.zero).dy > b.localToGlobal(Offset.zero).dy
          ? a
          : b,
    );
    expect(
      row.localToGlobal(Offset.zero).dx,
      lessThan(40),
      reason: 'the row starts at the left edge; no empty queue slot before it',
    );
    expect(
      row.localToGlobal(Offset.zero).dy,
      greaterThan(500),
      reason: 'it sits in the bottom row, not over the picture',
    );
    await disposeViewer(tester);
  });

  testWidgets('the bottom row keeps its action buttons on screen', (
    tester,
  ) async {
    // A 360dp phone with a video queue: the fixed-width row used to overflow
    // by 72px here, pushing the right-hand buttons to — and past — the edge.
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final previous = VideoPlayerPlatform.instance;
    final platform = _FakeVideoPlatform();
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    await _openViewer(
      tester,
      animations: [
        null,
        TdFileRef(id: 77, localPath: _mediaPath, mimeType: 'video/mp4'),
        TdFileRef(id: 78, localPath: _mediaPath, mimeType: 'video/mp4'),
      ],
      videoPages: [false, true, true],
      videoStreamQuery: _completedVideoQuery,
      onOpenPlayer: (_) async {},
    );
    await tester.timedDrag(
      find.byType(PageView),
      const Offset(-250, 0),
      const Duration(milliseconds: 400),
    );
    await _settle(tester);
    await _awaitChrome(tester);
    final chrome = find.byKey(const ValueKey('mithka-video-player-chrome'));
    final bottomIcons = find
        .descendant(of: chrome, matching: find.byType(Icon))
        .evaluate()
        .map((e) {
          final box = e.renderObject as RenderBox;
          return box.localToGlobal(Offset.zero) & box.size;
        })
        .where((r) => r.top > 600)
        .toList();
    expect(bottomIcons, isNotEmpty);
    for (final rect in bottomIcons) {
      expect(
        rect.right,
        lessThanOrEqualTo(360 - 16 + 0.01),
        reason: 'every bottom-row control stays inside the edge clearance',
      );
      expect(rect.left, greaterThanOrEqualTo(16 - 0.01));
    }
    expect(tester.takeException(), isNull);
    await disposeViewer(tester);
  });

  testWidgets('the bottom row keeps edge clearance on a 390dp phone', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final previous = VideoPlayerPlatform.instance;
    final platform = _FakeVideoPlatform();
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    await _openViewer(
      tester,
      animations: [
        null,
        TdFileRef(id: 77, localPath: _mediaPath, mimeType: 'video/mp4'),
        TdFileRef(id: 78, localPath: _mediaPath, mimeType: 'video/mp4'),
      ],
      videoPages: [false, true, true],
      videoStreamQuery: _completedVideoQuery,
      onOpenPlayer: (_) async {},
    );
    await tester.timedDrag(
      find.byType(PageView),
      const Offset(-250, 0),
      const Duration(milliseconds: 400),
    );
    await _settle(tester);
    await _awaitChrome(tester);
    final chrome = find.byKey(const ValueKey('mithka-video-player-chrome'));
    final bottomIcons = find
        .descendant(of: chrome, matching: find.byType(Icon))
        .evaluate()
        .map((e) {
          final box = e.renderObject as RenderBox;
          return box.localToGlobal(Offset.zero) & box.size;
        })
        .where((r) => r.top > 600)
        .toList();
    expect(bottomIcons, isNotEmpty);
    for (final rect in bottomIcons) {
      // The 44dp button ends 16dp from the edge; its 21dp glyph sits another
      // 11.5dp inside that.
      expect(rect.right, lessThanOrEqualTo(390 - 16 - 11 + 0.01));
    }
    expect(tester.takeException(), isNull);
    await disposeViewer(tester);
  });

  testWidgets('the display mode button is not a second expand', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final previous = VideoPlayerPlatform.instance;
    final platform = _FakeVideoPlatform();
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    await _openViewer(
      tester,
      animations: [
        null,
        TdFileRef(id: 77, localPath: _mediaPath, mimeType: 'video/mp4'),
        null,
      ],
      videoPages: [false, true, false],
      videoStreamQuery: _completedVideoQuery,
      onOpenPlayer: (_) async {},
    );
    await tester.timedDrag(
      find.byType(PageView),
      const Offset(-250, 0),
      const Duration(milliseconds: 400),
    );
    await _settle(tester);
    for (var attempt = 0; attempt < 60; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 25));
      if (find
          .byKey(const ValueKey('mithka-video-player-chrome'))
          .evaluate()
          .isNotEmpty) {
        break;
      }
    }

    expect(
      find.byIcon(HeroAppIcons.expand.data),
      findsOneWidget,
      reason: 'the hand-over to the player route keeps its expand glyph',
    );
    await disposeViewer(tester);
  });

  testWidgets('the player keeps the vertical drag on a video page', (
    tester,
  ) async {
    // 1:1 with the full-screen player: vertical is brightness / volume, so the
    // viewer's dismiss drag must step aside on a video page and come back on a
    // photo. Nulling the callback is safe mid-animation; scroll physics is not.
    await _openViewer(
      tester,
      animations: [null, TdFileRef(id: 77), null],
      videoPages: [false, true, false],
    );
    GestureDetector dismissDrag() => tester.widget<GestureDetector>(
      find.ancestor(
        of: find.byType(PageView),
        matching: find.byType(GestureDetector),
      ),
    );
    expect(dismissDrag().onVerticalDragUpdate, isNotNull);

    await _toSecondPage(tester);
    expect(
      dismissDrag().onVerticalDragUpdate,
      isNull,
      reason: 'the player owns vertical on its own page',
    );
    expect(
      videoPlaybackSurfaceUsesPanGestures(
        presentation: VideoPlayerPresentation.fullscreen,
        platform: TargetPlatform.android,
      ),
      isTrue,
    );

    await _toSecondPage(tester);
    expect(dismissDrag().onVerticalDragUpdate, isNotNull);
    await disposeViewer(tester);
  });

  testWidgets('an off-screen video page is deactivated', (tester) async {
    await _openViewer(
      tester,
      animations: [null, TdFileRef(id: 77), null],
      videoPages: [false, true, false],
    );
    await _toSecondPage(tester);
    expect(find.byType(VideoPlayerView), findsOneWidget);

    // On to the next picture: the pager keeps that page mounted, so the page
    // itself has to be told it is no longer the one being watched.
    await _toSecondPage(tester);

    expect(_counter(tester), '3 / 3');
    // The pager may keep the page cached (deactivated) or drop it outright;
    // either way nothing may still be playing.
    final players = tester.widgetList<VideoPlayerView>(
      find.byType(VideoPlayerView),
    );
    expect(
      players.every((player) => !player.active),
      isTrue,
      reason: 'a video page the reader swiped away from must not keep playing',
    );
    await disposeViewer(tester);
  });

  testWidgets('a looping clip stays a silent preview', (tester) async {
    await _openViewer(
      tester,
      animations: [null, TdFileRef(id: 77), null],
      videoPages: [false, false, false],
    );
    await _toSecondPage(tester);

    expect(find.byType(LoopingVideoView), findsOneWidget);
    expect(
      find.byType(VideoPlayerView),
      findsNothing,
      reason: 'an animated avatar or GIF is not a player page',
    );
    await disposeViewer(tester);
  });

  testWidgets('the page can still hand over to the player route', (
    tester,
  ) async {
    // Only the swipe changed. The expand key and the queue's episode list and
    // prev/next keys on the player route are exactly where they were.
    var opened = -1;
    await _openViewer(
      tester,
      animations: [null, TdFileRef(id: 77), null],
      videoPages: [false, true, false],
      onOpenPlayer: (index) async => opened = index,
    );
    await _toSecondPage(tester);

    final player = tester.widget<VideoPlayerView>(find.byType(VideoPlayerView));
    expect(player.onToggleFullscreen, isNotNull);
    player.onToggleFullscreen!();
    await tester.pump();
    expect(opened, 1);
    await disposeViewer(tester);
  });

  testWidgets('an inactive player hands its controller back', (tester) async {
    final previous = VideoPlayerPlatform.instance;
    final platform = _FakeVideoPlatform();
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    Widget host({required bool active}) => MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: const [AppLocalizations.delegate],
      supportedLocales: AppLocalizations.supportedLocales,
      home: VideoPlayerView(
        video: TdFileRef(id: 78, localPath: _mediaPath, mimeType: 'video/mp4'),
        active: active,
        // The player asks TDLib whether the file is already complete before it
        // opens it; a widget test has no client, so it is told the file is here.
        streamQuery: (request) async => {
          '@type': 'file',
          'id': 78,
          'size': 1024,
          'expected_size': 1024,
          'local': {
            '@type': 'localFile',
            'path': _mediaPath,
            'download_offset': 0,
            'downloaded_prefix_size': 1024,
            'downloaded_size': 1024,
            'is_downloading_active': false,
            'is_downloading_completed': true,
          },
        },
      ),
    );
    await tester.pumpWidget(host(active: true));
    for (var attempt = 0; attempt < 60 && platform.playCalls == 0; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(platform.createCalls, greaterThan(0));
    final live = platform.pauseCalls + platform.disposeCalls;

    await tester.pumpWidget(host(active: false));
    for (var attempt = 0; attempt < 20; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 25));
      if (platform.disposeCalls > 0) break;
    }

    expect(
      platform.pauseCalls + platform.disposeCalls,
      greaterThan(live),
      reason: 'an off-screen page must hand its decoder back',
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('a swipe stops the video before the page settles', (
    tester,
  ) async {
    // onPageChanged only fires past the halfway point; gating on it let the
    // clip being swiped away keep sounding under the arriving picture. The
    // live page value deviates the moment the finger moves.
    await _openViewer(
      tester,
      animations: [null, TdFileRef(id: 77), null],
      videoPages: [false, true, false],
    );
    await _toSecondPage(tester);
    expect(
      tester.widget<VideoPlayerView>(find.byType(VideoPlayerView)).active,
      isTrue,
    );

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(PageView)),
    );
    for (var step = 0; step < 6; step++) {
      await gesture.moveBy(const Offset(-20, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(
      tester.widget<VideoPlayerView>(find.byType(VideoPlayerView)).active,
      isFalse,
      reason: 'the clip stops as the swipe starts, not half a swipe later',
    );
    await gesture.up();
    await tester.pumpAndSettle();
    await disposeViewer(tester);
  });

  testWidgets('a player another route covered hands its decoder back', (
    tester,
  ) async {
    // Flutter mutes the tickers of every route below an opaque one. A gallery
    // clip that handed over to the player route must stop with them.
    final previous = VideoPlayerPlatform.instance;
    final platform = _FakeVideoPlatform();
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    Widget host({required bool ticking}) => MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: const [AppLocalizations.delegate],
      supportedLocales: AppLocalizations.supportedLocales,
      home: TickerMode(
        enabled: ticking,
        child: VideoPlayerView(
          video: TdFileRef(
            id: 78,
            localPath: _mediaPath,
            mimeType: 'video/mp4',
          ),
          streamQuery: (request) async => {
            '@type': 'file',
            'id': 78,
            'size': 1024,
            'expected_size': 1024,
            'local': {
              '@type': 'localFile',
              'path': _mediaPath,
              'download_offset': 0,
              'downloaded_prefix_size': 1024,
              'downloaded_size': 1024,
              'is_downloading_active': false,
              'is_downloading_completed': true,
            },
          },
        ),
      ),
    );
    await tester.pumpWidget(host(ticking: true));
    for (var attempt = 0; attempt < 60 && platform.playCalls == 0; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(platform.createCalls, greaterThan(0));
    final live = platform.pauseCalls + platform.disposeCalls;

    await tester.pumpWidget(host(ticking: false));
    for (var attempt = 0; attempt < 20; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 25));
      if (platform.pauseCalls + platform.disposeCalls > live) break;
    }
    expect(
      platform.pauseCalls + platform.disposeCalls,
      greaterThan(live),
      reason: 'a covered player must not keep sounding under the new route',
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('leaving the app pauses the clip and returning resumes it', (
    tester,
  ) async {
    final previous = VideoPlayerPlatform.instance;
    final platform = _FakeVideoPlatform();
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: const [AppLocalizations.delegate],
        supportedLocales: AppLocalizations.supportedLocales,
        home: VideoPlayerView(
          video: TdFileRef(
            id: 78,
            localPath: _mediaPath,
            mimeType: 'video/mp4',
          ),
          streamQuery: (request) async => {
            '@type': 'file',
            'id': 78,
            'size': 1024,
            'expected_size': 1024,
            'local': {
              '@type': 'localFile',
              'path': _mediaPath,
              'download_offset': 0,
              'downloaded_prefix_size': 1024,
              'downloaded_size': 1024,
              'is_downloading_active': false,
              'is_downloading_completed': true,
            },
          },
        ),
      ),
    );
    for (var attempt = 0; attempt < 60 && platform.playCalls == 0; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(platform.playCalls, greaterThan(0));
    final before = platform.pauseCalls;

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(
      platform.pauseCalls,
      greaterThan(before),
      reason: 'a video must not keep sounding under the home screen',
    );

    final paused = platform.playCalls;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    for (var attempt = 0; attempt < 20; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 25));
      if (platform.playCalls > paused) break;
    }
    expect(platform.playCalls, greaterThan(paused));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('a swipe back reuses the player instead of opening another', (
    tester,
  ) async {
    // The pager keeps its neighbours mounted. Rebuilding the player on every
    // page change stuttered; a neighbour keeps its paused decoder so the swipe
    // back resumes the same one.
    final previous = VideoPlayerPlatform.instance;
    final platform = _FakeVideoPlatform();
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    await _openViewer(
      tester,
      animations: [
        null,
        TdFileRef(id: 77, localPath: _mediaPath, mimeType: 'video/mp4'),
        null,
      ],
      videoPages: [false, true, false],
      videoStreamQuery: _completedVideoQuery,
    );
    await _toSecondPage(tester);
    for (
      var attempt = 0;
      attempt < 60 && platform.createCalls == 0;
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(platform.createCalls, 1);
    final paused = platform.pauseCalls;

    // Away to the picture, then straight back.
    await _toSecondPage(tester);
    expect(
      platform.pauseCalls,
      greaterThan(paused),
      reason: 'the clip stops as the swipe starts',
    );
    await tester.fling(find.byType(PageView), const Offset(600, 0), 1200);
    for (var attempt = 0; attempt < 40; attempt++) {
      await tester.pump(const Duration(milliseconds: 25));
    }
    for (var attempt = 0; attempt < 30; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(
      platform.createCalls,
      1,
      reason:
          'the swipe back resumes the same player, it does not open a second',
    );
    await disposeViewer(tester);
  });

  testWidgets('a swipe back mid-load joins the load, not opens a second', (
    tester,
  ) async {
    // The pager keeps the page mounted while its first load is still
    // travelling. A swipe away and back used to start a second load: both
    // finished, both played, and the first controller — unreachable from the
    // active gate and from dispose — kept sounding under the gallery and
    // after the route popped.
    final previous = VideoPlayerPlatform.instance;
    final platform = _FakeVideoPlatform();
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    Future<Map<String, dynamic>> slowCompletedQuery(
      Map<String, dynamic> request,
    ) async {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      return {
        '@type': 'file',
        'id': 78,
        'size': 1024,
        'expected_size': 1024,
        'local': {
          '@type': 'localFile',
          'path': _mediaPath,
          'download_offset': 0,
          'downloaded_prefix_size': 1024,
          'downloaded_size': 1024,
          'is_downloading_active': false,
          'is_downloading_completed': true,
        },
      };
    }

    Widget host({required bool active}) => MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: const [AppLocalizations.delegate],
      supportedLocales: AppLocalizations.supportedLocales,
      home: VideoPlayerView(
        video: TdFileRef(id: 78, localPath: _mediaPath, mimeType: 'video/mp4'),
        active: active,
        keepWarm: true,
        streamQuery: slowCompletedQuery,
      ),
    );
    await tester.pumpWidget(host(active: true));
    await tester.pump();
    // Away and back before the first load answers.
    await tester.pumpWidget(host(active: false));
    await tester.pump();
    await tester.pumpWidget(host(active: true));
    for (var attempt = 0; attempt < 80 && platform.playCalls == 0; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 25));
    }
    // Give a second load, were one started, time to land as well.
    for (var attempt = 0; attempt < 30; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(
      platform.createCalls,
      1,
      reason: 'the reactivation joins the load in flight, not opens another',
    );
    expect(platform.playCalls, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    for (
      var attempt = 0;
      attempt < 20 && platform.disposeCalls < platform.createCalls;
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(
      platform.disposeCalls,
      platform.createCalls,
      reason: 'every controller opened is handed back when the page closes',
    );
  });

  testWidgets('a reader-paused clip stays paused across a swipe back', (
    tester,
  ) async {
    // The gate resumes a clip the swipe itself paused, but it used to play
    // over the reader's own pause too: reactivation only looked at
    // isPlaying/isCompleted, not at who stopped the clip.
    final previous = VideoPlayerPlatform.instance;
    final platform = _FakeVideoPlatform();
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    Widget host({required bool active}) => MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: const [AppLocalizations.delegate],
      supportedLocales: AppLocalizations.supportedLocales,
      home: VideoPlayerView(
        video: TdFileRef(id: 78, localPath: _mediaPath, mimeType: 'video/mp4'),
        active: active,
        keepWarm: true,
        streamQuery: (request) async => {
          '@type': 'file',
          'id': 78,
          'size': 1024,
          'expected_size': 1024,
          'local': {
            '@type': 'localFile',
            'path': _mediaPath,
            'download_offset': 0,
            'downloaded_prefix_size': 1024,
            'downloaded_size': 1024,
            'is_downloading_active': false,
            'is_downloading_completed': true,
          },
        },
      ),
    );
    await tester.pumpWidget(host(active: true));
    for (var attempt = 0; attempt < 60 && platform.playCalls == 0; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(platform.playCalls, greaterThan(0));
    await _awaitChrome(tester);

    // The reader taps pause on the transport row.
    final chrome = find.byKey(const ValueKey('mithka-video-player-chrome'));
    final pauses = find
        .descendant(of: chrome, matching: find.byIcon(HeroAppIcons.pause.data))
        .evaluate()
        .map((e) => e.renderObject as RenderBox)
        .toList();
    expect(pauses, isNotEmpty);
    final row = pauses.reduce(
      (a, b) =>
          a.localToGlobal(Offset.zero).dy > b.localToGlobal(Offset.zero).dy
          ? a
          : b,
    );
    await tester.tapAt(row.localToGlobal(row.size.center(Offset.zero)));
    for (var attempt = 0; attempt < 20 && platform.pauseCalls == 0; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(platform.pauseCalls, greaterThan(0));
    final plays = platform.playCalls;

    // Away and back: the gate must not resume over the reader's pause.
    await tester.pumpWidget(host(active: false));
    await tester.pump();
    await tester.pumpWidget(host(active: true));
    for (var attempt = 0; attempt < 20; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(
      platform.playCalls,
      plays,
      reason: 'the reader paused it; the swipe back must not resume',
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
  });

  group('tapping a video decides where it plays', () {
    ChatMessage video({int id = 5}) => ChatMessage(
      id: id,
      chatId: 1,
      isOutgoing: false,
      text: '',
      date: 0,
      contentType: 'messageVideo',
      image: TdFileRef(id: 100 + id),
      video: TdFileRef(id: 200 + id),
    );

    test('a video that is a gallery page opens the viewer on it', () {
      final message = video();
      expect(
        videoOpensInGallery(
          message: message,
          gallery: [message],
          desktopWindow: false,
          splitOpen: false,
        ),
        isTrue,
      );
    });

    test('a rich-message block is not a gallery page', () {
      // Same message id, but the block carries its own picture.
      final host = video();
      final block = ChatMessage(
        id: host.id,
        chatId: host.chatId,
        isOutgoing: false,
        text: '',
        date: 0,
        contentType: 'messageVideo',
        image: TdFileRef(id: 999),
        video: TdFileRef(id: 998),
      );
      expect(
        videoOpensInGallery(
          message: block,
          gallery: [host],
          desktopWindow: false,
          splitOpen: false,
        ),
        isFalse,
      );
    });

    test('animations and video notes keep the player route', () {
      for (final type in ['messageAnimation', 'messageVideoNote']) {
        final message = ChatMessage(
          id: 7,
          chatId: 1,
          isOutgoing: false,
          text: '',
          date: 0,
          contentType: type,
          image: TdFileRef(id: 107),
          video: TdFileRef(id: 207),
        );
        expect(
          videoOpensInGallery(
            message: message,
            gallery: [message],
            desktopWindow: false,
            splitOpen: false,
          ),
          isFalse,
          reason: '$type is not a page of the media gallery',
        );
      }
    });

    test('a desktop window or an open split pane keeps the player', () {
      final message = video();
      expect(
        videoOpensInGallery(
          message: message,
          gallery: [message],
          desktopWindow: true,
          splitOpen: false,
        ),
        isFalse,
      );
      expect(
        videoOpensInGallery(
          message: message,
          gallery: [message],
          desktopWindow: false,
          splitOpen: true,
        ),
        isFalse,
      );
    });
  });
}
