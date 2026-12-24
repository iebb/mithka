//
//  desktop_call_media_engine.dart
//
//  Call media for macOS, Windows and Linux: ntgcalls behind package:mithka_call.
//  One engine serves both 1:1 and group calls, because the app only ever has
//  one call. It belongs to the primary window; every other window forwards its
//  calls there (see DesktopCallBridge).
//

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:mithka_call/mithka_call.dart';

import 'call_media_engine.dart';
import 'desktop_call_media.dart';
import 'group_call_media_engine.dart';

class DesktopCallMediaEngine
    implements CallMediaEngine, GroupCallMediaEngine, DesktopCallMedia {
  DesktopCallMediaEngine._();

  static final DesktopCallMediaEngine shared = DesktopCallMediaEngine._();

  final _state = ValueNotifier(const DesktopCallMediaState());
  final _dataMessages = StreamController<Uint8List>.broadcast(sync: true);
  final _videos = <String, DesktopCallVideo>{};
  final _groupChannels = <String, String>{};
  final _permissionRequests = <CallPermission, Completer<bool>>{};
  void Function(Uint8List data)? _onSignalingData;
  MithkaCallEngine? _engine;
  bool _cameraEnabled = false;
  int _cameraIndex = 0;

  /// Rises with every call, so a slow reply cannot touch the next one.
  int _generation = 0;

  MithkaCallEngine _open() {
    final existing = _engine;
    if (existing != null) return existing;
    final engine = _engine = MithkaCallEngine.create();
    engine.events.listen(_handleEvent);
    video('remote').attach(engine, MithkaCallEngine.remoteSlot);
    video('local').attach(engine, MithkaCallEngine.localCameraSlot);
    video('group:local').attach(engine, MithkaCallEngine.localCameraSlot);
    return engine;
  }

  void _handleEvent(CallEngineEvent event) {
    switch (event) {
      case CallSignalingEvent(:final data):
        _onSignalingData?.call(data);
      case CallStateEvent(:final state):
        debugPrint('📞 [desktop] state=${state.name}');
        _state.value = _state.value.copyWith(connection: state);
      case CallRemoteSourceEvent(:final stream, :final active):
        if (stream == CallStream.camera) {
          _state.value = _state.value.copyWith(remoteCamera: active);
        } else if (stream == CallStream.screen) {
          _state.value = _state.value.copyWith(remoteScreen: active);
        }
        if (!_state.value.hasRemoteVideo) _videos['remote']?.clear();
      case CallFrameEvent(:final slot):
        for (final video in _videos.values) {
          if (video.handlesSlot(slot)) video.frameReady();
        }
      case CallDataMessageEvent(:final data):
        _dataMessages.add(data);
      case CallCaptureEndedEvent(:final stream):
        if (stream == CallStream.screen) {
          _state.value = _state.value.copyWith(sharedDisplay: () => null);
          unawaited(stopScreenShare());
        } else if (stream == CallStream.camera) {
          _cameraEnabled = false;
          _clearLocalVideo();
        }
      case CallPermissionEvent(:final permission, :final granted):
        _permissionRequests.remove(permission)?.complete(granted);
    }
  }

  void _clearLocalVideo() {
    _videos['local']?.clear();
    _videos['group:local']?.clear();
  }

  void _reset() {
    _generation++;
    _cameraEnabled = false;
    _cameraIndex = 0;
    for (final entry in _videos.entries.toList()) {
      if (entry.key.startsWith('group:') && entry.key != 'group:local') {
        entry.value.detach();
        _videos.remove(entry.key);
      } else {
        entry.value.clear();
      }
    }
    _groupChannels.clear();
    _state.value = const DesktopCallMediaState();
  }

  // MARK: - DesktopCallMedia

  @override
  bool get isAvailable => MithkaCallEngine.isAvailable;

  @override
  bool get supportsDataMessages => MithkaCallEngine.supportsDataMessages;

  @override
  ValueListenable<DesktopCallMediaState> get state => _state;

  @override
  Stream<Uint8List> get dataMessages => _dataMessages.stream;

  @override
  bool sendDataMessage(Uint8List data) =>
      _engine?.sendDataMessage(data) ?? false;

  @override
  List<CallDisplay> get displays => MithkaCallEngine.displays;

  @override
  bool get systemPicksScreen => MithkaCallEngine.systemPicksScreen;

  @override
  Future<void> startScreenShare(
    int display, {
    bool forAssistance = false,
  }) async {
    final generation = _generation;
    final engine = _open();
    final hadCamera = _cameraEnabled;
    if (hadCamera) _applyCamera(false);
    try {
      await engine.startScreen(display, forAssistance: forAssistance);
    } on CallEngineException {
      if (hadCamera && generation == _generation) _applyCamera(true);
      rethrow;
    }
    if (generation != _generation) return;
    _state.value = _state.value.copyWith(sharedDisplay: () => display);
  }

  @override
  Future<void> cancelScreenShareStart() async {
    try {
      await _engine?.cancelScreenStart();
    } on CallEngineException {
      // The call is already gone, and the wait with it.
    }
  }

  @override
  Future<void> stopScreenShare() async {
    _state.value = _state.value.copyWith(sharedDisplay: () => null);
    try {
      await _engine?.stopScreen();
    } on CallEngineException {
      // The call is already gone, and the capture with it.
    }
  }

  @override
  int get cameraCount => MithkaCallEngine.cameraCount;

  @override
  void setMicrophoneOpen(bool open) => _open().setMicrophoneOpen(open);

  @override
  CallPermissionState permission(CallPermission kind) =>
      MithkaCallEngine.permission(kind);

  @override
  Future<bool> requestPermission(CallPermission kind) {
    if (permission(kind) == CallPermissionState.granted) {
      return Future.value(true);
    }
    final pending = _permissionRequests[kind];
    if (pending != null) return pending.future;
    final request = _permissionRequests[kind] = Completer<bool>();
    _open().requestPermission(kind);
    return request.future;
  }

  @override
  void openPermissionSettings(CallPermission kind) =>
      MithkaCallEngine.openPermissionSettings(kind);

  @override
  DesktopCallVideo video(String role) =>
      _videos.putIfAbsent(role, DesktopCallVideo.new);

  // MARK: - 1:1 calls

  @override
  set onSignalingData(void Function(Uint8List data)? callback) =>
      _onSignalingData = callback;

  @override
  Future<Map<String, dynamic>?> queryProtocol() async {
    final protocol = MithkaCallEngine.protocol;
    if (protocol == null) return null;
    return {
      'min': protocol.minLayer,
      'max': protocol.maxLayer,
      'versions': protocol.versions,
    };
  }

  @override
  void start(CallReadyConfig config) {
    final generation = ++_generation;
    _state.value = const DesktopCallMediaState(
      connection: CallConnectionState.connecting,
    );
    final servers = [
      for (final server in config.servers.map(normalizeCallServer).nonNulls)
        CallServer(
          id: server['id'] as int,
          ipv4: server['ipv4'] as String,
          ipv6: server['ipv6'] as String,
          port: server['port'] as int,
          username: server['username'] as String,
          password: server['password'] as String,
          turn: server['turn'] as bool,
          stun: server['stun'] as bool,
          tcp: server['tcp'] as bool,
          peerTag: server['peerTag'] as Uint8List?,
        ),
    ];
    final engine = _open();
    if (config.isVideo) _applyCamera(true);
    engine
        .startP2p(
          key: config.encryptionKey,
          outgoing: config.isOutgoing,
          servers: servers,
          version: config.libraryVersions.first,
          p2pAllowed: config.allowP2p,
          customParameters: config.customParameters,
        )
        .catchError((Object error) {
          debugPrint('📞 [desktop] start failed: $error');
          if (generation != _generation) return;
          _state.value = _state.value.copyWith(
            connection: CallConnectionState.failed,
          );
        });
  }

  @override
  void receiveSignaling(Uint8List data) => _open().receiveSignaling(data);

  @override
  void stop() {
    _engine?.stop();
    _reset();
  }

  @override
  void setMuted(bool muted) => _engine?.setMuted(muted);

  /// Desktop systems route call audio themselves.
  @override
  void setSpeaker(bool speaker) {}

  void _applyCamera(bool enabled) {
    _cameraEnabled = enabled;
    if (!enabled) _clearLocalVideo();
    _open().setCamera(enabled, index: _cameraIndex).catchError((Object error) {
      debugPrint('📞 [desktop] camera failed: $error');
    });
  }

  /// The engine renegotiates by itself, so a group call never needs to rejoin.
  @override
  Future<GroupCallJoinPayload?> setVideoEnabled(
    bool enabled, {
    bool front = true,
  }) async {
    final generation = _generation;
    if (enabled) {
      if (!await requestPermission(CallPermission.camera)) return null;
      if (_state.value.isSharingScreen) await stopScreenShare();
      if (generation != _generation) return null;
    }
    _applyCamera(enabled);
    return null;
  }

  @override
  void switchCamera() {
    _cameraIndex++;
    if (_cameraEnabled) _applyCamera(true);
  }

  // MARK: - Group calls

  @override
  Future<bool> get isSupported async => isAvailable;

  @override
  Future<GroupCallJoinPayload> createJoinPayload({
    required int groupCallId,
    required bool isVideo,
  }) async {
    _reset();
    final engine = _open();
    await requestPermission(CallPermission.microphone);
    if (isVideo && await requestPermission(CallPermission.camera)) {
      _applyCamera(true);
    }
    final payload = await engine.createGroup();
    final audioSourceId = groupCallAudioSource(payload);
    if (audioSourceId == null) {
      engine.stop();
      throw StateError('The call engine returned an invalid join payload');
    }
    return GroupCallJoinPayload(audioSourceId: audioSourceId, payload: payload);
  }

  @override
  Future<void> connect(String responsePayload) =>
      _open().connectGroup(responsePayload);

  /// Audio is matched to its participant by TDLib's own source ids here.
  @override
  void setMediaChannelDescriptions(
    List<GroupCallMediaChannelDescription> descriptions,
  ) {}

  @override
  void setRequestedVideoChannels(List<GroupCallVideoChannel> channels) {
    final engine = _engine;
    if (engine == null) return;
    final wanted = {
      for (final channel in channels) channel.endpointId: channel,
    };
    for (final endpoint in _groupChannels.keys.toList()) {
      if (_groupChannels[endpoint] == _signature(wanted[endpoint])) continue;
      _groupChannels.remove(endpoint);
      _videos['group:$endpoint']?.detach();
      engine.removeGroupVideo(endpoint);
    }
    for (final MapEntry(key: endpoint, value: channel) in wanted.entries) {
      if (_groupChannels.containsKey(endpoint)) continue;
      final signature = _groupChannels[endpoint] = _signature(channel)!;
      final generation = _generation;
      engine
          .addGroupVideo(
            userId: channel.userId,
            endpoint: endpoint,
            groups: [
              for (final group in channel.sourceGroups)
                CallVideoSourceGroup(group.semantics, group.sourceIds),
            ],
          )
          .then((slot) {
            if (generation != _generation ||
                _groupChannels[endpoint] != signature) {
              return;
            }
            video('group:$endpoint').attach(engine, slot);
          })
          .catchError((Object error) {
            if (_groupChannels[endpoint] == signature) {
              _groupChannels.remove(endpoint);
            }
            logGroupCallMediaError('addGroupVideo', error);
          });
    }
  }

  static String? _signature(GroupCallVideoChannel? channel) => channel == null
      ? null
      : [
          for (final group in channel.sourceGroups)
            '${group.semantics}=${group.sourceIds.join('.')}',
        ].join(',');
}
