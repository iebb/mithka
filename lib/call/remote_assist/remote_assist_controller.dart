//
//  remote_assist_controller.dart
//
//  One remote assistance session over the current 1:1 call.
//
//  Whoever is asked decides. A request to control this computer waits for the
//  person here to allow it, unless the contact was given a password before and
//  proves they know it. Nothing is shared and no input is accepted until then,
//  and either side can stop at any moment.
//

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:mithka_call/mithka_call.dart';

import 'remote_assist_input.dart';
import 'remote_assist_link.dart';
import 'remote_assist_protocol.dart';
import 'remote_assist_trust.dart';

enum RemoteAssistRole {
  /// We see and control the other computer.
  controller,

  /// The other side sees and controls this one.
  host,
}

enum RemoteAssistPhase {
  /// Our request is on its way.
  requesting,

  /// The other side is being asked.
  waiting,

  /// We are being asked.
  incoming,

  /// Agreed; the screen is about to appear.
  starting,
  active,
}

/// Why a session ended without the user here stopping it.
enum RemoteAssistFailure {
  refused,
  busy,
  noAnswer,
  peerUnsupported,
  peerPermission,
  screenPermission,
  interrupted,
}

class RemoteAssistSession {
  RemoteAssistSession({
    required this.id,
    required this.role,
    required this.mode,
    required this.phase,
    required this.peer,
    required this.nonce,
  });

  final String id;
  final RemoteAssistRole role;
  final RemoteAssistMode mode;
  final RemoteAssistPeer peer;

  /// The controller's nonce when it asks to control, ours or theirs.
  final Uint8List nonce;
  RemoteAssistPhase phase;

  /// Whether the controller's mouse and keyboard reach the host.
  bool controlEnabled = false;

  /// The controller may answer this with a password instead of waiting.
  RemoteAssistChallenge? challenge;
  bool checkingPassword = false;
  int? attemptsLeft;

  /// The host side: a password approved it, not a person.
  bool approvedByPassword = false;
  CallDisplay? display;

  bool get isHosting =>
      role == RemoteAssistRole.host &&
      (phase == RemoteAssistPhase.active ||
          phase == RemoteAssistPhase.starting);
}

class RemoteAssistController extends ChangeNotifier {
  RemoteAssistController({
    required this.link,
    required this.trust,
    this.input = const SystemRemoteInput(),
    this.sendTimeout = const Duration(seconds: 15),
    this.replyTimeout = const Duration(seconds: 8),
    this.decisionTimeout = const Duration(seconds: 60),
    this.awayRingTime = const Duration(seconds: 20),
    this.awayRequestTime = const Duration(seconds: 25),
    this.displayCheckInterval = const Duration(seconds: 1),
  }) {
    link.addListener(_linkChanged);
    _messages = link.messages.listen(_handleMessage);
  }

  final RemoteAssistLink link;
  final RemoteAssistTrustStore trust;
  final RemoteInputSink input;
  final Duration sendTimeout;
  final Duration replyTimeout;
  final Duration decisionTimeout;

  /// How long a trusted contact's call rings before it is answered for an
  /// absent user, and how long it may then stay open without a request.
  final Duration awayRingTime;
  final Duration awayRequestTime;
  final Duration displayCheckInterval;

  late final StreamSubscription<Uint8List> _messages;
  RemoteAssistSession? _session;
  ({int userId, RemoteAssistMode mode})? _planned;
  bool _plannedCallSeen = false;
  RemoteAssistFailure? _failure;
  Timer? _timer;
  Timer? _awayTimer;
  int? _awayCallId;
  Uint8List? _hostNonce;
  DateTime _displayCheckedAt = DateTime(0);

  RemoteAssistSession? get session => _session;

  /// The contact a session was asked for before the call connected.
  int? get plannedUserId => _planned?.userId;

  /// Shown once, then cleared with [dismissFailure].
  RemoteAssistFailure? get failure => _failure;

  bool get isBeingControlled => _session?.isHosting ?? false;

  /// Called whenever this computer starts or stops being shared for a session.
  void Function(RemoteAssistSession? session)? onHostingChanged;

