//
//  animated_sticker_view.dart
//
//  Renders a Telegram `.tgs` sticker — gzipped Lottie JSON. We resolve the file
//  via TDFileCenter, gunzip it (the `archive` package), and play it with the
//  `lottie` package. Port of the Swift `AnimatedStickerView` + `Gzip` (which
//  used the Compression framework + lottie-ios).
//
//  Playback does not use lottie's widget or an AnimationController per
//  sticker. Every sticker registers a StickerPlayback with the shared
//  StickerAnimationClock, and a CustomPaint repaints straight from the
//  LottieDrawable. That keeps one ticker for the whole screen, avoids a widget
//  rebuild per sticker per frame, and lets small animations blit a bounded
//  raster frame cache instead of re-evaluating their composition every frame.
//

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';

import '../../components/natural_layout_builder.dart';
import '../../components/photo_avatar.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_image_loader.dart';
import '../../tdlib/td_models.dart';
import 'sticker_animation_clock.dart';
import 'sticker_frame_cache.dart';

Uint8List _inflateTgsSticker(Uint8List bytes) {
  return Uint8List.fromList(const GZipDecoder().decodeBytes(bytes));
}

final Map<String, Future<Uint8List?>> _inflatedTgsCache = {};

/// Releases inflated sticker JSON after an OS memory warning. Visible stickers
/// retain their own bytes and continue rendering; reopened stickers inflate on
/// demand away from the UI isolate.
void clearAnimatedStickerMemoryCache() {
  _inflatedTgsCache.clear();
  // Without this the parsed compositions — and, through their keys, the byte
  // buffers we just dropped — stay pinned by lottie, so a memory warning frees
  // nothing. Mounted widgets hold their own composition future and keep playing.
  Lottie.cache.clear();
  StickerFrameCache.shared.clear();
}

bool _lottieCacheBounded = false;

/// lottie's shared composition cache holds 1000 entries by default and nothing
/// ever trims it, so every sticker parsed this session is retained. Its key is
/// the byte buffer's identity, so a sticker evicted from `_inflatedTgsCache`
/// and re-inflated parks a *second* composition under a new key.
void _boundLottieCache() {
  if (_lottieCacheBounded) return;
  _lottieCacheBounded = true;
  Lottie.cache.maximumSize = defaultTargetPlatform == TargetPlatform.android
      ? 128
      : 256;
}

int get _maxInflatedTgsCacheEntries =>
    defaultTargetPlatform == TargetPlatform.android ? 32 : 80;

Future<Uint8List?> _loadInflatedTgsSticker(String cacheKey, String path) {
  final cached = _inflatedTgsCache.remove(cacheKey);
  if (cached != null) {
    _inflatedTgsCache[cacheKey] = cached;
    return cached;
  }

  final future = File(path)
      .readAsBytes()
      .then((bytes) => compute(_inflateTgsSticker, bytes))
      .then<Uint8List?>((bytes) => bytes)
      .catchError((_) {
        _inflatedTgsCache.remove(cacheKey);
        return null;
      });
  _inflatedTgsCache[cacheKey] = future;
  while (_inflatedTgsCache.length > _maxInflatedTgsCacheEntries) {
    _inflatedTgsCache.remove(_inflatedTgsCache.keys.first);
  }
  return future;
}

/// Lottie parses the inflated JSON on whichever isolate asks for it, so a
/// composition that first loads inside `build` costs that frame a 50 KB–1 MB
/// JSON parse. We warm it off the UI isolate instead — capped, because
/// `compute` spawns an isolate per call and an emoji grid mounts dozens of
/// distinct stickers at once.
const int _maxConcurrentTgsParses = 2;
int _activeTgsParses = 0;
final List<Completer<void>> _tgsParseQueue = <Completer<void>>[];

Future<LottieComposition?> _prewarmTgsComposition(
  Uint8List bytes,
  bool Function() stillWanted,
) async {
  _boundLottieCache();
  if (_activeTgsParses >= _maxConcurrentTgsParses) {
    final turn = Completer<void>();
    _tgsParseQueue.add(turn);
    await turn.future;
    // A flick through a sticker pack queues every cell it passes. Parsing the
    // ones already recycled would push the cells still on screen behind them,
    // so hand the slot straight on instead.
    if (!stillWanted()) {
      if (_tgsParseQueue.isNotEmpty) _tgsParseQueue.removeAt(0).complete();
      return null;
    }
  }
  _activeTgsParses++;
  try {
    // Lands in lottie's own `sharedLottieCache`, keyed on the byte buffer, so
    // a remount of the same sticker resolves without parsing again.
    return await MemoryLottie(bytes, backgroundLoading: true).load();
  } catch (_) {
    // A broken composition simply renders as its placeholder frame.
    return null;
  } finally {
    _activeTgsParses--;
    if (_tgsParseQueue.isNotEmpty) _tgsParseQueue.removeAt(0).complete();
  }
}

