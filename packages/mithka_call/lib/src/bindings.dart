part of '../mithka_call.dart';

const _asset = 'package:mithka_call/mithka_call.dart';

// The one engine symbol Dart resolves; the native layer finds the rest in the
// library this address belongs to.
@Native<Pointer<Utf8> Function()>(
  symbol: 'ntg_get_version',
  assetId: 'package:mithka_call/ntgcalls',
)
external Pointer<Utf8> _ntgGetVersion();

typedef _EventC = Void Function(Int32, Int64, Int64, Pointer<Uint8>, Int64);

final class _Server extends Struct {
  @Int64()
  external int id;
  external Pointer<Utf8> ipv4;
  external Pointer<Utf8> ipv6;
  external Pointer<Utf8> username;
  external Pointer<Utf8> password;
  external Pointer<Uint8> peerTag;
  @Int32()
  external int peerTagLength;
  @Int32()
  external int port;
  @Int32()
  external int turn;
  @Int32()
  external int stun;
  @Int32()
  external int tcp;
}

final class _Display extends Struct {
  @Int64()
  external int id;
  @Double()
  external double x;
  @Double()
  external double y;
  @Double()
  external double width;
  @Double()
  external double height;
  @Int32()
  external int pixelWidth;
  @Int32()
  external int pixelHeight;
  @Int32()
  external int primary;
  @Int32()
  external int reserved;
}

@Native<Int32 Function(Pointer<Void>)>(symbol: 'mc_bind', assetId: _asset)
external int _bind(Pointer<Void> address);
@Native<Int32 Function()>(symbol: 'mc_supports_data_messages', assetId: _asset)
external int _supportsDataMessages();
@Native<Int32 Function(Pointer<Int32>, Pointer<Int32>, Pointer<Utf8>, Int32)>(
  symbol: 'mc_protocol',
  assetId: _asset,
)
external int _protocol(
  Pointer<Int32> min,
  Pointer<Int32> max,
  Pointer<Utf8> versions,
  int capacity,
);
@Native<Pointer<Void> Function(Pointer<NativeFunction<_EventC>>)>(
  symbol: 'mc_create',
  assetId: _asset,
)
external Pointer<Void> _create(Pointer<NativeFunction<_EventC>> callback);
@Native<Void Function()>(symbol: 'mc_detach_all', assetId: _asset)
external void _detachAll();
@Native<Void Function(Pointer<Void>)>(symbol: 'mc_destroy', assetId: _asset)
external void _destroy(Pointer<Void> engine);
@Native<Void Function(Pointer<Void>)>(symbol: 'mc_free', assetId: _asset)
external void _free(Pointer<Void> pointer);
@Native<
  Void Function(
    Pointer<Void>,
    Int64,
    Pointer<Uint8>,
    Int32,
    Int32,
    Pointer<_Server>,
    Int32,
    Pointer<Utf8>,
    Int32,
    Pointer<Utf8>,
  )
>(symbol: 'mc_start_p2p', assetId: _asset)
external void _startP2p(
  Pointer<Void> engine,
  int request,
  Pointer<Uint8> key,
  int keyLength,
  int outgoing,
  Pointer<_Server> servers,
  int serverCount,
  Pointer<Utf8> version,
  int p2pAllowed,
  Pointer<Utf8> customParameters,
);
@Native<Void Function(Pointer<Void>, Pointer<Uint8>, Int32)>(
  symbol: 'mc_receive_signaling',
  assetId: _asset,
)
external void _receiveSignaling(
  Pointer<Void> engine,
  Pointer<Uint8> data,
  int length,
);
@Native<Void Function(Pointer<Void>, Int64)>(
  symbol: 'mc_create_group',
  assetId: _asset,
)
external void _createGroup(Pointer<Void> engine, int request);
@Native<Void Function(Pointer<Void>, Int64, Pointer<Utf8>)>(
  symbol: 'mc_connect_group',
  assetId: _asset,
)
external void _connectGroup(
  Pointer<Void> engine,
  int request,
  Pointer<Utf8> payload,
);
@Native<
  Void Function(
    Pointer<Void>,
    Int64,
    Int64,
    Pointer<Utf8>,
    Pointer<Pointer<Utf8>>,
    Pointer<Uint32>,
    Pointer<Int32>,
    Int32,
  )
