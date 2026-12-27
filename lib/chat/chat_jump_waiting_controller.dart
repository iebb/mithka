//
//  chat_jump_waiting_controller.dart
//
//  One shared "a message jump is in flight" state per chat view. Every jump
//  entry point (search result, date jump, reply tap, pinned message, internal
//  link, first-unread) marks a jump in flight before awaiting TDLib and
//  clears it on landing or failure - finally semantics, generation-guarded so
//  a stale jump can never clear a newer one. The chat view observes this
//  controller and paints the waiting indicator only while a jump is genuinely
//  in flight.
//
//  A jump is "in flight" from [beginJump] until the matching [endJump]. While
//  a jump is in flight and the wait outlasts [showThreshold], [shouldShow]
//  flips true so the transcript can paint the waiting indicator. The moment
//  the jump lands or fails, [endJump] takes the indicator down - unless a
//  newer jump has since taken over, in which case the stale clear is a no-op
//  and the newer jump's indicator keeps showing.

import 'dart:async';

import 'package:flutter/foundation.dart';

/// Shared jump-feedback state for one chat view.
class ChatJumpWaitingController extends ChangeNotifier {
  /// How long a jump must stay in flight before the indicator appears.
  ///
  /// Instant jumps - whose target is already in the loaded window - complete
  /// well within this, so they never flash the indicator.
  static const Duration showThreshold = Duration(milliseconds: 300);

  int? _targetMessageId;
  int _generation = 0;
  Timer? _showTimer;
  bool _inFlight = false;
  bool _shouldShow = false;

  /// The message the current jump targets, or null when no jump is in flight
  /// or while a lookup has not resolved its target message yet.
  int? get targetMessageId => _targetMessageId;

  /// Monotonic counter bumped on every [beginJump].
  int get generation => _generation;

  /// Whether a jump is in flight right now.
  bool get isWaiting => _inFlight;

  /// Whether the waiting indicator should be shown: a jump has been in flight
  /// for at least [showThreshold].
  bool get shouldShow => _shouldShow;

  /// Marks a jump to [messageId] in flight, superseding any earlier jump.
  ///
  /// Returns the generation token this jump must present to [endJump].
  int beginJump([int? messageId]) {
    _targetMessageId = messageId;
    _inFlight = true;
    _generation++;
    _showTimer?.cancel();
    _showTimer = Timer(showThreshold, _maybeShow);
    notifyListeners();
    return _generation;
  }

  void _maybeShow() {
    _showTimer = null;
    if (_inFlight && !_shouldShow) {
      _shouldShow = true;
      notifyListeners();
    }
  }

  /// Clears a jump previously started by [beginJump], but only if its
  /// [generation] token is still current: a stale jump cannot clear a newer
  /// one. When no jump remains in flight the indicator is hidden.
  void endJump({required int generation}) {
    if (_generation != generation || !_inFlight) return;
    _showTimer?.cancel();
    _showTimer = null;
    _inFlight = false;
    _targetMessageId = null;
    _shouldShow = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _inFlight = false;
    _showTimer?.cancel();
    super.dispose();
  }
}