class AnimatedStickerView extends StatefulWidget {
  const AnimatedStickerView({
    super.key,
    required this.file,
    this.accountSlot,
    this.placeholder,
    this.onReady,
    this.fallback,
    this.frameRate,
    this.animate = true,
    this.isolateRepaints = true,
    this.cacheFrames = false,
  });
  final TdFileRef file;
  final int? accountSlot;
  final Widget? placeholder;
  final VoidCallback? onReady;
  final TdFileRef? fallback;
  final bool animate;

  /// Playback frame rate; null keeps the composition's own rate. Inline
  /// custom emoji pass a reduced rate — at text size the difference is
  /// invisible but the repaint cost is not.
  final FrameRate? frameRate;

  /// Whether this sticker owns its repaint boundary. Leave it true for a
  /// sticker standing alone (a chat bubble); pass false when the parent paints
  /// a group of emoji into one layer, so the group uploads one texture instead
  /// of one per glyph.
  final bool isolateRepaints;

  /// Whether frames may be kept in the bounded raster frame cache. Only worth
  /// it for small animations: a custom emoji at text size, not a full bubble
  /// sticker whose frames would consume the whole budget.
  final bool cacheFrames;

  @override
  State<AnimatedStickerView> createState() => AnimatedStickerViewState();
}

@visibleForTesting
class AnimatedStickerViewState extends State<AnimatedStickerView> {
  final GlobalKey _boxKey = GlobalKey();

  LottieComposition? _composition;
  LottieDrawable? _drawable;
  StickerPlayback? _playback;
  String? _loadedPath;
  int _generation = 0;
  int? _loadedId;
  int? _loadedSlot;
  bool _tickerEnabled = true;
  Size? _screenSize;

  @visibleForTesting
  StickerPlayback? get playback => _playback;

