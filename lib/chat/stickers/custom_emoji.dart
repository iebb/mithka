//
//  custom_emoji.dart
//
//  Telegram custom (premium) emoji: a batching resolver that turns
//  custom_emoji_ids into their sticker files (getCustomEmojiStickers), and an
//  inline widget that renders one at text size — animated (.tgs/Lottie) or
//  static (webp). Also a shared sticker-array parser (port of the Swift
//  `StickerStore.parse`) used by the sticker + emoji stores.
//

import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart' show FrameRate;
import 'package:provider/provider.dart';
import '../../components/photo_avatar.dart';
import '../../media/looping_media_playback.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_models.dart';
import '../../theme/theme_controller.dart';
import 'animated_sticker_view.dart';
import 'sticker_item.dart';
import 'video_sticker_view.dart';

/// Parses a TDLib `stickers` array into pickable items (regular or custom
/// emoji). Captures `custom_emoji_id` + animated flag + display thumbnail.
List<StickerItem> parseStickers(List<Map<String, dynamic>>? array) {
  if (array == null) return [];
  final out = <StickerItem>[];
  for (final sticker in array) {
    final file = sticker.obj('sticker');
    final id = file?.integer('id');
    if (file == null || id == null) continue;
    final format = sticker.obj('format')?.type;
    final isAnimated = format == 'stickerFormatTgs';
    final isVideo = format == 'stickerFormatWebm';
    final thumb =
        TDParse.fileRef(sticker.obj('thumbnail')?.obj('file')) ??
        (isVideo || isAnimated ? null : TdFileRef(id: id));
    out.add(
      StickerItem(
        id: id,
        remoteId: file.obj('remote')?.str('id'),
        width: sticker.integer('width') ?? 512,
        height: sticker.integer('height') ?? 512,
        emoji: sticker.str('emoji') ?? '',
        isAnimated: isAnimated,
        isVideo: isVideo,
        thumb: thumb,
        customEmojiId: sticker.obj('full_type')?.int64('custom_emoji_id') ?? 0,
        setId: sticker.int64('set_id') ?? 0,
      ),
    );
  }
  return out;
}

class CustomEmojiSticker {
  CustomEmojiSticker({
    this.file,
    this.thumb,
    this.isTgs = false,
    this.isWebm = false,
    this.needsRepainting = false,
  });
  final TdFileRef? file;
  final TdFileRef? thumb;
  final bool isTgs; // Lottie (animate)
  final bool isWebm; // video — render its static thumbnail, not the file
  final bool needsRepainting; // monochrome — tint to the surrounding text color
}

enum CustomEmojiPresentation { staticThumbnail, tgs, webm, image }

CustomEmojiPresentation customEmojiPresentation(
  CustomEmojiSticker sticker, {
  required bool animate,
}) {
  if (!animate && (sticker.isTgs || sticker.isWebm) && sticker.thumb != null) {
    return CustomEmojiPresentation.staticThumbnail;
  }
  if (sticker.isTgs && sticker.file != null) {
    return CustomEmojiPresentation.tgs;
  }
  if (sticker.isWebm && sticker.file != null && animate) {
    return CustomEmojiPresentation.webm;
  }
  return CustomEmojiPresentation.image;
}

/// Resolves custom_emoji_ids → sticker files, batched + cached, so many inline
/// emoji in a transcript resolve in a few TDLib calls.
class CustomEmojiCenter {
  CustomEmojiCenter._();
  static final CustomEmojiCenter shared = CustomEmojiCenter._();

  final Map<int, CustomEmojiSticker> _cache = {};
  final Set<int> _pending = {};
  final Map<int, Set<VoidCallback>> _waiters = {};
  bool _scheduled = false;
  int _generation = 0;

  CustomEmojiSticker? get(int id) => _cache[id];

  void reset() {
    _generation += 1;
    _cache.clear();
    _pending.clear();
    _waiters.clear();
    _scheduled = false;
  }

