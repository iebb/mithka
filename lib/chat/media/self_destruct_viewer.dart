//
//  self_destruct_viewer.dart
//
//  Shows media that goes once it was seen. It has no save, copy, share or
//  forward on purpose, and it reports the opening as soon as the picture is on
//  screen, which is when its time starts to run.
//

import 'dart:async';
import 'dart:io';

import 'package:cineplay/video_player.dart';
import 'package:flutter/material.dart';

import '../../components/app_icons.dart';
import '../../components/desktop_affordances.dart';
import '../../components/empty_state.dart';
import '../../components/labeled_tap.dart';
import '../../components/ui_components.dart';
import '../../l10n/app_localizations.dart';
import '../../media/video_view_compatibility.dart';
import '../../tdlib/message_self_destruct.dart';
import '../../tdlib/td_image_loader.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_theme.dart';
import '../messages/self_destruct_cover.dart';
import 'voice_audio.dart';

/// [onOpened] runs when the media is on screen, [onSpent] when it may not be
/// opened again.
Future<void> showSelfDestructMedia(
  BuildContext context, {
  required MessageSelfDestruct media,
  required int accountSlot,
  required VoidCallback onOpened,
  required VoidCallback onSpent,
}) => Navigator.of(context, rootNavigator: true).push(
  AppFadePageRoute<void>(
    fullscreenDialog: true,
    pageBuilder: (_, _, _) => SelfDestructViewer(
      media: media,
      accountSlot: accountSlot,
      onOpened: onOpened,
      onSpent: onSpent,
    ),
  ),
);

class SelfDestructViewer extends StatefulWidget {
  const SelfDestructViewer({
    super.key,
    required this.media,
    required this.accountSlot,
    required this.onOpened,
    required this.onSpent,
    this.resolve,
  });

  final MessageSelfDestruct media;
  final int accountSlot;
  final VoidCallback onOpened;
  final VoidCallback onSpent;

  /// Finds the file; tests give their own.
  final Future<String?> Function()? resolve;

  @override
  State<SelfDestructViewer> createState() => _SelfDestructViewerState();
}

