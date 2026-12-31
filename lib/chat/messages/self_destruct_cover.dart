//
//  self_destruct_cover.dart
//
//  What stands in a chat for media that goes once it was seen, and the dot of
//  a recording nobody has played yet.
//

import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../components/app_icons.dart';
import '../../components/app_interactive_surface.dart';
import '../../l10n/app_localizations.dart';
import '../../tdlib/message_self_destruct.dart';

/// "View once" or "10 seconds".
String selfDestructTimeLabel(MessageSelfDestruct media) => media.viewOnce
    ? AppStrings.t(AppStringKeys.messageSendOptionsViewOnce)
    : AppStrings.t(AppStringKeys.groupAdminSeconds, {'value1': media.seconds});

String selfDestructKindLabel(MessageSelfDestruct media) =>
    AppStrings.t(switch (media.kind) {
      SelfDestructKind.photo => AppStringKeys.historyKindPhoto,
      SelfDestructKind.video => AppStringKeys.historyKindVideo,
      SelfDestructKind.videoNote => AppStringKeys.historyKindVideoNote,
      SelfDestructKind.voice => AppStringKeys.historyKindVoice,
    });

/// Only the blurred thumbnail is ever drawn here, so nothing of the picture
/// itself is on screen before it is opened.
class SelfDestructCover extends StatelessWidget {
  const SelfDestructCover({
    super.key,
    required this.media,
    required this.borderRadius,
    this.onOpen,
  });

  final MessageSelfDestruct media;
  final BorderRadius borderRadius;
  final VoidCallback? onOpen;

  Size get _size {
    if (media.kind == SelfDestructKind.voice) return const Size(210, 64);
    if (media.width <= 0 || media.height <= 0) return const Size(200, 200);
    final ratio = (media.width / media.height).clamp(0.6, 1.6);
    return ratio >= 1 ? Size(230, 230 / ratio) : Size(230 * ratio, 230);
  }

  @override
  Widget build(BuildContext context) {
    final size = _size;
    final voice = media.kind == SelfDestructKind.voice;
    final thumbnail = media.thumbnail?.miniThumb;
    const ink = Color(0xFFFFFFFF);
    final label = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: voice
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        Text(
          selfDestructKindLabel(media),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 14, color: ink),
        ),
        const SizedBox(height: 2),
        Text(
          selfDestructTimeLabel(media),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12, color: Color(0xE6FFFFFF)),
        ),
      ],
    );
    final mark = Container(
      width: 40,
      height: 40,
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        color: Color(0x73000000),
      ),
      child: const AppIcon(HeroAppIcons.fire, size: 22, color: ink),
    );
    final round = media.kind == SelfDestructKind.videoNote;
    return AppInteractiveSurface(
      semanticLabel:
          '${selfDestructKindLabel(media)}, ${selfDestructTimeLabel(media)}',
      onTap: onOpen,
      borderRadius: round ? BorderRadius.circular(200) : borderRadius,
      child: ClipRRect(
        borderRadius: round ? BorderRadius.circular(200) : borderRadius,
        child: SizedBox.fromSize(
          size: size,
          child: Stack(
            fit: StackFit.expand,
            children: [
              const ColoredBox(color: Color(0xFF77716D)),
              if (thumbnail != null && thumbnail.isNotEmpty)
                RepaintBoundary(
                  child: ImageFiltered(
                    imageFilter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                    child: Image.memory(
                      thumbnail,
                      fit: BoxFit.cover,
                      excludeFromSemantics: true,
                      errorBuilder: (_, _, _) => const SizedBox.expand(),
                    ),
                  ),
                ),
              const ColoredBox(color: Color(0x59000000)),
              if (voice)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      mark,
                      const SizedBox(width: 10),
                      Expanded(child: label),
                    ],
                  ),
                )
              else
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [mark, const SizedBox(height: 8), label],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Stays beside a recording until it was played.
class UnplayedDot extends StatelessWidget {
  const UnplayedDot({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => Semantics(
    label: AppStrings.t(AppStringKeys.messageNotPlayed),
    child: Container(
      width: 6,
      height: 6,
      decoration: BoxDecoration(shape: BoxShape.circle, color: color),
    ),
  );
}
