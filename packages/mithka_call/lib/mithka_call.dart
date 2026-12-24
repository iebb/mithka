/// Desktop call media for Mithka: 1:1 and group calls, screen capture, and
/// remote input. See README.md for how the engine binary is supplied.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

part 'src/bindings.dart';

/// The connection states the engine reports.
enum CallConnectionState { connecting, connected, failed, timeout, closed }

/// The stream a remote-source or capture event is about.
enum CallStream { microphone, speaker, camera, screen }

enum CallPermission { microphone, camera, screen, input }

enum CallPermissionState { denied, granted, undetermined, unsupported }

sealed class CallEngineEvent {
  const CallEngineEvent();
}

class CallSignalingEvent extends CallEngineEvent {
  const CallSignalingEvent(this.data);
  final Uint8List data;
}

class CallStateEvent extends CallEngineEvent {
  const CallStateEvent(this.state);
  final CallConnectionState state;
}

/// The peer started or stopped sending [stream].
class CallRemoteSourceEvent extends CallEngineEvent {
  const CallRemoteSourceEvent(this.stream, {required this.active});
  final CallStream stream;
  final bool active;
}

/// [slot] holds a new picture for [MithkaCallEngine.takeFrame].
class CallFrameEvent extends CallEngineEvent {
  const CallFrameEvent(this.slot);
  final int slot;
}

/// An application message from the peer's data channel. Untrusted input.
class CallDataMessageEvent extends CallEngineEvent {
  const CallDataMessageEvent(this.data);
  final Uint8List data;
}

/// Our own [stream] stopped or could not be opened.
class CallCaptureEndedEvent extends CallEngineEvent {
  const CallCaptureEndedEvent(this.stream);
  final CallStream stream;
}

class CallPermissionEvent extends CallEngineEvent {
  const CallPermissionEvent(this.permission, {required this.granted});
  final CallPermission permission;
  final bool granted;
}

class CallEngineException implements Exception {
  const CallEngineException(this.message);
  final String message;

  /// The system has not allowed the capture that was asked for.
  bool get isPermission => message == 'permission';

  /// Something else ended the wait for the system's dialog.
  bool get isCancelled => message == 'cancelled';

  @override
  String toString() => 'CallEngineException: $message';
}

class CallProtocol {
  const CallProtocol({
    required this.minLayer,
    required this.maxLayer,
    required this.versions,
  });
  final int minLayer;
  final int maxLayer;

  /// Newest first.
  final List<String> versions;
}

class CallServer {
  const CallServer({
    required this.id,
    required this.ipv4,
    required this.ipv6,
    required this.port,
    this.username = '',
    this.password = '',
    this.turn = false,
    this.stun = false,
    this.tcp = false,
    this.peerTag,
  });
  final int id;
  final String ipv4;
  final String ipv6;
  final int port;
  final String username;
  final String password;
  final bool turn;
  final bool stun;
  final bool tcp;
  final Uint8List? peerTag;
}

class CallVideoSourceGroup {
  const CallVideoSourceGroup(this.semantics, this.sources);
  final String semantics;
  final List<int> sources;
}

/// A screen that can be shared. Positions and sizes are in the coordinate space
/// [RemoteInput] uses.
class CallDisplay {
  const CallDisplay({
    required this.id,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.pixelWidth,
    required this.pixelHeight,
    required this.primary,
  });
  final int id;
  final double x;
  final double y;
  final double width;
  final double height;
  final int pixelWidth;
  final int pixelHeight;
  final bool primary;
}

/// One decoded picture. Call [dispose] once [rgba] has been copied out.
class CallFrame {
  CallFrame._(this._pointer, this.width, this.height, this.rotation);
  final Pointer<Uint8> _pointer;
  final int width;
  final int height;

  /// Clockwise degrees the picture still needs to be turned by.
  final int rotation;
  bool _disposed = false;

  Uint8List get rgba {
    if (_disposed) throw StateError('Disposed frame');
    return _pointer.asTypedList(width * height * 4);
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _free(_pointer.cast());
  }
}

