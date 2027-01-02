//
//  looping_video_view.dart
//
//  Muted, lifecycle-aware playback for Telegram animations. The thumbnail
//  remains visible while TDLib downloads the file and the decoder prepares
//  its first frame.
//

import 'dart:async';
import 'dart:io';
import 'package:cineplay/video_player.dart';
import 'package:flutter/material.dart';
import '../../components/photo_avatar.dart';
import '../../media/inline_video_motion_guard.dart';
import '../../media/looping_media_playback.dart';
import '../../media/video_playback_reporting.dart';
import '../../media/video_view_compatibility.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_image_loader.dart';
import '../../tdlib/td_models.dart';

class LoopingVideoView extends StatefulWidget {
  const LoopingVideoView({
    super.key,
    required this.file,
    this.fallback,
    this.fit = BoxFit.contain,
    this.showDownloadProgress = false,
    this.active = true,
  });

  final TdFileRef file;
  final TdFileRef? fallback;
  final BoxFit fit;
  final bool showDownloadProgress;

  /// Whether this surface is the one the reader is looking at.
  ///
  /// A pager keeps its neighbouring pages alive, and [TickerMode] stays enabled
  /// for them, so an off-screen page would otherwise hold a native player and
  /// keep decoding — two videos running at once while a gallery is swiped
  /// between a video and a picture. The host knows which page is current; this
  /// flag is how it says so.
  final bool active;

  @override
  State<LoopingVideoView> createState() => _LoopingVideoViewState();
}

class _LoopingVideoViewState extends State<LoopingVideoView>
    with WidgetsBindingObserver {
  VideoPlayerController? _controller;
  int _generation = 0;
  int? _loadedId;
  String? _loadedLocalPath;
  int? _loadedSlot;
  bool _tickerEnabled = false;
  bool _appIsActive = true;
  bool _loadPending = false;
  bool _videoHasRenderedFrame = false;
  LoopingMediaPlayerLease? _lease;
  LoopingMediaPlayerWaiter? _leaseWaiter;
  VideoPlayerController? _initializingController;
  VideoPlaybackDiagnostics? _playbackDiagnostics;

  bool get _isEligible =>
      widget.active &&
      loopingMediaPlaybackIsEligible(
        tickerEnabled: _tickerEnabled,
        appIsActive: _appIsActive,
      );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _appIsActive =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    addLoopingMediaPlaybackContextListener(_handlePlaybackContextChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _reconcilePlayback(rebuildOnRelease: false);
  }

  @override
  void didUpdateWidget(LoopingVideoView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Gaining or losing the reader's attention has to release the native
    // player: this widget is still mounted either way.
    _reconcilePlayback(rebuildOnRelease: oldWidget.active != widget.active);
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
        location: VideoPlaybackLocation.inline,
        mimeType: widget.file.mimeType,
      );
      _loadedId = widget.file.id;
      _loadedLocalPath = widget.file.localPath;
      _loadedSlot = slot;
    }
    if (_controller == null && !_loadPending && _leaseWaiter == null) {
      _requestPlaybackLease();
    }
  }

  void _requestPlaybackLease() {
    if (!_isEligible ||
        _loadPending ||
        _controller != null ||
        _leaseWaiter != null) {
      return;
    }
    final ref = widget.file;
    final slot = TdClient.shared.activeSlot;
    final generation = ++_generation;
    final lease = loopingMediaPlayerPool.tryAcquire();
    if (lease != null) {
      _startLoad(lease, generation, ref, slot);
      return;
    }

    late final LoopingMediaPlayerWaiter waiter;
    waiter = loopingMediaPlayerPool.waitForLease((grantedLease) {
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

    final path = await TdFileCenter.shared.pathFor(ref);
    if (!_ownsLoad(generation, ref, slot, lease)) {
      _clearLoadLease(lease);
      return;
    }
    if (path == null) {
      _clearLoadLease(lease);
      return;
    }

    final controller = VideoPlayerController.file(
      File(path),
      videoPlayerOptions: mutedLoopingVideoPlayerOptions(),
      viewType: preferredCompatibleVideoViewType,
    );
    _initializingController = controller;
    final diagnostics = _playbackDiagnostics!;
    diagnostics.beginAttempt(
      source: VideoPlaybackSource.file,
      viewType: controller.viewType,
    );
    try {
      await controller.initialize();
      diagnostics.initialized(value: controller.value);
      await controller.setLooping(true);
      await controller.setVolume(0);
      if (!_ownsLoad(generation, ref, slot, lease)) {
        await _disposeInitializingLoad(controller, lease);
        return;
      }
      await controller.play();
    } catch (error) {
      if (_ownsLoad(generation, ref, slot, lease)) {
        diagnostics.recordFailure(
          error,
          stage: VideoFailureStage.initialization,
        );
        diagnostics.reportTerminal();
      }
      await _disposeInitializingLoad(controller, lease);
      return;
    }
    if (!_ownsLoad(generation, ref, slot, lease)) {
      await _disposeInitializingLoad(controller, lease);
      return;
    }
    if (identical(_initializingController, controller)) {
      _initializingController = null;
    }
    _loadPending = false;
    controller.addListener(() {
      if (!_ownsAttempt(generation, ref, slot)) {
        return;
      }
      if (controller.value.hasError) {
        diagnostics.recordFailure(
          controller.value.errorDescription,
          stage: VideoFailureStage.playback,
        );
        diagnostics.reportTerminal();
        return;
      }
      if (!_videoHasRenderedFrame &&
          controller.value.position > Duration.zero) {
        // The player only reports a position past the start once its decoder
        // has presented frames. isInitialized alone arrives with parsed
        // metadata, so a frameless-but-initialized surface — a decoder still
        // spinning up — would
        // otherwise mount an opaque black box over the still thumbnail.
        setState(() => _videoHasRenderedFrame = true);
      }
    });
    setState(() => _controller = controller);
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
    _videoHasRenderedFrame = false;
    _leaseWaiter?.cancel();
    _leaseWaiter = null;
    _loadPending = false;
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

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    removeLoopingMediaPlaybackContextListener(_handlePlaybackContextChanged);
    _releasePlayback(rebuild: false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (widget.fallback case final fallback?)
          TDImage(
            photo: fallback,
            cornerRadius: 0,
            fit: widget.fit,
            showProgress: widget.showDownloadProgress,
          )
        else if (widget.file.miniThumb case final mini?)
          Image.memory(
            mini,
            fit: widget.fit,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        if (controller != null &&
            controller.value.isInitialized &&
            _videoHasRenderedFrame)
          InlineVideoMotionGuard(
            viewType: controller.viewType,
            child: FittedBox(
              fit: widget.fit,
              child: SizedBox(
                width: controller.value.size.width,
                height: controller.value.size.height,
                // Inline previews have no controls of their own. Keeping the
                // native view out of hit testing lets the enclosing message
                // gesture open fullscreen playback on direct-surface devices.
                child: IgnorePointer(child: VideoPlayer(controller)),
              ),
            ),
          ),
      ],
    );
  }
}
