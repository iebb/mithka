import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerScrollEvent, kPrimaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as image_lib;
import 'package:mithka/l10n/app_localizations.dart';
import 'package:path_provider/path_provider.dart';
import '../../components/app_dialog.dart';
import '../../components/app_icons.dart';
import '../../components/app_interactive_surface.dart';
import '../../components/settings_window_chrome.dart';
import '../../components/toast.dart';
import '../../components/ui_components.dart';
import '../../platform/image_text_recognition.dart';
import '../../theme/app_theme.dart';

part 'image_edit_painter.dart';
part 'image_edit_controls.dart';

typedef _EditSnapshot = ({List<_ImageMark> marks, Rect crop, int turns});

enum _EditTool {
  move(HeroAppIcons.cursor, AppStringKeys.imageEditMove),
  crop(HeroAppIcons.crop, AppStringKeys.imageEditCrop),
  draw(HeroAppIcons.pen, AppStringKeys.imageEditBrush),
  arrow(HeroAppIcons.arrowUpRight, AppStringKeys.imageEditArrow),
  rectangle(HeroAppIcons.square, AppStringKeys.imageEditRectangle),
  text(HeroAppIcons.font, AppStringKeys.imageEditTextTool),
  number(HeroAppIcons.hashtag, AppStringKeys.imageEditNumber),
  mask(HeroAppIcons.eyeSlash, AppStringKeys.imageEditObscure);

  const _EditTool(this.icon, this.label);
  final AppIconData icon;
  final String label;
}

enum _MaskStyle {
  solid(AppStringKeys.imageEditSolid),
  mosaic(AppStringKeys.imageEditMosaic),
  blur(AppStringKeys.chatWallpaperBlur);

  const _MaskStyle(this.label);
  final String label;
}

enum _CropDrag { none, move, topLeft, topRight, bottomLeft, bottomRight }

@visibleForTesting
Uint8List encodeEditedPhotoJpeg(
  ByteData rgbaData, {
  required int width,
  required int height,
  int quality = 88,
}) {
  final image = image_lib.Image.fromBytes(
    width: width,
    height: height,
    bytes: rgbaData.buffer,
    bytesOffset: rgbaData.offsetInBytes,
    numChannels: 4,
    order: image_lib.ChannelOrder.rgba,
  );
  return Uint8List.fromList(
    image_lib.encodeJpg(
      image,
      quality: quality,
      chroma: image_lib.JpegChroma.yuv420,
    ),
  );
}

Uint8List _encodePhoto(
  ({ByteData data, int width, int height, int quality}) input,
) => encodeEditedPhotoJpeg(
  input.data,
  width: input.width,
  height: input.height,
  quality: input.quality,
);

class ImageEditResult {
  const ImageEditResult({
    required this.path,
    required this.width,
    required this.height,
    this.caption = '',
  });

  final String path;
  final int width;
  final int height;
  final String caption;
}

class ImageEditView extends StatefulWidget {
  const ImageEditView({
    super.key,
    required this.sourcePath,
    this.avatar = false,
    this.initialCaption = '',
    this.showCaption = true,
    this.jpegOutputSize,
  });

  final String sourcePath;
  final bool avatar;
  final String initialCaption;
  final bool showCaption;

  /// Render a centered cover crop directly to the requested JPEG dimensions.
  /// Normal chat edits retain the source resolution and PNG support.
  final ({int width, int height})? jpegOutputSize;

  @override
  State<ImageEditView> createState() => _ImageEditViewState();
}

