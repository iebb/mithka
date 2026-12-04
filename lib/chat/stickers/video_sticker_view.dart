//
//  video_sticker_view.dart
//
//  Plays a Telegram `.webm` (VP9 + alpha) video sticker, looping + muted.
//  Android 14+ renders the supplied static thumbnail instead of loading FVP's
//  MDK decoder: native surface creation is unstable on those releases.
//

import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';
import '../../components/photo_avatar.dart';
import '../../media/looping_media_playback.dart';
import '../../media/video_playback_reporting.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_image_loader.dart';
import '../../tdlib/td_models.dart';
import 'sticker_loop_pacing.dart';

/// FVP's Android MDK decoder can crash while creating a native video surface
/// on Android 14 and later. Video stickers always include a static thumbnail,
/// so prefer that safe representation there rather than risking the process.
@visibleForTesting
bool shouldUseStaticAndroidVideoStickerFallback(int? sdkInt) =>
    sdkInt == null || sdkInt >= 34;

class VideoStickerView extends StatefulWidget {
  const VideoStickerView({
    super.key,
    required this.file,
    this.fallback,
    this.onReady,
    this.pool,
  });
  final TdFileRef file;
  final TdFileRef? fallback;
  final VoidCallback? onReady;

  /// Native-player budget to draw from. Stickers and their pickers share
  /// [stickerPlayerPool]; other looping surfaces keep their own budget.
  final LoopingMediaPlayerPool? pool;

  @override
  State<VideoStickerView> createState() => _VideoStickerViewState();
}

