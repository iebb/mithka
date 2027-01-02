import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/call/call_media_engine.dart';
import 'package:mithka/call/tgcalls_media_engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('only the current call receives native audio startup errors', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const methods = MethodChannel('mithka/call_media');
    const events = MethodChannel('mithka/call_media/events');
    final pending = <Completer<void>>[];
    messenger.setMockMethodCallHandler(events, (_) async => null);
    messenger.setMockMethodCallHandler(methods, (call) async {
      if (call.method != 'start') return null;
      final reply = Completer<void>();
      pending.add(reply);
      await reply.future;
      throw PlatformException(code: 'call_audio_unavailable');
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(methods, null);
      messenger.setMockMethodCallHandler(events, null);
    });
    final failures = <int>[];
    final engine = TgcallsMediaEngine()..onStartFailed = failures.add;
    final config = CallReadyConfig(
      callId: 5,
      servers: const [],
      encryptionKey: Uint8List(0),
      config: '',
      customParameters: '',
      libraryVersions: const [],
      maxLayer: 0,
      isOutgoing: true,
      isVideo: false,
      allowP2p: false,
    );
    engine.start(config);
    engine.stop();
    engine.start(config);
    await pumpEventQueue();
    pending.first.complete();
    await pumpEventQueue();
    expect(failures, isEmpty);
    pending.last.complete();
    await pumpEventQueue();
    expect(failures, [5]);
  });
}
