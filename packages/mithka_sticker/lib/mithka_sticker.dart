import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

@Native<Pointer<Void> Function(Int32, Int32, Int32)>(symbol: 'sticker_open')
external Pointer<Void> _open(int vp9, int width, int height);
@Native<Void Function(Pointer<Void>)>(symbol: 'sticker_close')
external void _close(Pointer<Void> decoder);
@Native<
  Int32 Function(
    Pointer<Void>,
    Pointer<Uint8>,
    Int32,
    Pointer<Uint8>,
    Int32,
    Pointer<Uint8>,
    Int32,
    Int32,
  )
>(symbol: 'sticker_decode')
external int _decode(
  Pointer<Void> decoder,
  Pointer<Uint8> data,
  int size,
  Pointer<Uint8> alpha,
  int alphaSize,
  Pointer<Uint8> output,
  int capacity,
  int premultiply,
);

/// Use on a worker isolate. Close in a finally block after the last frame.
final class StickerDecoder {
  StickerDecoder({required bool vp9, required int width, required int height})
    : _handle = _open(vp9 ? 1 : 0, width, height),
      _size = width * height * 4 {
    if (_handle == nullptr) {
      throw const FormatException('Invalid sticker dimensions');
    }
    _pixels = malloc<Uint8>(_size);
  }
  Pointer<Void> _handle;
  final int _size;
  late final Pointer<Uint8> _pixels;

  Uint8List frame(
    Uint8List block,
    Uint8List? alpha, {
    required bool premultiply,
  }) {
    if (_handle == nullptr) throw StateError('Closed decoder');
    final length = block.length + (alpha?.length ?? 0);
    if (block.isEmpty || length > 2097152) {
      throw const FormatException('Invalid packet');
    }
    final bytes = malloc<Uint8>(length);
    try {
      final view = bytes.asTypedList(length);
      view.setAll(0, block);
      if (alpha != null) view.setAll(block.length, alpha);
      if (_decode(
            _handle,
            bytes,
            block.length,
            bytes + block.length,
            alpha?.length ?? 0,
            _pixels,
            _size,
            premultiply ? 1 : 0,
          ) ==
          0) {
        throw const FormatException('Invalid VPx frame');
      }
      return Uint8List.fromList(_pixels.asTypedList(_size));
    } finally {
      malloc.free(bytes);
    }
  }

  void close() {
    if (_handle == nullptr) return;
    _close(_handle);
    _handle = nullptr;
    malloc.free(_pixels);
  }
}
