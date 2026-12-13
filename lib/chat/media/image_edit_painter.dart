part of 'image_edit_view.dart';

/// Render each filter once in source coordinates. A stroke samples the
/// texture along its path, so a long drag never re-filters the full photo.
ui.ImageShader _maskShader(ui.Image source, _MaskStyle style) {
  final mosaic = style == _MaskStyle.mosaic;
  final edge = math.max(source.width, source.height);
  final scale = mosaic ? math.max(8.0, edge / 64) : math.max(1.0, edge / 640);
  final width = math.max(1, (source.width / scale).round());
  final height = math.max(1, (source.height / scale).round());
  final bounds = Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..drawColor(Colors.white, BlendMode.src);
  if (!mosaic) {
    canvas.saveLayer(
      bounds,
      Paint()
        ..imageFilter = ui.ImageFilter.blur(
          sigmaX: 8,
          sigmaY: 8,
          tileMode: TileMode.clamp,
        ),
    );
  }
  canvas.drawImageRect(
    source,
    Rect.fromLTWH(0, 0, source.width.toDouble(), source.height.toDouble()),
    bounds,
    Paint()..filterQuality = FilterQuality.medium,
  );
  if (!mosaic) canvas.restore();
  final picture = recorder.endRecording();
  final texture = picture.toImageSync(width, height);
  picture.dispose();
  final shader = ui.ImageShader(
    texture,
    TileMode.clamp,
    TileMode.clamp,
    Matrix4.diagonal3Values(
      source.width / width,
      source.height / height,
      1,
    ).storage,
    filterQuality: mosaic ? FilterQuality.none : FilterQuality.low,
  );
  texture.dispose();
  return shader;
}

/// The preview and export use the same coordinates, stroke widths, filters
/// and text layout. Never let a filter sample the original over a solid mask.
void _paintPhoto(Canvas canvas, ui.Image image, List<_ImageMark> marks) {
  final size = Size(image.width.toDouble(), image.height.toDouble());
  canvas.save();
  canvas.clipRect(Offset.zero & size);
  canvas.drawImage(
    image,
    Offset.zero,
    Paint()..filterQuality = FilterQuality.medium,
  );
  for (final mark in marks) {
    if (!mark.solidMask) mark.paint(canvas, size);
  }
  for (final mark in marks) {
    if (mark.solidMask) mark.paint(canvas, size);
  }
  canvas.restore();
}

sealed class _ImageMark {
  bool get solidMask => false;
  List<Offset> get handles => const [];
  Rect bounds(Size size);
  bool hit(Offset point, double tolerance, Size size) =>
      bounds(size).inflate(tolerance).contains(point);
  _ImageMark shifted(Offset delta);
  void paint(Canvas canvas, Size size);
}

class _Stroke extends _ImageMark {
  _Stroke({
    required this.tool,
    required this.color,
    required this.width,
    required this.points,
    required this.ellipse,
    required this.region,
    required this.shader,
  });

  final _EditTool tool;
  final Color color;
  final double width;
  final List<Offset> points;
  final ui.ImageShader? shader;
  final bool ellipse;
  final bool region;
  bool get hasEndpoints =>
      region || tool == _EditTool.rectangle || tool == _EditTool.arrow;

  @override
  List<Offset> get handles =>
      hasEndpoints && points.length > 1 ? points : const [];

  @override
  Rect bounds(Size size) {
    var rect = Rect.fromPoints(points.first, points.last);
    if (!hasEndpoints) {
      for (final point in points) {
        rect = rect.expandToInclude(Rect.fromPoints(point, point));
      }
    }
    return region ? rect : rect.inflate(width / 2);
  }

  @override
  bool hit(Offset point, double tolerance, Size size) {
    if (!super.hit(point, tolerance, size)) return false;
    if (region || tool == _EditTool.rectangle || points.length == 1) {
      return true;
    }
    for (var i = 1; i < points.length; i++) {
      final line = points[i] - points[i - 1];
      final toPoint = point - points[i - 1];
      final fraction = line.distanceSquared == 0
          ? 0.0
          : ((line.dx * toPoint.dx + line.dy * toPoint.dy) /
                    line.distanceSquared)
                .clamp(0.0, 1.0);
      if ((toPoint - line * fraction).distance <= width / 2 + tolerance) {
        return true;
      }
    }
    return false;
  }

