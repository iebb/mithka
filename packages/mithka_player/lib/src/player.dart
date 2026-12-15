import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:video_player/video_player.dart';

import 'controls.dart';
import 'video_source.dart';
import 'video_thumbnail.dart';

typedef PlayerLayer = Widget Function(BuildContext, MithkaVideoChromeScope);

/// Hosts Mithka's controls over a video_player surface. Chat owns controller
/// recovery and handoff. A standalone window instead supplies just a source.
class MithkaVideoPlayer extends StatefulWidget {
  const MithkaVideoPlayer({
    super.key,
    required this.source,
    required this.chromeBuilder,
    this.controller,
    this.width,
    this.height,
    this.initialMuted = false,
    this.autofocus = false,
    this.enableKeyboardShortcuts = true,
    this.enableScrollVolume = true,
    this.controlsEnabled = true,
    this.isFullscreen = false,
    this.isPictureInPicture = false,
    this.labels = const MithkaVideoPlayerLabels(),
    this.chapters = const [],
    this.loadingBuilder,
    this.surfaceInteractionBuilder,
    this.overlayBuilder,
    this.externalVolume,
    this.volumeDelegate,
    this.speedDelegate,
    this.onReady,
    this.onPlaybackStateChanged,
    this.onError,
    this.onPositionChanged,
    this.onEnded,
    this.onVolumeChanged,
    this.onClose,
    this.onPrevious,
    this.onNext,
    this.onToggleFullscreen,
    this.onFullscreenChanged,
    this.onPictureInPictureChanged,
  });

  final MithkaVideoSource source;
  final VideoPlayerController? controller;
  final int? width, height;
  final bool initialMuted,
      autofocus,
      enableKeyboardShortcuts,
      enableScrollVolume;
  final bool controlsEnabled, isFullscreen, isPictureInPicture;
  final MithkaVideoPlayerLabels labels;
  final List<MithkaVideoChapter> chapters;
  final PlayerLayer chromeBuilder;
  final PlayerLayer? overlayBuilder;
  final WidgetBuilder? loadingBuilder;
  final Widget Function(BuildContext, MithkaVideoChromeScope, Widget)?
  surfaceInteractionBuilder;
  final double? externalVolume;
  final Future<double> Function(double)? volumeDelegate;
  final Future<void> Function(double)? speedDelegate;
  final ValueChanged<VideoPlayerController>? onReady;
  final ValueChanged<MithkaVideoPlaybackState>? onPlaybackStateChanged;
  final ValueChanged<MithkaVideoPlayerError>? onError;
  final ValueChanged<Duration>? onPositionChanged;
  final ValueChanged<double>? onVolumeChanged;
  final VoidCallback? onEnded, onClose, onPrevious, onNext, onToggleFullscreen;
  final ValueChanged<bool>? onFullscreenChanged;
  final FutureOr<void> Function(bool)? onPictureInPictureChanged;

  @override
  State<MithkaVideoPlayer> createState() => _PlayerState();
}

