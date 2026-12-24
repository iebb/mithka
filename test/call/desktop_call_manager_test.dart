import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/app/desktop/desktop_call_bridge.dart';
import 'package:mithka/app/desktop/desktop_remote_assist_bar.dart';
import 'package:mithka/call/call_manager.dart';
import 'package:mithka/call/call_media_engine.dart';
import 'package:mithka/call/desktop_call_media.dart';
import 'package:mithka/call/desktop_call_ringer.dart';
import 'package:mithka/call/group_call_media_engine.dart';
import 'package:mithka/call/remote_assist/remote_assist_contacts.dart';
import 'package:mithka/call/remote_assist/remote_assist_link.dart';
import 'package:mithka/call/remote_assist/remote_assist_trust.dart';
import 'package:mithka_call/mithka_call.dart';

import 'remote_assist_fakes.dart';

class FakeDesktopEngine extends NoopCallMediaEngine
    implements DesktopCallMedia {
  final log = <String>[];
  @override
  final ValueNotifier<DesktopCallMediaState> state = ValueNotifier(
    const DesktopCallMediaState(),
  );
  @override
  bool isAvailable = true;
  @override
  bool supportsDataMessages = true;
  @override
  int cameraCount = 1;
  bool cameraAllowed = true;

  @override
  Stream<Uint8List> get dataMessages => const Stream.empty();
  @override
  bool sendDataMessage(Uint8List data) => true;
  @override
  List<CallDisplay> get displays => const [testDisplay];
  @override
  bool systemPicksScreen = false;
  @override
  Future<void> startScreenShare(
    int display, {
    bool forAssistance = false,
  }) async {
    log.add(forAssistance ? 'share $display to assist' : 'share $display');
    state.value = state.value.copyWith(sharedDisplay: () => display);
  }

  @override
  Future<void> cancelScreenShareStart() async => log.add('cancel share');

  @override
  Future<void> stopScreenShare() async {
    log.add('unshare');
    state.value = state.value.copyWith(sharedDisplay: () => null);
  }

  @override
  void setMicrophoneOpen(bool open) => log.add('microphone $open');
  @override
  void setMuted(bool muted) => log.add('muted $muted');
  @override
  void setVideoEnabled(bool enabled, {bool front = true}) =>
      log.add('video $enabled');
  @override
  void stop() => log.add('stop');
  @override
  CallPermissionState permission(CallPermission kind) =>
      CallPermissionState.granted;
  @override
  Future<bool> requestPermission(CallPermission kind) async {
    log.add('ask ${kind.name}');
    return kind != CallPermission.camera || cameraAllowed;
  }

  @override
  void openPermissionSettings(CallPermission kind) =>
      log.add('settings ${kind.name}');
  @override
  DesktopCallVideo video(String role) => DesktopCallVideo();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeDesktopEngine engine;
  late CallManager calls;

  setUp(() {
    engine = FakeDesktopEngine();
    calls = CallManager(engine: engine);
  });
  tearDown(() => calls.dispose());

  void activeCall({CallPhase phase = CallPhase.active}) {
    calls.call = ActiveCall(
      callId: 5,
      peerUserId: 9,
      isOutgoing: phase != CallPhase.ringingIncoming,
      isVideo: false,
      phase: phase,
    );
  }

  test('offers calls only when the engine is really there', () {
    expect(calls.supportsMediaCalls, isTrue);
    engine.isAvailable = false;
    expect(calls.supportsMediaCalls, isFalse);
    expect(calls.startCall(9, false), CallStartResult.unsupported);
  });

  test('shows a shared screen while our own camera is off', () {
    activeCall();
    expect(calls.showsVideo, isFalse);
    engine.state.value = engine.state.value.copyWith(remoteScreen: true);
    expect(calls.showsVideo, isTrue);
    expect(calls.isVideoEnabled, isFalse);
  });

  test('a failed connection ends the call', () async {
    activeCall();
    engine.state.value = const DesktopCallMediaState(
      connection: CallConnectionState.failed,
    );
    await pumpEventQueue();
    expect(calls.call, isNull);
    expect(engine.log, contains('stop'));
  });

  test('sharing replaces the camera', () async {
    activeCall();
    calls.isVideoEnabled = true;
    await calls.startScreenShare(1);
    expect(calls.isSharingScreen, isTrue);
    expect(calls.isVideoEnabled, isFalse);
    await calls.stopScreenShare();
    expect(calls.isSharingScreen, isFalse);
  });

  test('only remote assistance shares with a lasting permission', () async {
    activeCall();
    await calls.startScreenShare(1);
    expect(engine.log.last, 'share 1');
    final link = CallRemoteAssistLink(calls);
    addTearDown(link.dispose);
    await link.startSharing();
    expect(engine.log.last, 'share 1 to assist');
  });

  test('turning video on asks for the camera first', () async {
    activeCall();
    engine.cameraAllowed = false;
    calls.enableVideo(true);
    await pumpEventQueue();
    expect(calls.isVideoEnabled, isFalse);
    expect(engine.log, ['ask camera', 'settings camera']);
    engine
      ..cameraAllowed = true
      ..log.clear();
    calls.enableVideo(true);
    await pumpEventQueue();
    expect(engine.log, ['ask camera', 'video true']);
    expect(calls.canSwitchCamera, isFalse, reason: 'there is only one');
  });

  test('answering for an absent user never opens the microphone', () async {
    activeCall(phase: CallPhase.ringingIncoming);
    calls.isVideoEnabled = true;
    expect(calls.acceptUnattended(), isTrue);
    expect(calls.isUnattended, isTrue);
    expect(calls.isMuted, isTrue);
    expect(calls.isVideoEnabled, isFalse);
    // Nothing answers here, so the call then ends by itself.
    await pumpEventQueue();
    expect(engine.log, contains('microphone false'));
    expect(engine.log, isNot(contains('ask microphone')));
    // Taking part is what opens it.
    activeCall();
    calls
      ..isUnattended = true
      ..isMuted = true
      ..toggleMute();
    expect(calls.isUnattended, isFalse);
    expect(engine.log, contains('microphone true'));
  });

  test('only a ringing call can be answered for someone', () {
    activeCall();
    expect(calls.acceptUnattended(), isFalse);
    expect(calls.isUnattended, isFalse);
  });

  group('a secondary window', () {
    tearDown(() {
      DesktopCallBridge.bindChild(null);
      DesktopCallBridge.debugSend = null;
      DesktopCallBridge.onCall = null;
      DesktopCallBridge.onContacts = null;
    });

    test('hands every call to the primary one', () async {
      final requests = <Map<String, Object?>>[];
      final child = CallManager.forwarding((request) async {
        requests.add(request);
      });
      addTearDown(child.dispose);
      child.start();
      if (child.supportsMediaCalls) {
        expect(child.startCall(9, true), CallStartResult.started);
        expect(requests.single, {'kind': 'video', 'userId': 9});
        requests.clear();
      }
      await child.startGroupCall(chatId: 3, title: 'T', isVideo: false);
      expect(requests.single['kind'], 'group');
      expect(child.call, isNull);
      expect(child.groups.session, isNull);
      expect(child.desktop, isNull, reason: 'it must never own an engine');
    });

    test('identifies itself and survives a missing primary', () async {
      expect(await DesktopCallBridge.requestCall({'kind': 'voice'}), isNull);
      DesktopCallBridge.bindChild({'accountSlot': 2});
      DesktopCallBridge.debugSend = (method, data) async {
        expect(method, desktopCallMethod);
        expect(data['accountSlot'], 2);
        return {'ok': true};
      };
      expect(await DesktopCallBridge.requestCall({'kind': 'voice'}), {
        'ok': true,
      });
      DesktopCallBridge.debugSend = (_, _) => throw StateError('closed');
      expect(await DesktopCallBridge.requestCall({'kind': 'voice'}), isNull);
    });

    test('is refused without a registered account', () async {
      var asked = false;
      DesktopCallBridge.onCall = (_, _) async {
        asked = true;
        return {'ok': true};
      };
      expect(
        await DesktopCallBridge.answer(desktopCallMethod, null, {
          'request': {'kind': 'voice', 'userId': 1},
        }),
        {'ok': false},
      );
      expect(asked, isFalse);
    });
  });

  group('trusted contacts in the settings window', () {
    late RemoteAssistTrustStore trust;
    late LocalRemoteAssistContacts primary;

    setUp(() async {
      trust = RemoteAssistTrustStore(vault: FakeVault(), iterations: 2);
      await trust.setPassword(
        accountUserId: 2,
        peerUserId: 1,
        peerName: 'Ann',
        password: 'long enough',
      );
      primary = LocalRemoteAssistContacts(trust, 2);
      DesktopCallBridge.bindChild({'accountSlot': 0});
      DesktopCallBridge.debugSend = (method, data) async {
        expect(method, desktopRemoteAssistContactsMethod);
        // As the platform channel would: untyped maps.
        final request = Map<Object?, Object?>.of(data['request']! as Map);
        return Map<Object?, Object?>.of(await primary.answer(request));
      };
    });
    tearDown(() {
      DesktopCallBridge.bindChild(null);
      DesktopCallBridge.debugSend = null;
      trust.dispose();
    });

    const settings = BridgedRemoteAssistContacts();

    test('are listed and changed through the primary window', () async {
      final contact = (await settings.list())!.single;
      expect((contact.userId, contact.name), (1, 'Ann'));
      expect(contact.answersWhenAway, isFalse);
      expect(await settings.setAnswersWhenAway(1, true), isTrue);
      expect((await settings.list())!.single.answersWhenAway, isTrue);
      expect(await settings.setPassword(1, 'another one'), isTrue);
      expect(await settings.remove(1), isTrue);
      expect(await settings.list(), isEmpty);
    });

    test('cannot be changed by whoever is in control', () async {
      trust.isFrozen = true;
      expect(await settings.setAnswersWhenAway(1, true), isFalse);
      expect(await settings.setPassword(1, 'let me back in'), isFalse);
      expect(trust.find(2, 1)!.answersWhenAway, isFalse);
      // Taking access away is always possible.
      expect(await settings.remove(1), isTrue);
    });

    test('cannot be added from there', () async {
      expect(await settings.setPassword(77, 'long enough'), isFalse);
      expect(trust.find(2, 77), isNull);
    });
  });

  test('the indicator window reads its own launch arguments only', () {
    const state = RemoteAssistBarState(
      name: 'Ann "A" 安',
      controlling: true,
      canControl: true,
      localeTag: 'zh-Hans',
      dark: true,
    );
    final parsed = RemoteAssistBarState.tryParseLaunchArguments([
      '--flag',
      jsonEncode(state.toJson()),
    ])!;
    expect(parsed.toJson(), state.toJson());
    for (final arguments in [
      <String>[],
      ['mithka.remote-assist-bar'],
      ['{"type":"mithka.remote-assist-bar"}'],
      ['{"type":"mithka.image-preview"}'],
    ]) {
      expect(RemoteAssistBarState.tryParseLaunchArguments(arguments), isNull);
    }
  });

  test('reads the audio source from a join payload as TDLib wants it', () {
    expect(groupCallAudioSource('{"ssrc":123}'), 123);
    expect(groupCallAudioSource('{"ssrc":4294967295}'), -1);
    expect(groupCallAudioSource('{"ssrc":-7}'), -7);
    for (final bad in ['', '{}', '{"ssrc":0}', '{"ssrc":"1"}', '[1]']) {
      expect(groupCallAudioSource(bad), isNull, reason: bad);
    }
  });

  test('the ringtone is a valid WAV file that never clips flat', () {
    final wav = ringtoneWav();
    final header = ByteData.sublistView(wav, 0, 44);
    expect(ascii.decode(wav.sublist(0, 4)), 'RIFF');
    expect(ascii.decode(wav.sublist(8, 12)), 'WAVE');
    expect(header.getUint32(4, Endian.little), wav.length - 8);
    expect(header.getUint32(40, Endian.little), wav.length - 44);
    final samples = Int16List.sublistView(wav, 44);
    expect(
      samples.reduce((a, b) => a.abs() > b.abs() ? a : b).abs(),
      inInclusiveRange(4000, 20000),
    );
    expect(samples.last, 0);
  });
}
