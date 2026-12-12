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
import '../../media/webm_header.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_image_loader.dart';
import '../../tdlib/td_models.dart';
import 'sticker_loop_pacing.dart';

/// FVP's Android MDK decoder can crash while creating a native video surface
/// on Android 14 and later. Use the thumbnail or placeholder on those devices.
@visibleForTesting
bool shouldUseStaticAndroidVideoStickerFallback(int? sdkInt) =>
    sdkInt == null || sdkInt >= 34;

/// Whether the sticker's loop must be driven from Dart instead of the decoder.
///
/// MDK (through fvp) ends a pass at the last frame's presentation time, so the
/// frame's hold is missing from every loop until the caller inserts it. On
/// Android only the alpha WebM path uses MDK; the platform player owns the
/// other files. On the other platforms WebM itself is decoded by the same
/// backend, so every video sticker needs the Dart-driven loop.
@visibleForTesting
bool shouldDriveWebmStickerLoop({
  required TargetPlatform platform,
  required bool hasAlpha,
}) {
  if (platform == TargetPlatform.android) return hasAlpha;
  return true;
}

final Map<String, WebmHeaderInfo> _webmInfoByPath = <String, WebmHeaderInfo>{};

Future<WebmHeaderInfo> _webmInfo(String path) async {
  final cached = _webmInfoByPath[path];
  if (cached != null) return cached;
  WebmHeaderInfo info;
  try {
    info = webmHeaderInfo(await File(path).readAsBytes());
  } catch (_) {
    // Still downloading. The platform route likewise sends an undecidable
    // file to the software decoder, so assume the loop needs the same care
    // and decide again when the file can be read.
    return WebmHeaderInfo.unknown;
  }
  if (_webmInfoByPath.length > 128) _webmInfoByPath.clear();
  return _webmInfoByPath[path] = info;
}

class VideoStickerView extends StatefulWidget {
  const VideoStickerView({
    super.key,
    required this.file,
    this.accountSlot,
    this.fallback,
    this.placeholder,
    this.onReady,
    this.pool,
  });
  final TdFileRef file;
  final int? accountSlot;
  final TdFileRef? fallback;
  final Widget? placeholder;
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
  bool _playbackStarted = false;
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

