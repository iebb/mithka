import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:mithka_sticker/mithka_sticker.dart';

import 'webm_header.dart';

Future<StickerClip> openSticker(String path) async {
  final file = await File(path).open();
  try {
    return StickerClip.parse(await file.read(StickerClip.maxBytes + 1));
  } finally {
    await file.close();
  }
}

// One packet in flight. The worker owns both native contexts and frees them
// before exiting, including when the widget is removed during a decode.
Future<void> _worker((SendPort, String) input) async {
  final (reply, path) = input;
  final commands = ReceivePort();
  StickerDecoder? decoder;
  reply.send(commands.sendPort);
  try {
    final clip = await openSticker(path);
    var index = 0;
    await for (final message in commands) {
      if (message != true) break;
      if (index == 0) {
        decoder?.close();
        decoder = StickerDecoder(
          vp9: clip.vp9,
          width: clip.width,
          height: clip.height,
        );
      }
      final frame = clip.frames[index];
      final bytes = decoder!.frame(frame.color, frame.alpha, premultiply: true);
      reply.send((
        TransferableTypedData.fromList([bytes]),
        clip.width,
        clip.height,
        clip.hold(index),
      ));
      index = (index + 1) % clip.frames.length;
    }
  } catch (_) {
    reply.send(false);
  } finally {
    decoder?.close();
    commands.close();
  }
}

final class StickerFrames {
  final _port = ReceivePort();
  final _exit = Completer<void>();
  final _ready = Completer<void>();
  SendPort? _commands;
  Completer<(TransferableTypedData, int, int, Duration)?>? _pending;
  bool _closed = false;

  Future<void> start(String path) async {
    _port.listen((message) {
      if (message is SendPort) {
        _commands = message;
        if (_closed) message.send(false);
        _ready.complete();
      } else if (message is (TransferableTypedData, int, int, Duration)) {
        _pending?.complete(message);
        _pending = null;
      } else {
        if (!_ready.isCompleted) _ready.complete();
        _pending?.complete(null);
        _pending = null;
        _closed = true;
        if (message == null) {
          _port.close();
          _exit.complete();
        }
      }
    });
    try {
      await Isolate.spawn(_worker, (
        _port.sendPort,
        path,
      ), onExit: _port.sendPort);
    } catch (_) {
      _port.close();
      _exit.complete();
      rethrow;
    }
    await _ready.future;
  }

  Future<(ui.Image, Duration)?> next() async {
    if (_closed) return null;
    final pending = _pending =
        Completer<(TransferableTypedData, int, int, Duration)?>();
    _commands!.send(true);
    final result = await pending.future;
    if (result == null || _closed) return null;
    final (data, width, height, hold) = result;
    final image = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      data.materialize().asUint8List(),
      width,
      height,
      ui.PixelFormat.rgba8888,
      image.complete,
    );
    return (await image.future, hold);
  }

  Future<void> close() {
    if (!_closed) _commands?.send(false);
    _closed = true;
    return _exit.future;
  }
}