final class MithkaCallEngine {
  MithkaCallEngine._() {
    _callable = NativeCallable<_EventC>.listener(_handleEvent);
    _handle = _create(_callable.nativeFunction);
    if (_handle == nullptr) {
      _callable.close();
      throw const CallEngineException('engine unavailable');
    }
  }

  /// The peer's picture in a 1:1 call: a camera or a shared screen, never both.
  static const remoteSlot = 1;
  static const localCameraSlot = 2;

  static bool? _available;

  /// Whether this build and system can carry calls. Loads the engine, so call
  /// it off the launch path.
  static bool get isAvailable => _available ??= _load();

  static bool _load() {
    try {
      final engine = Native.addressOf<NativeFunction<Pointer<Utf8> Function()>>(
        _ntgGetVersion,
      );
      return _bind(engine.cast()) != 0;
    } on ArgumentError {
      return false; // No engine in this build, or no native layer at all.
    }
  }

  /// Whether this engine can exchange application messages with the peer.
  static bool get supportsDataMessages =>
      isAvailable && _supportsDataMessages() != 0;

  static bool _claimed = false;

  /// Every window of a desktop app shares one process, so only the window that
  /// owns calls may create engines: the first one it creates ends whatever an
  /// earlier isolate (a hot restart) left running.
  static MithkaCallEngine create() {
    if (!isAvailable) throw const CallEngineException('engine unavailable');
    if (!_claimed) {
      _claimed = true;
      _detachAll();
    }
    return MithkaCallEngine._();
  }

  static CallProtocol? get protocol {
    if (!isAvailable) return null;
    const capacity = 256;
    return using((arena) {
      final min = arena<Int32>();
      final max = arena<Int32>();
      final versions = arena<Uint8>(capacity).cast<Utf8>();
      if (_protocol(min, max, versions, capacity) == 0) return null;
      return CallProtocol(
        minLayer: min.value,
        maxLayer: max.value,
        versions: versions.toDartString().split(','),
      );
    });
  }

  static int get cameraCount => isAvailable ? _cameraCount() : 0;

  static List<CallDisplay> get displays {
    if (!isAvailable) return const [];
    const capacity = 16;
    return using((arena) {
      final list = arena<_Display>(capacity);
      final count = _displays(list, capacity);
      return [
        for (var i = 0; i < count; i++)
          CallDisplay(
            id: list[i].id,
            x: list[i].x,
            y: list[i].y,
            width: list[i].width,
            height: list[i].height,
            pixelWidth: list[i].pixelWidth,
            pixelHeight: list[i].pixelHeight,
            primary: list[i].primary != 0,
          ),
      ];
    });
  }

  /// Whether the user picks the screen in a dialog of the system, as on Wayland.
  /// There is one display entry then, without a size until sharing starts.
  static bool get systemPicksScreen => isAvailable && _systemPicksScreen() != 0;

  static CallPermissionState permission(CallPermission kind) => isAvailable
      ? CallPermissionState.values[_permission(kind.index)]
      : CallPermissionState.unsupported;

  static void openPermissionSettings(CallPermission kind) {
    if (isAvailable) _openPermissionSettings(kind.index);
  }

  late final NativeCallable<_EventC> _callable;
  late final Pointer<Void> _handle;
  final _events = StreamController<CallEngineEvent>.broadcast(sync: true);
  final _requests = <int, Completer<String>>{};
  final _closed = Completer<void>();
  int _nextRequest = 1;
  bool _disposed = false;

  Stream<CallEngineEvent> get events => _events.stream;

