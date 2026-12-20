//
//  datacenter_latency.dart
//
//  Network latency to Telegram's production datacenters, measured with a
//  plain TCP connect to port 443. The engine owns its own MTProto connections
//  and exposes no per-datacenter ping, so the connect handshake (one round
//  trip) is the measurable stand-in: it ranks the datacenters by network
//  distance the same way a protocol ping does, without touching the account.
//

import 'dart:async';
import 'dart:io';

/// One production datacenter: its official id, codename and the addresses the
/// reference network stack dials. IPv6 is the fallback for hosts without a
/// usable IPv4 route.
class DatacenterEndpoint {
  const DatacenterEndpoint({
    required this.id,
    required this.name,
    required this.ipv4,
    required this.ipv6,
  });

  final int id;
  final String name;
  final String ipv4;
  final String ipv6;
}

const List<DatacenterEndpoint> kTelegramDatacenters = [
  DatacenterEndpoint(
    id: 1,
    name: 'Pluto',
    ipv4: '149.154.175.50',
    ipv6: '2001:b28:f23d:f001::a',
  ),
  DatacenterEndpoint(
    id: 2,
    name: 'Venus',
    ipv4: '149.154.167.51',
    ipv6: '2001:67c:4e8:f002::a',
  ),
  DatacenterEndpoint(
    id: 3,
    name: 'Aurora',
    ipv4: '149.154.175.100',
    ipv6: '2001:b28:f23d:f003::a',
  ),
  DatacenterEndpoint(
    id: 4,
    name: 'Vesta',
    ipv4: '149.154.167.91',
    ipv6: '2001:67c:4e8:f004::a',
  ),
  DatacenterEndpoint(
    id: 5,
    name: 'Flora',
    ipv4: '149.154.171.5',
    ipv6: '2001:b28:f23f:f005::a',
  ),
];

/// Returns the connect time in milliseconds, or null when the address did not
/// answer within the timeout. Injectable so tests never open a real socket.
typedef DatacenterProbe = Future<int?> Function(String address, int port);

/// The production probe: time a TCP connect, then drop the socket immediately.
/// Nothing is sent — the handshake alone is the measurement.
Future<int?> tcpConnectLatency(String address, int port) async {
  final watch = Stopwatch()..start();
  try {
    final socket = await Socket.connect(
      address,
      port,
      timeout: const Duration(seconds: 4),
    );
    final elapsed = watch.elapsedMilliseconds;
    socket.destroy();
    return elapsed;
  } catch (_) {
    return null;
  }
}

/// The outcome of one datacenter check. [latencyMs] is null when neither
/// address family answered.
class DatacenterPingResult {
  const DatacenterPingResult({this.latencyMs});

  final int? latencyMs;

  bool get available => latencyMs != null;

  /// A second or more of connect time reads as a slow link, the same cutoff
  /// the reference datacenter page uses.
  bool get slow => (latencyMs ?? 0) >= 1000;
}

/// Measures one datacenter with a few connect samples and reports the median,
/// so a single retransmitted SYN does not skew the reading. When every IPv4
/// sample fails the IPv6 address gets the same treatment (a v6-only host
/// fails v4 fast with "network unreachable", not a timeout).
class DatacenterLatencyTester {
  DatacenterLatencyTester({DatacenterProbe? probe})
    : _probe = probe ?? tcpConnectLatency;

  final DatacenterProbe _probe;

  static const int sampleCount = 3;
  static const int port = 443;

  /// [shouldSample] is consulted before every connect attempt (and before
  /// the IPv6 fallback): a batch that is already in flight stops starting new
  /// samples the moment the caller closes the gate, e.g. because a proxy was
  /// enabled or the account changed mid-measurement.
  Future<DatacenterPingResult> ping(
    DatacenterEndpoint endpoint, {
    bool Function()? shouldSample,
  }) async {
    var samples = await _collect(endpoint.ipv4, shouldSample);
    if (samples.isEmpty && (shouldSample == null || shouldSample())) {
      samples = await _collect(endpoint.ipv6, shouldSample);
    }
    if (samples.isEmpty) return const DatacenterPingResult();
    samples.sort();
    return DatacenterPingResult(latencyMs: samples[samples.length ~/ 2]);
  }

  Future<List<int>> _collect(
    String address,
    bool Function()? shouldSample,
  ) async {
    final samples = <int>[];
    for (var i = 0; i < sampleCount; i++) {
      if (shouldSample != null && !shouldSample()) break;
      final ms = await _probe(address, port);
      if (ms != null) samples.add(ms);
    }
    return samples;
  }
}
