import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/call/remote_assist/remote_assist_controller.dart';
import 'package:mithka/call/remote_assist/remote_assist_protocol.dart';
import 'package:mithka/call/remote_assist/remote_assist_trust.dart';
import 'package:mithka_call/mithka_call.dart';

import 'remote_assist_fakes.dart';

const _password = 'correct horse';

void main() {
  late FakeSide ann;
  late FakeSide ben;

  void use((FakeSide, FakeSide) pair) {
    (ann, ben) = pair;
    addTearDown(() {
      ann.dispose();
      ben.dispose();
    });
  }

  Future<void> trustAnn({
    String password = _password,
    bool away = false,
  }) async {
    await ben.trust.setPassword(
      accountUserId: 2,
      peerUserId: 1,
      peerName: 'Ann',
      password: password,
    );
    if (away) await ben.trust.setAnswersWhenAway(2, 1, true);
  }

  group('asking to control', () {
    test('shares nothing and accepts no input until it is allowed', () async {
      use(fakePair());
      ann.controller.plan(2, RemoteAssistMode.control);
      await settle();
      expect(ann.phase, RemoteAssistPhase.waiting);
      expect(ben.phase, RemoteAssistPhase.incoming);
      expect(ben.session!.role, RemoteAssistRole.host);
      expect(ben.link.attention, 1);
      expect(ben.link.sharing, isFalse);

      // Input ahead of the approval goes nowhere, even hand-made.
      expect(
        ann.controller.sendInput(const [RemotePointerMove(1, 1)]),
        isFalse,
      );
      ben.link.inject(
        RemoteAssistInput(ben.session!.id, const [
          RemotePointerMove(1, 1),
        ]).encode(),
      );
      await settle();
      expect(ben.input.events, isEmpty);

      await ben.controller.allow(control: true);
      await settle();
      expect(ben.link.sharing, isTrue);
      expect(ann.phase, RemoteAssistPhase.active);
      expect(ann.session!.controlEnabled, isTrue);
      expect(ben.controller.isBeingControlled, isTrue);
      ann.controller.sendInput(const [
        RemotePointerButton(0, true, 5, 6),
        RemoteKey(0x00070004, true),
      ]);
      await settle();
      expect(ben.input.events, hasLength(2));
    });

    test('ends when it is declined', () async {
      use(fakePair());
      ann.controller.plan(2, RemoteAssistMode.control);
      await settle();
      ben.controller.decline();
      await settle();
      expect(ann.session, isNull);
      expect(ann.controller.failure, RemoteAssistFailure.refused);
      expect(ben.link.sharing, isFalse);
    });

    test('can be allowed for watching only', () async {
      use(fakePair());
      ann.controller.plan(2, RemoteAssistMode.control);
      await settle();
      await ben.controller.allow(control: false);
      await settle();
      expect(ann.phase, RemoteAssistPhase.active);
      expect(ann.session!.controlEnabled, isFalse);
      // A client that ignores the restriction is still held to it.
      ben.link.inject(
        RemoteAssistInput(ben.session!.id, const [
          RemoteKey(0x00070004, true),
        ]).encode(),
      );
      await settle();
      expect(ben.input.events, isEmpty);
    });

    test('waits for the call it was planned for', () async {
      use(fakePair(connect: false));
      ann.controller.plan(2, RemoteAssistMode.control);
      ann.link.ring();
      await settle();
      expect(ann.session, isNull);
      expect(ann.controller.plannedUserId, 2);
      ann.link.connect();
      ben.link.connect();
      await settle();
      expect(ben.phase, RemoteAssistPhase.incoming);
    });

    test('forgets the plan when the call is never answered', () async {
      use(fakePair(connect: false));
      ann.controller.plan(2, RemoteAssistMode.control);
      ann.link
        ..ring()
        ..hangUp();
      expect(ann.controller.plannedUserId, isNull);
      // A later call to the same person asks for nothing.
      ann.link.connect(8);
      ben.link.connect(8);
      await settle();
      expect(ben.session, isNull);
    });

    test('says so when the other app does not know the request', () async {
      use(fakePair());
      ann.link.peerIsMithka = false;
      ann.controller.plan(2, RemoteAssistMode.control);
      await settle(400);
      expect(ann.session, isNull);
      expect(ann.controller.failure, RemoteAssistFailure.peerUnsupported);
    });

    test('keeps trying until the data channel opens', () async {
      use(fakePair());
      ann.link.channelOpen = false;
      ann.controller.plan(2, RemoteAssistMode.control);
      await settle(300);
      expect(ben.session, isNull);
      ann.link.channelOpen = true;
      await settle(300);
      expect(ben.phase, RemoteAssistPhase.incoming);
    });

    test('is refused by a computer that cannot share', () async {
      use(fakePair());
      ben.link.canShareScreen = false;
      ann.controller.plan(2, RemoteAssistMode.control);
      await settle();
      expect(ben.session, isNull);
      expect(ann.controller.failure, RemoteAssistFailure.peerUnsupported);
    });

    test('gives up on both sides when nobody decides', () async {
      use(fakePair(decision: const Duration(milliseconds: 150)));
      ann.controller.plan(2, RemoteAssistMode.control);
      await settle(300);
      expect(ben.session, isNull);
      expect(ann.controller.failure, RemoteAssistFailure.noAnswer);
    });

    test('reports a missing screen permission to both sides', () async {
      use(fakePair());
      ben.link.permissions[CallPermission.screen] = CallPermissionState.denied;
      ann.controller.plan(2, RemoteAssistMode.control);
      await settle();
      await ben.controller.allow(control: true);
      await settle();
      expect(ben.controller.failure, RemoteAssistFailure.screenPermission);
      expect(ann.controller.failure, RemoteAssistFailure.peerPermission);
      expect(ben.trust.isFrozen, isFalse);
    });

    test(
      'closing the dialog of the system is not reported back here',
      () async {
        use(fakePair());
        ben.link
          ..systemPicksScreen = true
          ..permissions[CallPermission.screen] = CallPermissionState.denied;
        ann.controller.plan(2, RemoteAssistMode.control);
        await settle();
        await ben.controller.allow(control: true);
        await settle();
        expect(ben.controller.failure, isNull);
        expect(ben.controller.session, isNull);
        expect(ben.link.sharing, isFalse);
        expect(ann.controller.failure, RemoteAssistFailure.peerPermission);
      },
    );

    test('requests that cross settle on one session', () async {
      use(fakePair());
      ann.controller.plan(2, RemoteAssistMode.control);
      ben.controller.plan(1, RemoteAssistMode.control);
      await settle();
      expect(ann.session!.id, ben.session!.id);
      expect(
        {ann.phase, ben.phase},
        {RemoteAssistPhase.waiting, RemoteAssistPhase.incoming},
      );
    });
  });

  group('inviting', () {
    test('needs the invited side to agree before sharing', () async {
      use(fakePair());
      ann.controller.plan(2, RemoteAssistMode.invite);
      await settle();
      expect(ben.phase, RemoteAssistPhase.incoming);
      expect(ben.session!.role, RemoteAssistRole.controller);
      expect(ann.link.sharing, isFalse);
      await ben.controller.allow(control: true);
      await settle();
      expect(ann.link.sharing, isTrue);
      expect(ben.phase, RemoteAssistPhase.active);
      ben.controller.sendInput(const [RemotePointerMove(1, 2)]);
      await settle();
      expect(ann.input.events, hasLength(1));
    });

    test('an invitation nobody accepted cannot be approved for them', () async {
      use(fakePair());
      ann.controller.plan(2, RemoteAssistMode.invite);
      await settle();
      ben.link.inject(
        RemoteAssistApprove(ben.session!.id, control: true).encode(),
      );
      await settle();
      expect(ben.phase, RemoteAssistPhase.incoming);
    });
  });

  group('while someone is in control', () {
    setUp(() async {
      use(fakePair());
      ann.controller.plan(2, RemoteAssistMode.control);
      await settle();
      await ben.controller.allow(control: true);
      await settle();
    });

    test('the host can pause and resume their input', () async {
      final releases = ben.input.releases;
      ben.controller.setControlEnabled(false);
      await settle();
      expect(ann.session!.controlEnabled, isFalse);
      expect(ben.input.releases, releases + 1);
      ben.link.inject(
        RemoteAssistInput(ben.session!.id, const [
          RemotePointerMove(1, 1),
        ]).encode(),
      );
      expect(ben.input.events, isEmpty);
      ben.controller.setControlEnabled(true);
      await settle();
      expect(ann.session!.controlEnabled, isTrue);
    });

    test('stopping on either side stops the sharing', () async {
      ann.controller.stop();
      await settle();
      expect(ben.session, isNull);
      expect(ben.link.sharing, isFalse);
      expect(ben.input.releases, greaterThan(0));
      expect(ben.link.ended, isFalse, reason: 'the call itself goes on');
    });

    test('losing the call lets go of everything', () async {
      ben.link.hangUp();
      await settle();
      expect(ben.session, isNull);
      expect(ben.link.sharing, isFalse);
      expect(ben.input.releases, greaterThan(0));
    });

    test('nobody can be trusted, so control cannot extend itself', () async {
      expect(trustAnn, throwsA(isA<RemoteAssistTrustLocked>()));
      expect(
        () => ben.trust.setAnswersWhenAway(2, 1, true),
        throwsA(isA<RemoteAssistTrustLocked>()),
      );
      ben.controller.stop();
      await trustAnn();
      expect(ben.trust.find(2, 1), isNotNull);
    });

    test('messages for another session are ignored', () async {
      ben.link.inject(RemoteAssistStop(newRemoteAssistId()).encode());
      ben.link.inject(
        RemoteAssistInput(newRemoteAssistId(), const [
          RemotePointerMove(1, 1),
        ]).encode(),
      );
      await settle();
      expect(ben.phase, RemoteAssistPhase.active);
      expect(ben.input.events, isEmpty);
    });

    test('clicks follow a screen that changes its resolution', () async {
      const move = [RemotePointerMove(1, 1)];
      ann.controller.sendInput(move);
      await settle();
      expect(ben.input.displays.last, same(testDisplay));
      const smaller = CallDisplay(
        id: 1,
        x: 0,
        y: 0,
        width: 640,
        height: 480,
        pixelWidth: 640,
        pixelHeight: 480,
        primary: true,
      );
      ben.link.display = smaller;
      await settle();
      ann.controller.sendInput(move);
      await settle();
      expect(ben.input.displays.last, same(smaller));
      // One that is gone for a moment keeps its last known place.
      ben.link.display = null;
      await settle();
      ann.controller.sendInput(move);
      await settle();
      expect(ben.input.displays.last, same(smaller));
    });

    test('a second request is turned away', () async {
      ben.link.inject(
        RemoteAssistRequest(
          newRemoteAssistId(),
          mode: RemoteAssistMode.control,
          nonce: randomBytes(32),
        ).encode(),
      );
      await settle();
      expect(ben.phase, RemoteAssistPhase.active);
      expect(ann.phase, RemoteAssistPhase.active);
    });
  });

  for (final late in [false, true]) {
    test('stopping while the capture starts leaves nothing shared'
        '${late ? ', even when it just took over' : ''}', () async {
      use(fakePair());
      ben.link
        ..shareGate = Completer<void>()
        ..cancelComesLate = late;
      ann.controller.plan(2, RemoteAssistMode.control);
      await settle();
      unawaited(ben.controller.allow(control: true));
      await settle();
      ben.controller.stop();
      ben.link.shareGate!.complete();
      await settle();
      expect(ben.session, isNull);
      expect(ben.link.sharing, isFalse);
      expect(ann.session, isNull);
    });
  }

  group('a screen that was shared before goes on', () {
    test('when the system refuses assistance', () async {
      use(fakePair());
      ben.link
        ..sharing = true
        ..systemPicksScreen = true
        ..permissions[CallPermission.screen] = CallPermissionState.denied;
      ann.controller.plan(2, RemoteAssistMode.control);
      await settle();
      await ben.controller.allow(control: true);
      await settle();
      expect(ben.controller.session, isNull);
      expect(ben.link.sharing, isTrue);
    });

    test('when the request is withdrawn meanwhile', () async {
      use(fakePair());
      ben.link
        ..sharing = true
        ..shareGate = Completer<void>();
      ann.controller.plan(2, RemoteAssistMode.control);
      await settle();
      unawaited(ben.controller.allow(control: true));
      await settle();
      ann.controller.stop();
      await settle();
      ben.link.shareGate!.complete();
      await settle();
      expect(ben.controller.session, isNull);
      expect(ben.link.sharing, isTrue);
    });
  });

  group('a trusted contact', () {
    test('is let in by the right password alone', () async {
      use(fakePair());
      await trustAnn();
      ann.controller.plan(2, RemoteAssistMode.control);
      await settle();
      expect(ann.session!.challenge, isNotNull);
      expect(ben.phase, RemoteAssistPhase.incoming);
      await ann.controller.submitPassword(_password);
      await settle(200);
      expect(ben.phase, RemoteAssistPhase.active);
      expect(ben.session!.approvedByPassword, isTrue);
      expect(ann.phase, RemoteAssistPhase.active);
      expect(ben.trust.find(2, 1)!.failures, 0);
    });

    test('can still be allowed by hand', () async {
      use(fakePair());
      await trustAnn();
      ann.controller.plan(2, RemoteAssistMode.control);
      await settle();
      await ben.controller.allow(control: true);
      await settle();
      expect(ann.phase, RemoteAssistPhase.active);
      expect(ben.session!.approvedByPassword, isFalse);
    });

    test('is asked for a password set while allowing them once', () async {
      use(fakePair());
      ann.controller.plan(2, RemoteAssistMode.control);
      await settle();
      expect(ann.session!.challenge, isNull);
      await ben.controller.allow(control: true, password: _password);
      await settle();
      ann.controller.stop();
      await settle();
      ann.controller.plan(2, RemoteAssistMode.control);
      await settle();
      expect(ann.session!.challenge, isNotNull);
      await ann.controller.submitPassword(_password);
      await settle(200);
      expect(ann.phase, RemoteAssistPhase.active);
    });

    test('is locked out after five wrong passwords, across sessions', () async {
      use(fakePair());
      await trustAnn();
      for (var i = 1; i <= 5; i++) {
        if (ann.session == null) {
          ann.controller.plan(2, RemoteAssistMode.control);
          await settle();
        }
        await ann.controller.submitPassword('wrong password $i');
        await settle(200);
        expect(ann.session!.attemptsLeft, 5 - i);
        expect(ben.link.sharing, isFalse);
        // Starting over does not buy more guesses.
        if (i == 3) {
          ann.controller.stop();
          await settle();
        }
      }
      expect(ann.session!.challenge, isNull);
      expect(ben.phase, RemoteAssistPhase.incoming, reason: 'can still allow');

      ann.controller.stop();
      await settle();
      ann.controller.plan(2, RemoteAssistMode.control);
      await settle();
      expect(ann.session!.challenge, isNull);
      // The lock is stored, not just remembered.
      final restarted = RemoteAssistTrustStore(vault: ben.vault, iterations: 2);
      await restarted.load();
      expect(restarted.find(2, 1)!.isLocked, isTrue);
      // A new password starts afresh.
      ben.controller.decline();
      await trustAnn(password: 'another password');
      expect(ben.trust.find(2, 1)!.isLocked, isFalse);
    });

    test('cannot reuse a proof from an earlier session', () async {
      use(fakePair());
      await trustAnn();
      final proofs = <RemoteAssistAuth>[];
      ben.link.messages.listen((data) {
        final message = RemoteAssistMessage.parse(data);
        if (message is RemoteAssistAuth) proofs.add(message);
      });
      ann.controller.plan(2, RemoteAssistMode.control);
      await settle();
      await ann.controller.submitPassword(_password);
      await settle(200);
      expect(ben.phase, RemoteAssistPhase.active);
      ann.controller.stop();
      await settle();

      ann.controller.plan(2, RemoteAssistMode.control);
      await settle();
      ben.link.inject(
        RemoteAssistAuth(ben.session!.id, proofs.single.proof).encode(),
      );
      await settle();
      expect(ben.phase, RemoteAssistPhase.incoming);
      expect(ben.link.sharing, isFalse);
    });

    test('must be on the same call the proof was made for', () async {
      use(fakePair());
      await trustAnn();
      ann.link.binding = randomBytes(32);
      ann.controller.plan(2, RemoteAssistMode.control);
      await settle();
      await ann.controller.submitPassword(_password);
      await settle(200);
      expect(ben.phase, RemoteAssistPhase.incoming);
    });

    test('is not let in when an attempt cannot be recorded', () async {
      use(fakePair());
      await trustAnn();
      ann.controller.plan(2, RemoteAssistMode.control);
      await settle();
      ben.vault.broken = true;
      await ann.controller.submitPassword(_password);
      await settle(200);
      expect(ben.phase, RemoteAssistPhase.incoming);
      expect(ben.link.sharing, isFalse);
    });

    test('is trusted by one account only', () async {
      use(fakePair());
      await ben.trust.setPassword(
        accountUserId: 99,
        peerUserId: 1,
        peerName: 'Ann',
        password: _password,
      );
      ann.controller.plan(2, RemoteAssistMode.control);
      await settle();
      expect(ann.session!.challenge, isNull);
    });
  });

  group('an absent user', () {
    test('is only answered for when they set that up', () async {
      use(fakePair(connect: false));
      await trustAnn();
      ben.link.ring();
      await settle(250);
      expect(ben.link.isUnattended, isFalse);
    });

    test('lets a trusted contact in and hangs up after them', () async {
      use(fakePair(connect: false));
      await trustAnn(away: true);
      ben.link.ring();
      await settle(200);
      expect(ben.link.isUnattended, isTrue);
      ann.link.connect();
      ben.link.connect();
      ann.controller.plan(2, RemoteAssistMode.control);
      await settle();
      await ann.controller.submitPassword(_password);
      await settle(400);
      expect(ben.phase, RemoteAssistPhase.active);
      ann.controller.stop();
      await settle();
      expect(ben.link.ended, isTrue);
    });

    test('never keeps an ordinary call open', () async {
      use(fakePair(connect: false));
      await trustAnn(away: true);
      ben.link.ring();
      await settle(200);
      ben.link.connect();
      await settle(400);
      expect(ben.link.ended, isTrue);
    });

    test('answering in time leaves the call alone', () async {
      use(fakePair(connect: false));
      await trustAnn(away: true);
      ben.link.ring();
      await settle(30);
      ben.link.connect();
      await settle(500);
      expect(ben.link.ended, isFalse);
      expect(ben.link.isUnattended, isFalse);
    });
  });

  group('parsing', () {
    final id = newRemoteAssistId();
    Map<String, Object?> message(Map<String, Object?> body) => {
      '@type': 'MithkaRemote',
      'v': 1,
      'id': id,
      ...body,
    };

    test('round-trips every message', () {
      final nonce = randomBytes(32);
      for (final original in <RemoteAssistMessage>[
        RemoteAssistRequest(id, mode: RemoteAssistMode.invite, nonce: nonce),
        RemoteAssistAck(id),
        RemoteAssistChallenge(
          id,
          salt: randomBytes(16),
          nonce: nonce,
          iterations: 3,
        ),
        RemoteAssistAuth(id, nonce),
        RemoteAssistDenied(id, attemptsLeft: 2),
        RemoteAssistAccept(id),
        RemoteAssistApprove(id, control: true),
        RemoteAssistDeclined(id, RemoteAssistDecline.busy),
        RemoteAssistControlState(id, false),
        RemoteAssistInput(id, const [
          RemotePointerMove(0, 65535),
          RemotePointerButton(4, false, 1, 2),
          RemoteScroll(-1.5, 20),
          RemoteKey(0x00070004, true),
          RemoteReleaseAll(),
        ]),
        RemoteAssistStop(id),
      ]) {
        final parsed = RemoteAssistMessage.parse(original.encode())!;
        expect(parsed.runtimeType, original.runtimeType);
        expect(parsed.encode(), original.encode());
      }
    });

    test('drops anything malformed or out of range', () {
      final bad = <Object?>[
        null,
        <Object?>[],
        {'@type': 'MediaState'},
        message({'op': 'stop', 'v': 2}),
        message({'op': 'stop', 'id': 'short'}),
        message({'op': 'nonsense'}),
        message({'op': 'request', 'mode': 'control', 'nonce': 'AAAA'}),
        message({'op': 'denied', 'left': -1}),
        message({
          'op': 'challenge',
          'salt': base64.encode(randomBytes(16)),
          'nonce': base64.encode(randomBytes(32)),
          'iterations': 1000000000,
        }),
        message({'op': 'approve', 'control': 1}),
        for (final event in <Object?>[
          ['m', 1.5, 2],
          ['m', -1, 2],
          ['m', 65536, 2],
          ['b', 5, 1, 0, 0],
          ['b', 0, 2, 0, 0],
          ['w', 1e9, 0],
          ['k', 0, 1],
          ['k', 'a', 1],
          ['x'],
          7,
        ])
          message({
            'op': 'input',
            'e': [
              ['m', 1, 1],
              event,
            ],
          }),
        message({'op': 'input', 'e': <Object?>[]}),
        message({
          'op': 'input',
          'e': List.filled(257, ['m', 1, 1]),
        }),
      ];
      for (final json in bad) {
        expect(
          RemoteAssistMessage.parse(utf8.encode(jsonEncode(json))),
          isNull,
          reason: '$json',
        );
      }
      expect(RemoteAssistMessage.parse(randomBytes(64)), isNull);
      expect(
        RemoteAssistMessage.parse(utf8.encode('"${'a' * 20000}"')),
        isNull,
      );
    });
  });

  test('the password hash matches the PBKDF2-HMAC-SHA256 test vector', () {
    // RFC 7914 section 11.
    final key = RemoteAssistSecret.derive('passwd', utf8.encode('salt'), 1);
    expect(
      key.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join(),
      '55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc',
    );
  });

  test('stored contacts never contain the password', () async {
    use(fakePair());
    await trustAnn();
    expect(ben.vault.value, isNot(contains(_password)));
    expect(
      ben.vault.value,
      isNot(contains(base64.encode(utf8.encode(_password)))),
    );
  });

  test('an unreadable vault is never overwritten', () async {
    final vault = FakeVault()..broken = true;
    final store = RemoteAssistTrustStore(vault: vault, iterations: 2);
    await expectLater(
      store.setPassword(
        accountUserId: 2,
        peerUserId: 1,
        peerName: 'Ann',
        password: _password,
      ),
      throwsStateError,
    );
    expect(vault.writes, 0);
  });
}