class _PlayerState extends State<MithkaVideoPlayer>
    implements MithkaVideoActions {
  late VideoPlayerController _video;
  bool _owns = false, _visible = true, _pipBusy = false, _failed = false;
  int _generation = 0, _volumeRequest = 0, _turns = 0;
  BoxFit _fit = BoxFit.contain;
  Duration? _preview, _position;
  double _audible = 1;
  Timer? _hide, _stall;
  bool _buffering = false;
  MithkaVideoPlaybackState? _state;
  bool _mouse = false;
  double? _doubleTapFraction;
  VideoPlayerValue? _lastPainted;

  double get _volume => widget.externalVolume ?? _video.value.volume;
  bool _current(int generation) => mounted && generation == _generation;

  @override
  void initState() {
    super.initState();
    _attach();
  }

  @override
  void didUpdateWidget(MithkaVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller) ||
        (widget.controller == null && widget.source != oldWidget.source)) {
      _detach();
      _attach();
    } else if (widget.controlsEnabled != oldWidget.controlsEnabled) {
      _visible = widget.controlsEnabled;
      _scheduleHide();
    }
  }

  void _attach() {
    _owns = widget.controller == null;
    _video = widget.controller ?? widget.source.createController();
    _state = null;
    _lastPainted = null;
    _doubleTapFraction = null;
    _failed = _pipBusy = _buffering = false;
    _position = _preview = null;
    _turns = 0;
    _fit = BoxFit.contain;
    _visible = widget.controlsEnabled;
    _audible = _volume > 0 ? _volume : 1;
    final generation = _generation;
    if (_owns) {
      unawaited(_open(generation));
    } else {
      _video.addListener(_changed);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_current(generation)) _changed();
      });
    }
  }

  Future<void> _open(int generation) async {
    final video = _video;
    try {
      await video.initialize();
      if (!_current(generation)) return;
      if (widget.initialMuted) await video.setVolume(0);
      if (!_current(generation)) return;
      video.addListener(_changed);
      widget.onReady?.call(video);
      _changed();
      if (_current(generation) && !_failed) await video.play();
    } catch (e, st) {
      if (_current(generation)) _fail(e, st);
    }
  }

  void _detach() {
    ++_generation;
    _hide?.cancel();
    _stall?.cancel();
    _stall = null;
    _video.removeListener(_changed);
    if (_owns) unawaited(_video.dispose());
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  void _fail(Object cause, StackTrace? trace) {
    if (_failed) return;
    _failed = true;
    _state = MithkaVideoPlaybackState.failed;
    setState(() {});
    widget.onPlaybackStateChanged?.call(_state!);
    widget.onError?.call(
      MithkaVideoPlayerError(
        widget.labels.failed,
        cause: cause,
        stackTrace: trace,
      ),
    );
  }

  void _changed() {
    if (!mounted || _failed) return;
    final value = _video.value;
    if (value.hasError) {
      _fail(value.errorDescription ?? widget.labels.failed, null);
      return;
    }
    if (!value.isInitialized) return;
    final next = value.isCompleted
        ? MithkaVideoPlaybackState.completed
        : value.isBuffering && value.isPlaying
        ? MithkaVideoPlaybackState.buffering
        : value.isPlaying
        ? MithkaVideoPlaybackState.playing
        : MithkaVideoPlaybackState.paused;
    if (next == MithkaVideoPlaybackState.buffering) {
      _stall ??= Timer(const Duration(milliseconds: 350), () {
        if (mounted && !_failed) setState(() => _buffering = true);
      });
    } else {
      _stall?.cancel();
      _stall = null;
      _buffering = false;
    }
    if (_volume > 0) _audible = _volume;
    final last = _lastPainted;
    final stateChanged = _state != next;
    if (stateChanged) {
      _state = next;
      _scheduleHide();
      widget.onPlaybackStateChanged?.call(next);
      if (next == MithkaVideoPlaybackState.completed) widget.onEnded?.call();
    }
    final positionChanged =
        _position == null ||
        (value.position - _position!).abs() >=
            const Duration(milliseconds: 200) ||
        value.isCompleted;
    if (positionChanged) {
      _position = value.position;
      widget.onPositionChanged?.call(value.position);
    }
    // The platform surface paints frames independently. Avoid rebuilding the
    // controls for every high-frequency playback or download notification.
    if (stateChanged ||
        positionChanged ||
        last == null ||
        last.duration != value.duration ||
        last.size != value.size ||
        last.volume != value.volume ||
        last.playbackSpeed != value.playbackSpeed ||
        last.isLooping != value.isLooping ||
        !value.isPlaying) {
      _lastPainted = value;
      setState(() {});
    }
  }

  void _scheduleHide() {
    _hide?.cancel();
    if (!_visible || _preview != null || !_video.value.isPlaying || _pipBusy) {
      return;
    }
    _hide = Timer(const Duration(seconds: 5), hideControls);
  }

  @override
  void showControls() {
    if (!mounted || !widget.controlsEnabled) return;
    if (!_visible) setState(() => _visible = true);
    _scheduleHide();
  }

  @override
  void hideControls() {
    _hide?.cancel();
    if (mounted && _visible && _preview == null) {
      setState(() => _visible = false);
    }
  }

  @override
  void toggleControls() => _visible ? hideControls() : showControls();

  Future<void> _run(
    Future<void> Function(VideoPlayerController) operation,
  ) async {
    if (!mounted || _failed || !_video.value.isInitialized) return;
    final generation = _generation;
    showControls();
    try {
      await operation(_video);
    } catch (e, st) {
      if (_current(generation) && !_failed) {
        widget.onError?.call(
          MithkaVideoPlayerError(
            widget.labels.failed,
            cause: e,
            stackTrace: st,
          ),
        );
      }
    }
  }

  @override
  Future<void> togglePlayback() =>
      _run((video) => video.value.isPlaying ? video.pause() : video.play());

  @override
  Future<void> seekTo(Duration position) =>
      _run((video) => video.seekTo(position));
  @override
  Future<void> seekBy(Duration delta) => seekTo(_video.value.position + delta);

  @override
  Future<void> setVolume(double volume) => _run((video) async {
    final token = ++_volumeRequest;
    final generation = _generation;
    final gain = volume.clamp(0.0, 1.0);
    final delegate = widget.volumeDelegate;
    if (delegate == null) await video.setVolume(gain);
    final applied = delegate == null ? gain : await delegate(gain);
    if (_current(generation) && token == _volumeRequest) {
      widget.onVolumeChanged?.call(applied);
    }
  });

  @override
  Future<void> toggleMute() => setVolume(_volume > 0 ? 0 : _audible);
  @override
  Future<void> setPlaybackSpeed(double speed) => _run(
    (video) =>
        widget.speedDelegate?.call(speed) ?? video.setPlaybackSpeed(speed),
  );
  @override
  Future<void> setLooping(bool value) =>
      _run((video) => video.setLooping(value));
  @override
  Future<void> toggleLooping() => setLooping(!_video.value.isLooping);

  Duration _at(double fraction) =>
      _video.value.duration * fraction.clamp(0.0, 1.0);
  @override
  void beginScrub(double fraction) => updateScrub(fraction);
  @override
  void updateScrub(double fraction) {
    if (!mounted) return;
    setState(() => _preview = _at(fraction));
    showControls();
  }

  @override
  Future<void> endScrub(double fraction) async {
    if (!mounted) return;
    final target = _at(fraction);
    setState(() => _preview = null);
    await seekTo(target);
  }

  @override
  void requestFullscreen(bool fullscreen) {
    if (!mounted || fullscreen == widget.isFullscreen) return;
    if (widget.onFullscreenChanged != null) {
      widget.onFullscreenChanged!(fullscreen);
    } else {
      widget.onToggleFullscreen?.call();
    }
  }

  @override
  Future<void> requestPictureInPicture(bool enabled) async {
    if (!mounted || _pipBusy || widget.onPictureInPictureChanged == null) {
      return;
    }
    final generation = _generation;
    setState(() => _pipBusy = true);
    try {
      await _run((_) async => widget.onPictureInPictureChanged!(enabled));
    } finally {
      if (_current(generation)) {
        setState(() => _pipBusy = false);
        _scheduleHide();
      }
    }
  }

  @override
  void setRotationQuarterTurns(int turns) {
    if (mounted) setState(() => _turns = turns % 4);
  }

  @override
  void rotateClockwise() => setRotationQuarterTurns(_turns + 1);
  @override
  void setFit(BoxFit fit) {
    if (mounted) setState(() => _fit = fit);
  }

  @override
  void toggleFit() =>
      setFit(_fit == BoxFit.contain ? BoxFit.cover : BoxFit.contain);
  @override
  Future<void> stepFrames(int frames) => _run((video) async {
    final generation = _generation;
    if (video.value.isPlaying) await video.pause();
    if (_current(generation)) {
      await video.seekTo(
        video.value.position + Duration(milliseconds: 33 * frames),
      );
    }
  });
  @override
  Future<Uint8List?> captureFrame({int? width, int? height}) async {
    if (!mounted) return null;
    final generation = _generation;
    final bytes = await MithkaVideoThumbnail.generateRequest(
      MithkaVideoThumbnailRequest(
        source: widget.source,
        position: _video.value.position,
        maxWidth: width ?? 1280,
        quality: 92,
      ),
    );
    return _current(generation) ? bytes : null;
  }

  @override
  Future<void> seekToChapter(MithkaVideoChapter chapter) =>
      seekTo(chapter.position);
  @override
  Future<void> nextChapter() async {
    if (!mounted) return;
    for (final chapter in widget.chapters) {
      if (chapter.position > _video.value.position) {
        return seekToChapter(chapter);
      }
    }
  }

  @override
  Future<void> previousChapter() async {
    if (!mounted) return;
    for (final chapter in widget.chapters.reversed) {
      if (chapter.position <
          _video.value.position - const Duration(seconds: 2)) {
        return seekToChapter(chapter);
      }
    }
    await seekTo(Duration.zero);
  }

  KeyEventResult _shortcut(FocusNode node, KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    if (!widget.controlsEnabled ||
        !widget.enableKeyboardShortcuts ||
        event is KeyUpEvent ||
        keyboard.isAltPressed ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final once = event is KeyDownEvent;
    const delta = Duration(seconds: 10);
    if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.keyJ) {
      unawaited(seekBy(-delta));
    } else if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.keyL) {
      unawaited(seekBy(delta));
    } else if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown) {
      unawaited(
        setVolume(_volume + (key == LogicalKeyboardKey.arrowUp ? .05 : -.05)),
      );
    } else if (key == LogicalKeyboardKey.bracketLeft ||
        key == LogicalKeyboardKey.bracketRight) {
      final speed =
          _video.value.playbackSpeed +
          (key == LogicalKeyboardKey.bracketRight ? .25 : -.25);
      unawaited(setPlaybackSpeed(speed.clamp(.25, 4.0)));
    } else if (key == LogicalKeyboardKey.comma ||
        key == LogicalKeyboardKey.period) {
      unawaited(stepFrames(key == LogicalKeyboardKey.period ? 1 : -1));
    } else if (key == LogicalKeyboardKey.keyK ||
        key == LogicalKeyboardKey.space) {
      if (once) unawaited(togglePlayback());
    } else if (key == LogicalKeyboardKey.keyM) {
      if (once) unawaited(toggleMute());
    } else if (key == LogicalKeyboardKey.keyF) {
      if (once) requestFullscreen(!widget.isFullscreen);
    } else if (key == LogicalKeyboardKey.keyP &&
        widget.onPictureInPictureChanged != null) {
      if (once) unawaited(requestPictureInPicture(!widget.isPictureInPicture));
    } else if (key == LogicalKeyboardKey.backspace) {
      if (once) unawaited(setPlaybackSpeed(1));
    } else if (key == LogicalKeyboardKey.keyR) {
      if (once) rotateClockwise();
    } else if (key == LogicalKeyboardKey.keyZ) {
      if (once) toggleFit();
    } else if (key == LogicalKeyboardKey.escape) {
      if (!once) return KeyEventResult.handled;
      if (widget.isFullscreen &&
          (widget.onFullscreenChanged != null ||
              widget.onToggleFullscreen != null)) {
        requestFullscreen(false);
      } else if (widget.isPictureInPicture &&
          widget.onPictureInPictureChanged != null) {
        unawaited(requestPictureInPicture(false));
      } else if (widget.onClose != null) {
        widget.onClose!();
      } else {
        return KeyEventResult.ignored;
      }
    } else {
      final digit = int.tryParse(key.keyLabel);
      if (digit == null || digit < 0 || digit > 9) {
        return KeyEventResult.ignored;
      }
      if (once) unawaited(seekTo(_at(digit / 10)));
    }
    return KeyEventResult.handled;
  }

  Widget _surface(MithkaVideoChromeScope scope) {
    final video = scope.snapshot.value;
    final aspect =
        video.size.isEmpty &&
            (widget.width ?? 0) > 0 &&
            (widget.height ?? 0) > 0
        ? widget.width! / widget.height!
        : video.aspectRatio;
    // Give Android's platform view real layout dimensions. Scaling a tiny
    // texture up with a paint transform also scales its native backing view.
    final frame = LayoutBuilder(
      builder: (context, bounds) {
        final ratio = _turns.isOdd ? 1 / aspect : aspect;
        final max = bounds.biggest;
        if (max.isEmpty || !max.isFinite) return const SizedBox.shrink();
        final byWidth = (max.aspectRatio < ratio) == (_fit == BoxFit.contain);
        final width = byWidth ? max.width : max.height * ratio;
        final height = byWidth ? max.width / ratio : max.height;
        return ClipRect(
          child: OverflowBox(
            minWidth: width,
            maxWidth: width,
            minHeight: height,
            maxHeight: height,
            child: RotatedBox(
              quarterTurns: _turns,
              child: VideoPlayer(_video, key: ObjectKey(_video)),
            ),
          ),
        );
      },
    );
    final surface =
        widget.surfaceInteractionBuilder?.call(context, scope, frame) ?? frame;
    return LayoutBuilder(
      builder: (context, constraints) {
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.controlsEnabled
              ? () {
                  if (!_mouse || _visible) toggleControls();
                }
              : null,
          onDoubleTapDown: (details) {
            _doubleTapFraction =
                details.localPosition.dx / constraints.maxWidth;
          },
          onDoubleTapCancel: () => _doubleTapFraction = null,
          onDoubleTap: widget.controlsEnabled
              ? () {
                  final fraction = _doubleTapFraction;
                  _doubleTapFraction = null;
                  if (fraction == null) return;
                  if (_mouse) {
                    requestFullscreen(!widget.isFullscreen);
                    return;
                  }
                  if (fraction < .42 || fraction > .58) {
                    unawaited(
                      seekBy(Duration(seconds: fraction < .42 ? -10 : 10)),
                    );
                  } else {
                    unawaited(togglePlayback());
                  }
                }
              : null,
          child: surface,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return Center(
        child: Semantics(
          button: true,
          label: widget.labels.retry,
          child: GestureDetector(
            onTap: _owns
                ? () {
                    _detach();
                    _attach();
                    setState(() {});
                  }
                : null,
            child: Text(widget.labels.failed),
          ),
        ),
      );
    }
    final value = _video.value;
    if (!value.isInitialized) {
      return widget.loadingBuilder?.call(context) ??
          const ColoredBox(color: Color(0xff000000));
    }
    final display = _preview ?? value.position;
    final scope = MithkaVideoChromeScope(
      snapshot: MithkaVideoChromeSnapshot(
        value: value,
        playbackState: _state ?? MithkaVideoPlaybackState.ready,
        displayPosition: display,
        controlsVisible: _visible && widget.controlsEnabled,
        isScrubbing: _preview != null,
        bufferingIndicatorVisible: _buffering,
        isFullscreen: widget.isFullscreen,
        isPictureInPicture: widget.isPictureInPicture,
        pictureInPictureRequestPending: _pipBusy,
        volume: _volume,
        isLooping: value.isLooping,
        fit: _fit,
        rotationQuarterTurns: _turns,
        chapters: widget.chapters,
        currentChapter: MithkaVideoChapter.activeAt(widget.chapters, display),
      ),
      actions: this,
      labels: widget.labels,
      previous: widget.onPrevious,
      next: widget.onNext,
    );
    return Focus(
      autofocus: widget.autofocus,
      onKeyEvent: _shortcut,
      child: MouseRegion(
        onHover: (_) => showControls(),
        child: Listener(
          onPointerDown: (event) {
            _mouse =
                event.kind == PointerDeviceKind.mouse ||
                event.kind == PointerDeviceKind.trackpad;
          },
          onPointerSignal: (event) {
            if (widget.controlsEnabled &&
                widget.enableScrollVolume &&
                event is PointerScrollEvent &&
                event.scrollDelta.dy != 0) {
              GestureBinding.instance.pointerSignalResolver.register(event, (
                _,
              ) {
                unawaited(setVolume(_volume - event.scrollDelta.dy.sign * .05));
              });
            }
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              _surface(scope),
              if (widget.controlsEnabled) widget.chromeBuilder(context, scope),
              if (widget.overlayBuilder != null)
                widget.overlayBuilder!(context, scope),
            ],
          ),
        ),
      ),
    );
  }
}
