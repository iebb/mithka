import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:video_player/video_player.dart';

/// A chapter or timestamp marker along a video's timeline.
@immutable
class MithkaVideoChapter {
  const MithkaVideoChapter({required this.position, required this.title});

  final Duration position;
  final String title;

  static final RegExp _lineTimestampPattern = RegExp(
    r'(?:^|\s)[\[(]?(\d{1,2}:)?(\d{1,2}):(\d{2})[\])]?(?:\s*[-–—:|]\s*|\s+|$)',
  );

  /// Extracts sorted, deduplicated chapter markers from plain text descriptions
  /// (such as `0:00 Intro`, `01:23 Part 2`, `1:02:15 - Finale`).
  static List<MithkaVideoChapter> parseFromText(
    String text, {
    Duration? maxDuration,
  }) {
    if (text.trim().isEmpty) return const <MithkaVideoChapter>[];
    final bySeconds = <int, MithkaVideoChapter>{};
    for (final rawLine in text.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final match = _lineTimestampPattern.firstMatch(line);
      if (match == null) continue;
      final hoursGroup = match.group(1);
      final hours = hoursGroup == null
          ? 0
          : int.tryParse(hoursGroup.substring(0, hoursGroup.length - 1)) ?? -1;
      final minutes = int.tryParse(match.group(2) ?? '') ?? -1;
      final seconds = int.tryParse(match.group(3) ?? '') ?? -1;
      if (hours < 0 || minutes < 0 || seconds < 0 || seconds >= 60) continue;
      if (hoursGroup != null && minutes >= 60) continue;
      final position = Duration(
        hours: hours,
        minutes: minutes,
        seconds: seconds,
      );
      if (maxDuration != null &&
          maxDuration > Duration.zero &&
          position > maxDuration) {
        continue;
      }
      final before = line.substring(0, match.start).trim();
      final after = line.substring(match.end).trim();
      var title = after.isNotEmpty ? after : before;
      title = title.replaceFirst(RegExp(r'^[-–—:|•·]+\s*'), '').trim();
      title = title.replaceFirst(RegExp(r'\s*[-–—:|•·]+$'), '').trim();
      bySeconds.putIfAbsent(
        position.inSeconds,
        () => MithkaVideoChapter(position: position, title: title),
      );
    }
    final result = bySeconds.values.toList()
      ..sort((a, b) => a.position.compareTo(b.position));
    return List<MithkaVideoChapter>.unmodifiable(result);
  }

  /// Returns the chapter active at [position], or null when [chapters] is empty
  /// or [position] precedes the first chapter.
  static MithkaVideoChapter? activeAt(
    List<MithkaVideoChapter> chapters,
    Duration position,
  ) {
    MithkaVideoChapter? active;
    for (final chapter in chapters) {
      if (chapter.position <= position) {
        active = chapter;
      } else {
        break;
      }
    }
    return active;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MithkaVideoChapter &&
          other.position == position &&
          other.title == title;

  @override
  int get hashCode => Object.hash(position, title);
}

enum MithkaVideoPlaybackState {
  initializing,
  ready,
  playing,
  paused,
  buffering,
  completed,
  failed,
}

/// Playback commands available to custom player chrome.
///
/// The facade never transfers ownership of the underlying video controller.
/// Calls made after the player is disposed are safe no-ops.
abstract interface class MithkaVideoActions {
  Future<void> togglePlayback();

  Future<void> seekTo(Duration position);

  Future<void> seekBy(Duration delta);

  Future<void> setVolume(double volume);

  Future<void> toggleMute();

  Future<void> setPlaybackSpeed(double speed);

  void showControls();

  void hideControls();

  void toggleControls();

  void requestFullscreen(bool fullscreen);

  /// Requests that the host enter or leave picture-in-picture.
  ///
  /// Concurrent requests are coalesced until the host callback completes.
  Future<void> requestPictureInPicture(bool pictureInPicture);

  void beginScrub(double fraction);

