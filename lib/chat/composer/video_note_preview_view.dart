import 'dart:async';
import 'dart:io';

import 'package:cineplay/cineplay.dart';
import 'package:cineplay/video_player.dart';
import 'package:flutter/material.dart';
import 'package:mithka/l10n/app_localizations.dart';
import '../../components/app_icons.dart';
import '../../components/app_interactive_surface.dart';
import '../../components/empty_state.dart';
import '../../components/ui_components.dart';
import '../../media/media_metadata.dart';
import '../../media/video_view_compatibility.dart';
import '../../theme/app_theme.dart';
import '../media/video_trim_service.dart';
import 'message_send_options.dart';

class VideoNotePreviewResult {
  const VideoNotePreviewResult({
    required this.path,
    required this.duration,
    required this.sendConfiguration,
  });

  final String path;
  final int duration;
  final MessageSendConfiguration sendConfiguration;
}

class VideoNotePreviewView extends StatefulWidget {
  const VideoNotePreviewView({
    super.key,
    required this.path,
    this.allowWhenOnline = false,
    this.effects = const [],
  });

  final String path;
  final bool allowWhenOnline;
  final List<AvailableMessageEffect> effects;

  @override
  State<VideoNotePreviewView> createState() => _VideoNotePreviewViewState();
}

class _VideoNotePreviewViewState extends State<VideoNotePreviewView> {
  late VideoPlayerController _controller;
  bool _ready = false;
  bool _failed = false;
  bool _exporting = false;
  double _volume = 1;
  double _lastAudibleVolume = 1;
  RangeValues _trimRange = const RangeValues(0, 0);

  @override
  void initState() {
    super.initState();
    _open();
  }

  void _open() {
    final controller = _controller = VideoPlayerController.file(
      File(widget.path),
      viewType: preferredCompatibleVideoViewType,
    )..setLooping(true);
    controller.initialize().then(
      (_) {
        if (!mounted) return;
        setState(() {
          _ready = true;
          _trimRange = RangeValues(
            0,
            controller.value.duration.inMilliseconds.toDouble(),
          );
        });
        controller.play();
      },
      onError: (Object error) {
        debugPrint('Video message preview failed: $error');
        if (mounted) setState(() => _failed = true);
      },
    );
    controller.addListener(_refresh);
  }

  void _retry() {
    _controller
      ..removeListener(_refresh)
      ..dispose();
    setState(() => _failed = false);
    _open();
  }

  void _refresh() {
    if (!mounted || !_ready) return;
    if (_controller.value.position.inMilliseconds >= _trimRange.end &&
        _trimRange.end > _trimRange.start) {
      unawaited(
        _controller.seekTo(Duration(milliseconds: _trimRange.start.round())),
      );
    }
    setState(() {});
  }

  void _setVolume(double value) {
    final next = value.clamp(0.0, 1.0);
    if (next > 0.01) _lastAudibleVolume = next;
    unawaited(_applyVolume(next));
    if (mounted && next != _volume) setState(() => _volume = next);
  }

  Future<void> _applyVolume(double value) async {
    try {
      await _controller.setVolume(value);
    } catch (_) {
      // An audio backend failure must not break recorded-video review.
    }
  }

