//
//  desktop_call_media.dart
//
//  What a desktop call offers beyond the shared CallMediaEngine contract:
//  pictures drawn by Flutter itself, screen sharing, and app messages to the
//  peer. Kept apart from the engine so tests can stand in for it.
//

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:mithka_call/mithka_call.dart';

@immutable
class DesktopCallMediaState {
  const DesktopCallMediaState({
    this.connection,
    this.remoteCamera = false,
    this.remoteScreen = false,
    this.sharedDisplay,
  });

  final CallConnectionState? connection;
  final bool remoteCamera;
  final bool remoteScreen;

  /// The display we are sharing, if any.
  final int? sharedDisplay;

  bool get isConnected => connection == CallConnectionState.connected;
  bool get hasRemoteVideo => remoteCamera || remoteScreen;
  bool get isSharingScreen => sharedDisplay != null;

  DesktopCallMediaState copyWith({
    CallConnectionState? connection,
    bool? remoteCamera,
    bool? remoteScreen,
    int? Function()? sharedDisplay,
  }) => DesktopCallMediaState(
    connection: connection ?? this.connection,
    remoteCamera: remoteCamera ?? this.remoteCamera,
    remoteScreen: remoteScreen ?? this.remoteScreen,
    sharedDisplay: sharedDisplay == null ? this.sharedDisplay : sharedDisplay(),
  );
}

abstract interface class DesktopCallMedia {
  /// Whether this build and system can carry calls at all.
  bool get isAvailable;

  /// Whether messages can reach another Mithka during the call.
  bool get supportsDataMessages;

  ValueListenable<DesktopCallMediaState> get state;

  /// Messages from the peer. Untrusted input.
  Stream<Uint8List> get dataMessages;
  bool sendDataMessage(Uint8List data);

  List<CallDisplay> get displays;

  /// Whether the system asks the user what to share, in a dialog of its own.
  bool get systemPicksScreen;

  /// A share that is already running stays until this one takes over.
  Future<void> startScreenShare(int display, {bool forAssistance = false});

  /// Gives up a start that still waits for the user, and nothing else.
  Future<void> cancelScreenShareStart();
  Future<void> stopScreenShare();

  int get cameraCount;

  /// Opens the microphone, or releases it entirely. Muting keeps it open.
  void setMicrophoneOpen(bool open);

  CallPermissionState permission(CallPermission kind);
  Future<bool> requestPermission(CallPermission kind);
  void openPermissionSettings(CallPermission kind);

  /// The picture behind a role: `remote`, `local`, `group:local`, or
  /// `group:<endpoint>`.
  DesktopCallVideo video(String role);
}

/// One picture and the turn it still needs to stand upright.
@immutable
class DesktopCallPicture {
  const DesktopCallPicture(this.image, this.quarterTurns);
  final ui.Image image;
  final int quarterTurns;

  Size get uprightSize => quarterTurns.isOdd
      ? Size(image.height.toDouble(), image.width.toDouble())
      : Size(image.width.toDouble(), image.height.toDouble());
}

/// The live picture for one role. Frames are only converted while something
/// listens, and one that arrives during a decode replaces nothing: the engine
/// holds the next until it is taken.
class DesktopCallVideo extends ChangeNotifier
    implements ValueListenable<DesktopCallPicture?> {
  MithkaCallEngine? _engine;
  int? _slot;
  DesktopCallPicture? _picture;
  bool _decoding = false;
  bool _frameWaiting = false;
  int _generation = 0;

  @override
  DesktopCallPicture? get value => _picture;

  void attach(MithkaCallEngine engine, int slot) {
    if (identical(_engine, engine) && _slot == slot) return;
    detach();
    _engine = engine;
    _slot = slot;
    if (hasListeners) engine.watch(slot, true);
  }

  void detach() {
    final slot = _slot;
    if (slot != null) _engine?.watch(slot, false);
    _engine = null;
    _slot = null;
    _generation++;
    clear();
  }

  /// Drops a picture that no longer shows anything live.
  void clear() {
    _generation++;
    if (_picture == null) return;
    _replace(null);
  }

  void _replace(DesktopCallPicture? next) {
    final previous = _picture;
    _picture = next;
    notifyListeners();
    // The frame being drawn right now may still hold it.
    if (previous != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => previous.image.dispose(),
      );
    }
  }

  bool handlesSlot(int slot) => _slot == slot;

  void frameReady() {
    // Two roles can share a slot; only the one on screen may take its frame.
    if (!hasListeners) return;
    _frameWaiting = true;
    if (!_decoding) unawaited(_drain());
  }

  Future<void> _drain() async {
    _decoding = true;
    try {
      while (_frameWaiting) {
        _frameWaiting = false;
        final slot = _slot;
        final frame = slot == null ? null : _engine?.takeFrame(slot);
        if (frame == null) continue;
        final generation = _generation;
        final image = await _decode(frame);
        if (generation != _generation || !hasListeners) {
          image.dispose();
          continue;
        }
        _replace(DesktopCallPicture(image, (frame.rotation ~/ 90) % 4));
      }
    } finally {
      _decoding = false;
    }
  }

  static Future<ui.Image> _decode(CallFrame frame) async {
    final ui.ImmutableBuffer buffer;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(frame.rgba);
    } finally {
      frame.dispose();
    }
    final descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: frame.width,
      height: frame.height,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    final codec = await descriptor.instantiateCodec();
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
      descriptor.dispose();
      buffer.dispose();
    }
  }

  @override
  void addListener(VoidCallback listener) {
    final first = !hasListeners;
    super.addListener(listener);
    final slot = _slot;
    if (first && slot != null) _engine?.watch(slot, true);
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (hasListeners) return;
    final slot = _slot;
    if (slot != null) _engine?.watch(slot, false);
  }
}

/// Draws a call picture, or nothing until the first one arrives.
class DesktopCallVideoView extends StatelessWidget {
  const DesktopCallVideoView({
    super.key,
    required this.video,
    this.fit = BoxFit.contain,
    this.mirror = false,
  });

  final DesktopCallVideo video;
  final BoxFit fit;

  /// A self-view reads like a mirror; the peer still gets it the right way
  /// round.
  final bool mirror;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: ValueListenableBuilder<DesktopCallPicture?>(
      valueListenable: video,
      builder: (context, picture, _) {
        if (picture == null) return const SizedBox.expand();
        Widget child = RawImage(image: picture.image);
        if (picture.quarterTurns != 0) {
          child = RotatedBox(quarterTurns: picture.quarterTurns, child: child);
        }
        if (mirror) child = Transform.flip(flipX: true, child: child);
        return ClipRect(
          child: FittedBox(
            fit: fit,
            child: SizedBox.fromSize(size: picture.uprightSize, child: child),
          ),
        );
      },
    ),
  );
}
