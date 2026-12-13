import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';

/// A line and its bounds in the normalized, upright image (top-left origin).
typedef ImageTextLine = ({String text, ui.Rect bounds});

abstract final class ImageTextRecognition {
  static const _channel = MethodChannel('mithka/clipboard');

  static final String? _tesseract = _findTesseract();

  static String? _findTesseract() {
    final locations = [
      if (Platform.isLinux) ...[
        '/usr/bin/tesseract',
        '/usr/local/bin/tesseract',
      ],
      if (Platform.isWindows)
        for (final key in ['ProgramFiles', 'ProgramFiles(x86)'])
          if (Platform.environment[key] case final base?)
            '$base\\Tesseract-OCR\\tesseract.exe',
    ];
    return locations.where((path) => File(path).existsSync()).firstOrNull;
  }

  static bool get supported =>
      Platform.isAndroid ||
      Platform.isIOS ||
      Platform.isMacOS ||
      _tesseract != null;

  static final _sensitive = RegExp(
    r'[\w.+-]+\s*[@＠]\s*[\w.-]+\.[a-z]{2,}|(?:[0-9０-９][ ()+.\-]*){7,}',
    caseSensitive: false,
  );

  static bool isSensitive(String line) => _sensitive.hasMatch(line);

  static Future<List<ImageTextLine>> readFile(String path) async {
    final buffer = await ui.ImmutableBuffer.fromFilePath(path);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      try {
        final scale = math.min(
          1.0,
          3200 / math.max(descriptor.width, descriptor.height),
        );
        final codec = await descriptor.instantiateCodec(
          targetWidth: math.max(1, (descriptor.width * scale).round()),
          targetHeight: math.max(1, (descriptor.height * scale).round()),
        );
        try {
          final frame = await codec.getNextFrame();
          try {
            return await read(frame.image);
          } finally {
            frame.image.dispose();
          }
        } finally {
          codec.dispose();
        }
      } finally {
        descriptor.dispose();
      }
    } finally {
      buffer.dispose();
    }
  }

  static Future<List<ImageTextLine>> read(ui.Image image) async {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) throw const FormatException();
    final bytes = Uint8List.sublistView(data);
    if (_tesseract case final executable?) {
      return _runTesseract(executable, bytes, image.width, image.height);
    }
    final result = await _channel.invokeListMethod<Object?>(
      'recognizeText',
      bytes,
    );
    if (result == null) throw const FormatException();
    return [
      for (final row in result.whereType<Map>())
        if (row['text'] case final String text when text.trim().isNotEmpty)
          (
            text: text,
            bounds: ui.Rect.fromLTRB(
              (row['left'] as num).toDouble(),
              (row['top'] as num).toDouble(),
              (row['right'] as num).toDouble(),
              (row['bottom'] as num).toDouble(),
            ),
          ),
    ];
  }

  // Use pipes so no OCR input or recognized text is left on disk.
  static Future<List<ImageTextLine>> _runTesseract(
    String executable,
    Uint8List png,
    int width,
    int height,
  ) async {
    final process = await Process.start(executable, ['stdin', 'stdout', 'tsv']);
    final timer = Timer(const Duration(seconds: 35), process.kill);
    try {
      final output = process.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .join();
      unawaited(process.stderr.drain<void>());
      process.stdin.add(png);
      await process.stdin.close();
      final data = await output;
      if (await process.exitCode != 0) throw const FormatException();
      return parseTsv(data, width, height);
    } finally {
      timer.cancel();
      process.kill();
    }
  }

  static List<ImageTextLine> parseTsv(String data, int width, int height) {
    final lines = <String, ImageTextLine>{};
    for (final line in const LineSplitter().convert(data)) {
      final fields = line.split('\t');
      if (fields.length < 12 || fields[0] != '5' || fields[11].trim().isEmpty) {
        continue;
      }
      final id = fields.sublist(1, 5).join('/');
      final previous = lines[id];
      final left = int.parse(fields[6]);
      final top = int.parse(fields[7]);
      final rect = ui.Rect.fromLTRB(
        left / width,
        top / height,
        (left + int.parse(fields[8])) / width,
        (top + int.parse(fields[9])) / height,
      );
      lines[id] = (
        text: previous == null ? fields[11] : '${previous.text} ${fields[11]}',
        bounds: previous?.bounds.expandToInclude(rect) ?? rect,
      );
    }
    return lines.values.toList();
  }
}