class _ImageEditViewState extends State<ImageEditView> {
  int _quarterTurns = 0;
  ui.Image? _image;
  Rect? _crop;
  Rect? _imageRect;
  late _EditTool _tool = widget.avatar ? _EditTool.crop : _EditTool.move;
  final _undoStack = <_EditSnapshot>[];
  final _redoStack = <_EditSnapshot>[];
  _EditSnapshot? _beforeGesture;
  int? _selection;
  int? _handle;
  bool _ellipse = false;
  bool _watermark = false;
  bool _highlighter = false;
  bool _region = false;
  final _pointers = <int, Offset>{};
  bool _pinching = false;
  double _zoom = 1;
  Offset _pan = Offset.zero;
  Size _viewport = Size.zero;
  final _canvasFocus = FocusNode();
  final _captionFocus = FocusNode();
  _CropDrag _drag = _CropDrag.none;
  Offset? _lastImagePoint;
  final _marks = <_ImageMark>[];
  final _shaders = <_MaskStyle, ui.ImageShader>{};
  _MaskStyle _maskStyle = _MaskStyle.solid;
  Color _ink = AppTheme.tagRed;
  double _textSize = 22;
  final _captionController = TextEditingController();
  _Stroke? _activeStroke;
  double _drawSize = 4;
  double _maskSize = 34;
  bool _saving = false;
  bool _lossless = false;
  bool _loadFailed = false;

  @override
  void dispose() {
    for (final shader in _shaders.values) {
      shader.dispose();
    }
    _image?.dispose();
    _captionController.dispose();
    _captionFocus.dispose();
    _canvasFocus.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _captionController.text = widget.initialCaption;
    _load();
  }