  void dismissFailure() {
    if (_failure == null) return;
    _failure = null;
    notifyListeners();
  }

  // MARK: - Asking

  /// Asks as soon as a call to [userId] is connected.
  void plan(int userId, RemoteAssistMode mode) {
    if (_session != null) return;
    _failure = null;
    _planned = (userId: userId, mode: mode);
    _plannedCallSeen = false;
    _linkChanged();
    notifyListeners();
  }

  void _request(RemoteAssistPeer peer, RemoteAssistMode mode) {
    final session = _session = RemoteAssistSession(
      id: newRemoteAssistId(),
      role: mode == RemoteAssistMode.control
          ? RemoteAssistRole.controller
          : RemoteAssistRole.host,
      mode: mode,
      phase: RemoteAssistPhase.requesting,
      peer: peer,
      nonce: randomBytes(32),
    );
    notifyListeners();
    final message = RemoteAssistRequest(
      session.id,
      mode: mode,
      nonce: session.nonce,
    ).encode();
    // The data channel opens a moment after the call connects.
    final deadline = DateTime.now().add(sendTimeout);
    void attempt() {
      if (!identical(_session, session)) return;
      if (link.send(message)) {
        _startTimer(
          replyTimeout,
          () => _fail(RemoteAssistFailure.peerUnsupported),
        );
      } else if (DateTime.now().isBefore(deadline)) {
        _startTimer(const Duration(milliseconds: 200), attempt);
      } else {
        _fail(RemoteAssistFailure.peerUnsupported);
      }
    }

    attempt();
  }

  /// Answers a challenge. The password is only used here, to compute a proof.
  Future<void> submitPassword(String password) async {
    final session = _session;
    final challenge = session?.challenge;
    if (session == null ||
        challenge == null ||
        session.checkingPassword ||
        session.phase != RemoteAssistPhase.waiting) {
      return;
    }
    session.checkingPassword = true;
    notifyListeners();
    final verifier = await deriveRemoteAssistKey(
      password,
      challenge.salt,
      challenge.iterations,
    );
    if (!identical(_session, session) ||
        !identical(session.challenge, challenge)) {
      return;
    }
    final sent = _send(
      RemoteAssistAuth(
        session.id,
        RemoteAssistSecret.prove(
          verifier: verifier,
          sessionId: session.id,
          controllerNonce: session.nonce,
          hostNonce: challenge.nonce,
          callBinding: session.peer.callBinding,
        ),
      ),
    );
    if (!sent) _fail(RemoteAssistFailure.interrupted);
  }

  // MARK: - Being asked

  /// Allows the waiting request. [password] also trusts the contact with it for
  /// later sessions.
  Future<void> allow({required bool control, String? password}) async {
    final session = _session;
    if (session == null || session.phase != RemoteAssistPhase.incoming) return;
    if (session.role == RemoteAssistRole.controller) {
      session.phase = RemoteAssistPhase.starting;
      _startTimer(replyTimeout, () => _fail(RemoteAssistFailure.interrupted));
      _send(RemoteAssistAccept(session.id));
      notifyListeners();
      return;
    }
    if (password != null) {
      // Before anything is shared, while nobody else is at the controls.
      await trust.setPassword(
        accountUserId: session.peer.accountUserId,
        peerUserId: session.peer.userId,
        peerName: session.peer.name,
        password: password,
      );
      if (!identical(_session, session) ||
          session.phase != RemoteAssistPhase.incoming) {
        return;
      }
    }
    await _startHosting(session, control: control);
  }

  void decline() {
    final session = _session;
    if (session == null || session.phase != RemoteAssistPhase.incoming) return;
    _send(RemoteAssistDeclined(session.id, RemoteAssistDecline.refused));
    _finish();
  }

  /// Stops a session, or withdraws a request, from this side.
  void stop() {
    _planned = null;
    final session = _session;
    if (session == null) {
      notifyListeners();
      return;
    }
    _send(RemoteAssistStop(session.id));
    _finish();
  }

