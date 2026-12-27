import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/widgets.dart';
import '../../components/app_interactive_surface.dart';
import '../../l10n/app_localizations.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_models.dart';

/// Opening one item must not reveal other spoilers by gallery swipe or
/// autoplay. The selected item's album members are the exception: an album
/// pages like one continuous media run, so masked items of that same album
/// swipe with the rest of the chat's media instead of dead-ending on the
/// opened picture. Masked items of any other album stay hidden.
bool canPreviewMediaAlongside(ChatMessage candidate, ChatMessage selected) =>
    !candidate.hasSpoiler ||
    (candidate.id == selected.id && candidate.chatId == selected.chatId) ||
    (candidate.isAlbumVisualMedia &&
        selected.isAlbumVisualMedia &&
        candidate.mediaAlbumId != 0 &&
        candidate.mediaAlbumId == selected.mediaAlbumId);

/// A preview-only reveal gate. Hidden media is never mounted, so native video
/// surfaces, autoplay and accessibility cannot expose it beneath the cover.
/// The parent must supply bounded dimensions (or [width] and [height]).
class MediaSpoiler extends StatefulWidget {
  const MediaSpoiler({
    super.key,
    required this.identity,
    required this.enabled,
    required this.child,
    this.miniThumbnail,
    this.width,
    this.height,
    this.borderRadius = BorderRadius.zero,
    this.onCoverBuilt,
  });

  /// Called once, the first time the hidden cover is on screen.
  ///
  /// The gate never mounts the media itself, so nothing used to ask TDLib for
  /// the file: the reader tapped to reveal and then waited for the download.
  /// The cover starts it early, at a lower priority than visible media.
  final VoidCallback? onCoverBuilt;

  final Object identity;
  final bool enabled;
  final Widget child;
  final Uint8List? miniThumbnail;
  final double? width;
  final double? height;
  final BorderRadius borderRadius;

  @override
  State<MediaSpoiler> createState() => _MediaSpoilerState();
}

class _MediaSpoilerState extends State<MediaSpoiler>
    with SingleTickerProviderStateMixin {
  late final _animation = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 6),
  );
  bool _revealed = false;
  bool _announcedCover = false;

  @override
  void initState() {
    super.initState();
    _announceCover();
  }

  void _announceCover() {
    if (_announcedCover || !widget.enabled) return;
    _announcedCover = true;
    widget.onCoverBuilt?.call();
  }

  void _syncAnimation() {
    final animate =
        widget.enabled &&
        !_revealed &&
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    if (animate && !_animation.isAnimating) {
      _animation.repeat();
    } else if (!animate) {
      _animation.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(MediaSpoiler oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.identity != widget.identity ||
        oldWidget.enabled != widget.enabled) {
      _revealed = false;
    }
    _syncAnimation();
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || _revealed) return widget.child;
    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: ClipRRect(
        borderRadius: widget.borderRadius,
        child: AppInteractiveSurface(
          semanticLabel: AppStringKeys.mediaSpoilerReveal.l10n(context),
          onTap: () {
            setState(() => _revealed = true);
            _syncAnimation();
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              // The cover never changes while the dust animates. In its own
              // layer the sigma-18 blur is recorded once instead of on every
              // frame of the dust animation.
              RepaintBoundary(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    const ColoredBox(color: Color(0xFF9B9692)),
                    if (widget.miniThumbnail case final bytes?
                        when bytes.isNotEmpty)
                      ImageFiltered(
                        imageFilter: ui.ImageFilter.blur(
                          sigmaX: 18,
                          sigmaY: 18,
                        ),
                        child: Image.memory(
                          bytes,
                          fit: BoxFit.cover,
                          excludeFromSemantics: true,
                          errorBuilder: (_, _, _) => const SizedBox.expand(),
                        ),
                      ),
                    const ColoredBox(color: Color(0x667B7672)),
                  ],
                ),
              ),
              RepaintBoundary(
                child: CustomPaint(painter: _SpoilerDust(_animation)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Keeps reveal state local to this message, account and media revision.
class MessageMediaSpoiler extends StatelessWidget {
  const MessageMediaSpoiler({
    super.key,
    required this.message,
    required this.child,
    this.accountSlot,
    this.width,
    this.height,
    this.borderRadius = BorderRadius.zero,
  });

  final ChatMessage message;
  final Widget child;
  final int? accountSlot;
  final double? width;
  final double? height;
  final BorderRadius borderRadius;

  @override
  Widget build(BuildContext context) => !message.hasSpoiler
      ? child
      : MediaSpoiler(
          identity: (
            accountSlot ?? TdClient.shared.activeSlot,
            message.chatId,
            message.id,
            message.image?.id,
            message.video?.id,
          ),
          enabled: message.hasSpoiler,
          miniThumbnail: message.image?.miniThumb ?? message.video?.miniThumb,
          width: width,
          height: height,
          borderRadius: borderRadius,
          onCoverBuilt: () => _preloadHiddenMedia(accountSlot),
          child: child,
        );

  /// Asks TDLib for the hidden file while the cover is on screen.
  ///
  /// A plain `downloadFile` with `synchronous: false` only queues the transfer:
  /// it owns no timer and no local state, and whatever mounts the media after
  /// the reveal joins the same download instead of starting one. Priority 6
  /// keeps it behind the media the reader can actually see.
  void _preloadHiddenMedia(int? slot) {
    final ref = message.video ?? message.image;
    if (ref == null || !TdClient.shared.hasTransport) return;
    unawaited(
      TdClient.shared
          .queryForSlot({
            '@type': 'downloadFile',
            'file_id': ref.id,
            'priority': 6,
            'offset': 0,
            'limit': 0,
            'synchronous': false,
          }, slot ?? TdClient.shared.activeSlot)
          .catchError((Object _) => <String, dynamic>{}),
    );
  }
}

class _SpoilerDust extends CustomPainter {
  _SpoilerDust(this.animation) : super(repaint: animation);

  final Animation<double> animation;

  /// The particles come from a fixed seed, so they depend only on the size.
  /// Each one is (x, y, phase offset, radius). Drawing them is the per-frame
  /// work; regenerating up to 1800 of them every frame is not needed.
  Size? _particlesSize;
  Float64List _particles = Float64List(0);

  Float64List _particlesFor(Size size) {
    if (size == _particlesSize) return _particles;
    final random = math.Random(43);
    final count = (size.width * size.height / 90).round().clamp(24, 1800);
    final particles = Float64List(count * 4);
    for (var i = 0; i < count; i++) {
      particles[i * 4] = random.nextDouble() * size.width;
      particles[i * 4 + 1] = random.nextDouble() * size.height;
      particles[i * 4 + 2] = random.nextDouble() * math.pi * 2;
      particles[i * 4 + 3] = 0.6 + random.nextDouble() * 0.7;
    }
    _particlesSize = size;
    return _particles = particles;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final particles = _particlesFor(size);
    final phase = animation.value * math.pi * 2;
    final paint = Paint();
    for (var i = 0; i < particles.length; i += 4) {
      final x = particles[i];
      final y = particles[i + 1];
      final offset = particles[i + 2];
      final radius = particles[i + 3];
      paint.color = const Color(
        0xFFFFFFFF,
      ).withValues(alpha: 0.25 + (math.sin(phase + offset) + 1) * 0.27);
      canvas.drawCircle(
        Offset(
          x + math.sin(phase + offset) * 2,
          y + math.cos(phase + offset) * 2,
        ),
        radius,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_SpoilerDust oldDelegate) =>
      animation != oldDelegate.animation;
}
