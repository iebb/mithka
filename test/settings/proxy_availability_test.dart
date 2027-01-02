import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/settings/network_proxy/proxy_status.dart';

void main() {
  test('failed probe on an offline device is offline, never unavailable', () {
    expect(failedProbeStatus(deviceOffline: true), ProxyCheckStatus.offline);
    expect(
      failedProbeStatus(deviceOffline: false),
      ProxyCheckStatus.unavailable,
    );
  });

  test('isOfflineConnectionState matches only waitingForNetwork', () {
    expect(
      isOfflineConnectionState('connectionStateWaitingForNetwork'),
      isTrue,
    );
    for (final state in [
      'connectionStateReady',
      'connectionStateConnecting',
      'connectionStateConnectingToProxy',
      'connectionStateUpdating',
      null,
    ]) {
      expect(isOfflineConnectionState(state), isFalse, reason: '$state');
    }
  });

  test('proxyCheckForEnabledLink never blames proxy while offline', () {
    const failed = ProxyCheckResult(ProxyCheckStatus.unavailable);
    expect(
      proxyCheckForEnabledLink(
        connectionState: 'connectionStateWaitingForNetwork',
        freshProbe: failed,
      ).status,
      ProxyCheckStatus.offline,
    );
    expect(
      proxyCheckForEnabledLink(
        connectionState: 'connectionStateReady',
        freshProbe: failed,
      ).status,
      ProxyCheckStatus.unavailable,
    );
    expect(
      proxyCheckForEnabledLink(
        connectionState: 'connectionStateConnectingToProxy',
      ).status,
      ProxyCheckStatus.testing,
    );
    expect(
      proxyCheckForEnabledLink(connectionState: null).status,
      ProxyCheckStatus.unknown,
    );
  });

  test('probeContradictedByLiveLink only fires on live links', () {
    const failed = ProxyCheckResult(ProxyCheckStatus.unavailable);
    const ok = ProxyCheckResult(ProxyCheckStatus.available);
    expect(
      probeContradictedByLiveLink(
        freshProbe: failed,
        connectionState: 'connectionStateReady',
      ),
      isTrue,
    );
    expect(
      probeContradictedByLiveLink(
        freshProbe: failed,
        connectionState: 'connectionStateWaitingForNetwork',
      ),
      isFalse,
    );
    expect(
      probeContradictedByLiveLink(
        freshProbe: ok,
        connectionState: 'connectionStateReady',
      ),
      isFalse,
    );
  });
}