  /// Lets the controller keep watching without touching anything, or again.
  void setControlEnabled(bool enabled) {
    final session = _session;
    if (session == null ||
        session.role != RemoteAssistRole.host ||
        session.phase != RemoteAssistPhase.active ||
        session.controlEnabled == enabled) {
      return;
    }
    if (enabled &&
        link.permission(CallPermission.input) != CallPermissionState.granted) {
      link.requestPermission(CallPermission.input);
      return;
    }
    session.controlEnabled = enabled;
    if (!enabled) input.releaseAll();
    _send(RemoteAssistControlState(session.id, enabled));
    onHostingChanged?.call(session);
    notifyListeners();
  }

  bool sendInput(List<RemoteInputEvent> events) {
    final session = _session;
    if (session == null ||
        session.role != RemoteAssistRole.controller ||
        session.phase != RemoteAssistPhase.active ||
        !session.controlEnabled) {
      return false;
    }
    return _send(RemoteAssistInput(session.id, events));
  }

  Future<void> _startHosting(
    RemoteAssistSession session, {
    required bool control,
  }) async {
    session.phase = RemoteAssistPhase.starting;
    trust.isFrozen = true;
    _timer?.cancel();
    notifyListeners();
    final CallDisplay display;
    try {
      display = await link.startSharing();
    } on CallEngineException catch (error) {
      if (!identical(_session, session)) return;
      _send(RemoteAssistDeclined(session.id, RemoteAssistDecline.permission));
      _finish(
        !error.isPermission
            ? RemoteAssistFailure.interrupted
            // Whoever closed the system's own dialog knows why it ended.
            : link.systemPicksScreen
            ? null
            : RemoteAssistFailure.screenPermission,
      );
      return;
    }
    if (!identical(_session, session)) {
      // Withdrawn at the moment the capture took over.
      if (!isBeingControlled) unawaited(link.stopSharing());
      return;
    }
    session
      ..display = display
      ..controlEnabled =
          control &&
          link.permission(CallPermission.input) == CallPermissionState.granted
      ..phase = RemoteAssistPhase.active;
    _send(RemoteAssistApprove(session.id, control: session.controlEnabled));
    onHostingChanged?.call(session);
    notifyListeners();
  }

  // MARK: - Messages

  void _handleMessage(Uint8List data) {
    final peer = link.peer;
    final message = RemoteAssistMessage.parse(data);
    if (peer == null || message == null) return;
    if (message is RemoteAssistRequest) {
      unawaited(_handleRequest(peer, message));
      return;
    }
    final session = _session;
    if (session == null ||
        session.id != message.id ||
        session.peer.callId != peer.callId) {
      return;
    }
    final asking =
        session.phase == RemoteAssistPhase.requesting ||
        session.phase == RemoteAssistPhase.waiting;
    final controller = session.role == RemoteAssistRole.controller;
    switch (message) {
      case RemoteAssistRequest():
        break;
      case RemoteAssistAck() when session.phase == RemoteAssistPhase.requesting:
        _waitForDecision(session);
      case RemoteAssistChallenge()
          when controller &&
              session.mode == RemoteAssistMode.control &&
              session.phase == RemoteAssistPhase.requesting:
        session.challenge = message;
        _waitForDecision(session);
      case RemoteAssistDenied(:final attemptsLeft)
          when session.checkingPassword:
        session
          ..checkingPassword = false
          ..attemptsLeft = attemptsLeft;
        if (attemptsLeft == 0) session.challenge = null;
        notifyListeners();
      case RemoteAssistAuth(:final proof):
        unawaited(_checkProof(session, proof));
      case RemoteAssistAccept()
          when !controller && session.mode == RemoteAssistMode.invite && asking:
        unawaited(_startHosting(session, control: true));
      case RemoteAssistApprove(:final control)
          when controller &&
              (asking || session.phase == RemoteAssistPhase.starting):
        _timer?.cancel();
        session
          ..phase = RemoteAssistPhase.active
          ..challenge = null
          ..checkingPassword = false
          ..controlEnabled = control;
        notifyListeners();
      case RemoteAssistDeclined(:final reason):
        _finish(switch (reason) {
          RemoteAssistDecline.refused => RemoteAssistFailure.refused,
          RemoteAssistDecline.busy => RemoteAssistFailure.busy,
          RemoteAssistDecline.unsupported =>
            RemoteAssistFailure.peerUnsupported,
          RemoteAssistDecline.permission => RemoteAssistFailure.peerPermission,
          RemoteAssistDecline.timeout => RemoteAssistFailure.noAnswer,
        });
      case RemoteAssistControlState(:final enabled)
          when controller && session.phase == RemoteAssistPhase.active:
        session.controlEnabled = enabled;
        notifyListeners();
      case RemoteAssistInput(:final events)
          when !controller &&
              session.phase == RemoteAssistPhase.active &&
              session.controlEnabled:
        input.apply(events, _sharedDisplay(session));
      case RemoteAssistStop():
        _finish();
      default:
        break;
    }
  }

