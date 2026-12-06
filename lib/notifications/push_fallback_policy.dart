//
//  push_fallback_policy.dart
//
//  Decides when a push transport's failures have lasted long enough to turn on
//  the in-app keep-alive service.
//
//  A single failure is not an outage: a cold start with no network yet, a
//  timeout while the radio wakes up, or a transient registration error must
//  not switch the device to the battery-hungry socket transport. The policy
//  therefore requires BOTH a minimum number of consecutive failures AND that
//  the first one is old enough, so a flapping network settles back on FCM
//  before the fallback is ever started. A permanent failure (no Firebase
//  configuration, notifications disabled) engages it at once because retrying
//  cannot help.
//

class PushFallbackPolicy {
  PushFallbackPolicy({
    this.failureThreshold = 3,
    this.gracePeriod = const Duration(seconds: 75),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// Consecutive failures required before the fallback may start.
  final int failureThreshold;

  /// How long the failure streak must have lasted before the fallback starts.
  final Duration gracePeriod;

  final DateTime Function() _clock;

  int _consecutiveFailures = 0;
  DateTime? _firstFailureAt;
  bool _engaged = false;

  /// Whether the fallback is currently justified.
  bool get engaged => _engaged;

  int get consecutiveFailures => _consecutiveFailures;

  /// Records one failed attempt and returns whether the fallback must be on.
  ///
  /// [permanent] failures engage immediately: the transport cannot recover on
  /// its own, so holding the connection open is the only way to stay reachable.
  bool recordFailure({required bool permanent}) {
    _consecutiveFailures++;
    _firstFailureAt ??= _clock();
    if (permanent) {
      _engaged = true;
    } else if (_consecutiveFailures >= failureThreshold &&
        _clock().difference(_firstFailureAt!) >= gracePeriod) {
      _engaged = true;
    }
    return _engaged;
  }

  /// Clears the streak after a successful attempt, reporting whether the
  /// fallback that was on must now be turned off.
  bool recordSuccess() {
    final wasEngaged = _engaged;
    reset();
    return wasEngaged;
  }

  void reset() {
    _consecutiveFailures = 0;
    _firstFailureAt = null;
    _engaged = false;
  }
}
