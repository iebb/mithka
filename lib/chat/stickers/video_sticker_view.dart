import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../components/photo_avatar.dart';
import '../../media/looping_media_playback.dart';
import '../../media/sticker_frames.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_image_loader.dart';
import '../../tdlib/td_models.dart';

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
  StickerFrames? _controller;
  ui.Image? _image;
  Timer? _nextFrame;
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

  /// Keeps a sticker alive across a short overscroll instead of tearing its
  /// decoder down and rebuilding it on the way back.
  static const double _visibilityMargin = 64;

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

    try {
      final path = await TdFileCenter.shared.pathFor(ref, accountSlot: slot);
      if (!_ownsLoad(generation, ref, slot, lease)) return;
      if (path == null) {
        _clearLoadLease(lease);
        return;
      }
      final player = StickerFrames();
      _controller = player;
      await player.start(path);
      final clock = Stopwatch();
      var deadline = Duration.zero;
      Future<void> advance() async {
        if (!_ownsLoad(generation, ref, slot, lease)) return;
        final frame = await player.next();
        if (!_ownsLoad(generation, ref, slot, lease)) {
          frame?.$1.dispose();
          return;
        }
        if (frame == null) {
          _failPlayback();
          return;
        }
        final previous = _image;
        setState(() {
          _image = frame.$1;
          _loadPending = false;
        });
        previous?.dispose();
        if (!clock.isRunning) clock.start();
        // Schedule against the clip clock, including the last frame's hold.
        // A late packet may catch up by one frame, never an unbounded burst.
        deadline += frame.$2;
        if (deadline < clock.elapsed) deadline = clock.elapsed;
        _nextFrame = Timer(deadline - clock.elapsed, () {
          unawaited(
            advance().catchError((Object _) {
              if (_ownsLoad(generation, ref, slot, lease)) _failPlayback();
            }),
          );
        });
        if (previous == null) widget.onReady?.call();
      }

      await advance();
    } catch (_) {
      if (_ownsLoad(generation, ref, slot, lease)) _failPlayback();
    }
  }

  void _failPlayback() {
    _fallbackOnly = true;
    _releasePlayback();
    // Without a thumbnail this view stays blank, so let the caller keep its
    // own placeholder rather than reporting a ready frame.
    if (widget.fallback != null) widget.onReady?.call();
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

  void _releasePlayback({bool rebuild = true}) {
    ++_generation;
    _leaseWaiter?.cancel();
    _leaseWaiter = null;
    _loadPending = false;
    _nextFrame?.cancel();
    _nextFrame = null;
    final controller = _controller;
    final lease = _lease;
    _controller = null;
    _lease = null;
    _image?.dispose();
    _image = null;
    if (controller == null) {
      lease?.release();
    } else {
      unawaited(controller.close().whenComplete(() => lease?.release()));
    }
    if (controller != null && rebuild && mounted) setState(() {});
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
    final image = _image;
    if (image == null || _fallbackOnly) {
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
    return RawImage(image: image, fit: BoxFit.contain);
  }
}
