//
//  sticker_loop_pacing.dart
//
//  A video sticker must take exactly as long to loop as its own container
//  says. MDK (through fvp) ends a pass at the last frame's presentation time,
//  which is short of the container's declared duration by that frame's hold —
//  on a six-frame, 0.48 s sticker the difference is a fifth of every pass, and
//  a sticker that repeats a dozen times a minute reads as "suddenly much
//  faster".
//
//  The playback rate cannot repair this: MDK compounds the rate at every loop
//  restart, so a corrected first pass is followed by faster ones. The loop is
//  therefore kept native and the missing hold is inserted outside the decoder:
//  the player pauses on the boundary frame for the authored hold before MDK wraps.
//  No seek, so the decoder is never flushed mid-loop.
//

/// The two halves of one paced video-sticker loop.
class StickerLoopSegments {
  const StickerLoopSegments({required this.pass, required this.hold});

  /// How long the clip runs before the boundary hold is inserted.
  final Duration pass;

  /// How long the boundary frame stays on screen.
  final Duration hold;

  Duration get total => pass + hold;
}

/// Splits the container duration into the decoder's pass and the last frame's
/// hold, using the track's authored `DefaultDuration`.
///
/// Returns null when the header or duration is unusable, which leaves the
/// backend's own loop alone.
StickerLoopSegments? stickerLoopSegments(
  Duration declared,
  Duration? frameDuration, {
  Duration maxHold = const Duration(milliseconds: 250),
}) {
  if (declared <= Duration.zero || frameDuration == null) return null;
  if (frameDuration <= Duration.zero || frameDuration >= declared) return null;
  final hold = frameDuration > maxHold ? maxHold : frameDuration;
  final pass = declared - hold;
  if (pass <= Duration.zero) return null;
  return StickerLoopSegments(pass: pass, hold: hold);
}

/// How long the last frame of a completed pass must stay on screen so one loop
/// lasts [declared].
///
/// Used only by the fallback path where a backend completes the clip instead
/// of looping it. [measured] is how long the decoder actually took from `play`
/// to `completed`; a pass that already matches the declaration, or a player
/// that reported nothing useful, adds no hold. The hold is capped so a bogus
/// completion event cannot freeze a sticker on its last frame.
Duration stickerLoopHold(
  Duration declared,
  Duration measured, {
  Duration maxHold = const Duration(milliseconds: 250),
}) {
  if (declared <= Duration.zero || measured <= Duration.zero) {
    return Duration.zero;
  }
  if (measured >= declared) return Duration.zero;
  final hold = declared - measured;
  return hold > maxHold ? maxHold : hold;
}