  Future<void> _load() async {
    final ui.Image image;
    try {
      final bytes = await File(widget.sourcePath).readAsBytes();
      final target = widget.jpegOutputSize;
      if (target == null) {
        _lossless = !widget.avatar && image_lib.PngDecoder().isValidFile(bytes);
        image = await decodeImageFromList(bytes);
      } else {
        // Retain enough detail for a 4:3 camera frame in either orientation
        // without keeping a full sensor-sized bitmap alive during export.
        final maxEdge = (math.max(target.width, target.height) * 4 / 3).ceil();
        final codec = await ui.instantiateImageCodecWithSize(
          await ui.ImmutableBuffer.fromUint8List(bytes),
          getTargetSize: (width, height) {
            if (math.max(width, height) <= maxEdge) {
              return const ui.TargetImageSize();
            }
            return width > height
                ? ui.TargetImageSize(width: maxEdge)
                : ui.TargetImageSize(height: maxEdge);
          },
        );
        try {
          image = (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
      }
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
      return;
    }
    if (!mounted) {
      image.dispose();
      return;
    }
    final crop = _defaultCrop(image);
    setState(() {
      _image = image;
      _crop = crop;
    });
  }

  Rect _defaultCrop(ui.Image image) {
    final full = Rect.fromLTWH(
      0,
      0,
      image.width.toDouble(),
      image.height.toDouble(),
    );
    if (!widget.avatar) return full;
    final side = math.min(full.width, full.height);
    return Rect.fromLTWH(
      (full.width - side) / 2,
      (full.height - side) / 2,
      side,
      side,
    );
  }

  Rect _fitRect(Size box) {
    final image = _image;
    if (image == null) return Rect.zero;
    final iw = image.width.toDouble();
    final ih = image.height.toDouble();
    final scale = math.min(box.width / iw, box.height / ih) * _zoom;
    final w = iw * scale;
    final h = ih * scale;
    final dx = math.max(0.0, (w - box.width) / 2);
    final dy = math.max(0.0, (h - box.height) / 2);
    _pan = Offset(_pan.dx.clamp(-dx, dx), _pan.dy.clamp(-dy, dy));
    return Rect.fromCenter(
      center: box.center(Offset.zero) + _pan,
      width: w,
      height: h,
    );
  }

  Offset _toImagePoint(Offset local) {
    final rect = _imageRect!;
    final image = _image!;
    // A stroke that leaves the photo still reaches its edge.
    return Offset(
      ((local.dx - rect.left) / rect.width).clamp(0.0, 1.0) * image.width,
      ((local.dy - rect.top) / rect.height).clamp(0.0, 1.0) * image.height,
    );
  }

  Offset _toScreenPoint(Offset point) {
    final rect = _imageRect!;
    final image = _image!;
    return Offset(
      rect.left + point.dx / image.width * rect.width,
      rect.top + point.dy / image.height * rect.height,
    );
  }

  Rect _toScreenRect(Rect rect) {
    final a = _toScreenPoint(rect.topLeft);
    final b = _toScreenPoint(rect.bottomRight);
    return Rect.fromPoints(a, b);
  }

  double get _pixelScale => _image!.width / _imageRect!.width;
  Size get _sourceSize =>
      Size(_image!.width.toDouble(), _image!.height.toDouble());
  _ImageMark? get _selected => _selection == null ? null : _marks[_selection!];

  void _zoomAt(double factor, Offset from, Offset to) {
    final next = (_zoom * factor).clamp(1.0, 8.0);
    final center = _viewport.center(Offset.zero);
    setState(() {
      _pan = to - center - (from - center - _pan) * (next / _zoom);
      _zoom = next;
    });
  }

  void _resetZoom() {
    _zoom = 1;
    _pan = Offset.zero;
  }

  void _pointerDown(PointerDownEvent event) {
    if (_saving || event.buttons & kPrimaryButton == 0) return;
    _canvasFocus.requestFocus();
    final local = event.localPosition;
    _pointers[event.pointer] = local;
    if (_pointers.length > 1) {
      _pinching = true;
      _finishGesture(cancel: true);
      return;
    }
    if (!_imageRect!.contains(local)) {
      if (_tool == _EditTool.move) setState(() => _selection = null);
      return;
    }
    final point = _toImagePoint(local);
    _beforeGesture = _snapshot();
    _lastImagePoint = point;
    switch (_tool) {
      case _EditTool.move:
        final tolerance = _pixelScale * 11;
        final handles = _selected?.handles ?? const <Offset>[];
        for (var i = 0; i < handles.length; i++) {
          if ((point - handles[i]).distance < tolerance) {
            _handle = i;
            return;
          }
        }
        final index = _marks.lastIndexWhere(
          (mark) => mark.hit(point, tolerance, _sourceSize),
        );
        setState(() => _selection = index < 0 ? null : index);
        return;
      case _EditTool.crop:
        _drag = _hitCrop(local);
        return;
      case _EditTool.text:
      case _EditTool.number:
        // A second finger may turn this tap into a zoom.
        return;
      default:
        break;
    }
    final mask = _tool == _EditTool.mask ? _maskStyle : null;
    final highlighter = _tool == _EditTool.draw && _highlighter;
    final stroke = _Stroke(
      tool: _tool,
      color: mask != null
          ? Colors.black
          : highlighter
          ? _ink.withValues(alpha: 0.42)
          : _ink,
      width:
          (mask != null
              ? _maskSize
              : highlighter
              ? _drawSize * 4
              : _drawSize) *
          _pixelScale,
      shader: mask == null || mask == _MaskStyle.solid
          ? null
          : _shaders.putIfAbsent(mask, () => _maskShader(_image!, mask)),
      ellipse: _tool == _EditTool.rectangle && _ellipse,
      region: mask != null && _region,
      points: [point],
    );
    _activeStroke = stroke;
    setState(() => _marks.add(stroke));
  }

  void _pointerMove(PointerMoveEvent event) {
    final previous = _pointers[event.pointer];
    if (previous == null || _saving || _imageRect!.isEmpty) return;
    final local = event.localPosition;
    _pointers[event.pointer] = local;
    if (_pinching) {
      if (_pointers.length != 2) return;
      final other = _pointers.entries
          .firstWhere((e) => e.key != event.pointer)
          .value;
      final oldDistance = (previous - other).distance;
      if (oldDistance > 0) {
        _zoomAt(
          (local - other).distance / oldDistance,
          (previous + other) / 2,
          (local + other) / 2,
        );
      }
      return;
    }
    final last = _lastImagePoint;
    if (last == null) return;
    final point = _toImagePoint(local);
    _lastImagePoint = point;
    if (_tool == _EditTool.move) {
      final index = _selection;
      if (index == null) {
        _zoomAt(1, previous, local);
      } else {
        setState(() {
          final mark = _marks[index];
          if (_handle != null && mark is _Stroke) {
            _marks[index] = mark.withHandle(_handle!, point);
          } else {
            final center = mark.bounds(_sourceSize).center;
            final next = center + point - last;
            final bounded = Offset(
              next.dx.clamp(0.0, _sourceSize.width),
              next.dy.clamp(0.0, _sourceSize.height),
            );
            _marks[index] = mark.shifted(bounded - center);
          }
        });
      }
      return;
    }
    if (_tool == _EditTool.crop) {
      if (_drag != _CropDrag.none) _updateCrop(point - last);
      return;
    }
    final active = _activeStroke;
    if (active == null) return;
    setState(() {
      if (active.hasEndpoints) active.points.length = 1;
      active.points.add(point);
    });
  }

  void _pointerUp(PointerEvent event) {
    if (_pointers.remove(event.pointer) == null) return;
    if (_pointers.isNotEmpty) return;
    final cancelled = _pinching || event is PointerCancelEvent;
    _pinching = false;
    final point = _lastImagePoint;
    if (!cancelled && point != null && _tool == _EditTool.number) {
      final number =
          _marks.whereType<_NumberMark>().fold(
            0,
            (n, mark) => math.max(n, mark.number),
          ) +
          1;
      _marks.add(
        _NumberMark(
          point,
          _textSize * _pixelScale * 0.78,
          _ink,
          number,
          _quarterTurns,
          Theme.of(context).textTheme.bodyMedium!,
        ),
      );
    }
    _finishGesture(cancel: cancelled);
    if (!cancelled && point != null && _tool == _EditTool.text) {
      unawaited(_addText(point, _textSize * _pixelScale));
    }
  }

  void _finishGesture({bool cancel = false}) {
    final before = _beforeGesture;
    final stroke = _activeStroke;
    if (stroke != null && stroke.hasEndpoints && stroke.points.length == 1) {
      _marks.removeLast();
    }
    _beforeGesture = null;
    _lastImagePoint = null;
    _activeStroke = null;
    _handle = null;
    _drag = _CropDrag.none;
    if (before == null) return;
    setState(() {
      if (cancel) {
        _restore(before);
      } else if (before.crop != _crop || !listEquals(before.marks, _marks)) {
        _remember(before);
      }
    });
  }

  _CropDrag _hitCrop(Offset local) {
    final crop = _crop;
    if (crop == null || _imageRect == null) return _CropDrag.none;
    final screen = _toScreenRect(crop);
    const hit = 28.0;
    if ((local - screen.topLeft).distance <= hit) return _CropDrag.topLeft;
    if ((local - screen.topRight).distance <= hit) return _CropDrag.topRight;
    if ((local - screen.bottomLeft).distance <= hit) {
      return _CropDrag.bottomLeft;
    }
    if ((local - screen.bottomRight).distance <= hit) {
      return _CropDrag.bottomRight;
    }
    return screen.contains(local) ? _CropDrag.move : _CropDrag.none;
  }

  void _updateCrop(Offset delta) {
    final image = _image;
    final crop = _crop;
    if (image == null || crop == null) return;
    final bounds = Rect.fromLTWH(
      0,
      0,
      image.width.toDouble(),
      image.height.toDouble(),
    );
    final minSide = math.min(90.0, bounds.shortestSide / 2);
    var next = crop;
    switch (_drag) {
      case _CropDrag.move:
        next = crop.shift(delta);
        next = next.shift(
          Offset(
            next.left < bounds.left
                ? bounds.left - next.left
                : next.right > bounds.right
                ? bounds.right - next.right
                : 0,
            next.top < bounds.top
                ? bounds.top - next.top
                : next.bottom > bounds.bottom
                ? bounds.bottom - next.bottom
                : 0,
          ),
        );
      case _CropDrag.topLeft:
        next = Rect.fromLTRB(
          crop.left + delta.dx,
          crop.top + delta.dy,
          crop.right,
          crop.bottom,
        );
      case _CropDrag.topRight:
        next = Rect.fromLTRB(
          crop.left,
          crop.top + delta.dy,
          crop.right + delta.dx,
          crop.bottom,
        );
      case _CropDrag.bottomLeft:
        next = Rect.fromLTRB(
          crop.left + delta.dx,
          crop.top,
          crop.right,
          crop.bottom + delta.dy,
        );
      case _CropDrag.bottomRight:
        next = Rect.fromLTRB(
          crop.left,
          crop.top,
          crop.right + delta.dx,
          crop.bottom + delta.dy,
        );
      case _CropDrag.none:
        return;
    }

    if (_drag != _CropDrag.move && widget.avatar) {
      final side = math.max(
        minSide,
        math.min(next.width.abs(), next.height.abs()),
      );
      next = switch (_drag) {
        _CropDrag.topLeft => Rect.fromLTRB(
          crop.right - side,
          crop.bottom - side,
          crop.right,
          crop.bottom,
        ),
        _CropDrag.topRight => Rect.fromLTRB(
          crop.left,
          crop.bottom - side,
          crop.left + side,
          crop.bottom,
        ),
        _CropDrag.bottomLeft => Rect.fromLTRB(
          crop.right - side,
          crop.top,
          crop.right,
          crop.top + side,
        ),
        _CropDrag.bottomRight => Rect.fromLTWH(crop.left, crop.top, side, side),
        _ => next,
      };
    }

    if (next.width < minSide || next.height < minSide) return;
    next = Rect.fromLTRB(
      next.left.clamp(bounds.left, bounds.right - minSide),
      next.top.clamp(bounds.top, bounds.bottom - minSide),
      next.right.clamp(bounds.left + minSide, bounds.right),
      next.bottom.clamp(bounds.top + minSide, bounds.bottom),
    );
    if (widget.avatar) {
      final side = math.min(next.width, next.height);
      next = Rect.fromLTWH(next.left, next.top, side, side);
      if (next.right > bounds.right) {
        next = next.shift(Offset(bounds.right - next.right, 0));
      }
      if (next.bottom > bounds.bottom) {
        next = next.shift(Offset(0, bounds.bottom - next.bottom));
      }
    }
    setState(() => _crop = next);
  }

  Future<void> _autoMask() async {
    final source = _image;
    if (source == null || _saving || _beforeGesture != null) return;
    setState(() => _saving = true);
    try {
      final lines = await ImageTextRecognition.readFile(widget.sourcePath);
      if (!mounted) return;
      final full = _defaultCrop(source);
      final regions = <_Stroke>[];
      for (final line in lines) {
        if (!ImageTextRecognition.isSensitive(line.text)) continue;
        final box = line.bounds;
        final rect = Rect.fromLTRB(
          box.left * full.width,
          box.top * full.height,
          box.right * full.width,
          box.bottom * full.height,
        );
        if (rect.isEmpty || !rect.overlaps(_crop!)) continue;
        final padded = rect
            .inflate(math.max(3.0, rect.height * 0.16))
            .intersect(full);
        regions.add(
          _Stroke(
            tool: _EditTool.mask,
            color: Colors.black,
            width: 1,
            points: [padded.topLeft, padded.bottomRight],
            ellipse: false,
            region: true,
            shader: null,
          ),
        );
      }
      if (regions.isEmpty) {
        showToast(context, AppStringKeys.imageMaskNone);
        return;
      }
      setState(() {
        _remember(_snapshot());
        _marks.addAll(regions);
        _selection = null;
        _tool = _EditTool.move;
      });
      showToast(
        context,
        AppStringKeys.imageMaskReview,
        visibleFor: const Duration(seconds: 4),
      );
    } catch (_) {
      if (mounted) showToast(context, AppStringKeys.imageScanFailed);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _done() async {
    final image = _image;
    final crop = _crop;
    if (image == null || crop == null || _saving || _beforeGesture != null) {
      return;
    }
    setState(() => _saving = true);
    try {
      final width = math.max(1, crop.width.round());
      final height = math.max(1, crop.height.round());
      final target = widget.jpegOutputSize;
      final outW = target?.width ?? (_quarterTurns.isOdd ? height : width);
      final outH = target?.height ?? (_quarterTurns.isOdd ? width : height);
      final cover = math.max(
        outW / (_quarterTurns.isOdd ? crop.height : crop.width),
        outH / (_quarterTurns.isOdd ? crop.width : crop.height),
      );
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)
        ..translate(outW / 2, outH / 2)
        ..rotate(_quarterTurns * math.pi / 2)
        ..scale(
          target == null ? width / crop.width : cover,
          target == null ? height / crop.height : cover,
        )
        ..translate(-crop.center.dx, -crop.center.dy);
      _paintPhoto(canvas, image, _marks);
      final picture = recorder.endRecording();
      final out = await picture.toImage(outW, outH);
      picture.dispose();
      final ByteData? data;
      try {
        data = await out.toByteData(
          format: _lossless
              ? ui.ImageByteFormat.png
              : ui.ImageByteFormat.rawRgba,
        );
      } finally {
        out.dispose();
      }
      if (data == null) {
        if (mounted) showToast(context, AppStringKeys.editProfileSaveFailed);
        return;
      }
      final dir = await getTemporaryDirectory();
      final file = File(
        '${dir.path}/mithka_edit_${DateTime.now().microsecondsSinceEpoch}.${_lossless ? 'png' : 'jpg'}',
      );
      // Full-size captures can take several frames to encode.
      final encoded = _lossless
          ? Uint8List.sublistView(data)
          : await compute(_encodePhoto, (
              data: data,
              width: outW,
              height: outH,
              quality: widget.avatar || target != null ? 90 : 88,
            ));
      await file.writeAsBytes(encoded, flush: true);
      if (!mounted || ModalRoute.of(context)?.isCurrent == false) {
        await file.delete();
        return;
      }
      if (widget.avatar) {
        Navigator.of(context).pop(file.path);
      } else {
        Navigator.of(context).pop(
          ImageEditResult(
            path: file.path,
            width: outW,
            height: outH,
            caption: _captionController.text.trim(),
          ),
        );
      }
    } catch (_) {
      if (mounted) showToast(context, AppStringKeys.editProfileSaveFailed);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // Finished marks are immutable. Snapshots share their geometry and filters.
  _EditSnapshot _snapshot() =>
      (marks: List.of(_marks), crop: _crop!, turns: _quarterTurns);

  void _restore(_EditSnapshot frame) {
    _marks
      ..clear()
      ..addAll(frame.marks);
    _crop = frame.crop;
    if (_quarterTurns != frame.turns) _resetZoom();
    _quarterTurns = frame.turns;
    _selection = null;
  }

  void _remember(_EditSnapshot before) {
    _undoStack.add(before);
    if (_undoStack.length > 80) _undoStack.removeAt(0);
    _redoStack.clear();
  }

  void _commit(VoidCallback action) {
    if (_image == null || _saving || _beforeGesture != null) return;
    setState(() {
      _remember(_snapshot());
      action();
    });
  }

  void _history({bool redo = false}) {
    final from = redo ? _redoStack : _undoStack;
    final to = redo ? _undoStack : _redoStack;
    if (from.isEmpty || _saving || _beforeGesture != null) return;
    setState(() {
      to.add(_snapshot());
      _restore(from.removeLast());
    });
  }

  void _removeSelection() {
    if (_selection == null) return;
    _commit(() {
      _marks.removeAt(_selection!);
      _selection = null;
    });
  }

  void _resetCrop() {
    if (_image == null) return;
    final full = _defaultCrop(_image!);
    if (_crop != full) _commit(() => _crop = full);
    setState(_resetZoom);
  }

  void _rotateRight() => _commit(() {
    _quarterTurns = (_quarterTurns + 1) % 4;
    _resetZoom();
  });

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        _captionFocus.hasFocus ||
        _saving ||
        _beforeGesture != null) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    final command = keyboard.isControlPressed || keyboard.isMetaPressed;
    final key = event.logicalKey;
    if (command &&
        (key == LogicalKeyboardKey.keyZ || key == LogicalKeyboardKey.keyY)) {
      _history(redo: key == LogicalKeyboardKey.keyY || keyboard.isShiftPressed);
    } else if (_selection != null &&
        (key == LogicalKeyboardKey.delete ||
            key == LogicalKeyboardKey.backspace)) {
      _removeSelection();
    } else if (key == LogicalKeyboardKey.escape) {
      if (_selection == null) {
        unawaited(Navigator.of(context).maybePop());
      } else {
        setState(() => _selection = null);
      }
    } else if (command && key == LogicalKeyboardKey.digit0) {
      setState(_resetZoom);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Future<void> _addText(
    Offset point,
    double size, {
    _TextLabel? editing,
  }) async {
    final watermark = editing?.watermark ?? _watermark;
    final text = await showAppTextEntryDialog(
      context,
      title: AppStrings.t(
        watermark
            ? AppStringKeys.imageWatermark
            : editing == null
            ? AppStringKeys.imageEditAddText
            : AppStringKeys.messageActionEdit,
      ),
      actionLabel: AppStrings.t(
        editing == null
            ? AppStringKeys.imageEditAdd
            : AppStringKeys.addMembersDone,
      ),
      initial: editing?.text ?? '',
      hint: AppStrings.t(AppStringKeys.imageEditCaptionInputPlaceholder),
      maxLines: 3,
      allowEmpty: false,
    );
    if (!mounted ||
        text == null ||
        text.trim().isEmpty ||
        text == editing?.text) {
      return;
    }
    final label = _TextLabel(
      text: text.trim(),
      style: Theme.of(context).textTheme.bodyMedium!,
      position: point,
      size: size,
      color: editing?.color ?? _ink,
      turns: editing?.turns ?? _quarterTurns,
      watermark: watermark,
    );
    _commit(() {
      if (editing == null) {
        _marks.add(label);
      } else {
        _marks[_marks.indexOf(editing)] = label;
      }
    });
  }

  Widget _canvas(ui.Image image) => RotatedBox(
    quarterTurns: _quarterTurns,
    child: LayoutBuilder(
      builder: (context, constraints) {
        _viewport = constraints.biggest;
        final rect = _imageRect = _fitRect(_viewport);
        return ClipRect(
          child: MouseRegion(
            cursor: _tool == _EditTool.move
                ? SystemMouseCursors.grab
                : _tool == _EditTool.text
                ? SystemMouseCursors.text
                : SystemMouseCursors.precise,
            child: Listener(
              key: const ValueKey('imageEditCanvas'),
              behavior: HitTestBehavior.opaque,
              onPointerDown: _pointerDown,
              onPointerMove: _pointerMove,
              onPointerUp: _pointerUp,
              onPointerCancel: _pointerUp,
              onPointerSignal: (event) {
                if (event is PointerScrollEvent && _pointers.isEmpty) {
                  _zoomAt(
                    math.exp(-event.scrollDelta.dy * 0.002),
                    event.localPosition,
                    event.localPosition,
                  );
                }
              },
              child: CustomPaint(
                size: Size.infinite,
                painter: _ImageEditPainter(
                  image: image,
                  rect: rect,
                  crop: _toScreenRect(_crop!),
                  showHandles: _tool == _EditTool.crop,
                  marks: _marks,
                  selected: _selected,
                  avatar: widget.avatar,
                ),
              ),
            ),
          ),
        );
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: true,
      focusNode: _canvasFocus,
      onKeyEvent: _key,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Column(
            children: [
              _topBar(),
              Expanded(
                child: _loadFailed
                    ? Center(
                        child: Text(
                          AppStrings.t(
                            AppStringKeys.composerOpenAttachmentFailed,
                            {
                              'value1': AppStrings.t(
                                AppStringKeys.composerImage,
                              ),
                            },
                          ),
                          style: const TextStyle(color: Colors.white),
                        ),
                      )
                    : _image == null
                    ? const Center(
                        child: AppActivityIndicator(
                          size: 24,
                          color: Colors.white,
                        ),
                      )
                    : _canvas(_image!),
              ),
              if (!widget.avatar && widget.showCaption) _captionField(context),
              if (!widget.avatar) _toolBar(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _captionField(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: BoxDecoration(
        color: const Color(0xFF111111),
        border: Border(
          top: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        ),
      ),
      child: TextField(
        controller: _captionController,
        focusNode: _captionFocus,
        minLines: 1,
        maxLines: 3,
        textInputAction: TextInputAction.newline,
        style: const TextStyle(color: Colors.white, fontSize: 15),
        decoration: InputDecoration(
          hintText: AppStrings.t(AppStringKeys.imageEditDescriptionPlaceholder),
          hintStyle: const TextStyle(color: Colors.white54),
          filled: true,
          fillColor: Colors.white.withValues(alpha: 0.08),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppRadius.lg),
            borderSide: BorderSide.none,
          ),
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 10,
          ),
        ),
      ),
    );
  }

  void _change(VoidCallback action) => setState(action);
}
