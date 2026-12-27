//
//  toast.dart
//
//  messenger-style transient toast — a dark rounded pill near the bottom that
//  fades in, holds, fades out, and removes itself. Replaces Material SnackBars
//  app-wide (no Material chrome). Capture the overlay synchronously so it still
//  works when called after an `await` (the originating widget may have unmounted).
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';

/// How long [message] stays up: long enough to read, and at least [atLeast].
///
/// One time for every length left a two-line error on screen for as long as
/// "Copied". A Chinese, Japanese or Korean character says about as much as two
/// Latin letters.
@visibleForTesting
Duration toastReadingTime(String message, Duration atLeast) {
  final units = message.runes.fold<int>(
    0,
    (sum, rune) => sum + (rune >= 0x2E80 ? 2 : 1),
  );
  final reading = Duration(milliseconds: (400 + units * 50).clamp(0, 6000));
  return reading > atLeast ? reading : atLeast;
}

void showToast(
  BuildContext context,
  String message, {
  Duration visibleFor = const Duration(milliseconds: 1400),
}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  showToastOverlay(overlay, message.l10n(context), visibleFor: visibleFor);
}

void showToastOverlay(
  OverlayState overlay,
  String message, {
  Duration visibleFor = const Duration(milliseconds: 1400),
}) {
  late OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _Toast(
      message: message,
      visibleFor: visibleFor,
      onClose: () {
        if (entry.mounted) entry.remove();
      },
    ),
  );
  overlay.insert(entry);
}

class _Toast extends StatefulWidget {
  const _Toast({
    required this.message,
    required this.visibleFor,
    required this.onClose,
  });
  final String message;
  final Duration visibleFor;
  final VoidCallback onClose;

  @override
  State<_Toast> createState() => _ToastState();
}

class _ToastState extends State<_Toast> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );

  bool _announced = false;

  @override
  void initState() {
    super.initState();
    _run();
  }

  /// Nothing moves the reader to a toast, so it has to speak up by itself.
  /// Android has no announcements; there the live region below does it.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_announced || !SemanticsBinding.instance.semanticsEnabled) return;
    _announced = true;
    if (!MediaQuery.supportsAnnounceOf(context)) return;
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        widget.message,
        Directionality.of(context),
      ),
    );
  }

  Timer? _hold;

  Future<void> _run() async {
    await _c.forward();
    if (!mounted) return;
    _hold = Timer(
      toastReadingTime(widget.message, widget.visibleFor),
      () async {
        await _c.reverse();
        widget.onClose();
      },
    );
  }

  @override
  void dispose() {
    _hold?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return Positioned(
      left: 40,
      right: 40,
      bottom: media.padding.bottom + 96,
      child: IgnorePointer(
        child: FadeTransition(
          opacity: _c,
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.82),
                borderRadius: BorderRadius.circular(AppRadius.control),
              ),
              child: Semantics(
                liveRegion: !MediaQuery.supportsAnnounceOf(context),
                child: Text(
                  widget.message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
