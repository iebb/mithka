@TestOn('mac-os || windows || linux')
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/call/desktop_call_media.dart';
import 'package:mithka/call/desktop_call_media_engine.dart';
import 'package:mithka_call/mithka_call.dart';

/// Two real engines in one process, wired to each other. Nothing opens the
/// microphone, camera or screen: the call is receive-only on one side and
/// carries a synthetic picture on the other.
void main() {
  final Object skip = MithkaCallEngine.isAvailable
      ? false
      : 'This build has no call engine; run scripts/build-ntgcalls.sh';

  Future<void> until(bool Function() done, String what) async {
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    while (!done()) {
      if (DateTime.now().isAfter(deadline)) fail('Timed out: $what');
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  test('advertises the newest protocol version first', () {
    final protocol = MithkaCallEngine.protocol!;
    expect(protocol.versions, isNotEmpty);
    final majors = [
      for (final version in protocol.versions) int.parse(version.split('.')[0]),
    ];
    expect(majors, [...majors]..sort((a, b) => b.compareTo(a)));
    expect(protocol.maxLayer, greaterThanOrEqualTo(protocol.minLayer));
  }, skip: skip);

  test(
    'two peers exchange a shared screen and app messages',
    () async {
      final caller = MithkaCallEngine.create();
      final callee = MithkaCallEngine.create();
      addTearDown(() => Future.wait([caller.dispose(), callee.dispose()]));
      final states = <MithkaCallEngine, CallConnectionState>{};
      final messages = <Map<String, dynamic>>[];
      final sharing = <bool>[];
      var pictures = 0;

      void wire(MithkaCallEngine from, MithkaCallEngine to) {
        from.setMicrophoneOpen(false);
        from.events.listen((event) {
          switch (event) {
            case CallSignalingEvent(:final data):
              to.receiveSignaling(data);
            case CallStateEvent(:final state):
              states[from] = state;
            case CallDataMessageEvent(:final data):
              messages.add(
                jsonDecode(utf8.decode(data)) as Map<String, dynamic>,
              );
            case CallRemoteSourceEvent(
              stream: CallStream.screen,
              :final active,
            ):
              sharing.add(active);
            case CallFrameEvent(:final slot):
              pictures++;
              final frame = from.takeFrame(slot)!;
              expect((frame.width, frame.height), (640, 400));
              // Flat grey in, flat grey out, fully opaque.
              const middle = (200 * 640 + 320) * 4;
              expect(frame.rgba[middle], closeTo(130, 6));
              expect(frame.rgba[middle + 1], closeTo(130, 6));
              expect(frame.rgba[middle + 3], 255);
              frame.dispose();
            default:
          }
        });
      }

      wire(caller, callee);
      wire(callee, caller);
      caller.watch(MithkaCallEngine.remoteSlot, true);
      expect(caller.sendDataMessage(utf8.encode('{"@type":"Early"}')), isFalse);

      final key = Uint8List.fromList(
        List.generate(256, (i) => (i * 7 + 3) & 255),
      );
      Future<void> start(MithkaCallEngine engine, bool outgoing) =>
          engine.startP2p(
            key: key,
            outgoing: outgoing,
            servers: const [],
            version: MithkaCallEngine.protocol!.versions.first,
            p2pAllowed: true,
          );
      await Future.wait([start(caller, true), start(callee, false)]);
      await until(
        () =>
            states[caller] == CallConnectionState.connected &&
            states[callee] == CallConnectionState.connected,
        'both sides connect',
      );

      final grey = Uint8List(640 * 400 * 3 ~/ 2)
        ..fillRange(0, 640 * 400, 128)
        ..fillRange(640 * 400, 640 * 400 * 3 ~/ 2, 128);
      final feed = Timer.periodic(
        const Duration(milliseconds: 33),
        (_) => callee.pushTestScreen(grey, 640, 400),
      );
      addTearDown(feed.cancel);
      await until(() => pictures >= 5, 'the shared screen arrives');
      await until(() => sharing.contains(true), 'the peer announces sharing');

      if (MithkaCallEngine.supportsDataMessages) {
        await until(
          () => caller.sendDataMessage(
            utf8.encode('{"@type":"MithkaRemote","n":1}'),
          ),
          'the data channel opens',
        );
        await until(() => messages.isNotEmpty, 'the message arrives');
        expect(messages.single, {'@type': 'MithkaRemote', 'n': 1});
        // The engine's own message types stay off limits to the app.
        expect(
          caller.sendDataMessage(utf8.encode('{"@type":"MediaState"}')),
          isFalse,
        );
      }
    },
    skip: skip,
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test('a share that fails to start is not shown as running', () async {
    final media = DesktopCallMediaEngine.shared;
    // As after an earlier share, which the engine ends before trying the next.
    (media.state as ValueNotifier<DesktopCallMediaState>).value =
        const DesktopCallMediaState().copyWith(sharedDisplay: () => 1);
    expect(media.state.value.isSharingScreen, isTrue);
    // Without a call, the engine refuses before it looks at any screen.
    await expectLater(
      media.startScreenShare(1),
      throwsA(isA<CallEngineException>()),
    );
    expect(media.state.value.isSharingScreen, isFalse);
  }, skip: skip);

  test('a stopped engine can carry the next call', () async {
    final engine = MithkaCallEngine.create()..setMicrophoneOpen(false);
    addTearDown(engine.dispose);
    for (var i = 0; i < 2; i++) {
      await engine.startP2p(
        key: Uint8List(256)..fillRange(0, 256, i + 1),
        outgoing: true,
        servers: const [],
        version: MithkaCallEngine.protocol!.versions.first,
        p2pAllowed: true,
      );
      engine.stop();
      engine.setMicrophoneOpen(false);
    }
  }, skip: skip);
}
