//
//  gallery_close_pause_test.dart
//
//  Closing the full-screen gallery must silence the video on the FIRST frame of
//  the exit transition. The close path only pops the route; the reverse
//  transition runs ~240ms and the async dispose chain (PiP cancel + platform
//  dispose) runs after that, so without an explicit pause the soundtrack
//  lingers for a few hundred milliseconds after the reader closes the viewer.
//
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/media/full_image_viewer.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/tdlib/td_image_loader.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/app_motion.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import '../support/l10n_fixtures.dart';

class _FakeVideoPlatform extends VideoPlayerPlatform {
  static const duration = Duration(minutes: 2);
  final Map<int, StreamController<VideoEvent>> _events = {};
  var _nextPlayerId = 1;
  var playCalls = 0;
  var pauseCalls = 0;
  var disposeCalls = 0;

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final playerId = _nextPlayerId++;
    _events[playerId] = StreamController<VideoEvent>.broadcast();
    return playerId;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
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
  Future<void> play(int playerId) async {
    playCalls++;
  }

  @override
  Future<void> pause(int playerId) async {
    pauseCalls++;
  }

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

late String _mediaPath;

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

void main() {
  setUpAll(() async {
    L10nFixtures.load().install();
    SharedPreferences.setMockInitialValues(const {});
    _mediaPath = File('pubspec.yaml').absolute.path;
  });

  setUp(() {
    TdFileCenter.pathWaitTimeout = const Duration(milliseconds: 1);
    for (var id = 41; id <= 43; id++) {
      TdFileCenter.shared.rememberForTest(0, id, _mediaPath);
    }
  });

  tearDown(() {
    TdFileCenter.pathWaitTimeout = const Duration(seconds: 180);
  });

  testWidgets('closing the gallery silences the player on the first frame', (
    tester,
  ) async {
    final previous = VideoPlayerPlatform.instance;
    final platform = _FakeVideoPlatform();
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);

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
                  AppPageRoute<void>(
                    fullscreenDialog: true,
                    allowSnapshotting: false,
                    pageBuilder: (_, _, _) => FullImageViewer(
                      items: [
                        for (var i = 0; i < 3; i++) TdFileRef(id: 41 + i),
                      ],
                      startIndex: 1,
                      animations: [null, TdFileRef(id: 77), null],
                      videoPages: [false, true, false],
                      videoStreamQuery: _completedVideoQuery,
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

    // Wait until the player actually started playing.
    for (var attempt = 0; attempt < 80 && platform.playCalls == 0; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(platform.playCalls, greaterThan(0), reason: 'player must be live');

    final live = platform.pauseCalls + platform.disposeCalls;

    // Close the gallery exactly like the X button / swipe-down does.
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pump(); // first frame of the reverse transition

    // Only a platform pause/dispose silences the native player; the widget
    // unmounting does NOT stop the sound. One frame after close it must already
    // be silent — not after the ~240ms exit transition and async dispose.
    expect(
      platform.pauseCalls + platform.disposeCalls,
      greaterThan(live),
      reason: 'closing the gallery must pause the player immediately',
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
    await tester.pump();
  });
}