  /// The screen may change its resolution or place while it is shared, and
  /// clicks have to follow it. Asking the system costs too much for every move.
  CallDisplay _sharedDisplay(RemoteAssistSession session) {
    final shared = session.display!;
    final now = DateTime.now();
    if (now.difference(_displayCheckedAt) < displayCheckInterval) return shared;
    _displayCheckedAt = now;
    return session.display = link.currentDisplay(shared.id) ?? shared;
  }

  void _waitForDecision(RemoteAssistSession session) {
    session.phase = RemoteAssistPhase.waiting;
    // The other side times out first and says so; this only covers a peer that
    // went quiet.
    _startTimer(
      decisionTimeout + replyTimeout,
      () => _fail(RemoteAssistFailure.noAnswer),
    );
    notifyListeners();
  }

  Future<void> _handleRequest(
    RemoteAssistPeer peer,
    RemoteAssistRequest request,
  ) async {
    void refuse(RemoteAssistDecline reason) =>
        link.send(RemoteAssistDeclined(request.id, reason).encode());
    final current = _session;
    if (current != null) {
      if (current.id == request.id) return;
      final crossed =
          current.phase == RemoteAssistPhase.requesting ||
          current.phase == RemoteAssistPhase.waiting;
      if (!crossed) {
        refuse(RemoteAssistDecline.busy);
        return;
      }
      // Both sides asked at once. Each keeps the smaller id, so they agree
      // without another round.
      if (current.id.compareTo(request.id) < 0) return;
      _timer?.cancel();
      _session = null;
    }
    final hosting = request.mode == RemoteAssistMode.control;
    if (hosting && !link.canShareScreen) {
      refuse(RemoteAssistDecline.unsupported);
      return;
    }
    _planned = null;
    _failure = null;
    final session = _session = RemoteAssistSession(
      id: request.id,
      role: hosting ? RemoteAssistRole.host : RemoteAssistRole.controller,
      mode: request.mode,
      phase: RemoteAssistPhase.incoming,
      peer: peer,
      nonce: request.nonce,
    );
    _startTimer(decisionTimeout, () {
      _send(RemoteAssistDeclined(session.id, RemoteAssistDecline.timeout));
      _finish();
    });
    link.bringToFront();
    notifyListeners();

    if (hosting) await trust.load();
    if (!identical(_session, session) ||
        session.phase != RemoteAssistPhase.incoming) {
      return;
    }
    final trusted = hosting
        ? trust.find(peer.accountUserId, peer.userId)
        : null;
    if (trusted == null || trusted.isLocked) {
      _send(RemoteAssistAck(session.id));
      return;
    }
    final nonce = _hostNonce = randomBytes(32);
    _send(
      RemoteAssistChallenge(
        session.id,
        salt: trusted.salt,
        nonce: nonce,
        iterations: trusted.iterations,
      ),
    );
  }

