import 'dart:io';

import 'package:cineplay/cineplay.dart';
import 'package:cineplay/video_player.dart';
import 'package:cineplay_codecs/cineplay_codecs.dart';

typedef _Metadata = ({
  Duration frameDuration,
  List<({Duration position, String title})> chapters,
});
final _metadata = Expando<_Metadata>();
bool _installed = false;

/// Called before either the main or standalone player window is created.
void installVideoCodecs() {
  CineplayCodecs.install();
  _installed = true;
  CineplayThumbnail.fallbackProvider = (request) async {
    final source = request.source;
    if (source.httpHeaders.isNotEmpty ||
        source.kind == CineplaySourceKind.asset) {
      return null;
    }
    final uri = source.kind == CineplaySourceKind.file
        ? File(source.location).uri
        : Uri.tryParse(source.location);
    if (uri == null) return null;
    return CineplayCodecs.thumbnail(
      uri,
      request.position,
      width: request.maxWidth,
    );
  };
}

extension MithkaVideoCodecs on VideoPlayerController {
  // video_player exposes the platform instance ID only via this getter.
  // A source URL cannot distinguish two independent players of the same file.
  // ignore: invalid_use_of_visible_for_testing_member
  int get _platformId => playerId;

  /// Only inspect a completed file in the full player. An extra reader on the
  /// loopback server can displace the active streaming download.
  Future<void> loadContainerMetadata(void Function() onChanged) async {
    if (!_installed ||
        dataSourceType != DataSourceType.file ||
        _metadata[this] != null ||
        CineplayCodecs.frameDuration(_platformId) != null) {
      return;
    }
    final uri = Uri.tryParse(dataSource);
    if (uri == null || !uri.isScheme('file')) return;
    final metadata = await CineplayCodecs.inspect(uri);
    if (metadata == null) return;
    _metadata[this] = metadata;
    onChanged();
  }

  Duration get frameInterval {
    final interval =
        _metadata[this]?.frameDuration ??
        CineplayCodecs.frameDuration(_platformId);
    return interval != null && interval.inMicroseconds > 0
        ? interval
        : const Duration(milliseconds: 33);
  }

  List<CineplayChapter> chaptersFor(String title) {
    final embedded =
        _metadata[this]?.chapters ?? CineplayCodecs.chapters(_platformId);
    if (embedded.isNotEmpty) {
      return [
        for (final (index, chapter) in embedded.indexed)
          CineplayChapter(
            position: chapter.position,
            title: chapter.title.isEmpty ? '${index + 1}' : chapter.title,
          ),
      ];
    }
    final duration = value.duration;
    return CineplayChapter.parseFromText(
      title,
      maxDuration: duration > Duration.zero ? duration : null,
    );
  }

  CineplayFrameStepDelegate? get frameStep {
    if (!_installed) return null;
    return (frames) => stepFrames(frames, fallback: frameInterval);
  }

  CineplaySnapshotDelegate? get frameCapture {
    if (!_installed) return null;
    // Avoid opening a second range reader for native streaming playback.
    if (dataSourceType != DataSourceType.file &&
        CineplayCodecs.frameDuration(_platformId) == null) {
      return null;
    }
    return captureFramePng;
  }
}