  void updateScrub(double fraction);

  Future<void> endScrub(double fraction);

  Future<void> setLooping(bool looping);

  Future<void> toggleLooping();

  void setRotationQuarterTurns(int quarterTurns);

  void rotateClockwise();

  void setFit(BoxFit fit);

  void toggleFit();

  Future<void> stepFrames(int frames);

  Future<Uint8List?> captureFrame({int? width, int? height});

  Future<void> seekToChapter(MithkaVideoChapter chapter);

  Future<void> nextChapter();

  Future<void> previousChapter();
}

/// Immutable playback state supplied to the player controls.
@immutable
class MithkaVideoChromeSnapshot {
  const MithkaVideoChromeSnapshot({
    required this.value,
    required this.playbackState,
    required this.displayPosition,
    required this.controlsVisible,
    required this.isScrubbing,
    required this.bufferingIndicatorVisible,
    required this.isFullscreen,
    this.volume = 1,
    this.isPictureInPicture = false,
    this.pictureInPictureRequestPending = false,
    this.isLooping = false,
    this.rotationQuarterTurns = 0,
    this.fit = BoxFit.contain,
    this.chapters = const [],
    this.currentChapter,
  });

  final VideoPlayerValue value;
  final MithkaVideoPlaybackState playbackState;
  final Duration displayPosition;
  final bool controlsVisible;
  final bool isScrubbing;
  final bool bufferingIndicatorVisible;
  final bool isFullscreen;

  /// The volume shown by the player chrome.
  ///
  /// This may differ from [value].volume when a host a volume callback
  /// owns platform or system volume.
  final double volume;

  final bool isPictureInPicture;
  final bool pictureInPictureRequestPending;
  final bool isLooping;
  final int rotationQuarterTurns;
  final BoxFit fit;
  final List<MithkaVideoChapter> chapters;
  final MithkaVideoChapter? currentChapter;
}

/// Immutable dependencies supplied to custom player chrome.
@immutable
class MithkaVideoChromeScope {
  const MithkaVideoChromeScope({
    required this.snapshot,
    required this.actions,
    required this.labels,
    required this.previous,
    required this.next,
  });

  final MithkaVideoChromeSnapshot snapshot;
  final MithkaVideoActions actions;
  final MithkaVideoPlayerLabels labels;

  /// Requests the previous item, or is null when the host has no such action.
  final VoidCallback? previous;

  /// Requests the next item, or is null when the host has no such action.
  final VoidCallback? next;
}

class MithkaVideoPlayerError implements Exception {
  const MithkaVideoPlayerError(this.message, {this.cause, this.stackTrace});

  final String message;
  final Object? cause;
  final StackTrace? stackTrace;

  @override
  String toString() => message;
}

class MithkaVideoPlayerLabels {
  const MithkaVideoPlayerLabels({
    this.play = 'Play',
    this.pause = 'Pause',
    this.previous = 'Previous video',
    this.next = 'Next video',
    this.mute = 'Mute',
    this.unmute = 'Unmute',
    this.fullscreen = 'Fullscreen',
    this.exitFullscreen = 'Exit fullscreen',
    this.pictureInPicture = 'Picture in picture',
    this.exitPictureInPicture = 'Exit picture in picture',
    this.close = 'Close',
    this.loading = 'Loading video',
    this.buffering = 'Buffering',
    this.failed = 'This video could not be played',
    this.retry = 'Retry',
    this.speed = 'Playback speed',
    this.video = 'Video player',
    this.position = 'Playback position',
    this.volume = 'Volume',
    this.live = 'Live',
  });

  final String play;
  final String pause;
  final String previous;
  final String next;
  final String mute;
  final String unmute;
  final String fullscreen;
  final String exitFullscreen;
  final String pictureInPicture;
  final String exitPictureInPicture;
  final String close;
  final String loading;
  final String buffering;
  final String failed;
  final String retry;
  final String speed;
  final String video;
  final String position;
  final String volume;
  final String live;
}