  @visibleForTesting
  LottieComposition? get composition => _composition;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _screenSize = _screenSizeFrom(context);
    _playback?.setTickerEnabled(_tickerEnabled);
    _playback?.setPlaybackEnabled(widget.animate);
  }

  @override
  void didUpdateWidget(AnimatedStickerView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animate != widget.animate) {
      _playback?.setPlaybackEnabled(widget.animate);
    }
    if (oldWidget.frameRate != widget.frameRate) {
      _drawable = _composition == null
          ? null
          : LottieDrawable(_composition!, frameRate: widget.frameRate);
      final composition = _composition;
      if (composition != null) {
        _playback?.setFrameRate(_playbackRate(composition));
      }
    }
    _load();
  }

  @override
  void dispose() {
    _playback?.dispose();
    super.dispose();
  }

  static Size? _screenSizeFrom(BuildContext context) {
    final media = MediaQuery.maybeOf(context);
    if (media != null) return media.size;
    final view = View.maybeOf(context);
    if (view == null) return null;
    final ratio = view.devicePixelRatio;
    if (ratio <= 0) return null;
    return view.physicalSize / ratio;
  }

  bool _isVisibleOnScreen() {
    final box = _boxKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return true;
    final screen = _screenSize;
    if (screen == null) return true;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    return rect.overlaps(Offset.zero & screen);
  }

  double _playbackRate(LottieComposition composition) {
    final authored = composition.frameRate;
    final base = authored > 0 ? authored : 60.0;
    final requested = widget.frameRate;
    if (requested == null || requested.framesPerSecond <= 0) return base;
    return math.min(requested.framesPerSecond, base);
  }

  Future<void> _load() async {
    final ref = widget.file;
    final slot = widget.accountSlot ?? TdClient.shared.activeSlot;
    if (_loadedId == ref.id &&
        _loadedSlot == slot &&
        _loadedPath == ref.localPath) {
      return;
    }
    final generation = ++_generation;
    bool stillWanted() =>
        mounted &&
        generation == _generation &&
        (widget.accountSlot ?? TdClient.shared.activeSlot) == slot;
    _loadedId = ref.id;
    _loadedSlot = slot;
    _loadedPath = ref.localPath;
    _playback?.dispose();
    _playback = null;
    _drawable = null;
    _composition = null;

    final files = TdFileCenter.shared;
    for (var attempt = 0; attempt < 2; attempt++) {
      final path = await files.pathFor(ref, accountSlot: slot);
      if (!stillWanted()) return;
      if (path != null) {
        final cacheKey = '$slot:${ref.id}:$path';
        final bytes = await _loadInflatedTgsSticker(cacheKey, path);
        if (!stillWanted()) return;
        if (bytes != null) {
          final composition = await _prewarmTgsComposition(bytes, stillWanted);
          if (!stillWanted()) return;
          if (composition != null) {
            _startPlayback(composition);
            return;
          }
          _inflatedTgsCache.remove(cacheKey)?.ignore();
        }
        files.forget(ref.id, accountSlot: slot);
      }
      if (attempt == 0) {
        await Future<void>.delayed(const Duration(seconds: 1));
        if (!stillWanted()) return;
      }
    }
  }

  void _startPlayback(LottieComposition composition) {
    final rate = _playbackRate(composition);
    final playback = StickerPlayback(
      duration: composition.duration,
      frameRate: rate,
    );
    playback.visibilityProvider = _isVisibleOnScreen;
    playback.setTickerEnabled(_tickerEnabled);
    playback.setPlaybackEnabled(widget.animate);
    _playback = playback;
    _drawable = LottieDrawable(composition, frameRate: widget.frameRate);
    setState(() => _composition = composition);
    StickerAnimationClock.shared.register(playback);
    playback.reset();
    widget.onReady?.call();
  }

  @override
  Widget build(BuildContext context) {
    final composition = _composition;
    final drawable = _drawable;
    final playback = _playback;
    if (composition == null || drawable == null || playback == null) {
      final fallback = widget.fallback;
      if (fallback == null || fallback.id == widget.file.id) {
        return widget.placeholder ?? const SizedBox.expand();
      }
      return TDImage(
        photo: fallback,
        accountSlot: widget.accountSlot,
        fit: BoxFit.contain,
        cornerRadius: 0,
        showPlaceholder: false,
      );
    }
    return NaturalLayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.constrainSizeAndAttemptToPreserveAspectRatio(
          drawable.size,
        );
        final paint = CustomPaint(
          key: _boxKey,
          size: size,
          painter: _StickerPainter(
            composition: composition,
            drawable: drawable,
            playback: playback,
            cacheFrames: widget.cacheFrames,
            devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
          ),
        );
        final child = widget.isolateRepaints
            ? RepaintBoundary(child: paint)
            : paint;
        return SizedBox.fromSize(size: size, child: child);
      },
    );
  }
}

class _StickerPainter extends CustomPainter {
  _StickerPainter({
    required this.composition,
    required this.drawable,
    required this.playback,
    required this.cacheFrames,
    required this.devicePixelRatio,
  }) : super(repaint: playback);

  final LottieComposition composition;
  final LottieDrawable drawable;
  final StickerPlayback playback;
  final bool cacheFrames;
  final double devicePixelRatio;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    if (cacheFrames) {
      final image = StickerFrameCache.shared.frameFor(
        composition: composition,
        logicalSize: size,
        devicePixelRatio: devicePixelRatio,
        frame: playback.frame,
        frameCount: playback.frameCount,
        draw: (cacheCanvas, cacheSize) {
          // A cache miss renders the frame once; the store owns the image.
          drawable
            ..setProgress(playback.progress)
            ..draw(
              cacheCanvas,
              Offset.zero & cacheSize,
              fit: BoxFit.contain,
              alignment: Alignment.center,
            );
        },
      );
      if (image != null) {
        canvas.drawImageRect(
          image,
          Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
          Offset.zero & size,
          Paint()..filterQuality = FilterQuality.low,
        );
        return;
      }
    }
    drawable
      ..setProgress(playback.progress)
      ..draw(
        canvas,
        Offset.zero & size,
        fit: BoxFit.contain,
        alignment: Alignment.center,
      );
  }

  @override
  bool shouldRepaint(covariant _StickerPainter oldDelegate) =>
      !identical(oldDelegate.drawable, drawable) ||
      !identical(oldDelegate.playback, playback) ||
      oldDelegate.cacheFrames != cacheFrames ||
      oldDelegate.devicePixelRatio != devicePixelRatio;
}
