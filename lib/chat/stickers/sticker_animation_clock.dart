//
//  sticker_animation_clock.dart
//
//  One frame clock for every `.tgs` sticker and custom emoji on screen.
//
//  A Lottie sticker used to own an AnimationController, so every visible
//  custom emoji meant another ticker, another widget rebuild and another
//  repaint boundary to composite on every frame. A message carrying thirty
//  custom emoji paid for thirty independent animations even though they all
//  advance in the same wall-clock time.
//
//  The reference client draws every animated emoji of a cell from one
//  timestamp and invalidates that cell once per frame. This is the same idea
//  at the Flutter layer: a single Ticker advances every registered playback,
//  each playback only notifies when its quantized frame index changes, and a
//  playback that is off screen, behind another route or in a backgrounded app
//  stops advancing until it is visible again. The frame rate also steps down
//  as more animations share the screen, so a pathological message degrades in
//  animation smoothness instead of dropping frames everywhere.
//

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Drives every [StickerPlayback] from one vsync callback.
class StickerAnimationClock with WidgetsBindingObserver {
  StickerAnimationClock._();

  static final StickerAnimationClock shared = StickerAnimationClock._();

  final Set<StickerPlayback> _players = <StickerPlayback>{};
  Ticker? _ticker;
  Timer? _visibilityTimer;
  Duration _now = Duration.zero;
  Duration _lastTickElapsed = Duration.zero;
  bool _lifecyclePaused = false;
  bool _initialized = false;

  /// Up to this many animations run at their authored rate.
  static const int _smoothLimit = 8;

  /// Up to this many run at [mediumFrameRate]; past it they run at
  /// [crowdedFrameRate].
  static const int _mediumLimit = 24;
  static const double mediumFrameRate = 24;
  static const double crowdedFrameRate = 18;

  /// How often an off-screen playback gets re-checked. Short enough that a
  /// sticker starts when it scrolls in, long enough that a viewport full of
  /// emoji does not measure itself every frame.
  static const Duration _visibilityInterval = Duration(milliseconds: 200);

  int get activeCount => _players.where((player) => player.isRunning).length;

  /// The display rate a playback should use while [activeCount] animations
  /// are running.
  double frameRateFor(double requested) {
    final active = activeCount;
    if (active <= _smoothLimit) return requested;
    if (active <= _mediumLimit) return math.min(requested, mediumFrameRate);
    return math.min(requested, crowdedFrameRate);
  }

  void register(StickerPlayback playback) {
    _ensureInitialized();
    _players.add(playback);
    playback._clock = this;
    _ensureVisibilityTimer();
    _syncTicker();
  }

  void unregister(StickerPlayback playback) {
    _players.remove(playback);
    if (identical(playback._clock, this)) playback._clock = null;
    if (_players.isEmpty) _stopVisibilityTimer();
    _syncTicker();
  }

  /// Called when a playback's active/visible flag changes.
  void notifyPlaybackStateChanged() {
    _ensureVisibilityTimer();
    _syncTicker();
  }

  void _ensureInitialized() {
    if (_initialized) return;
    _initialized = true;
    WidgetsBinding.instance.addObserver(this);
  }

  void _ensureVisibilityTimer() {
    if (_players.isEmpty || _visibilityTimer != null) return;
    _visibilityTimer = Timer.periodic(
      _visibilityInterval,
      (_) => _checkVisibility(),
    );
  }

  void _stopVisibilityTimer() {
    _visibilityTimer?.cancel();
    _visibilityTimer = null;
  }

  void _checkVisibility() {
    if (_lifecyclePaused) return;
    for (final player in _players.toList(growable: false)) {
      player.updateVisibility();
    }
    _syncTicker();
  }

  void _syncTicker() {
    final ticker = _ticker ??= Ticker(_onTick);
    final shouldTick =
        !_lifecyclePaused && _players.any((player) => player.isRunning);
    if (shouldTick && !ticker.isActive) {
      _lastTickElapsed = Duration.zero;
      ticker.start();
    } else if (!shouldTick && ticker.isActive) {
      ticker.stop();
    }
  }