  Future<void> _checkProof(RemoteAssistSession session, Uint8List proof) async {
    final nonce = _hostNonce;
    final trusted = trust.find(session.peer.accountUserId, session.peer.userId);
    if (session.role != RemoteAssistRole.host ||
        session.phase != RemoteAssistPhase.incoming ||
        session.checkingPassword ||
        nonce == null ||
        trusted == null) {
      return;
    }
    session.checkingPassword = true;
    var matched = false;
    try {
      matched = await trust.verify(
        trusted,
        (verifier) => RemoteAssistSecret.matches(
          proof,
          RemoteAssistSecret.prove(
            verifier: verifier,
            sessionId: session.id,
            controllerNonce: session.nonce,
            hostNonce: nonce,
            callBinding: session.peer.callBinding,
          ),
        ),
      );
    } catch (error) {
      // An attempt that could not be recorded does not count as passed.
      debugPrint('Remote assistance password check failed: $error');
    }
    session.checkingPassword = false;
    if (!identical(_session, session) ||
        session.phase != RemoteAssistPhase.incoming) {
      return;
    }
    if (matched) {
      session.approvedByPassword = true;
      await _startHosting(session, control: true);
      return;
    }
    final left =
        trust
            .find(session.peer.accountUserId, session.peer.userId)
            ?.attemptsLeft ??
        0;
    _send(RemoteAssistDenied(session.id, attemptsLeft: left));
    // Nobody is here to be asked instead.
    if (left == 0 && link.isUnattended) {
      _send(RemoteAssistDeclined(session.id, RemoteAssistDecline.refused));
      _finish();
    }
  }

  // MARK: - The call underneath

  void _linkChanged() {
    final peer = link.peer;
    final session = _session;
    if (session != null && peer?.callId != session.peer.callId) {
      _finish(
        session.phase == RemoteAssistPhase.incoming ||
                session.phase == RemoteAssistPhase.active
            ? null
            : RemoteAssistFailure.interrupted,
      );
    }
    final planned = _planned;
    if (planned != null) {
      if (link.hasCall) {
        _plannedCallSeen = true;
      } else if (_plannedCallSeen) {
        // The plan dies with the call it was made for.
        _planned = null;
        notifyListeners();
      }
      if (peer != null && _session == null) {
        _planned = null;
        if (peer.userId == planned.userId) _request(peer, planned.mode);
      }
    }
    unawaited(_watchRinging());
  }

  Future<void> _watchRinging() async {
    final ringing = link.ringing;
    if (ringing == null) {
      if (link.peer == null && !link.isUnattended) {
        _awayTimer?.cancel();
        _awayCallId = null;
      }
      return;
    }
    if (_awayCallId == ringing.callId) return;
    _awayCallId = ringing.callId;
    _awayTimer?.cancel();
    await trust.load();
    final trusted = trust.find(ringing.accountUserId, ringing.userId);
    if (_awayCallId != ringing.callId ||
        trusted == null ||
        trusted.isLocked ||
        !trusted.answersWhenAway ||
        !link.canBeControlled) {
      return;
    }
    _awayTimer = Timer(awayRingTime, () {
      if (link.ringing?.callId != ringing.callId || !link.answerUnattended()) {
        return;
      }
      // An ordinary call must not sit open on an empty room.
      _awayTimer = Timer(awayRequestTime, () {
        if (link.isUnattended && _session == null) link.endCall();
      });
    });
  }

  // MARK: - Plumbing

  bool _send(RemoteAssistMessage message) => link.send(message.encode());

  void _startTimer(Duration duration, VoidCallback action) {
    _timer?.cancel();
    _timer = Timer(duration, action);
  }

  void _fail(RemoteAssistFailure failure) {
    final session = _session;
    if (session != null) _send(RemoteAssistStop(session.id));
    _finish(failure);
  }

  void _finish([RemoteAssistFailure? failure]) {
    final session = _session;
    _timer?.cancel();
    _session = null;
    _hostNonce = null;
    _failure = failure;
    if (session != null && session.role == RemoteAssistRole.host) {
      input.releaseAll();
      if (session.phase == RemoteAssistPhase.starting) {
        unawaited(link.cancelSharingStart());
      } else if (session.phase == RemoteAssistPhase.active) {
        unawaited(link.stopSharing());
        onHostingChanged?.call(null);
      }
      trust.isFrozen = false;
      if (link.isUnattended) link.endCall();
    }
    notifyListeners();
  }

  @override
  void dispose() {
    final session = _session;
    if (session != null) _send(RemoteAssistStop(session.id));
    if (session?.role == RemoteAssistRole.host) input.releaseAll();
    _timer?.cancel();
    _awayTimer?.cancel();
    unawaited(_messages.cancel());
    link.removeListener(_linkChanged);
    super.dispose();
  }
}
