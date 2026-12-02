//
//  sticker_loop_pacing.dart
//
//  A video sticker must take exactly as long to loop as its own file says. MDK
//  (through fvp) ends a pass at the last frame's presentation time, which is
//  short of the container's declared duration by that frame's hold — on a
//  0.48s, six-frame sticker the difference is a fifth of every pass, and a
//  sticker that repeats a dozen times a minute reads as "suddenly much faster".
//
//  The declared duration is authoritative and the loop is the decoder's, so the
//  pace is corrected from the outside: measure one pass, then run the clip at
//  the speed that makes that pass last as long as the file declares. A backend
//  that already loops correctly measures 1.0 and is left alone.
//
//  A decoder can also replay its loops faster than real time, which no pass
//  measurement catches because every pass is short by the same factor; the
//  timeline's own slope against the wall clock does see it.
//

/// The speed a looping sticker should run at so one pass lasts [declared].
///
/// [measured] is how long one pass took at speed 1.0. Playing at `s` stretches
/// a pass to `measured / s`, so `s = measured / declared`. A pass that already
/// matches the declaration — or a controller that reported nothing useful —
/// leaves the speed at 1.0. Stretching is capped so a wildly wrong measurement
/// cannot turn a sticker into slow motion.
double stickerLoopSpeed(
  Duration declared,
  Duration measured, {
  double maxStretch = 1.6,
}) {
  if (declared <= Duration.zero || measured <= Duration.zero) return 1.0;
  // A pass within 5% of the declaration is right; the decoder's clock and the
  // listener's own jitter are bigger than that on a short clip.
  final slack = declared.inMicroseconds * 0.05;
  if ((measured.inMicroseconds - declared.inMicroseconds).abs() <= slack) {
    return 1.0;
  }
  final speed = measured.inMicroseconds / declared.inMicroseconds;
  return speed.clamp(1 / maxStretch, maxStretch);
}

/// The speed a sticker should run at when its own timeline advances [ratio]
/// milliseconds per wall-clock millisecond.
///
/// A decoder that replays loops at a fixed frame rate instead of honouring the
/// file's timestamps advances its position faster than real time — a 25fps
/// replay of a 12.5fps clip runs at 2.0 — and no pass measurement sees it,
/// because every pass is short by the same factor. Sampling the slope catches
/// it directly: playing at `current / ratio` puts the timeline back on the wall
/// clock. A slope within [tolerance] of 1.0 is real time and is left alone.
double stickerSlopeSpeed(
  double ratio, {
  double current = 1.0,
  double tolerance = 0.12,
  double minSpeed = 0.4,
  double maxSpeed = 1.6,
}) {
  if (!ratio.isFinite || ratio <= 0 || current <= 0) return current;
  if ((ratio - 1).abs() <= tolerance) return current;
  return (current / ratio).clamp(minSpeed, maxSpeed);
}
