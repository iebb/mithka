import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/services.dart' show MethodCall;
import 'package:flutter_sound/flutter_sound.dart' show PlayerState;
// The fake native stack extends the platform interface's method-channel
// implementation; it is a transitive dependency of flutter_sound.
// ignore: depend_on_referenced_packages
import 'package:flutter_sound_platform_interface/flutter_sound_player_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_sound_platform_interface/method_channel_flutter_sound_player.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/media/voice_audio.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_image_loader.dart';
import 'package:mithka/tdlib/td_models.dart';

// Direct platform-transport coverage for the two lifecycle defects from
// review: a start that survives its own cancellation (stop/dispose during
// the audio-session await still reaches the native player), and a retired
// session's late finish callback finishing the replacement track.
//
// The transport fake is the same trick as voice_player_native_recovery_test:
// outbound verbs are answered inline, reverse callbacks are fired on the
// session callback object, and the app's FlutterSoundPlayer (operation
// lock, completers, state machine) runs for real. The audio-session await
// — the point where a stop or dispose races the start — is held open by
// audioSessionActivationOverride without touching any other behavior.

enum _Behavior { ok, silent, error, hang }

class _FakeNative {
  final behaviors = <String, List<_Behavior>>{};
  final calls = <String>[];

  /// Pending `hang` replies, so a test can release one later — e.g. to
  /// deliver a close acknowledgment after asserting the retired session's
  /// slot was not recycled meanwhile.
  final hangs = <String, Completer<Object?>>{};

  void releaseHang(String method, [Object? value]) {
    hangs.remove(method)?.complete(value ?? 0);
  }

  _Behavior nextBehavior(String method) {
    final nth = calls.where((c) => c == method).length + 1;
    final list = behaviors[method];
    if (list == null || list.isEmpty) return _Behavior.ok;
    return list[(nth - 1).clamp(0, list.length - 1)];
  }

  void plan(String method, List<_Behavior> list) => behaviors[method] = list;
}

class _NativeFailure implements Exception {
  _NativeFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

class _FakePlatform extends MethodChannelFlutterSoundPlayer {
  _FakePlatform(this.native);

  final _FakeNative native;

  /// The per-instance session callbacks, in the order the platform served
  /// them. `callbacks.first` is therefore the oldest (possibly retired)
  /// native session.
  final callbacks = <FlutterSoundPlayerCallback>{};
  final _states = <FlutterSoundPlayerCallback, int>{};

  @override
  void setCallback() {}

  @override
  Future<void>? resetPlugin(FlutterSoundPlayerCallback callback) async {}

  Future<Object?> _serve(
    FlutterSoundPlayerCallback callback,
    String method,
  ) async {
    final behavior = native.nextBehavior(method);
    callbacks.add(callback);
    native.calls.add(method);
    switch (behavior) {
      case _Behavior.error:
        throw _NativeFailure('native $method failed');
      case _Behavior.hang:
        // The native call never answers and never fires its reverse
        // callback: the Dart-side completer stays pending until the test
        // releases it.
        final completer = Completer<Object?>();
        native.hangs[method] = completer;
        return completer.future;
      case _Behavior.silent:
        if (method == 'stopPlayer') {
          callback.stopPlayerCompleted(PlayerState.isStopped.index, true);
        }
        return switch (method) {
          'startPlayer' => PlayerState.isPlaying.index,
          _ => PlayerState.isStopped.index,
        };
      case _Behavior.ok:
        switch (method) {
          case 'openPlayer':
            callback.openPlayerCompleted(PlayerState.isStopped.index, true);
            _states[callback] = PlayerState.isStopped.index;
            return PlayerState.isStopped.index;
          case 'startPlayer':
            _states[callback] = PlayerState.isPlaying.index;
            callback.startPlayerCompleted(
              PlayerState.isPlaying.index,
              true,
              60000,
            );
            return PlayerState.isPlaying.index;
          case 'stopPlayer':
            callback.stopPlayerCompleted(PlayerState.isStopped.index, true);
            _states[callback] = PlayerState.isStopped.index;
            return PlayerState.isStopped.index;
          case 'pausePlayer':
            callback.pausePlayerCompleted(PlayerState.isPaused.index, true);
            _states[callback] = PlayerState.isPaused.index;
            return PlayerState.isPaused.index;
          case 'resumePlayer':
            callback.resumePlayerCompleted(PlayerState.isPlaying.index, true);
            _states[callback] = PlayerState.isPlaying.index;
            return PlayerState.isPlaying.index;
          default:
            // Configuration verbs such as setSpeed preserve the native state.
            return _states[callback] ?? PlayerState.isStopped.index;
        }
    }
  }

  @override
  Future<int> invokeMethod(
    FlutterSoundPlayerCallback callback,
    String methodName,
    Map<String, dynamic> call,
  ) async => (await _serve(callback, methodName)) as int;