>(symbol: 'mc_add_group_video', assetId: _asset)
external void _addGroupVideo(
  Pointer<Void> engine,
  int request,
  int userId,
  Pointer<Utf8> endpoint,
  Pointer<Pointer<Utf8>> semantics,
  Pointer<Uint32> sources,
  Pointer<Int32> sourceCounts,
  int groupCount,
);
@Native<Void Function(Pointer<Void>, Pointer<Utf8>)>(
  symbol: 'mc_remove_group_video',
  assetId: _asset,
)
external void _removeGroupVideo(Pointer<Void> engine, Pointer<Utf8> endpoint);
@Native<Void Function(Pointer<Void>)>(symbol: 'mc_stop', assetId: _asset)
external void _stop(Pointer<Void> engine);
@Native<Void Function(Pointer<Void>, Int32)>(
  symbol: 'mc_set_microphone',
  assetId: _asset,
)
external void _setMicrophone(Pointer<Void> engine, int open);
@Native<Void Function(Pointer<Void>, Int32)>(
  symbol: 'mc_set_muted',
  assetId: _asset,
)
external void _setMuted(Pointer<Void> engine, int muted);
@Native<Void Function(Pointer<Void>, Int64, Int32, Int32)>(
  symbol: 'mc_set_camera',
  assetId: _asset,
)
external void _setCamera(
  Pointer<Void> engine,
  int request,
  int enabled,
  int index,
);
@Native<Int32 Function()>(symbol: 'mc_camera_count', assetId: _asset)
external int _cameraCount();
@Native<Void Function(Pointer<Void>, Int64, Int64, Int32)>(
  symbol: 'mc_set_screen',
  assetId: _asset,
)
external void _setScreen(
  Pointer<Void> engine,
  int request,
  int display,
  int share,
);
@Native<Int32 Function()>(symbol: 'mc_system_picks_screen', assetId: _asset)
external int _systemPicksScreen();
@Native<Void Function(Pointer<Void>, Pointer<Uint8>, Int32, Int32)>(
  symbol: 'mc_push_test_screen',
  assetId: _asset,
)
external void _pushTestScreen(
  Pointer<Void> engine,
  Pointer<Uint8> i420,
  int width,
  int height,
);
@Native<Int32 Function(Pointer<Void>, Pointer<Uint8>, Int32)>(
  symbol: 'mc_send_data_message',
  assetId: _asset,
)
external int _sendDataMessage(
  Pointer<Void> engine,
  Pointer<Uint8> data,
  int length,
);
@Native<Void Function(Pointer<Void>, Int64, Int32)>(
  symbol: 'mc_watch',
  assetId: _asset,
)
external void _watch(Pointer<Void> engine, int slot, int watched);
@Native<
  Pointer<Uint8> Function(
    Pointer<Void>,
    Int64,
    Pointer<Int32>,
    Pointer<Int32>,
    Pointer<Int32>,
  )
>(symbol: 'mc_frame_take', assetId: _asset)
external Pointer<Uint8> _frameTake(
  Pointer<Void> engine,
  int slot,
  Pointer<Int32> width,
  Pointer<Int32> height,
  Pointer<Int32> rotation,
);
@Native<Int32 Function(Int32)>(symbol: 'mc_permission', assetId: _asset)
external int _permission(int kind);
@Native<Void Function(Pointer<Void>, Int32)>(
  symbol: 'mc_request_permission',
  assetId: _asset,
)
external void _requestPermission(Pointer<Void> engine, int kind);
@Native<Void Function(Int32)>(
  symbol: 'mc_open_permission_settings',
  assetId: _asset,
)
external void _openPermissionSettings(int kind);
@Native<Int32 Function(Pointer<_Display>, Int32)>(
  symbol: 'mc_displays',
  assetId: _asset,
)
external int _displays(Pointer<_Display> out, int capacity);
@Native<Void Function(Double, Double)>(symbol: 'mc_input_move', assetId: _asset)
external void _inputMove(double x, double y);
@Native<Void Function(Int32, Int32, Double, Double)>(
  symbol: 'mc_input_button',
  assetId: _asset,
)
external void _inputButton(int button, int down, double x, double y);
@Native<Void Function(Double, Double)>(
  symbol: 'mc_input_scroll',
  assetId: _asset,
)
external void _inputScroll(double dx, double dy);
@Native<Void Function(Int32, Int32)>(symbol: 'mc_input_key', assetId: _asset)
external void _inputKey(int code, int down);
@Native<Void Function()>(symbol: 'mc_input_release_all', assetId: _asset)
external void _inputReleaseAll();