  /// Requests [id] and, when [onResolved] is given, calls it once the sticker
  /// metadata is available. Waiters are keyed by id instead of every glyph
  /// listening to one broadcast stream: a line with fifty custom emoji would
  /// otherwise fire fifty listeners for every one of the fifty resolutions.
  void request(int id, {VoidCallback? onResolved}) {
    if (id == 0) return;
    if (_cache.containsKey(id)) {
      onResolved?.call();
      return;
    }
    if (onResolved != null) {
      _waiters.putIfAbsent(id, () => <VoidCallback>{}).add(onResolved);
    }
    if (_pending.contains(id)) return;
    _pending.add(id);
    if (_scheduled) return;
    _scheduled = true;
    Future<void>.delayed(const Duration(milliseconds: 40), _flush);
  }

  Future<void> _flush() async {
    final generation = _generation;
    _scheduled = false;
    final ids = _pending.toList();
    _pending.clear();
    for (var i = 0; i < ids.length; i += 200) {
      final batch = ids.sublist(i, math.min(i + 200, ids.length));
      try {
        final res = await TdClient.shared.query({
          '@type': 'getCustomEmojiStickers',
          'custom_emoji_ids': batch.map((e) => e.toString()).toList(),
        });
        final stickers =
            res.objects('stickers') ?? const <Map<String, dynamic>>[];
        if (generation != _generation) return;
        for (final s in stickers) {
          final cid = s.obj('full_type')?.int64('custom_emoji_id');
          if (cid == null) continue;
          final format = s.obj('format')?.type;
          _cache[cid] = CustomEmojiSticker(
            file: TDParse.fileRef(s.obj('sticker')),
            thumb: TDParse.fileRef(s.obj('thumbnail')?.obj('file')),
            isTgs: format == 'stickerFormatTgs',
            isWebm: format == 'stickerFormatWebm',
            needsRepainting:
                s.obj('full_type')?.boolean('needs_repainting') ?? false,
          );
          final waiters = _waiters.remove(cid);
          if (waiters != null) {
            for (final waiter in waiters.toList(growable: false)) {
              waiter();
            }
          }
        }
      } catch (_) {}
    }
  }
}

/// Inline rendering of a single custom emoji at [size] (defaults to text size).
class CustomEmojiView extends StatefulWidget {
  const CustomEmojiView({
    super.key,
    required this.id,
    this.size = 20,
    this.color,
    this.animate = true,
    this.showPlaceholder = false,
    this.isolateRepaints = true,
  });
  final int id;
  final double size;
  final Color? color; // tint for monochrome (needs_repainting) emoji
  final bool animate;

  /// Whether the glyph's slot paints a neutral block while its sticker file
  /// is still downloading. Off by default: a custom emoji is either fully
  /// loaded or absent, never a grey square.
  final bool showPlaceholder;

  /// Whether each glyph keeps its own repaint boundary. Text paragraphs turn
  /// this off and paint their emoji as one layer; standalone glyphs keep it.
  final bool isolateRepaints;

  @override
  State<CustomEmojiView> createState() => _CustomEmojiViewState();
}

class _CustomEmojiViewState extends State<CustomEmojiView> {
  bool _waiting = false;

  @override
  void initState() {
    super.initState();
    _syncRequest();
  }