  @override
  Future<Map> invokeMethodMap(
    FlutterSoundPlayerCallback callback,
    String methodName,
    Map<String, dynamic> call,
  ) async => <String, dynamic>{};
}

const testFileIds = [910001, 910002, 910003];

Future<void> until(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 3),
}) async {
  final sw = Stopwatch()..start();
  while (!condition()) {
    if (sw.elapsed > timeout) {
      throw TimeoutException('condition not met within $timeout');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const accountSlot = 42;
  late _FakeNative native;

  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: accountSlot,
        query: (request) async => switch (request['@type']) {
          'downloadFile' || 'getFile' => fileJson(request['file_id'] as int),
          _ => <String, dynamic>{'@type': 'ok'},
        },
        send: (_) async {},
        updates: const Stream<Never>.empty(),
      ),
    );
  });

  setUp(() {
    native = _FakeNative();
    FlutterSoundPlayerPlatform.instance = _FakePlatform(native);
    VoicePlayer.nativeCallTimeout = const Duration(milliseconds: 40);
    VoicePlayer.maxStartAttempts = 3;
    for (final id in testFileIds) {
      TdFileCenter.shared.rememberForTest(
        accountSlot,
        id,
        '/tmp/mithka-ownership-$id',
      );
    }
  });

  tearDown(() {
    FlutterSoundPlayerPlatform.instance = MethodChannelFlutterSoundPlayer();
    VoicePlayer.nativeCallTimeout = const Duration(seconds: 15);
    VoicePlayer.maxStartAttempts = 3;
  });

  TdFileRef file(int id) => TdFileRef(id: id);

  int count(String method) => native.calls.where((c) => c == method).length;

  test(
    'a device rejecting playback speed still plays the voice note',
    () async {
      final voice = VoicePlayer();
      addTearDown(voice.dispose);
      voice.audioSessionActivationOverride = () async => null;
      voice.fileExistsOverride = (_) async => true;
      final failures = <int>[];
      voice.onFailed = (fileId, error) => failures.add(fileId);
      native.plan('setSpeed', [_Behavior.error, _Behavior.error]);

      await voice.toggleVoice(file(910001));
      expect(count('startPlayer'), 1);
      expect(count('setSpeed'), 0);
      expect(voice.isPlaying, isTrue);
      expect(failures, isEmpty);
      expect(count('closePlayer'), 0);

      await voice.cycleSpeed();
      expect(voice.isPlaying, isTrue);
      expect(voice.speed, 1);
      await voice.toggleVoice(file(910001));
      expect(voice.isPaused, isTrue);

      await voice.stop();
      await voice.cycleSpeed();
      expect(voice.speed, 1.5);
      await voice.toggleVoice(file(910002));
      expect(count('setSpeed'), 2);
      expect(voice.speed, 1);
      expect(voice.isPlaying, isTrue);
      expect(failures, isEmpty);
    },
  );

  test('returning to 1x while stopped resets a retained native rate', () async {
    final voice = VoicePlayer();
    addTearDown(voice.dispose);
    voice.audioSessionActivationOverride = () async => null;
    voice.fileExistsOverride = (_) async => true;
    await voice.toggleVoice(file(910001));
    await voice.cycleSpeed();
    await voice.stop();
    await voice.cycleSpeed();
    await voice.cycleSpeed();
    expect(voice.speed, 1);
    expect(count('setSpeed'), 1);
    await voice.toggleVoice(file(910002));
    expect(count('setSpeed'), 2);
    expect(voice.isPlaying, isTrue);
  });

  group('ownership after output preparation', () {
    test(
      'a pause during session activation cancels the native start',
      () async {
        VoicePlayer.nativeCallTimeout = const Duration(seconds: 2);
        final voice = VoicePlayer();
        addTearDown(voice.dispose);
        final holdActivation = Completer<AudioSession?>();
        voice.audioSessionActivationOverride = () => holdActivation.future;

        final load = voice.toggleAudio(file(910001));
        await until(() => voice.isPlaying && count('openPlayer') == 1);
        await voice.pause();
        holdActivation.complete(null);
        await load;

        expect(count('startPlayer'), 0);
        expect(voice.isPlaying, isFalse);
        expect(voice.isLoading, isFalse);
      },
    );
  });

  test(
    'a retired session late finish callback must not finish the replacement track',
    () async {
      final voice = VoicePlayer();
      addTearDown(voice.dispose);

      // Track A: the native start never reports completion, the timeout
      // retires its session and the load fails.
      native.plan('startPlayer', [_Behavior.silent, _Behavior.ok]);

      final failures = <int>[];
      voice.onFailed = (fileId, error) => failures.add(fileId);
      unawaited(voice.toggleAudio(file(910001)));
      await until(
        () => failures.isNotEmpty,
        timeout: const Duration(seconds: 8),
      );

      // Track B plays on a fresh native session.
      await voice.toggleAudio(file(910002));
      expect(voice.isPlaying, isTrue, reason: 'track B must be playing');
      final finished = <int>[];
      voice.onFinished = finished.add;

      // The retired session's platform delivers its late finish callback.
      (FlutterSoundPlayerPlatform.instance as _FakePlatform).callbacks.first
          .audioPlayerFinished(PlayerState.isPlaying.index);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(
        voice.isPlaying,
        isTrue,
        reason: 'a retired session must not stop the replacement track',
      );
      expect(finished, isEmpty, reason: 'no onFinished for track B');
      expect(voice.isActive(file(910002)), isTrue);
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test(
    'dispose queues a close that releases a still-opening native player',
    () async {
      // openPlayer is answered but its completion callback never arrives,
      // so the Dart open future never completes and the instance stays
      // "opening" forever. dispose must still queue a closePlayer: it
      // waits for the open (like every verb does) and releases the
      // native session when the late open completion unblocks the lock.
      native.plan('openPlayer', [_Behavior.silent]);

      final voice = VoicePlayer();
      unawaited(voice.toggleAudio(file(910003)));
      final platform = FlutterSoundPlayerPlatform.instance as _FakePlatform;
      await until(() => count('openPlayer') == 1);

      voice.dispose();
      // The wedged open pinned the instance's Dart-side open future but
      // not the platform: retirement releases the native session right
      // away through the platform interface.
      expect(count('closePlayer'), 1, reason: 'the session is released');

      platform.callbacks.first.openPlayerCompleted(
        PlayerState.isStopped.index,
        true,
      );
      await until(
        () =>
            native.calls
                .where((c) => c.startsWith('openPlayer') || c == 'closePlayer')
                .length >=
            2,
        timeout: const Duration(seconds: 8),
      );
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test(
    'a pending native close acknowledgment must not recycle the callback slot',
    () async {
      // The slot-reuse boundary from review: the retired session's native
      // close is issued but its acknowledgment is held pending, and a
      // fresh session (track B) reuses the freed dart-side slot. A late
      // audioPlayerFinishedPlaying for the OLD session, routed by the
      // REAL SDK dispatcher, must land on the retired instance — never on
      // B. The routing table (session registration) is the SDK's own, so
      // this test goes through channelMethodCallHandler like production.
      native.plan('startPlayer', [_Behavior.hang, _Behavior.ok]);
      native.plan('closePlayer', [_Behavior.hang]);

      final voice = VoicePlayer();
      addTearDown(voice.dispose);
      // Resolve the session await immediately: this test exercises close
      // acknowledgment ordering, not the session race.
      voice.audioSessionActivationOverride = () async => null;

      final failures = <int>[];
      voice.onFailed = (fileId, error) => failures.add(fileId);
      unawaited(voice.toggleAudio(file(910001)));
      await until(
        () => failures.isNotEmpty,
        timeout: const Duration(seconds: 8),
      );

      // Track B plays on a fresh native session; A's slot stays occupied
      // (its close was never acknowledged).
      await voice.toggleAudio(file(910002));
      expect(voice.isPlaying, isTrue, reason: 'track B must be playing');

      final platform = FlutterSoundPlayerPlatform.instance as _FakePlatform;
      final retiredSession = platform.callbacks.first;
      final freshSession = platform.callbacks.last;
      expect(retiredSession, isNot(same(freshSession)));

      final finished = <int>[];
      voice.onFinished = finished.add;

      // A late finish event for the retired session, dispatched through
      // the real SDK handler with A's original slot number. With the old
      // code (closeSession before the acknowledgment) the slot was
      // already recycled and this event stopped B.
      final slotNo = platform.findSession(retiredSession);
      final delivered = platform.channelMethodCallHandler(
        MethodCall('audioPlayerFinishedPlaying', {
          'slotNo': slotNo,
          'arg': PlayerState.isPlaying.index,
          'state': PlayerState.isPlaying.index,
        }),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(
        voice.isPlaying,
        isTrue,
        reason: 'a late event must not stop the replacement track',
      );
      expect(finished, isEmpty, reason: 'no onFinished for track B');
      expect(voice.isActive(file(910002)), isTrue);

      // The close acknowledgment finally arrives: the slot may be freed
      // now, and B keeps playing either way.
      // With the shrunken test timeout the release is a late
      // acknowledgment (the close future already timed out), so the slot
      // correctly stays occupied — exactly the ownership rule under test.
      native.releaseHang('closePlayer');
      await Future<void>.delayed(const Duration(milliseconds: 200));
      unawaited(delivered);
      expect(voice.isPlaying, isTrue, reason: 'track B still plays');
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );
}

Map<String, dynamic> fileJson(int fileId) => <String, dynamic>{
  '@type': 'file',
  'id': fileId,
  'size': 1024,
  'local': <String, dynamic>{
    '@type': 'localFile',
    'path': '/tmp/mithka-ownership-$fileId',
    'is_downloading_completed': true,
  },
};
