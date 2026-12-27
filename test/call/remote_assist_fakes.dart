import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:mithka/call/remote_assist/remote_assist_controller.dart';
import 'package:mithka/call/remote_assist/remote_assist_input.dart';
import 'package:mithka/call/remote_assist/remote_assist_link.dart';
import 'package:mithka/call/remote_assist/remote_assist_protocol.dart';
import 'package:mithka/call/remote_assist/remote_assist_trust.dart';
import 'package:mithka_call/mithka_call.dart';

const testDisplay = CallDisplay(
  id: 1,
  x: 100,
  y: 50,
  width: 1001,
  height: 501,
  pixelWidth: 2002,
  pixelHeight: 1002,
  primary: true,
);

class FakeVault implements RemoteAssistVault {
  String? value;
  bool broken = false;
  int writes = 0;

  @override
  Future<String?> read() async {
    if (broken) throw StateError('no keychain');
    return value;
  }

  @override
  Future<void> write(String next) async {
    if (broken) throw StateError('no keychain');
    writes++;
    value = next;
  }
}

class FakeInput implements RemoteInputSink {
  final events = <RemoteInputEvent>[];
  final displays = <CallDisplay>[];
  int releases = 0;

  @override
  void apply(List<RemoteInputEvent> events, CallDisplay display) {
    this.events.addAll(events);
    displays.add(display);
  }

  @override
  void releaseAll() => releases++;
}

/// One end of an in-memory call. Messages arrive in order, a microtask later.
class FakeLink extends ChangeNotifier implements RemoteAssistLink {
  FakeLink({required this.selfId, required this.peerId});

  final int selfId;
  final int peerId;
  late FakeLink other;
  final _messages = StreamController<Uint8List>.broadcast(sync: true);
  final sent = <Map<String, dynamic>>[];
  final permissions = {
    CallPermission.screen: CallPermissionState.granted,
    CallPermission.input: CallPermissionState.granted,
  };
  final requested = <CallPermission>[];
  Uint8List binding = Uint8List(32);
  int callId = 0;
  bool connected = false;
  bool isRinging = false;
  bool channelOpen = true;
  bool sharing = false;
  bool ended = false;
  bool peerIsMithka = true;
  int attention = 0;
  Completer<void>? shareGate;
  int _cancelledStarts = 0;

  /// The share took over just before it was cancelled.
  bool cancelComesLate = false;
  CallDisplay? display = testDisplay;

  @override
  bool isUnattended = false;
  @override
  bool canShareScreen = true;
  @override
  bool canBeControlled = true;
  @override
  bool systemPicksScreen = false;

  void connect([int id = 7]) {
    callId = id;
    connected = true;
    isRinging = false;
    notifyListeners();
  }

  void ring([int id = 7]) {
    callId = id;
    isRinging = true;
    notifyListeners();
  }

  void hangUp() {
    callId = 0;
    connected = false;
    isRinging = false;
    isUnattended = false;
    notifyListeners();
  }

  @override
  bool get hasCall => callId != 0;

  @override
  RemoteAssistPeer? get peer => connected
      ? RemoteAssistPeer(
          callId: callId,
          userId: peerId,
          name: 'Peer $peerId',
          accountUserId: selfId,
          callBinding: binding,
        )
      : null;

  @override
  RemoteAssistRinging? get ringing => isRinging
      ? RemoteAssistRinging(
          callId: callId,
          userId: peerId,
          accountUserId: selfId,
        )
      : null;

  @override
  Stream<Uint8List> get messages => _messages.stream;

  /// Delivers raw bytes as if the peer had sent them.
  void inject(Uint8List data) => _messages.add(data);

  @override
  bool send(Uint8List data) {
    if (!connected || !channelOpen) return false;
    if (peerIsMithka) scheduleMicrotask(() => other._messages.add(data));
    return true;
  }

  @override
  CallPermissionState permission(CallPermission kind) => permissions[kind]!;
  @override
  void requestPermission(CallPermission kind) => requested.add(kind);
  @override
  void openPermissionSettings(CallPermission kind) {}

  @override
  Future<CallDisplay> startSharing() async {
    final cancelled = _cancelledStarts;
    await shareGate?.future;
    if (_cancelledStarts != cancelled && !cancelComesLate) {
      throw const CallEngineException('cancelled');
    }
    if (permissions[CallPermission.screen] != CallPermissionState.granted) {
      throw const CallEngineException('permission');
    }
    sharing = true;
    return testDisplay;
  }

  @override
  Future<void> stopSharing() async => sharing = false;

  @override
  Future<void> cancelSharingStart() async => _cancelledStarts++;

  @override
  CallDisplay? currentDisplay(int id) => display;

  @override
  bool answerUnattended() {
    if (!isRinging) return false;
    isUnattended = true;
    return true;
  }

  @override
  void endCall() {
    ended = true;
    hangUp();
  }

  @override
  void bringToFront() => attention++;
}

class FakeSide {
  FakeSide(int selfId, int peerId, {FakeVault? vault, Duration? decision})
    : vault = vault ?? FakeVault(),
      link = FakeLink(selfId: selfId, peerId: peerId) {
    trust = RemoteAssistTrustStore(vault: this.vault, iterations: 2);
    controller = RemoteAssistController(
      link: link,
      trust: trust,
      input: input,
      sendTimeout: const Duration(seconds: 2),
      replyTimeout: const Duration(milliseconds: 300),
      decisionTimeout: decision ?? const Duration(seconds: 5),
      awayRingTime: const Duration(milliseconds: 100),
      awayRequestTime: const Duration(milliseconds: 300),
      displayCheckInterval: const Duration(milliseconds: 50),
    );
  }

  final FakeVault vault;
  final FakeLink link;
  final input = FakeInput();
  late final RemoteAssistTrustStore trust;
  late final RemoteAssistController controller;

  RemoteAssistSession? get session => controller.session;
  RemoteAssistPhase? get phase => session?.phase;

  void dispose() {
    controller.dispose();
    trust.dispose();
    link.dispose();
  }
}

/// User 1 (Ann) and user 2 (Ben), on a call with each other.
(FakeSide, FakeSide) fakePair({bool connect = true, Duration? decision}) {
  final ann = FakeSide(1, 2, decision: decision);
  final ben = FakeSide(2, 1, decision: decision);
  ann.link.other = ben.link;
  ben.link.other = ann.link;
  if (connect) {
    ann.link.connect();
    ben.link.connect();
  }
  return (ann, ben);
}

Future<void> settle([int milliseconds = 60]) =>
    Future<void>.delayed(Duration(milliseconds: milliseconds));
