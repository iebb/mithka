//
//  remote_assist_link.dart
//
//  What remote assistance needs from the call underneath it.
//

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:mithka_call/mithka_call.dart';

import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';
import '../call_manager.dart';
import '../desktop_call_media.dart';

@immutable
class RemoteAssistPeer {
  const RemoteAssistPeer({
    required this.callId,
    required this.userId,
    required this.name,
    required this.accountUserId,
    required this.callBinding,
  });

  final int callId;
  final int userId;
  final String name;

  /// Which of our accounts the call belongs to.
  final int accountUserId;
  final Uint8List callBinding;
}

/// A call that is ringing here and could be answered for an absent user.
@immutable
class RemoteAssistRinging {
  const RemoteAssistRinging({
    required this.callId,
    required this.userId,
    required this.accountUserId,
  });
  final int callId;
  final int userId;
  final int accountUserId;
}

abstract class RemoteAssistLink implements Listenable {
  /// Whether any 1:1 call exists, connected or not.
  bool get hasCall;

  /// The person on a connected call, once media flows.
  RemoteAssistPeer? get peer;
  RemoteAssistRinging? get ringing;

  Stream<Uint8List> get messages;

  /// False while the peer cannot take messages yet.
  bool send(Uint8List data);

  /// Whether this computer can be viewed at all, and whether it can also be
  /// controlled. Says nothing about permissions the user still has to grant.
  bool get canShareScreen;
  bool get canBeControlled;

  /// Whether the system still asks the user what to share, in its own dialog.
  bool get systemPicksScreen;

  CallPermissionState permission(CallPermission kind);
  void requestPermission(CallPermission kind);
  void openPermissionSettings(CallPermission kind);

  /// Starts sharing and returns the display input will act on.
  Future<CallDisplay> startSharing();
  Future<void> stopSharing();

  /// Gives up a [startSharing] that still waits for the user. A screen that was
  /// shared before stays shared.
  Future<void> cancelSharingStart();

  /// Where a display is and how large right now; null when it is gone.
  CallDisplay? currentDisplay(int id);

  bool answerUnattended();
  bool get isUnattended;
  void endCall();
  void bringToFront();
}

class CallRemoteAssistLink extends ChangeNotifier implements RemoteAssistLink {
  CallRemoteAssistLink(this.calls) {
    calls.addListener(_callsChanged);
  }

  final CallManager calls;
  int? _accountUserId;
  int? _accountCallId;

  DesktopCallMedia? get _media => calls.desktop;

  void _callsChanged() {
    final call = calls.call;
    if (call == null) {
      _accountUserId = null;
      _accountCallId = null;
    } else if (call.callId != 0 && _accountCallId != call.callId) {
      _accountCallId = call.callId;
      _accountUserId = null;
      unawaited(_resolveAccount(call));
    }
    notifyListeners();
  }

  /// Trust is kept per Telegram account, and a slot can change hands.
  Future<void> _resolveAccount(ActiveCall call) async {
    final callId = call.callId;
    try {
      final me = await TdClient.shared.queryTo({
        '@type': 'getMe',
      }, call.clientId);
      if (_accountCallId != callId) return;
      _accountUserId = me.int64('id');
      notifyListeners();
    } catch (error) {
      debugPrint('Remote assistance account unavailable: $error');
    }
  }

  @override
  bool get hasCall => calls.call != null;

  @override
  RemoteAssistPeer? get peer {
    final call = calls.call;
    final binding = calls.callBinding;
    final account = _accountUserId;
    if (call == null ||
        binding == null ||
        account == null ||
        call.phase != CallPhase.active ||
        !(_media?.state.value.isConnected ?? false)) {
      return null;
    }
    return RemoteAssistPeer(
      callId: call.callId,
      userId: call.peerUserId,
      name: call.peerName,
      accountUserId: account,
      callBinding: binding,
    );
  }

  @override
  RemoteAssistRinging? get ringing {
    final call = calls.call;
    final account = _accountUserId;
    if (call == null ||
        account == null ||
        call.phase != CallPhase.ringingIncoming) {
      return null;
    }
    return RemoteAssistRinging(
      callId: call.callId,
      userId: call.peerUserId,
      accountUserId: account,
    );
  }

  @override
  Stream<Uint8List> get messages =>
      _media?.dataMessages ?? const Stream<Uint8List>.empty();

  @override
  bool send(Uint8List data) => _media?.sendDataMessage(data) ?? false;

  @override
  bool get canShareScreen {
    final media = _media;
    return media != null &&
        media.isAvailable &&
        media.permission(CallPermission.screen) !=
            CallPermissionState.unsupported &&
        media.displays.isNotEmpty;
  }

  @override
  bool get canBeControlled =>
      canShareScreen &&
      _media!.permission(CallPermission.input) !=
          CallPermissionState.unsupported;

  @override
  bool get systemPicksScreen => _media?.systemPicksScreen ?? false;

  @override
  CallPermissionState permission(CallPermission kind) =>
      _media?.permission(kind) ?? CallPermissionState.unsupported;

  @override
  void requestPermission(CallPermission kind) {
    final media = _media;
    if (media != null) unawaited(media.requestPermission(kind));
  }

  @override
  void openPermissionSettings(CallPermission kind) =>
      _media?.openPermissionSettings(kind);

  @override
  Future<CallDisplay> startSharing() async {
    final displays = _media?.displays ?? const <CallDisplay>[];
    if (displays.isEmpty) throw const CallEngineException('display not found');
    final display = displays.firstWhere(
      (display) => display.primary,
      orElse: () => displays.first,
    );
    await calls.startScreenShare(display.id, forAssistance: true);
    if (!calls.isSharingScreen) {
      throw const CallEngineException('no call');
    }
    // Where the system picks the screen, its size is only known by now.
    return currentDisplay(display.id) ?? display;
  }

  @override
  CallDisplay? currentDisplay(int id) {
    for (final display in _media?.displays ?? const <CallDisplay>[]) {
      if (display.id == id) return display;
    }
    return null;
  }

  @override
  Future<void> stopSharing() => calls.stopScreenShare();

  @override
  Future<void> cancelSharingStart() async => _media?.cancelScreenShareStart();

  @override
  bool answerUnattended() => calls.acceptUnattended();

  @override
  bool get isUnattended => calls.isUnattended;

  @override
  void endCall() => calls.end();

  @override
  void bringToFront() {
    calls.restore();
    calls.onNeedsAttention?.call();
  }

  @override
  void dispose() {
    calls.removeListener(_callsChanged);
    super.dispose();
  }
}