  @override
  void didUpdateWidget(covariant CustomEmojiView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) {
      _waiting = false;
      _syncRequest();
    }
  }

  void _syncRequest() {
    if (_waiting || CustomEmojiCenter.shared.get(widget.id) != null) return;
    _waiting = true;
    CustomEmojiCenter.shared.request(widget.id, onResolved: _handleResolved);
  }

  void _handleResolved() {
    _waiting = false;
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final s = CustomEmojiCenter.shared.get(widget.id);
    if (s == null) return SizedBox(width: widget.size, height: widget.size);
    // The glyph box is square and tight, so the decode size is known here —
    // handing it to TDImage keeps inline emoji off its LayoutBuilder path.
    final cacheSize = (widget.size * MediaQuery.devicePixelRatioOf(context))
        .ceil();
    // tgs → animate via Lottie. webm is a video Image.file can't decode, so use
    // its static thumbnail. webp/other → the sticker file (falls back to thumb).
    Widget child;
    switch (customEmojiPresentation(s, animate: widget.animate)) {
      case CustomEmojiPresentation.staticThumbnail:
        // Status emoji can stay entirely on their static TDLib thumbnail when
        // animation is disabled, avoiding Lottie work and video decoders.
        child = TDImage(
          photo: s.thumb!,
          cornerRadius: 0,
          fit: BoxFit.contain,
          cacheWidth: cacheSize,
          cacheHeight: cacheSize,
          showPlaceholder: widget.showPlaceholder,
        );
        break;
      case CustomEmojiPresentation.tgs:
        // Inline emoji render at text size; 30 fps is indistinguishable there
        // and halves the repaint cost of emoji-heavy messages. Frames are
        // cached at this small size; a full-size sticker would exhaust the
        // budget with a single loop.
        child = AnimatedStickerView(
          file: s.file!,
          frameRate: const FrameRate(30),
          animate: widget.animate,
          isolateRepaints: widget.isolateRepaints,
          cacheFrames: true,
        );
        break;
      case CustomEmojiPresentation.webm:
        child = VideoStickerView(
          file: s.file!,
          // The static glyph stays up while the shared budget has no decoder
          // left; a tiny emoji reads the same either way, and a line of them
          // must not take every native player in the process.
          fallback: s.thumb,
          pool: inlineEmojiPlayerPool,
        );
        break;
      case CustomEmojiPresentation.image:
        final img = s.file ?? s.thumb;
        if (img == null) {
          return SizedBox(width: widget.size, height: widget.size);
        }
        child = TDImage(
          photo: img,
          cornerRadius: 0,
          fit: BoxFit.contain,
          cacheWidth: cacheSize,
          cacheHeight: cacheSize,
          showPlaceholder: widget.showPlaceholder,
        );
        break;
    }
    // Monochrome (needs_repainting) emoji are white glyphs — tint to the
    // surrounding text color so they're visible on light bubbles.
    if (s.needsRepainting && widget.color != null) {
      child = ColorFiltered(
        colorFilter: ColorFilter.mode(widget.color!, BlendMode.srcATop),
        child: child,
      );
    }
    return SizedBox(width: widget.size, height: widget.size, child: child);
  }
}

/// Keeps the Unicode fallback of a message custom emoji in the surrounding
/// selection region while rendering its resolved Telegram asset normally.
///
/// A bare [WidgetSpan] contributes no text to Flutter selection. The
/// transparent paragraph is painted above the asset so its selection highlight
/// remains visible and copying preserves [fallbackText].
class SelectableCustomEmojiView extends StatelessWidget {
  const SelectableCustomEmojiView({
    super.key,
    required this.id,
    required this.fallbackText,
    this.size = 20,
    this.color,
    this.isolateRepaints = true,
  });

  final int id;
  final String fallbackText;
  final double size;
  final Color? color;
  final bool isolateRepaints;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: Stack(
      fit: StackFit.expand,
      children: [
        IgnorePointer(
          child: CustomEmojiView(
            id: id,
            size: size,
            color: color,
            isolateRepaints: isolateRepaints,
          ),
        ),
        Text(
          fallbackText,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.clip,
          textAlign: TextAlign.center,
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            color: Colors.transparent,
            fontSize: size * 0.9,
            height: 1,
          ),
        ),
      ],
    ),
  );
}

/// A custom emoji used specifically as an account or chat status. Status
/// surfaces honor the battery-saving animation preference while other custom
/// emoji, such as reactions and message entities, keep their normal behavior.
class StatusEmojiView extends StatelessWidget {
  const StatusEmojiView({
    super.key,
    required this.id,
    this.size = 20,
    this.color,
    this.animate,
  });

  final int id;
  final double size;
  final Color? color;
  final bool? animate;

  @override
  Widget build(BuildContext context) {
    var shouldAnimate = animate ?? true;
    if (animate == null) {
      try {
        shouldAnimate = context.watch<ThemeController>().animateStatusEmoji;
      } on ProviderNotFoundException catch (_) {
        // Standalone previews without the app provider keep normal playback.
      }
    }
    return CustomEmojiView(
      id: id,
      size: size,
      color: color,
      animate: shouldAnimate,
    );
  }
}
