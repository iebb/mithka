import 'dart:io';
import 'dart:math' as math;
import 'package:image/image.dart' as img;

/// Find a matching suffix/prefix of scanlines. Reject flat backgrounds,
/// repeated frames and tiny overlaps so a failed match never drops content.
int screenshotOverlap(img.Image upper, img.Image lower) {
  if (upper.width != lower.width) return 0;
  int rgba(img.Pixel pixel) =>
      (pixel.r.toInt() << 24) |
      (pixel.g.toInt() << 16) |
      (pixel.b.toInt() << 8) |
      pixel.a.toInt();
  List<int> stripes(img.Image image) => [
    for (var y = 0; y < image.height; y++)
      Object.hashAll([
        for (var x = 0; x < image.width; x += math.max(1, image.width ~/ 96))
          rgba(image.getPixel(x, y)),
      ]),
  ];
  final a = stripes(upper);
  final b = stripes(lower);
  final limit = math.min(a.length, b.length);
  // Try the longest overlap first. The prefix table also bounds the work
  // for tall captures containing large runs of the same background.
  final values = [...b.take(limit), -1, ...a.skip(a.length - limit)];
  final prefix = List<int>.filled(values.length, 0);
  for (var i = 1; i < values.length; i++) {
    var j = prefix[i - 1];
    while (j > 0 && values[i] != values[j]) {
      j = prefix[j - 1];
    }
    if (values[i] == values[j]) j++;
    prefix[i] = j;
  }
  final rows = prefix.last;
  if (rows < 16 || rows == limit || b.take(rows).toSet().length < 6) return 0;
  // A hash match alone must never trim data from the user's screenshot.
  for (var y = 0; y < rows; y++) {
    for (var x = 0; x < upper.width; x++) {
      if (rgba(upper.getPixel(x, upper.height - rows + y)) !=
          rgba(lower.getPixel(x, y))) {
        return 0;
      }
    }
  }
  return rows;
}

/// Only decode bounded, single-frame PNGs. The caller runs this in an isolate.
void stitchScreenshots(({List<String> sources, String output}) request) {
  if (request.sources.length < 2 || request.sources.length > 10) {
    throw const FormatException();
  }
  final images = <img.Image>[];
  final offsets = <int>[];
  var pixels = 0;
  var height = 0;
  for (final path in request.sources) {
    final file = File(path);
    if (file.lengthSync() > 48 * 1024 * 1024) throw const FormatException();
    final bytes = file.readAsBytesSync();
    final decoder = img.PngDecoder();
    final header = decoder.startDecode(bytes);
    if (header == null ||
        header.width <= 0 ||
        header.height <= 0 ||
        header.width > 8192 ||
        header.height > 16384 ||
        header.numFrames > 1) {
      throw const FormatException();
    }
    pixels += header.width * header.height;
    if (pixels > 20000000) throw const FormatException();
    final next = decoder.decodeFrame(0);
    if (next == null) throw const FormatException();
    final overlap = images.isEmpty ? 0 : screenshotOverlap(images.last, next);
    if (images.isNotEmpty && overlap == 0) throw const FormatException();
    offsets.add(height - overlap);
    images.add(next);
    height += next.height - overlap;
    if (height > 16384) throw const FormatException();
  }
  final out = img.Image(
    width: images.first.width,
    height: height,
    numChannels: 4,
  );
  for (final (i, image) in images.indexed) {
    img.compositeImage(
      out,
      image,
      dstY: offsets[i],
      blend: img.BlendMode.direct,
    );
  }
  File(request.output).writeAsBytesSync(img.encodePng(out, level: 3));
}