  void _handleEvent(int type, int a, int b, Pointer<Uint8> data, int length) {
    final Uint8List bytes;
    if (data == nullptr) {
      bytes = Uint8List(0);
    } else {
      bytes = Uint8List.fromList(data.asTypedList(length));
      _free(data.cast());
    }
    // Events already on their way when the engine was disposed reach nobody.
    if (_disposed && type != 9) return;
    switch (type) {
      case 1:
        _events.add(CallSignalingEvent(bytes));
      case 2:
        // Only the main connection; `b` marks a group presentation.
        if (b == 0) _events.add(CallStateEvent(CallConnectionState.values[a]));
      case 3:
        _events.add(
          CallRemoteSourceEvent(CallStream.values[a], active: b == 0),
        );
      case 4:
        _events.add(CallFrameEvent(a));
      case 5:
        _events.add(CallDataMessageEvent(bytes));
      case 6:
        final text = utf8.decode(bytes, allowMalformed: true);
        final request = _requests.remove(a);
        if (b == 0) {
          request?.complete(text);
        } else {
          request?.completeError(CallEngineException(text));
        }
      case 7:
        _events.add(CallCaptureEndedEvent(CallStream.values[a]));
      case 8:
        _events.add(
          CallPermissionEvent(CallPermission.values[a], granted: b != 0),
        );
      case 9:
        _callable.close();
        for (final request in _requests.values) {
          request.completeError(const CallEngineException('closed'));
        }
        _requests.clear();
        unawaited(_events.close());
        _closed.complete();
    }
  }

  Future<String> _request(void Function(int id) send) {
    if (_disposed) {
      return Future.error(const CallEngineException('closed'));
    }
    final id = _nextRequest++;
    final completer = _requests[id] = Completer<String>();
    send(id);
    return completer.future;
  }

  Future<void> startP2p({
    required Uint8List key,
    required bool outgoing,
    required List<CallServer> servers,
    required String version,
    required bool p2pAllowed,
    String customParameters = '',
  }) => _request(
    (id) => using((arena) {
      Pointer<Uint8> copy(Uint8List bytes) {
        final pointer = arena<Uint8>(bytes.isEmpty ? 1 : bytes.length);
        pointer.asTypedList(bytes.length).setAll(0, bytes);
        return pointer;
      }

      Pointer<Utf8> text(String value) => value.toNativeUtf8(allocator: arena);
      final list = arena<_Server>(servers.isEmpty ? 1 : servers.length);
      for (final (i, server) in servers.indexed) {
        final tag = server.peerTag ?? Uint8List(0);
        list[i]
          ..id = server.id
          ..ipv4 = text(server.ipv4)
          ..ipv6 = text(server.ipv6)
          ..username = text(server.username)
          ..password = text(server.password)
          ..peerTag = copy(tag)
          ..peerTagLength = tag.length
          ..port = server.port
          ..turn = server.turn ? 1 : 0
          ..stun = server.stun ? 1 : 0
          ..tcp = server.tcp ? 1 : 0;
      }
      _startP2p(
        _handle,
        id,
        copy(key),
        key.length,
        outgoing ? 1 : 0,
        list,
        servers.length,
        text(version),
        p2pAllowed ? 1 : 0,
        text(customParameters),
      );
    }),
  );

  void receiveSignaling(Uint8List data) => _withBytes(
    data,
    (pointer, length) => _receiveSignaling(_handle, pointer, length),
  );

  /// Returns the engine's join payload.
  Future<String> createGroup() => _request((id) => _createGroup(_handle, id));

  Future<void> connectGroup(String payload) => _request(
    (id) => using(
      (arena) =>
          _connectGroup(_handle, id, payload.toNativeUtf8(allocator: arena)),
    ),
  );

  /// Subscribes to a participant's camera and returns the slot it fills.
  Future<int> addGroupVideo({
    required int userId,
    required String endpoint,
    required List<CallVideoSourceGroup> groups,
  }) async => int.parse(
    await _request(
      (id) => using((arena) {
        final semantics = arena<Pointer<Utf8>>(groups.length + 1);
        final counts = arena<Int32>(groups.length + 1);
        final all = [for (final group in groups) ...group.sources];
        final sources = arena<Uint32>(all.length + 1);
        for (final (i, source) in all.indexed) {
          sources[i] = source & 0xffffffff;
        }
        for (final (i, group) in groups.indexed) {
          semantics[i] = group.semantics.toNativeUtf8(allocator: arena);
          counts[i] = group.sources.length;
        }
        _addGroupVideo(
          _handle,
          id,
          userId,
          endpoint.toNativeUtf8(allocator: arena),
          semantics,
          sources,
          counts,
          groups.length,
        );
      }),
    ),
  );