class _SelfDestructViewerState extends State<SelfDestructViewer>
    with SingleTickerProviderStateMixin {
  late final _time = AnimationController(vsync: this, value: 1);
  VideoPlayerController? _video;
  VoicePlayer? _voice;
  File? _file;
  bool _failed = false;
  bool _opened = false;
  bool _spent = false;

  MessageSelfDestruct get media => widget.media;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _time.dispose();
    unawaited(_video?.dispose());
    _voice?.dispose();
    // The decoded picture must not outlive the viewer either.
    if (_file case final file?) unawaited(FileImage(file).evict());
    super.dispose();
    if (_opened && media.viewOnce) _spend();
  }

  void _spend() {
    if (_spent) return;
    _spent = true;
    widget.onSpent();
  }

  Future<void> _load() async {
    if (_failed) setState(() => _failed = false);
    try {
      final path =
          await (widget.resolve?.call() ??
              TdFileCenter.shared.pathFor(
                media.file,
                accountSlot: widget.accountSlot,
                priority: 32,
              ));
      if (!mounted) return;
      if (path == null) throw StateError('The file did not arrive');
      final file = File(path);
      switch (media.kind) {
        case SelfDestructKind.photo:
          setState(() => _file = file);
        case SelfDestructKind.video || SelfDestructKind.videoNote:
          final video = VideoPlayerController.file(
            file,
            viewType: preferredCompatibleVideoViewType,
          );
          await video.initialize();
          if (!mounted) {
            await video.dispose();
            return;
          }
          video.addListener(_onVideo);
          setState(() => _video = video);
          await video.play();
          _open();
        case SelfDestructKind.voice:
          final voice = VoicePlayer()
            ..onFinished = ((_) => _finish())
            ..onFailed = ((_, _) {
              if (mounted) setState(() => _failed = true);
            });
          setState(() => _voice = voice);
          await voice.toggleVoice(media.file);
          if (mounted && voice.isPlaying) _open();
      }
    } catch (error) {
      debugPrint('Opening self-destructing media failed: $error');
      if (mounted) setState(() => _failed = true);
    }
  }

  void _onVideo() {
    final value = _video?.value;
    if (value == null) return;
    if (value.isCompleted) _finish();
  }

  /// A recording that was to be heard once is over when it ends.
  void _finish() {
    if (media.viewOnce && mounted) unawaited(Navigator.of(context).maybePop());
  }

  void _open() {
    if (_opened || !mounted) return;
    _opened = true;
    widget.onOpened();
    if (media.viewOnce) return;
    final left = media.left > 0 ? media.left : media.seconds.toDouble();
    _time.value = (left / media.seconds).clamp(0.0, 1.0);
    unawaited(
      _time
          .animateTo(0, duration: Duration(milliseconds: (left * 1000).round()))
          .then((_) {
            if (!mounted) return;
            _spend();
            unawaited(Navigator.of(context).maybePop());
          }, onError: (_) {}),
    );
  }

  Widget _picture() {
    if (_failed) {
      return Theme(
        data: ThemeData(extensions: [AppColors.dark]),
        child: AppEmptyState.failed(onRetry: () => unawaited(_load())),
      );
    }
    const waiting = AppActivityIndicator(size: 28, color: Colors.white);
    switch (media.kind) {
      case SelfDestructKind.photo:
        final file = _file;
        if (file == null) return waiting;
        return Image.file(
          file,
          fit: BoxFit.contain,
          semanticLabel: selfDestructKindLabel(media),
          frameBuilder: (_, child, frame, synchronous) {
            if (frame == null && !synchronous) return waiting;
            WidgetsBinding.instance.addPostFrameCallback((_) => _open());
            return child;
          },
          errorBuilder: (_, _, _) =>
              AppEmptyState.failed(onRetry: () => unawaited(_load())),
        );
      case SelfDestructKind.video || SelfDestructKind.videoNote:
        final video = _video;
        if (video == null) return waiting;
        final player = AspectRatio(
          aspectRatio: video.value.aspectRatio,
          child: VideoPlayer(video),
        );
        return media.kind == SelfDestructKind.videoNote
            ? SizedBox.square(dimension: 320, child: ClipOval(child: player))
            : player;
      case SelfDestructKind.voice:
        final voice = _voice;
        if (voice == null) return waiting;
        return AnimatedBuilder(
          animation: voice,
          builder: (_, _) {
            final total = voice.total > Duration.zero
                ? voice.total
                : Duration(seconds: media.duration);
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const AppIcon(
                  HeroAppIcons.microphone,
                  size: 44,
                  color: Colors.white,
                ),
                const SizedBox(height: 22),
                SizedBox(
                  width: 240,
                  child: AppProgressBar(
                    value: total > Duration.zero
                        ? (voice.position.inMilliseconds / total.inMilliseconds)
                              .clamp(0.0, 1.0)
                        : 0,
                    color: Colors.white,
                    trackColor: const Color(0x4DFFFFFF),
                  ),
                ),
              ],
            );
          },
        );
    }
  }

  @override
  Widget build(BuildContext context) => EscapeToDismiss(
    onDismiss: () => Navigator.of(context).maybePop(),
    child: Material(
      color: Colors.black,
      child: Stack(
        children: [
          Positioned.fill(
            child: Padding(
              // Clear of the time and the close button above.
              padding: const EdgeInsets.fromLTRB(16, 88, 16, 32),
              child: Center(child: _picture()),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 44, 12, 12),
              child: Row(
                children: [
                  if (media.viewOnce)
                    const AppIcon(
                      HeroAppIcons.fire,
                      size: 20,
                      color: Colors.white,
                    )
                  else
                    AnimatedBuilder(
                      animation: _time,
                      builder: (_, _) => AppProgressRing(
                        value: _time.value,
                        size: 20,
                        color: Colors.white,
                      ),
                    ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: AnimatedBuilder(
                      animation: _time,
                      builder: (_, _) => Text(
                        media.viewOnce || !_opened
                            ? selfDestructTimeLabel(media)
                            : AppStrings.t(AppStringKeys.groupAdminSeconds, {
                                'value1': (_time.value * media.seconds).ceil(),
                              }),
                        style: const TextStyle(
                          fontSize: 14,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                  LabeledTap(
                    label: AppStrings.t(AppStringKeys.musicPlayerClose),
                    onTap: () => Navigator.of(context).maybePop(),
                    borderRadius: BorderRadius.circular(18),
                    child: const SizedBox.square(
                      dimension: 36,
                      child: Center(
                        child: AppIcon(
                          HeroAppIcons.xmark,
                          size: 22,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