  void _toggleMute() {
    _setVolume(_volume <= 0.01 ? _lastAudibleVolume : 0);
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_refresh)
      ..dispose();
    super.dispose();
  }

  Future<void> _send() async {
    var configuration = const MessageSendConfiguration();
    final advanced = await showMessageSendOptionsSheet(
      context,
      initial: configuration,
      allowWhenOnline: widget.allowWhenOnline,
      mediaOptions: true,
      effects: widget.effects,
    );
    if (!mounted || advanced == null) return;
    configuration = advanced;
    setState(() => _exporting = true);
    var path = widget.path;
    var duration = _controller.value.duration.inSeconds;
    try {
      final totalMs = _controller.value.duration.inMilliseconds;
      if (_trimRange.start > 1 || _trimRange.end < totalMs - 1) {
        path = await VideoTrimService.trim(
          path: widget.path,
          start: Duration(milliseconds: _trimRange.start.round()),
          end: Duration(milliseconds: _trimRange.end.round()),
        );
        duration = ((_trimRange.end - _trimRange.start) / 1000).ceil();
      }
    } catch (_) {
      if (mounted) setState(() => _exporting = false);
      return;
    }
    if (!mounted) return;
    Navigator.of(context).pop(
      VideoNotePreviewResult(
        path: path,
        duration: duration,
        sendConfiguration: configuration,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final value = _controller.value;
    final totalMs = value.duration.inMilliseconds;
    final progress = totalMs <= 0
        ? 0.0
        : (value.position.inMilliseconds / totalMs).clamp(0.0, 1.0);
    return Scaffold(
      backgroundColor: colors.groupedBackground,
      body: Column(
        children: [
          NavHeader(
            title: AppStrings.t(AppStringKeys.videoNotePreviewVideoMessage),
            onBack: () => Navigator.of(context).pop(),
            trailing: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _ready && !_exporting ? _send : null,
              child: Text(
                _exporting
                    ? AppStrings.t(AppStringKeys.videoNotePreparing)
                    : AppStrings.t(AppStringKeys.mediaTileSend),
                style: TextStyle(
                  color: _ready
                      ? AppTheme.brand
                      : AppTheme.brand.withValues(alpha: 0.35),
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
          Expanded(
            child: Center(
              child: _failed
                  ? AppEmptyState.failed(onRetry: _retry)
                  : GestureDetector(
                      onTap: () => value.isPlaying
                          ? _controller.pause()
                          : _controller.play(),
                      child: Container(
                        width: 286,
                        height: 286,
                        decoration: BoxDecoration(
                          color: colors.card,
                          shape: BoxShape.circle,
                          border: Border.all(color: colors.divider),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: !_ready
                            ? const Center(child: AppActivityIndicator())
                            : Stack(
                                fit: StackFit.expand,
                                children: [
                                  FittedBox(
                                    fit: BoxFit.cover,
                                    child: SizedBox(
                                      width: value.size.width,
                                      height: value.size.height,
                                      child: VideoPlayer(_controller),
                                    ),
                                  ),
                                  if (!value.isPlaying)
                                    Center(
                                      child: Container(
                                        width: 58,
                                        height: 58,
                                        alignment: Alignment.center,
                                        decoration: const BoxDecoration(
                                          color: Color(0x99000000),
                                          shape: BoxShape.circle,
                                        ),
                                        child: const AppIcon(
                                          HeroAppIcons.play,
                                          size: 27,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                      ),
                    ),
            ),
          ),
          if (_ready)
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 18),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Text(
                          formatMediaDuration(value.position.inSeconds),
                          style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                        Expanded(
                          child: AppValueScrubber(
                            value: progress,
                            min: 0,
                            max: 1,
                            semanticLabel: AppStrings.t(
                              AppStringKeys.videoPlaybackSwipeAdjustProgress,
                            ),
                            semanticValue:
                                '${formatMediaDuration(value.position.inSeconds)} / ${formatMediaDuration(value.duration.inSeconds)}',
                            semanticValueFormatter: (fraction) =>
                                '${formatMediaDuration((value.duration.inSeconds * fraction).round())} / ${formatMediaDuration(value.duration.inSeconds)}',
                            onChanged: (fraction) => _controller.seekTo(
                              Duration(
                                milliseconds: (totalMs * fraction).round(),
                              ),
                            ),
                          ),
                        ),
                        Text(
                          formatMediaDuration(value.duration.inSeconds),
                          style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    _volumeControl(colors),
                    Row(
                      children: [
                        Text(
                          AppStrings.t(AppStringKeys.videoNotePreviewTrim),
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        Expanded(
                          child: AppRangeScrubber(
                            start: _trimRange.start,
                            end: _trimRange.end,
                            min: 0,
                            max: totalMs.toDouble(),
                            minimumGap: 250,
                            semanticLabel: AppStrings.t(
                              AppStringKeys.mediaSendPreviewVideoTrimRange,
                            ),
                            semanticValue:
                                '${formatMediaDuration((_trimRange.start / 1000).floor())}–${formatMediaDuration((_trimRange.end / 1000).ceil())}',
                            onChanged: (start, end) {
                              if (!_exporting) {
                                setState(
                                  () => _trimRange = RangeValues(start, end),
                                );
                                unawaited(
                                  _controller.seekTo(
                                    Duration(milliseconds: start.round()),
                                  ),
                                );
                              }
                            },
                          ),
                        ),
                        Text(
                          '${formatMediaDuration((_trimRange.start / 1000).floor())}–${formatMediaDuration((_trimRange.end / 1000).ceil())}',
                          style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _volumeControl(AppColors colors) {
    final muted = _volume <= 0.01;
    final volumeLabel = AppStringKeys.videoPlaybackSwipeAdjustVolume.l10n(
      context,
    );
    return SizedBox(
      key: const ValueKey('videoNoteVolumeControl'),
      height: 44,
      child: Row(
        children: [
          AppInteractiveSurface(
            key: const ValueKey('videoNoteMuteButton'),
            semanticLabel:
                (muted ? AppStringKeys.chatUnmute : AppStringKeys.callMute)
                    .l10n(context),
            semanticValue: '${(_volume * 100).round()}%',
            toggled: muted,
            onTap: _toggleMute,
            borderRadius: BorderRadius.circular(22),
            child: Container(
              width: 44,
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: colors.card,
                shape: BoxShape.circle,
                border: Border.all(color: colors.divider, width: 0.8),
              ),
              child: AppIcon(
                muted ? HeroAppIcons.volumeXmark : HeroAppIcons.volumeHigh,
                size: 20,
                color: colors.textPrimary,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: SizedBox(
              height: 44,
              child: CineplaySlider(
                key: const ValueKey('videoNoteVolumeSlider'),
                value: _volume,
                trackHeight: 3,
                thumbRadius: 7,
                activeColor: AppTheme.brand,
                inactiveColor: colors.divider,
                semanticLabel: volumeLabel,
                semanticValue: '${(_volume * 100).round()}%',
                onChanged: _setVolume,
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 36,
            child: Text(
              '${(_volume * 100).round()}',
              textAlign: TextAlign.end,
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: 12,
                fontWeight: FontWeight.w500,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
