import 'dart:async';
import 'dart:typed_data';

import 'package:cineplay/cineplay.dart';
import 'package:flutter/widgets.dart';

import '../../tdlib/td_client.dart';
import '../../tdlib/td_image_loader.dart';
import '../../tdlib/td_models.dart';

/// A poster for videos without a separate cover or thumbnail file. Only
/// observe downloads started elsewhere. Opening a chat must not fetch a video.
class VideoPosterFallback extends StatefulWidget {
  const VideoPosterFallback({super.key, required this.file, this.accountSlot});

  final TdFileRef file;
  final int? accountSlot;

  @override
  State<VideoPosterFallback> createState() => _VideoPosterFallbackState();
}

class _VideoPosterFallbackState extends State<VideoPosterFallback> {
  StreamSubscription<TdFileProgress>? _subscription;
  Uint8List? _frame;
  int _generation = 0;
  late int _slot;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(VideoPosterFallback oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_slot != (widget.accountSlot ?? TdClient.shared.activeSlot) ||
        oldWidget.file.id != widget.file.id ||
        oldWidget.file.localPath != widget.file.localPath) {
      _load();
    }
  }

  void _load() {
    final generation = ++_generation;
    _frame = null;
    _subscription?.cancel();
    _subscription = null;
    final file = widget.file;
    final slot = widget.accountSlot ?? TdClient.shared.activeSlot;
    _slot = slot;
    final center = TdFileCenter.shared;
    final local = file.localPath ?? center.cachedPath(file, accountSlot: slot);
    if (local != null && local.isNotEmpty) {
      unawaited(_extract(local, generation));
    } else if (file.id > 0) {
      _subscription = center.progress(file.id, accountSlot: slot).listen((
        event,
      ) {
        if (!event.isCompleted || generation != _generation) return;
        final path = center.cachedPath(file, accountSlot: slot);
        if (path != null) unawaited(_extract(path, generation));
      });
    }
  }

  Future<void> _extract(String path, int generation) async {
    try {
      final bytes = await CineplayThumbnail.generateRequest(
        CineplayThumbnailRequest(
          source: CineplaySource.file(path),
          position: Duration.zero,
          maxWidth: 480,
        ),
      );
      if (mounted &&
          generation == _generation &&
          bytes != null &&
          bytes.isNotEmpty) {
        setState(() => _frame = bytes);
      }
    } catch (_) {
      // The cache can be evicted or the platform may lack a decoder.
    }
  }

  @override
  void dispose() {
    _generation++;
    _subscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const empty = ColoredBox(color: Color(0x42000000));
    final bytes = _frame ?? widget.file.miniThumb;
    return bytes == null
        ? empty
        : Image.memory(
            bytes,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => empty,
          );
  }
}
