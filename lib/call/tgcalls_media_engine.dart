//
//  tgcalls_media_engine.dart
//
//  Native Telegram media engine backed by ntgcalls on Android and
//  TgVoipWebrtc on iOS. It marshals the TDLib `callStateReady` payload over a
//  MethodChannel and runs the signaling loop over an EventChannel:
//    • outbound: ntgcalls emits signaling bytes → 'signaling' event → onSignalingData
//      → CallManager relays via TDLib sendCallSignalingData;
//    • inbound: TDLib updateNewCallSignalingData → receiveSignaling() → ntgcalls.
//

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'call_media_engine.dart';

class TgcallsMediaEngine implements CallMediaEngine {
  TgcallsMediaEngine() {
    _events.receiveBroadcastStream().listen(_onEvent, onError: (_) {});
  }

  static const _methods = MethodChannel('mithka/call_media');
  static const _events = EventChannel('mithka/call_media/events');

  void Function(Uint8List data)? _onSignalingData;
  void Function(int callId)? onStartFailed;
  int _generation = 0;

  @override
  set onSignalingData(void Function(Uint8List data)? callback) =>
      _onSignalingData = callback;

  void _onEvent(dynamic event) {
    if (event is! Map) return;
    switch (event['type']) {
      case 'signaling':
        final data = event['data'];
        if (data is Uint8List) _onSignalingData?.call(data);
      case 'state':
        debugPrint('📞 [ntgcalls] state=${event['state']}');
    }
  }

  @override
  void start(CallReadyConfig config) {
    final generation = ++_generation;
    _methods
        .invokeMethod<void>('start', {
          'config': {
            'callId': config.callId,
            'isOutgoing': config.isOutgoing,
            'isVideo': config.isVideo,
            'p2pAllowed': config.allowP2p,
            'encryptionKey': config.encryptionKey,
            'libraryVersions': config.libraryVersions,
            'maxLayer': config.maxLayer,
            'serverConfig': config.config,
            'customParameters': config.customParameters,
            'servers': config.servers
                .map(normalizeCallServer)
                .whereType<Map<String, dynamic>>()
                .toList(),
          },
        })
        .catchError((Object error) {
          // A native failure after hangup must never end a replacement call.
          if (generation != _generation) return;
          debugPrint('Call media start failed (${error.runtimeType})');
          onStartFailed?.call(config.callId);
        });
  }

  @override
  void stop() {
    ++_generation;
    _methods.invokeMethod('stop').catchError((Object _) {});
  }

  @override
  void setMuted(bool muted) {
    _methods.invokeMethod('setMuted', muted).catchError((Object _) {});
  }

  @override
  void setSpeaker(bool speaker) {
    _methods.invokeMethod('setSpeaker', speaker).catchError((Object _) {});
  }

  @override
  void setVideoEnabled(bool enabled, {bool front = true}) {
    _methods
        .invokeMethod('setVideoEnabled', {'enabled': enabled, 'front': front})
        .catchError((Object _) {});
  }

  @override
  void switchCamera() {
    _methods.invokeMethod('switchCamera').catchError((Object _) {});
  }

  @override
  void receiveSignaling(Uint8List data) {
    _methods.invokeMethod('receiveSignaling', data).catchError((Object _) {});
  }

  @override
  Future<Map<String, dynamic>?> queryProtocol() async {
    try {
      final r = await _methods.invokeMethod('getProtocol');
      return (r as Map?)?.cast<String, dynamic>();
    } catch (_) {
      return null;
    }
  }
}