  /// True when the decoder's own loop drops the last frame's hold (MDK). The
  /// clip keeps its native loop; a timer pauses it at the boundary for the
  /// missing hold, then lets it continue into the next pass.
  bool _driveLoop = false;
  Duration? _frameDuration;
  Duration? _declaredDuration;
  Timer? _loopHoldTimer;
  Stopwatch? _passStopwatch;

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
    final slot = widget.accountSlot ?? TdClient.shared.activeSlot;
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
    final slot = widget.accountSlot ?? TdClient.shared.activeSlot;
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
      if (widget.fallback != null) widget.onReady?.call();
      return;
    }

    final path = await TdFileCenter.shared.pathFor(ref, accountSlot: slot);
    if (!_ownsLoad(generation, ref, slot, lease)) {
      _clearLoadLease(lease);
      return;
    }
    if (path == null) {
      _clearLoadLease(lease);
      return;
    }

    final info = path.toLowerCase().endsWith('.webm')
        ? await _webmInfo(path)
        : null;
    if (!_ownsLoad(generation, ref, slot, lease)) {
      _clearLoadLease(lease);
      return;
    }
    final driveLoop = info != null
        ? shouldDriveWebmStickerLoop(
            platform: defaultTargetPlatform,
            hasAlpha: info.hasAlpha,
          )
        : false;
    _driveLoop = driveLoop;
    _frameDuration = driveLoop ? info.frameDuration : null;
    _declaredDuration = driveLoop ? info.duration : null;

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
      // Keep the backend's own loop. MDK ends a pass at the last frame's
      // timestamp, so its hold is inserted by pausing the native loop before
      // the wrap; seeking every pass was measured to flash a corrupt first
      // frame on device.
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
      _passStopwatch = Stopwatch()..start();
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
        if (widget.fallback != null) widget.onReady?.call();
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
        _fallbackOnly = true;
        _releasePlayback();
        if (widget.fallback != null) widget.onReady?.call();
        return;
      }
      if (!_playbackStarted && value.position > Duration.zero) {
        setState(() => _playbackStarted = true);
        widget.onReady?.call();
      }
      // A backend that ignored setLooping completes the clip once and stops on
      // its last frame; a video sticker must loop forever. A backend that drops
      // the last frame's hold completes early on every pass, so the missing
      // time is added before the replay.
      if (value.isCompleted && !value.isPlaying) {
        // The backend finished the clip instead of looping it. The boundary
        // pause cannot help a stopped player; hand over to the completion
        // replay (which seeks once) and stop pacing.
        _loopHoldTimer?.cancel();
        _loopHoldTimer = null;
        _passStopwatch?.stop();
        final hold = _driveLoop
            ? stickerLoopHold(
                value.duration,
                _passStopwatch?.elapsed ?? Duration.zero,
              )
            : _loopReplayDelay;
        _loopReplayTimer ??= Timer(hold + _replayTimerSlack, () {
          _loopReplayTimer = null;
          unawaited(_replayCompletedSticker(c, generation, ref, slot));
        });
      }
    });
    setState(() {
      _controller = c;
      _playbackStarted = c.value.position > Duration.zero;
    });
    _startLoopPacing(c);
    if (_playbackStarted) widget.onReady?.call();
  }

  static const _loopReplayDelay = Duration(milliseconds: 50);

  /// Gives the player a moment to park the completed frame before the seek.
  static const _replayTimerSlack = Duration(milliseconds: 1);

  /// Pause exactly at the decoder's boundary. The platform call itself takes a
  /// few milliseconds, so the hold lands just after the last frame appears
  /// rather than on the frame before it; a deliberate lead would freeze the
  /// second-to-last frame and leave the authored tail unshown.
  static const _loopPauseLead = Duration.zero;

  void _startLoopPacing(VideoPlayerController controller) {
    if (!_driveLoop) return;
    final segments = stickerLoopSegments(
      _declaredDuration ?? controller.value.duration,
      _frameDuration,
    );
    if (segments == null) return;
    _scheduleLoopPause(controller, segments);
  }

  void _scheduleLoopPause(
    VideoPlayerController controller,
    StickerLoopSegments segments,
  ) {
    _loopHoldTimer?.cancel();
    final pass = segments.pass > _loopPauseLead
        ? segments.pass - _loopPauseLead
        : segments.pass;
    _loopHoldTimer = Timer(pass, () {
      if (!_ownsLoopPacing(controller)) return;
      unawaited(
        controller
            .pause()
            .then((_) {
              if (!_ownsLoopPacing(controller)) return;
              _loopHoldTimer = Timer(segments.hold, () {
                if (!_ownsLoopPacing(controller)) return;
                unawaited(
                  controller
                      .play()
                      .then((_) {
                        if (_ownsLoopPacing(controller)) {
                          _scheduleLoopPause(controller, segments);
                        }
                      })
                      .catchError((Object _) {
                        // A backend that cannot resume keeps the last frame.
                      }),
                );
              });
            })
            .catchError((Object _) {
              // A backend that cannot pause keeps its own loop.
            }),
      );
    });
  }

  bool _ownsLoopPacing(VideoPlayerController controller) =>
      mounted &&
      identical(_controller, controller) &&
      _isEligible &&
      !controller.value.hasError;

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
      _passStopwatch
        ?..reset()
        ..start();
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
      slot == (widget.accountSlot ?? TdClient.shared.activeSlot);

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
    _playbackStarted = false;
    _leaseWaiter?.cancel();
    _leaseWaiter = null;
    _loadPending = false;
    _loopReplayTimer?.cancel();
    _loopReplayTimer = null;
    _loopHoldTimer?.cancel();
    _loopHoldTimer = null;
    _passStopwatch?.stop();
    _passStopwatch = null;
    _frameDuration = null;
    _declaredDuration = null;
    _driveLoop = false;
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
    if (c == null ||
        !c.value.isInitialized ||
        !_playbackStarted ||
        _fallbackOnly) {
      final fallback = widget.fallback;
      if (fallback == null) {
        return widget.placeholder ?? const SizedBox.expand();
      }
      return TDImage(
        photo: fallback,
        accountSlot: widget.accountSlot,
        cornerRadius: 0,
        fit: BoxFit.contain,
      );
    }
    return VideoPlayer(c);
  }
}
