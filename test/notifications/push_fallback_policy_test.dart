import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/notifications/push_fallback_policy.dart';

void main() {
  test('a single transient failure never starts the fallback', () {
    final policy = PushFallbackPolicy();
    expect(policy.recordFailure(permanent: false), isFalse);
    expect(policy.engaged, isFalse);
    expect(policy.consecutiveFailures, 1);
  });

  test('a failure streak inside the grace period still does not', () {
    var now = DateTime(2026, 12, 4);
    final policy = PushFallbackPolicy(clock: () => now);
    for (var attempt = 0; attempt < 3; attempt++) {
      expect(policy.recordFailure(permanent: false), isFalse);
      now = now.add(const Duration(seconds: 20));
    }
    expect(policy.consecutiveFailures, 3);
    expect(policy.engaged, isFalse);
  });

  test('engages once the streak has lasted the grace period', () {
    var now = DateTime(2026, 12, 4);
    final policy = PushFallbackPolicy(clock: () => now);
    expect(policy.recordFailure(permanent: false), isFalse);
    now = now.add(const Duration(seconds: 80));
    expect(policy.recordFailure(permanent: false), isFalse);
    expect(policy.recordFailure(permanent: false), isTrue);
    expect(policy.engaged, isTrue);
  });

  test('a permanent failure engages immediately', () {
    final policy = PushFallbackPolicy(gracePeriod: const Duration(days: 1));
    expect(policy.recordFailure(permanent: true), isTrue);
    expect(policy.engaged, isTrue);
  });

  test('success clears an engaged fallback and starts a fresh streak', () {
    var now = DateTime(2026, 12, 4);
    final policy = PushFallbackPolicy(clock: () => now);
    policy.recordFailure(permanent: false);
    now = now.add(const Duration(minutes: 2));
    policy.recordFailure(permanent: false);
    policy.recordFailure(permanent: false);
    expect(policy.engaged, isTrue);

    expect(policy.recordSuccess(), isTrue);
    expect(policy.engaged, isFalse);
    expect(policy.consecutiveFailures, 0);
    expect(policy.recordFailure(permanent: false), isFalse);
  });

  test('the threshold is configurable', () {
    final policy = PushFallbackPolicy(
      failureThreshold: 2,
      gracePeriod: Duration.zero,
    );
    expect(policy.recordFailure(permanent: false), isFalse);
    expect(policy.recordFailure(permanent: false), isTrue);
  });
}