class _VideoStickerViewState extends State<VideoStickerView>
    with WidgetsBindingObserver {
  VideoPlayerController? _controller;
  int? _loadedId;
  String? _loadedLocalPath;
  int? _loadedSlot;
  bool _fallbackOnly = false;
  bool _tickerEnabled = false;
  bool _appIsActive = true;
  final LoopingSurfaceVisibility _visibility = LoopingSurfaceVisibility(
    margin: _visibilityMargin,
  );
  bool _visibilityCheckScheduled = false;
  ScrollPosition? _scrollPosition;
  bool _loadPending = false;
  int _generation = 0;
  LoopingMediaPlayerLease? _lease;
  LoopingMediaPlayerWaiter? _leaseWaiter;
  VideoPlayerController? _initializingController;
  VideoPlaybackDiagnostics? _playbackDiagnostics;
  Timer? _loopReplayTimer;

  /// One pass of the clip, measured from its own position wraps, and the speed
  /// correction it earned. See [stickerLoopSpeed].
  Stopwatch? _loopStopwatch;
  double? _lastLoopPositionMs;
  bool _loopPaced = false;

  /// The clip's own timeline against the wall clock, sampled between listener
  /// ticks. A decoder that replays its loops at a fixed frame rate — rather
  /// than the file's timestamps — shows up here as a slope above 1.0.
  Duration? _slopeElapsed;
  double _slopePositionMs = 0;
  double _slopeWindowMs = 0;
  double _playbackSpeed = 1;

  /// Keeps a sticker alive across a short overscroll instead of tearing its
  /// decoder down and rebuilding it on the way back.
  static const double _visibilityMargin = 64;

  static Future<bool>? _androidNeedsStaticFallback;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _appIsActive =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    addLoopingMediaPlaybackContextListener(_handlePlaybackContextChanged);
  }

  bool get _isEligible =>
      _visibility.isOnScreen &&
      loopingMediaPlaybackIsEligible(
        tickerEnabled: _tickerEnabled,
        appIsActive: _appIsActive,
      );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _attachScrollListener();
    _scheduleVisibilityCheck();
    _reconcilePlayback(rebuildOnRelease: false);
  }

  @override
  void didUpdateWidget(VideoStickerView old) {
    super.didUpdateWidget(old);
    _scheduleVisibilityCheck();
    _reconcilePlayback(rebuildOnRelease: false);
  }

  /// Every sticker in a chat or a picker page lives in a scrollable, and only
  /// the ones inside the viewport should own a native player.
  void _attachScrollListener() {
    final position = Scrollable.maybeOf(context)?.position;
    if (identical(position, _scrollPosition)) return;
    _scrollPosition?.removeListener(_scheduleVisibilityCheck);
    _scrollPosition = position;
    _scrollPosition?.addListener(_scheduleVisibilityCheck);
  }

  void _scheduleVisibilityCheck() {
    if (_visibilityCheckScheduled || !mounted) return;
    _visibilityCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visibilityCheckScheduled = false;
      if (!mounted) return;
      final media = MediaQuery.maybeOf(context);
      final box = context.findRenderObject();
      if (media == null || box is! RenderBox || !box.attached || !box.hasSize) {
        return;
      }
      final changed = _visibility.update(
        rect: box.localToGlobal(Offset.zero) & box.size,
        screen: media.size,
      );
      if (!changed) return;
      _reconcilePlayback();
    });
  }

  @override
  void didChangeMetrics() {
    // Keyboard insets, rotation, and a sheet sliding over the list all move
    // every sticker without scrolling it.
    _scheduleVisibilityCheck();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appIsActive = state == AppLifecycleState.resumed;
    _reconcilePlayback();
  }

  void _handlePlaybackContextChanged() {
    if (!mounted) return;
    _reconcilePlayback();
  }

  void _reconcilePlayback({bool rebuildOnRelease = true}) {
    final slot = TdClient.shared.activeSlot;
    final sourceChanged =
        _loadedId != widget.file.id ||
        _loadedLocalPath != widget.file.localPath ||
        _loadedSlot != slot;
    if (!_isEligible || sourceChanged) {
      _releasePlayback(rebuild: rebuildOnRelease);
    }
    if (!_isEligible) return;
    if (sourceChanged) {
      _playbackDiagnostics = VideoPlaybackDiagnostics(
        location: VideoPlaybackLocation.sticker,
        mimeType: 'video/webm',
      );
      _loadedId = widget.file.id;
      _loadedLocalPath = widget.file.localPath;
      _loadedSlot = slot;
      _fallbackOnly = false;
    }
    if (!_fallbackOnly &&
        _controller == null &&
        !_loadPending &&
        _leaseWaiter == null) {
      _requestPlaybackLease();
    }
  }

  void _requestPlaybackLease() {
    if (!_isEligible ||
        _fallbackOnly ||
        _loadPending ||
        _controller != null ||
        _leaseWaiter != null) {
      return;
    }
    final ref = widget.file;
    final slot = TdClient.shared.activeSlot;
    final generation = ++_generation;
    final pool = widget.pool ?? stickerPlayerPool;
    final lease = pool.tryAcquire();
    if (lease != null) {
      _startLoad(lease, generation, ref, slot);
      return;
    }

    late final LoopingMediaPlayerWaiter waiter;
    waiter = pool.waitForLease((grantedLease) {
      if (identical(_leaseWaiter, waiter)) _leaseWaiter = null;
      if (!_ownsAttempt(generation, ref, slot)) {
        grantedLease.release();
        return;
      }
      _startLoad(grantedLease, generation, ref, slot);
    });
    _leaseWaiter = waiter;
  }

  void _startLoad(
    LoopingMediaPlayerLease lease,
    int generation,
    TdFileRef ref,
    int slot,
  ) {
    if (!_ownsAttempt(generation, ref, slot)) {
      lease.release();
      return;
    }
    _lease = lease;
    _loadPending = true;
    unawaited(_loadWithLease(lease, generation, ref, slot));
  }

  Future<void> _loadWithLease(
    LoopingMediaPlayerLease lease,
    int generation,
    TdFileRef ref,
    int slot,
  ) async {
    if (!_ownsLoad(generation, ref, slot, lease)) {
      _clearLoadLease(lease);
      return;
    }

    final fallbackOnly = await _useStaticFallbackOnly();
    if (!_ownsLoad(generation, ref, slot, lease)) {
      _clearLoadLease(lease);
      return;
    }
    if (fallbackOnly) {
      _fallbackOnly = true;
      _clearLoadLease(lease);
      setState(() {});
      widget.onReady?.call();
      return;
    }

    final path = await TdFileCenter.shared.pathFor(ref);
    if (!_ownsLoad(generation, ref, slot, lease)) {
      _clearLoadLease(lease);
      return;
    }
    if (path == null) {
      _clearLoadLease(lease);
      return;
    }

    final c = VideoPlayerController.file(
      File(path),
      videoPlayerOptions: mutedLoopingVideoPlayerOptions(),
    );
    _initializingController = c;
    final diagnostics = _playbackDiagnostics!;
    diagnostics.beginAttempt(
      source: VideoPlaybackSource.file,
      viewType: c.viewType,
    );
    try {
      // Looping stays with the backend: seeking to zero on every pass showed a
      // corrupted frame at the seam (a blocky black-and-white frame users read
      // as a QR code). MDK (via fvp) may ignore a loop flag applied after the
      // media is prepared (wang-bin/fvp#394), so record it first; a backend that
      // still completes the clip is replayed from the value listener.
      await c.setLooping(true);
      await c.initialize();
      diagnostics.initialized(value: c.value);
      await c.setVolume(0);
      disableLoopingMediaAudioTracks(c);
      applyWebmLoopingDecoderOverride(c);
      if (!_ownsLoad(generation, ref, slot, lease)) {
        await _disposeInitializingLoad(c, lease);
        return;
      }
      await c.play();
      _loopStopwatch = Stopwatch()..start();
      _lastLoopPositionMs = c.value.position.inMicroseconds / 1000;
      _loopPaced = false;
      _slopeElapsed = null;
      _slopePositionMs = 0;
      _slopeWindowMs = 0;
      _playbackSpeed = 1;
    } catch (error) {
      final ownsCurrentSource = _ownsLoad(generation, ref, slot, lease);
      if (ownsCurrentSource) {
        diagnostics.recordFailure(
          error,
          stage: VideoFailureStage.initialization,
        );
        diagnostics.reportTerminal();
        _fallbackOnly = true;
      }
      await _disposeInitializingLoad(c, lease);
      if (ownsCurrentSource && _ownsAttempt(generation, ref, slot)) {
        setState(() {});
        widget.onReady?.call();
      }
      return;
    }
    if (!_ownsLoad(generation, ref, slot, lease)) {
      await _disposeInitializingLoad(c, lease);
      return;
    }
    if (identical(_initializingController, c)) {
      _initializingController = null;
    }
    _loadPending = false;
    c.addListener(() {
      if (!_ownsAttempt(generation, ref, slot)) return;
      final value = c.value;
      if (value.hasError) {
        diagnostics.recordFailure(
          value.errorDescription,
          stage: VideoFailureStage.playback,
        );
        diagnostics.reportTerminal();
        return;
      }
      _paceLoop(c, generation, ref, slot);
      // A backend that ignored setLooping completes the clip once and stops on
      // its last frame; a video sticker must loop forever. Replay it after
      // video_player's own completed handler has parked it, or the wrap flashes
      // the last frame.
      if (value.isCompleted && !value.isPlaying) {
        _loopReplayTimer ??= Timer(_loopReplayDelay, () {
          _loopReplayTimer = null;
          unawaited(_replayCompletedSticker(c, generation, ref, slot));
        });
      }
    });
    setState(() => _controller = c);
    widget.onReady?.call();
  }

  static const _loopReplayDelay = Duration(milliseconds: 50);

  /// Times one loop of a self-looping backend and, if that loop is shorter than
  /// the clip's declared duration, slows playback down by exactly that ratio so
  /// a pass takes as long as the file says. MDK (fvp) ends a pass on the last
  /// frame's presentation time, losing that frame's hold: six frames at 0.48s
  /// looped in 0.40s, a fifth fast, on every pass.
  ///
  /// The correction runs once — a second measurement through a re-timed clip
  /// would compound itself.
  void _paceLoop(
    VideoPlayerController c,
    int generation,
    TdFileRef ref,
    int slot,
  ) {
    final stopwatch = _loopStopwatch;
    if (stopwatch == null || !_ownsAttempt(generation, ref, slot)) return;
    final positionMs = c.value.position.inMicroseconds / 1000;
    final previous = _lastLoopPositionMs;
    final previousSlopeElapsed = _slopeElapsed;
    final slopeElapsed = stopwatch.elapsed;
    _lastLoopPositionMs = positionMs;
    _slopeElapsed = slopeElapsed;
    if (previous != null && previousSlopeElapsed != null) {
      final advanced = positionMs - previous;
      final elapsedMs =
          (slopeElapsed - previousSlopeElapsed).inMicroseconds / 1000;
      // A wrap ends the sample: the next window starts at the new pass.
      if (advanced >= 0 && elapsedMs > 0) {
        _slopePositionMs += advanced;
        _slopeWindowMs += elapsedMs;
        if (_slopeWindowMs >= 400 && _slopePositionMs > 200) {
          final ratio = _slopePositionMs / _slopeWindowMs;
          final speed = stickerSlopeSpeed(ratio, current: _playbackSpeed);
          _slopePositionMs = 0;
          _slopeWindowMs = 0;
          if ((speed - _playbackSpeed).abs() > 0.02) {
            _playbackSpeed = speed;
            unawaited(
              c.setPlaybackSpeed(speed).catchError((Object _) {
                // A backend that cannot re-time keeps its own pace.
              }),
            );
          }
        }
      } else {
        _slopePositionMs = 0;
        _slopeWindowMs = 0;
      }
    }
    if (_loopPaced) return;
    // A position that jumps backwards is the loop's own wrap.
    if (previous == null || positionMs + 1 >= previous) return;
    final pass = stopwatch.elapsed;
    stopwatch
      ..reset()
      ..start();
    final speed = stickerLoopSpeed(c.value.duration, pass);
    if (speed == 1.0) {
      _loopPaced = true;
      return;
    }
    _loopPaced = true;
    _playbackSpeed = speed;
    unawaited(
      c.setPlaybackSpeed(speed).catchError((Object _) {
        // A backend that cannot re-time keeps its own pace.
      }),
    );
  }

  Future<void> _replayCompletedSticker(
    VideoPlayerController controller,
    int generation,
    TdFileRef ref,
    int slot,
  ) async {
    if (!mounted ||
        !identical(_controller, controller) ||
        !_ownsAttempt(generation, ref, slot)) {
      return;
    }
    final value = controller.value;
    if (!value.isCompleted || value.isPlaying || value.hasError) return;
    try {
      await controller.seekTo(Duration.zero);
      await controller.play();
    } catch (_) {
      // A failed replay leaves the last frame up; the next reconcile retries.
    }
  }

  bool _ownsAttempt(int generation, TdFileRef ref, int slot) =>
      mounted &&
      _isEligible &&
      generation == _generation &&
      _loadedId == ref.id &&
      _loadedLocalPath == ref.localPath &&
      _loadedSlot == slot &&
      slot == TdClient.shared.activeSlot;

  bool _ownsLoad(
    int generation,
    TdFileRef ref,
    int slot,
    LoopingMediaPlayerLease lease,
  ) =>
      _ownsAttempt(generation, ref, slot) &&
      identical(_lease, lease) &&
      !lease.isReleased;

  void _clearLoadLease(LoopingMediaPlayerLease lease) {
    if (identical(_lease, lease)) {
      _lease = null;
      _loadPending = false;
      lease.release();
    }
  }

  Future<void> _disposeInitializingLoad(
    VideoPlayerController controller,
    LoopingMediaPlayerLease lease,
  ) async {
    if (!identical(_initializingController, controller)) return;
    _initializingController = null;
    final ownsLease = identical(_lease, lease);
    if (ownsLease) {
      _lease = null;
    }
    try {
      await controller.dispose();
    } catch (_) {
      // Native teardown failures must not become uncaught async errors.
    } finally {
      if (ownsLease) {
        if (_lease == null && _initializingController == null) {
          _loadPending = false;
        }
        lease.release();
      }
    }
  }

  void _releasePlayback({bool rebuild = true}) {
    ++_generation;
    _leaseWaiter?.cancel();
    _leaseWaiter = null;
    _loadPending = false;
    _loopReplayTimer?.cancel();
    _loopReplayTimer = null;
    _loopStopwatch?.stop();
    _loopStopwatch = null;
    _lastLoopPositionMs = null;
    _loopPaced = false;
    final controller = _controller;
    final initializingController = _initializingController;
    final lease = _lease;
    _controller = null;
    _initializingController = null;
    _lease = null;
    final controllers = <VideoPlayerController>{
      ?controller,
      ?initializingController,
    };
    if (controllers.isEmpty) {
      lease?.release();
    } else {
      unawaited(_disposeReleasedControllers(controllers, lease));
    }
    if (controller != null && rebuild && mounted) setState(() {});
  }

  Future<void> _disposeReleasedControllers(
    Set<VideoPlayerController> controllers,
    LoopingMediaPlayerLease? lease,
  ) async {
    try {
      await Future.wait(
        controllers.map((current) async {
          try {
            await current.dispose();
          } catch (_) {
            // Continue tearing down the remaining native players.
          }
        }),
      );
    } finally {
      lease?.release();
    }
  }

  static Future<bool> _useStaticFallbackOnly() {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return Future.value(false);
    }
    return _androidNeedsStaticFallback ??= _androidSdkInt().then(
      shouldUseStaticAndroidVideoStickerFallback,
    );
  }

  static Future<int?> _androidSdkInt() async {
    try {
      final info = await const MethodChannel(
        'mithka/app_info',
      ).invokeMapMethod<String, Object?>('info');
      final sdkInt = info?['sdkInt'];
      return sdkInt is int ? sdkInt : null;
    } catch (_) {
      return null;
    }
  }

  @override
  void dispose() {
    _scrollPosition?.removeListener(_scheduleVisibilityCheck);
    _scrollPosition = null;
    WidgetsBinding.instance.removeObserver(this);
    removeLoopingMediaPlaybackContextListener(_handlePlaybackContextChanged);
    _releasePlayback(rebuild: false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    if (c == null || !c.value.isInitialized || _fallbackOnly) {
      final fallback = widget.fallback;
      if (fallback == null) return const SizedBox.expand();
      return TDImage(photo: fallback, cornerRadius: 0, fit: BoxFit.contain);
    }
    return VideoPlayer(c);
  }
}