  _Stroke _copy(List<Offset> next) => _Stroke(
    tool: tool,
    color: color,
    width: width,
    points: next,
    shader: shader,
    ellipse: ellipse,
    region: region,
  );

  _Stroke withHandle(int index, Offset position) =>
      _copy(List.of(points)..[index] = position);

  @override
  _Stroke shifted(Offset delta) =>
      _copy([for (final point in points) point + delta]);

  @override
  bool get solidMask => tool == _EditTool.mask && shader == null;

  @override
  void paint(Canvas canvas, Size size) {
    final ink = Paint()
      ..color = color
      ..shader = shader
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final start = points.first;
    final end = points.last;
    if (points.length == 1) {
      canvas.drawCircle(start, width / 2, ink);
      return;
    }
    if (region) {
      canvas.drawRect(Rect.fromPoints(start, end), ink);
      return;
    }
    ink.style = PaintingStyle.stroke;
    if (ellipse) {
      canvas.drawOval(Rect.fromPoints(start, end), ink);
      return;
    }
    if (tool == _EditTool.rectangle) {
      canvas.drawRect(Rect.fromPoints(start, end), ink);
      return;
    }
    if (tool == _EditTool.arrow) {
      final delta = end - start;
      final head = math.min(width * 4.5, delta.distance * 0.45);
      final path = Path()
        ..moveTo(start.dx, start.dy)
        ..lineTo(end.dx, end.dy);
      for (final angle in [-0.55, 0.55]) {
        final tip = end - Offset.fromDirection(delta.direction + angle, head);
        path.moveTo(end.dx, end.dy);
        path.lineTo(tip.dx, tip.dy);
      }
      canvas.drawPath(path, ink);
      return;
    }
    canvas.drawPath(Path()..addPolygon(points, false), ink);
  }
}

class _TextLabel extends _ImageMark {
  _TextLabel({
    required this.text,
    required this.style,
    required this.position,
    required this.size,
    required this.color,
    required this.turns,
    required this.watermark,
  });

  final String text;
  final TextStyle style;
  final Offset position;
  final double size;
  final Color color;
  final int turns;
  final bool watermark;

  @override
  _TextLabel shifted(Offset delta) => _TextLabel(
    text: text,
    style: style,
    position: position + delta,
    size: size,
    color: color,
    turns: turns,
    watermark: watermark,
  );

  @override
  Rect bounds(Size imageSize) => _layout(null, imageSize);

  @override
  void paint(Canvas canvas, Size imageSize) => _layout(canvas, imageSize);

  Rect _layout(Canvas? canvas, Size imageSize) {
    // Text added after a rotation starts upright in the current view.
    final transform = Matrix4.identity()
      ..translateByDouble(position.dx, position.dy, 0, 1)
      ..rotateZ(-turns * math.pi / 2);
    final bounds = MatrixUtils.transformRect(
      Matrix4.rotationZ(turns * math.pi / 2),
      (Offset.zero & imageSize).shift(-position),
    );
    final padding = size / 4;
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: style.copyWith(
          color: watermark ? color.withValues(alpha: 0.34) : color,
          fontSize: size,
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 4,
    )..layout(maxWidth: math.max(1, bounds.width - 2 * padding));
    final origin = Offset(
      math.max(
        bounds.left + padding,
        math.min(0.0, bounds.right - padding - painter.width),
      ),
      math.max(
        bounds.top + padding,
        math.min(0.0, bounds.bottom - padding - painter.height),
      ),
    );
    final box = (origin & painter.size).inflate(padding);
    if (canvas != null) {
      canvas.save();
      canvas.transform(transform.storage);
      if (watermark) {
        final dx = math.max(painter.width + 2 * size, bounds.width / 12);
        final dy = math.max(painter.height + size * 2, bounds.height / 28);
        for (
          var row = ((bounds.top - box.center.dy) / dy).floor();
          row <= ((bounds.bottom - box.center.dy) / dy).ceil();
          row++
        ) {
          final x = box.center.dx + (row.isOdd ? dx / 2 : 0);
          for (
            var col = ((bounds.left - x) / dx).floor();
            col <= ((bounds.right - x) / dx).ceil();
            col++
          ) {
            canvas.save();
            canvas.translate(x + col * dx, box.center.dy + row * dy);
            canvas.rotate(-math.pi / 8);
            painter.paint(
              canvas,
              Offset(-painter.width / 2, -painter.height / 2),
            );
            canvas.restore();
          }
        }
      } else {
        canvas.drawRRect(
          RRect.fromRectAndRadius(box, Radius.circular(padding)),
          Paint()
            ..color = color == Colors.black ? Colors.white70 : Colors.black54,
        );
        painter.paint(canvas, origin);
      }
      canvas.restore();
    }
    painter.dispose();
    return MatrixUtils.transformRect(transform, box);
  }
}