  void removeGroupVideo(String endpoint) {
    if (_disposed) return;
    using(
      (arena) =>
          _removeGroupVideo(_handle, endpoint.toNativeUtf8(allocator: arena)),
    );
  }

  /// Ends the call and releases the microphone, camera and screen.
  void stop() {
    if (!_disposed) _stop(_handle);
  }

  /// Opens or fully closes the microphone. [setMuted] keeps it open but silent.
  void setMicrophoneOpen(bool open) {
    if (!_disposed) _setMicrophone(_handle, open ? 1 : 0);
  }

  void setMuted(bool muted) {
    if (!_disposed) _setMuted(_handle, muted ? 1 : 0);
  }

  Future<void> setCamera(bool enabled, {int index = 0}) =>
      _request((id) => _setCamera(_handle, id, enabled ? 1 : 0, index));

  /// A share that is already running goes on until this one takes over, and
  /// stays when it fails.
  ///
  /// Where [systemPicksScreen] is true, only sharing [forAssistance] also asks
  /// for mouse and keyboard, and only then does the system remember the answer.
  Future<void> startScreen(int display, {bool forAssistance = false}) =>
      _request((id) => _setScreen(_handle, id, display, forAssistance ? 2 : 1));

  Future<void> stopScreen() => _request((id) => _setScreen(_handle, id, -1, 0));

  /// Ends the wait of a [startScreen] that has not taken over yet.
  Future<void> cancelScreenStart() =>
      _request((id) => _setScreen(_handle, id, -1, 3));

  /// Sends a picture on the shared-screen track without capturing anything.
  void pushTestScreen(Uint8List i420, int width, int height) => _withBytes(
    i420,
    (pointer, _) => _pushTestScreen(_handle, pointer, width, height),
  );

  /// Returns false while the peer's data channel cannot take messages.
  bool sendDataMessage(Uint8List data) {
    var sent = false;
    _withBytes(data, (pointer, length) {
      sent = _sendDataMessage(_handle, pointer, length) != 0;
    });
    return sent;
  }

  /// Pictures are only converted for slots someone watches.
  void watch(int slot, bool watched) {
    if (!_disposed) _watch(_handle, slot, watched ? 1 : 0);
  }

  CallFrame? takeFrame(int slot) {
    if (_disposed) return null;
    return using((arena) {
      final width = arena<Int32>();
      final height = arena<Int32>();
      final rotation = arena<Int32>();
      final data = _frameTake(_handle, slot, width, height, rotation);
      if (data == nullptr) return null;
      return CallFrame._(data, width.value, height.value, rotation.value);
    });
  }

  /// The answer arrives as a [CallPermissionEvent].
  void requestPermission(CallPermission kind) {
    if (!_disposed) _requestPermission(_handle, kind.index);
  }

  void _withBytes(Uint8List data, void Function(Pointer<Uint8>, int) body) {
    if (_disposed || data.isEmpty) return;
    final pointer = malloc<Uint8>(data.length);
    try {
      pointer.asTypedList(data.length).setAll(0, data);
      body(pointer, data.length);
    } finally {
      malloc.free(pointer);
    }
  }

  /// Completes once the native side has let go of everything.
  Future<void> dispose() {
    if (!_disposed) {
      _disposed = true;
      _destroy(_handle);
    }
    return _closed.future;
  }
}

/// Mouse and keyboard input for the local system.
abstract final class RemoteInput {
  static void move(double x, double y) => _inputMove(x, y);

  /// 0 left, 1 right, 2 middle, 3 back, 4 forward.
  static void button(int button, bool down, double x, double y) =>
      _inputButton(button, down ? 1 : 0, x, y);

  static void scroll(double dx, double dy) => _inputScroll(dx, dy);

  /// [code] is this system's own hardware key code.
  static void key(int code, bool down) => _inputKey(code, down ? 1 : 0);

  static void releaseAll() => _inputReleaseAll();
}