  void _onTick(Duration elapsed) {
    final delta = elapsed - _lastTickElapsed;
    _lastTickElapsed = elapsed;
    _now += delta;
    for (final player in _players.toList(growable: false)) {
      player._advance(_now);
    }
    if (!_players.any((player) => player.isRunning)) {
      _ticker?.stop();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final paused = state != AppLifecycleState.resumed;
    if (paused == _lifecyclePaused) return;
    _lifecyclePaused = paused;
    _syncTicker();
  }

  @visibleForTesting
  void resetForTesting() {
    _players.clear();
    _stopVisibilityTimer();
    _ticker?.dispose();
    _ticker = null;
    _now = Duration.zero;
    _lastTickElapsed = Duration.zero;
    _lifecyclePaused = false;
  }
}

/// The position of one sticker in the shared clock.
///
/// The widget supplies [visibilityProvider]; the clock calls it every
/// [StickerAnimationClock._visibilityInterval] and freezes the playback while
/// it reports false. [tickerEnabled] mirrors [TickerMode] (a covered route),
/// and [playbackEnabled] mirrors the widget's `animate` flag.
class StickerPlayback extends ChangeNotifier {
  factory StickerPlayback({
    required Duration duration,
    required double frameRate,
  }) => StickerPlayback._(duration, frameRate);

  StickerPlayback._(this.duration, this._frameRate)
    : assert(duration >= Duration.zero);

  final Duration duration;

  /// The authored rate, capped by the caller (for example 30 fps for an
  /// inline emoji).
  double get frameRate => _frameRate;
  double _frameRate;

  void setFrameRate(double value) {
    if (_frameRate == value || value <= 0) return;
    _frameRate = value;
    _refreshFrameCount();
    _notify();
  }

  StickerAnimationClock? _clock;
  bool _playbackEnabled = true;
  bool _tickerEnabled = true;
  bool _visible = true;
  bool _running = false;
  bool _disposed = false;
  double _progress = 0;
  Duration _epoch = Duration.zero;
  int _frame = 0;
  int _frameCount = 1;

  /// Whether the widget is inside the screen rectangle. A null answer leaves
  /// the playback running; the widget is probably mid-layout.
  bool Function()? visibilityProvider;

  double get progress => _progress;
  int get frame => _frame;
  int get frameCount => _frameCount;

  bool get isRunning =>
      _playbackEnabled &&
      _tickerEnabled &&
      _visible &&
      duration > Duration.zero;

  Duration get _cycle => duration;

  void setPlaybackEnabled(bool value) {
    if (_playbackEnabled == value) return;
    _playbackEnabled = value;
    if (!value) _resetProgress();
    _refreshFrameCount();
    _clock?.notifyPlaybackStateChanged();
    _notify();
  }

  void setTickerEnabled(bool value) {
    if (_tickerEnabled == value) return;
    _tickerEnabled = value;
    _running = false;
    _clock?.notifyPlaybackStateChanged();
  }

  void setVisible(bool value) {
    if (_visible == value) return;
    _visible = value;
    _running = false;
    _clock?.notifyPlaybackStateChanged();
  }

  void updateVisibility() {
    final provider = visibilityProvider;
    if (provider == null) return;
    setVisible(provider());
  }

  void reset() {
    _resetProgress();
    _clock?.notifyPlaybackStateChanged();
    _notify();
  }

  void _resetProgress() {
    _progress = 0;
    _frame = 0;
    _running = false;
  }

  void _refreshFrameCount() {
    final fps = _clock?.frameRateFor(frameRate) ?? frameRate;
    final seconds = duration.inMicroseconds / Duration.microsecondsPerSecond;
    _frameCount = math.max(1, (seconds * fps).round());
  }

  void _advance(Duration now) {
    if (_disposed) return;
    if (!isRunning) {
      _running = false;
      return;
    }
    if (!_running) {
      _running = true;
      _epoch = now - _scaled(_progress);
    }
    final elapsed = now - _epoch;
    if (elapsed.isNegative || _cycle <= Duration.zero) return;
    final micros = elapsed.inMicroseconds % _cycle.inMicroseconds;
    final progress = micros / _cycle.inMicroseconds;
    _progress = progress;

    _refreshFrameCount();
    final frame = (progress * _frameCount).floor().clamp(0, _frameCount - 1);
    if (frame != _frame) {
      _frame = frame;
      _notify();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Duration _scaled(double progress) =>
      Duration(microseconds: (duration.inMicroseconds * progress).round());

  @override
  void dispose() {
    _disposed = true;
    _clock?.unregister(this);
    super.dispose();
  }

  @visibleForTesting
  void debugAdvance(Duration now) => _advance(now);
}