class _NumberMark extends _ImageMark {
  _NumberMark(
    this.position,
    this.radius,
    this.color,
    this.number,
    this.turns,
    this.style,
  );
  final TextStyle style;
  final Offset position;
  final double radius;
  final Color color;
  final int number;
  final int turns;

  @override
  Rect bounds(Size size) => Rect.fromCircle(center: position, radius: radius);

  @override
  _NumberMark shifted(Offset delta) =>
      _NumberMark(position + delta, radius, color, number, turns, style);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(position.dx, position.dy);
    canvas.rotate(-turns * math.pi / 2);
    final ink = color.computeLuminance() > 0.4 ? Colors.black : Colors.white;
    canvas.drawCircle(Offset.zero, radius, Paint()..color = ink);
    canvas.drawCircle(Offset.zero, radius * 0.9, Paint()..color = color);
    final painter = TextPainter(
      text: TextSpan(
        text: '$number',
        style: style.copyWith(
          fontSize: radius * (number < 10 ? 1.18 : 0.85),
          color: ink,
          fontWeight: FontWeight.w700,
          height: 1,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(canvas, -painter.size.center(Offset.zero));
    painter.dispose();
    canvas.restore();
  }
}

class _ImageEditPainter extends CustomPainter {
  _ImageEditPainter({
    required this.image,
    required this.rect,
    required this.crop,
    required this.showHandles,
    required this.marks,
    required this.selected,
    required this.avatar,
  });

  final ui.Image image;
  final Rect rect;
  final Rect crop;
  final bool showHandles;
  final List<_ImageMark> marks;
  final _ImageMark? selected;
  final bool avatar;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(rect.left, rect.top);
    canvas.scale(rect.width / image.width, rect.height / image.height);
    _paintPhoto(canvas, image, marks);
    canvas.restore();
    final overlay = Path()..addRect(Offset.zero & size);
    if (avatar) {
      overlay.addOval(crop);
    } else {
      overlay.addRect(crop);
    }
    canvas.drawPath(
      overlay..fillType = PathFillType.evenOdd,
      Paint()..color = Colors.black.withValues(alpha: 0.45),
    );
    if (selected case final mark?) {
      final scale = rect.width / image.width;
      final selection = mark.bounds(
        Size(image.width.toDouble(), image.height.toDouble()),
      );
      final frame = Rect.fromPoints(
        rect.topLeft + selection.topLeft * scale,
        rect.topLeft + selection.bottomRight * scale,
      ).inflate(3);
      canvas.drawRect(
        frame,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = Colors.black45,
      );
      canvas.drawRect(
        frame,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = Colors.white,
      );
      for (final grip in mark.handles) {
        final center = rect.topLeft + grip * scale;
        canvas.drawCircle(center, 6, Paint()..color = Colors.white);
        canvas.drawCircle(center, 4, Paint()..color = AppTheme.brand);
      }
    }
    if (!showHandles) return;
    final border = Paint()
      ..color = Colors.white
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    if (avatar) {
      canvas.drawOval(crop, border);
    } else {
      canvas.drawRect(crop, border);
    }
    final handle = Paint()..color = Colors.white;
    for (final p in [
      crop.topLeft,
      crop.topRight,
      crop.bottomLeft,
      crop.bottomRight,
    ]) {
      canvas.drawCircle(p, 5, handle);
    }
  }

  @override
  bool shouldRepaint(covariant _ImageEditPainter oldDelegate) => true;
}
