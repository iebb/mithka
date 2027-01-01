//
//  full_image_viewer.dart
//
//  Fullscreen image gallery. Pinch / double-tap to zoom, drag to pan when
//  zoomed; at fit-scale swipe down to dismiss and left/right to page across the
//  chat's images. Port of the Swift `FullImageViewer`.
//

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' show showDialog;
import 'package:flutter/widgets.dart';

import '../../app/desktop/macos_desktop_title_bar.dart';
import '../../app/ipad_window_chrome.dart';
import '../../components/app_dialog.dart';
import '../../components/app_icons.dart';
import '../../components/app_interactive_surface.dart';
import '../../components/labeled_tap.dart';
import '../../components/settings_window_chrome.dart';
import '../../components/toast.dart';
import '../../components/ui_components.dart';
import '../../l10n/app_localizations.dart';
import '../../media/media_metadata.dart';
import '../../media/media_metadata_dialog.dart';
import '../../platform/adaptive_platform.dart';
import '../../platform/desktop_clipboard_images.dart';
import '../../platform/image_text_recognition.dart';
import '../../tdlib/td_image_loader.dart';
import '../../tdlib/td_models.dart';
import '../../theme/app_theme.dart';
import 'image_text_dialog.dart';
import 'looping_video_view.dart';
import 'media_download_service.dart';
import 'media_library_saver.dart';
import 'video_playback_queue.dart';
import 'video_player_view.dart';

/// Per-item actions for the viewer's own `…` menu, supplied by entry points
/// that know which message each image belongs to.
class ImageViewerMessageActions {
  const ImageViewerMessageActions({
    required this.messageIds,
    required this.onViewInChat,
    this.onReply,
    this.albumMemberIds = const {},
    this.chatId,
  });

  /// The chat the items came from. A video page hands it to its player so the
  /// resume position is keyed to the message, exactly like the player route.
  final int? chatId;

  /// The message id behind each gallery item, aligned with [FullImageViewer.items].
  final List<int?> messageIds;

  /// Every visual message of the media album the item at that index belongs
  /// to, keyed by index into [messageIds]. A single-message entry means the
  /// item stands alone. Saving asks whether one or the whole album is meant,
  /// the way Telegram's own viewer does.
  final Map<int, List<int>> albumMemberIds;

  /// Jumps back to the chat and highlights the message. Null entries mean the
  /// entry point cannot resolve an anchor (e.g. profile photos).
  final Future<void> Function(int messageId) onViewInChat;

  /// Same jump, but arms the composer with a reply to the message first.
  final Future<void> Function(int messageId)? onReply;
}

enum _AlbumSaveScope { thisOne, album }

class FullImageViewer extends StatefulWidget {
  const FullImageViewer({
    super.key,
    required this.items,
    this.startIndex = 0,
    this.primaryActionLabel,
    this.onPrimaryAction,
    this.onMore,
    this.messageActions,
    this.metadata = const [],
    this.animations = const [],
    this.videoPages = const [],
    this.accountSlot,
    this.videoTitles = const [],
    this.videoStreamQuery,
    this.onOpenPlayer,
  });

  final List<TdFileRef> items;

  /// Motion variant per item, aligned with [items]. A null entry (or a shorter
  /// list) keeps that page still; an animated page plays [animations] over its
  /// still, which remains the fallback and the file the `…` menu saves.
  final List<TdFileRef?> animations;

  /// Which animated pages are real VIDEOS (a chat's video message) rather than
  /// a looping motion clip (an animated profile photo or a GIF).
  ///
  /// Both arrive through [animations]; only a video is a player page, with
  /// sound and a transport. A looping clip stays the silent, control-free
  /// surface it has always been.
  final List<bool> videoPages;

  /// The account the gallery's files belong to, so a video page streams from
  /// the right client exactly as the player route's queue items do. Null keeps
  /// the active account.
  final int? accountSlot;

  /// The title each video page wears in its player chrome and in the episode
  /// list, aligned with [items] — the same caption/chat-title the player route
  /// shows. A null entry falls back to the item's file name.
  final List<String?> videoTitles;

  final int startIndex;
  final String? primaryActionLabel;
  final Future<void> Function(int index)? onPrimaryAction;
  final Future<void> Function(int index)? onMore;

  /// Enables View in Chat / Reply for galleries opened from a chat.
  final ImageViewerMessageActions? messageActions;

  /// Media facts per item, aligned with [items]. Empty (or a null entry) hides
  /// the metadata row.
  final List<MediaMetadata?> metadata;

  /// Overrides the TDLib file queries a video page's player issues, so a widget
  /// test can feed it a file instead of a signed-in client.
  @visibleForTesting
  final TdVideoStreamQuery? videoStreamQuery;

  /// Opens the page at this index in the player route. The gallery page is
  /// already the same player, queue keys and all; this is the hand-over the
  /// reader can still ask for.
  final Future<void> Function(int index)? onOpenPlayer;

  @override
  State<FullImageViewer> createState() => _FullImageViewerState();
}

class _FullImageViewerState extends State<FullImageViewer> {
  late final PageController _pageController = PageController(
    initialPage: widget.startIndex.clamp(0, _max),
  );
  late int _index = widget.startIndex.clamp(0, _max);

  /// The page a video player may run on, or -1 while the pager is moving.
  ///
  /// `onPageChanged` only fires once the swipe has crossed the halfway point,
  /// so gating the player on [_index] alone let the clip that is being swiped
  /// away keep playing — and keep sounding — under the arriving picture. The
  /// live page value deviates the moment the finger moves, so the player is
  /// released then, not half a swipe later.
  late int _liveVideoPage = _index;

  @override
  void initState() {
    super.initState();
    _pageController.addListener(_trackLivePage);
  }

  void _trackLivePage() {
    if (!_pageController.hasClients) return;
    final page = _pageController.page;
    if (page == null) return;
    // Anything off the integer is a swipe in flight: no page owns the player.
    final settled = (page - page.roundToDouble()).abs() < 0.001;
    final next = settled ? page.round() : -1;
    if (next != _liveVideoPage) setState(() => _liveVideoPage = next);
  }

  /// Whether the object on screen is a video the player owns.
  bool get _currentPageIsVideo =>
      _index < widget.videoPages.length && widget.videoPages[_index];

  /// The gallery's video pages in pager order — the video list the player's
  /// queue keys (prev/next, episode list) step through. Pictures between two
  /// videos are skipped by those keys; the pager's swipe still visits them.
  late final List<int> _videoPageIndices = [
    for (var i = 0; i < widget.items.length; i++)
      if (i < widget.videoPages.length &&
          widget.videoPages[i] &&
          i < widget.animations.length &&
          widget.animations[i] != null)
        i,
  ];

  /// The title a video page wears: the entry point's caption/chat-title when
  /// it supplied one (the player route's own title), else the file name.
  String _videoTitleFor(int i) {
    if (i < widget.videoTitles.length) {
      final explicit = widget.videoTitles[i]?.trim() ?? '';
      if (explicit.isNotEmpty) return explicit;
    }
    return i < widget.metadata.length
        ? (widget.metadata[i]?.fileName ?? '')
        : '';
  }

  /// One queue item per video page, built from the same facts the page's
  /// player already wears, so the episode list reads like the player route's.
  late final List<VideoPlaybackItem> _videoQueueItems = [
    for (final i in _videoPageIndices)
      VideoPlaybackItem(
        video: widget.animations[i]!,
        accountSlot: widget.accountSlot,
        thumb: widget.items[i],
        width: i < widget.metadata.length ? widget.metadata[i]?.width : null,
        height: i < widget.metadata.length ? widget.metadata[i]?.height : null,
        durationSeconds: i < widget.metadata.length
            ? widget.metadata[i]?.durationSeconds
            : null,
        sourceChatId: widget.messageActions?.chatId,
        messageId: i < (widget.messageActions?.messageIds.length ?? 0)
            ? widget.messageActions!.messageIds[i]
            : null,
        title: _videoTitleFor(i),
      ),
  ];

  /// The player's queue keys land here: the video page at that queue index,
  /// with the pager's own settle. A step past either end stays put.
  void _jumpToVideoQueueIndex(int queueIndex) {
    if (queueIndex < 0 || queueIndex >= _videoPageIndices.length) return;
    final target = _videoPageIndices[queueIndex];
    if (target == _index) return;
    unawaited(
      _pageController.animateToPage(
        target,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  double _dragY = 0;
  bool _zoomed = false;
  final _pageKeys = <int, GlobalKey<_ViewerPageState>>{};
  int? _gesturePage;
  bool _runningAction = false;
  bool _menuVisible = false;

  /// The pointer whose press may become a tap, and how it has moved so far.
  ///
  /// Taps are resolved here, not through `GestureDetector.onTap`/`onDoubleTap`:
  /// a double-tap recognizer holds every single tap for its 300 ms window, and
  /// a tap recognizer loses the arena to any pan/zoom recognizer above it as
  /// soon as the finger drifts. A viewer that answers the first tap
  /// immediately is the whole point of this path.
  int? _tapPointer;
  Offset? _tapOrigin;
  bool _tapMoved = false;
  DateTime? _lastTapAt;

  /// Whether the raw pointer path owns touch gestures.
  ///
  /// On a phone the page's zoom/pan transform, the dismiss drag, the pager and
  /// the chrome tap all come from one finger, so they are arbitrated here and
  /// in [_ViewerPageState]. Desktop keeps the framework's pan/zoom recognizers
  /// for mouse and trackpad input.
  static bool get _touchDrivesGestures =>
      !isDesktopTargetPlatform(defaultTargetPlatform);

  /// The viewer's own chrome (close, counter, `…`, the primary action) hides
  /// on a tap and comes back on the next one, like the video player's.
  bool _chromeVisible = true;

  int get _max => widget.items.isEmpty ? 0 : widget.items.length - 1;

  /// Keeps the viewer's own controls clear of the macOS traffic lights, which
  /// sit over this route because it covers the window edge to edge.
  static double get _chromeInset =>
      defaultTargetPlatform == TargetPlatform.macOS
      ? MacosDesktopTitleBar.trafficLightLeadingClearance
      : 0;

  /// Room for the settings window's own caption buttons. They occupy only the
  /// top-right corner, so only the top row's trailing edge moves in.
  double get _settingsInset => settingsWindowChromeInset(context);

  @override
  void dispose() {
    _pageController.removeListener(_trackLivePage);
    _pageController.dispose();
    super.dispose();
  }

  int? get _currentMessageId {
    final actions = widget.messageActions;
    if (actions == null || _index >= actions.messageIds.length) return null;
    return actions.messageIds[_index];
  }

  MediaMetadata? get _currentMetadata =>
      _index < widget.metadata.length ? widget.metadata[_index] : null;

  Future<void> _showMetadata() async {
    final metadata = _currentMetadata;
    if (metadata == null) return;
    if (mounted) setState(() => _menuVisible = false);
    await showMediaMetadataDialog(context, metadata);
  }

  Future<void> _viewInChat({bool reply = false}) async {
    final messageId = _currentMessageId;
    if (messageId == null) return;
    final actions = widget.messageActions!;
    if (mounted) setState(() => _menuVisible = false);
    // Close only this gallery route. Its chat may be nested in a tab or
    // pushed above the root's home; unwinding to the root's first route
    // would dispose the latter before the message jump can be applied.
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;
    if (route != null && !route.isFirst) {
      Navigator.of(context).pop();
    }
    final replyHandler = reply ? actions.onReply : null;
    if (replyHandler != null) {
      await replyHandler(messageId);
    } else {
      await actions.onViewInChat(messageId);
    }
  }

  Future<void> _extractCurrentImage() async {
    setState(() => _menuVisible = false);
    final index = _index;
    try {
      final path = await TdFileCenter.shared.pathFor(
        widget.items[index],
        accountSlot: widget.accountSlot,
      );
      if (!mounted || index != _index) return;
      if (path == null) {
        showToast(context, AppStringKeys.imageScanFailed);
        return;
      }
      await showImageTextDialog(context, path);
    } catch (_) {
      if (mounted) showToast(context, AppStringKeys.imageScanFailed);
    }
  }

  Future<void> _copyCurrentImage() async {
    if (mounted) setState(() => _menuVisible = false);
    final ref = widget.items[_index];
    try {
      final path = await TdFileCenter.shared.pathFor(
        ref,
        accountSlot: widget.accountSlot,
      );
      final copied =
          path != null &&
          await DesktopClipboardImageService.copyImageFile(File(path));
      if (!mounted) return;
      showToast(
        context,
        copied
            ? AppStringKeys.qrScannerCopied
            : AppStringKeys.messageActionCopyImageFailed,
        visibleFor: const Duration(seconds: 2),
      );
    } catch (_) {
      if (!mounted) return;
      showToast(
        context,
        AppStringKeys.messageActionCopyImageFailed,
        visibleFor: const Duration(seconds: 2),
      );
    }
  }

  Future<void> _saveCurrentImage() async {
    if (mounted) setState(() => _menuVisible = false);
    final album = widget.messageActions?.albumMemberIds[_index];
    if (album == null || album.length < 2) {
      await saveViewerImage(context, widget.items[_index]);
      return;
    }
    final scope = await _askAlbumSaveScope(album.length);
    if (!mounted || scope == null) return;
    final members = <TdFileRef>{
      for (final memberId in album)
        for (var i = 0; i < widget.items.length; i++)
          if (widget.messageActions?.messageIds[i] == memberId) widget.items[i],
    }.toList();
    if (scope == _AlbumSaveScope.thisOne || members.isEmpty) {
      await saveViewerImage(context, widget.items[_index]);
      return;
    }
    // Saving the album is a queue of single saves: each asks the library
    // for permission once and the toasts coalesce on the last file.
    for (final ref in members) {
      if (!mounted) return;
      await saveViewerImage(context, ref);
    }
  }

  Future<_AlbumSaveScope?> _askAlbumSaveScope(int count) =>
      showDialog<_AlbumSaveScope>(
        context: context,
        barrierColor: const Color(0x99000000),
        builder: (dialogContext) => AppDialogSurface(
          title: AppStringKeys.imageViewerSaveAlbumTitle.l10n(dialogContext),
          content: Text(
            AppStrings.t(AppStringKeys.imageViewerSaveAlbumMessage, {
              'value1': '$count',
            }),
            textAlign: TextAlign.center,
            style: AppTextStyle.body(context.colors.dialogText),
          ),
          actions: [
            AppDialogAction(
              key: const ValueKey('image-viewer-save-album-all'),
              label: AppStrings.t(AppStringKeys.imageViewerSaveAlbumAll, {
                'value1': '$count',
              }),
              primary: true,
              onTap: () =>
                  Navigator.of(dialogContext).pop(_AlbumSaveScope.album),
            ),
            AppDialogAction(
              key: const ValueKey('image-viewer-save-album-one'),
              label: AppStringKeys.imageViewerSaveAlbumOne.l10n(dialogContext),
              onTap: () =>
                  Navigator.of(dialogContext).pop(_AlbumSaveScope.thisOne),
            ),
          ],
        ),
      );

  Future<void> _runAction(Future<void> Function(int index) action) async {
    if (_runningAction) return;
    setState(() => _runningAction = true);
    try {
      await action(_index);
    } finally {
      if (mounted) setState(() => _runningAction = false);
    }
  }

  _ViewerPageState? get _gesturePageState =>
      _pageKeys[_gesturePage]?.currentState;

  static bool _isTouch(PointerDeviceKind kind) =>
      kind == PointerDeviceKind.touch ||
      kind == PointerDeviceKind.stylus ||
      kind == PointerDeviceKind.invertedStylus;

  void _onPointerDown(PointerDownEvent event) {
    // Touch only, and only where the raw path owns the gestures: desktop
    // keeps the framework's own pan/zoom/tap recognizers.
    if (!_touchDrivesGestures || !_isTouch(event.kind)) return;
    // Only the first finger of a touch sequence can be a tap; a second finger
    // means a pinch and cancels the pending tap.
    if (_tapPointer == null) {
      _tapPointer = event.pointer;
      _tapOrigin = event.position;
      _tapMoved = false;
    } else if (_tapPointer != event.pointer) {
      // A second finger is a pinch, never half of a double tap.
      _tapMoved = true;
      _lastTapAt = null;
    }
    _gesturePage ??= _index;
    _gesturePageState?._onPointerDown(event);
  }

  void _onPointerMove(PointerMoveEvent event) {
    final origin = _tapOrigin;
    if (origin != null && event.pointer == _tapPointer) {
      if (!_tapMoved && (event.position - origin).distance > kTouchSlop) {
        _tapMoved = true;
        _lastTapAt = null;
      }
    }
    final page = _gesturePageState;
    final viewport = context.size;
    if (page != null && viewport != null) {
      page._onPointerMove(event, viewport);
    }
  }

  void _onPointerEnd(PointerEvent event) {
    final page = _gesturePageState;
    page?._onPointerEnd(event);
    if (page == null || page._touches.isEmpty) _gesturePage = null;
    if (event.pointer == _tapPointer) {
      // A press that never drifted is a tap however long it was held — the
      // viewer has no long-press action, and a slow tap must not be ignored.
      // The 320 ms window only decides whether two taps are a double tap.
      final wasTap = !_tapMoved;
      _tapPointer = null;
      _tapOrigin = null;
      if (wasTap && event is! PointerCancelEvent) {
        _resolveTap(page, event.position);
      }
    }
  }

  /// A press that never drifted is either the chrome toggle or a zoom.
  ///
  /// The first tap of a pair toggles the chrome straight away — waiting out a
  /// double-tap window makes every tap feel lost — and the second one zooms,
  /// the way the video player's double tap does.
  void _resolveTap(_ViewerPageState? page, Offset position) {
    // A video page's taps open its transport controls; the viewer's chrome
    // would otherwise flicker on every play/pause tap.
    if (page == null || page.isVideoPage) return;
    final now = clock.now();
    final last = _lastTapAt;
    final doubleTap = last != null && now.difference(last) <= _doubleTapWindow;
    _lastTapAt = doubleTap ? null : now;
    if (doubleTap) {
      // The first tap of the pair already toggled the chrome (waiting out the
      // window makes every single tap feel lost). A double tap is a zoom, not
      // a chrome toggle, so put the chrome back the way it was.
      setState(() => _chromeVisible = !_chromeVisible);
      page._toggleZoomAt(position);
      return;
    }
    if (!_chromeVisible) _menuVisible = false;
    setState(() => _chromeVisible = !_chromeVisible);
  }

  static const _doubleTapWindow = Duration(milliseconds: 320);

  void _onPageChanged(int index) {
    setState(() {
      _index = index;
      // Every page owns its own transform; a page that arrives at fit scale
      // must not inherit the previous page's zoom flag, or the pager stays
      // locked and the dismiss drag stays disabled.
      _zoomed = _pageKeys[index]?.currentState?.isZoomed ?? false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final progress = (_dragY.abs() / 260).clamp(0.0, 1.0);
    // A video page is the player itself: it paints its own title bar and
    // transport, so the viewer's chrome steps aside instead of stacking a
    // second close/counter row on top of it.
    final playerOwnsChrome =
        _pageKeys[_index]?.currentState?.isVideoPage ?? false;
    return ColoredBox(
      color: const Color(0xFF000000).withValues(alpha: 1 - progress * 0.85),
      child: Stack(
        children: [
          Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: _onPointerDown,
            onPointerMove: _onPointerMove,
            onPointerUp: _onPointerEnd,
            onPointerCancel: _onPointerEnd,
            child: GestureDetector(
              // A tap shows or hides the chrome; touch taps are resolved in
              // the raw pointer path above (instant, and never stolen by the
              // zoom transform), so this only covers mouse input.
              onTap: _touchDrivesGestures
                  ? null
                  : () => setState(() {
                      _chromeVisible = !_chromeVisible;
                      if (!_chromeVisible) _menuVisible = false;
                    }),
              // On a video page the player's own vertical gestures own the
              // drag (brightness / volume, exactly as the full-screen player),
              // so the viewer's dismiss must not claim it first. Nulling a
              // callback is safe mid-animation; flipping scroll physics is not.
              onVerticalDragUpdate: _zoomed || _currentPageIsVideo
                  ? null
                  : (d) => setState(() => _dragY += d.delta.dy),
              onVerticalDragEnd: _zoomed || _currentPageIsVideo
                  ? null
                  : (_) {
                      if (_dragY.abs() > 110) {
                        Navigator.of(context).pop();
                      } else {
                        setState(() => _dragY = 0);
                      }
                    },
              child: Transform.translate(
                offset: Offset(0, _dragY),
                child: PageView.builder(
                  controller: _pageController,
                  // Keep the neighbours built. Without this the pager drops
                  // every off-screen page, so each swipe tore down a player
                  // and the swipe back opened a fresh one — the stutter the
                  // reader felt. A neighbour keeps its paused decoder instead.
                  allowImplicitScrolling: true,
                  physics: _zoomed
                      ? const NeverScrollableScrollPhysics()
                      : const PageScrollPhysics(),
                  onPageChanged: _onPageChanged,
                  itemCount: widget.items.length,
                  itemBuilder: (context, i) {
                    // A video page wears the player's queue keys over the
                    // gallery's own video list; a picture page has no player.
                    final videoQueueIndex = _videoPageIndices.indexOf(i);
                    final isVideoPage = videoQueueIndex >= 0;
                    return _ViewerPage(
                      key: _pageKeys.putIfAbsent(
                        i,
                        GlobalKey<_ViewerPageState>.new,
                      ),
                      ref: widget.items[i],
                      // A PageView keeps its neighbours alive, so a video page
                      // must be told whether the reader is on it: otherwise the
                      // previous video keeps its player (and its soundtrack)
                      // running while the swipe settles on the next picture.
                      active: i == _liveVideoPage,
                      // A neighbour keeps its paused player so a swipe back
                      // resumes it instead of opening another one.
                      keepWarm: (i - _index).abs() <= 1,
                      touchGestures: _touchDrivesGestures,
                      animation: i < widget.animations.length
                          ? widget.animations[i]
                          : null,
                      playerPage:
                          i < widget.videoPages.length && widget.videoPages[i],
                      metadata: i < widget.metadata.length
                          ? widget.metadata[i]
                          : null,
                      chatId: widget.messageActions?.chatId,
                      messageId:
                          i < (widget.messageActions?.messageIds.length ?? 0)
                          ? widget.messageActions!.messageIds[i]
                          : null,
                      accountSlot: widget.accountSlot,
                      videoTitle: isVideoPage ? _videoTitleFor(i) : null,
                      // The queue keys step the gallery's VIDEOS (skipping the
                      // pictures between them); the pager's swipe still steps
                      // every object, which is the gallery's own gesture.
                      onNavigate: isVideoPage
                          ? (delta) =>
                                _jumpToVideoQueueIndex(videoQueueIndex + delta)
                          : null,
                      canNavigate: isVideoPage
                          ? (delta) {
                              final target = videoQueueIndex + delta;
                              return target >= 0 &&
                                  target < _videoPageIndices.length;
                            }
                          : null,
                      previousVideo: isVideoPage && videoQueueIndex > 0
                          ? _videoQueueItems[videoQueueIndex - 1]
                          : null,
                      nextVideo:
                          isVideoPage &&
                              videoQueueIndex < _videoQueueItems.length - 1
                          ? _videoQueueItems[videoQueueIndex + 1]
                          : null,
                      onDemandQueue: isVideoPage && _videoQueueItems.length >= 2
                          ? VideoPlaybackQueue(
                              items: _videoQueueItems,
                              index: videoQueueIndex,
                            )
                          : null,
                      onDemandSelect: isVideoPage
                          ? _jumpToVideoQueueIndex
                          : null,
                      onOpenPlayer: widget.onOpenPlayer == null
                          ? null
                          : () => unawaited(widget.onOpenPlayer!(i)),

                      videoStreamQuery: widget.videoStreamQuery,
                      onPinchStart: () {
                        setState(() {
                          _dragY = 0;
                          _zoomed = true;
                        });
                        _pageController.jumpToPage(_index);
                      },
                      onZoomChanged: (z) {
                        if (z != _zoomed) setState(() => _zoomed = z);
                      },
                    );
                  },
                ),
              ),
            ),
          ),
          if (!playerOwnsChrome)
            Positioned(
              top: topChromeInsetOf(context) + 8,
              // The viewer covers the whole window, so on macOS the row would
              // otherwise sit under the traffic lights. Both sides move in by the
              // same clearance to keep the counter centred on the window.
              left: 16 + _chromeInset,
              right: 16 + _chromeInset + _settingsInset,
              child: Opacity(
                opacity: _chromeVisible ? 1 - progress : 0,
                child: IgnorePointer(
                  ignoring: !_chromeVisible,
                  child: Row(
                    children: [
                      _circleAppIcon(
                        HeroAppIcons.xmark,
                        () => Navigator.of(context).pop(),
                        label: AppStringKeys.musicPlayerClose,
                        key: const ValueKey('image-viewer-close'),
                      ),
                      Expanded(
                        child: Center(
                          child: widget.items.length > 1
                              ? Container(
                                  key: const ValueKey('image-viewer-counter'),
                                  height: 32,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(
                                      0xFFFFFFFF,
                                    ).withValues(alpha: 0.18),
                                    borderRadius: BorderRadius.circular(
                                      AppRadius.lg,
                                    ),
                                  ),
                                  // A Container given an alignment grows to its
                                  // constraints, which here is the whole width
                                  // between the buttons: the counter rendered as a
                                  // bar across the window. Centring with a width
                                  // factor keeps the pill around its text.
                                  child: Center(
                                    widthFactor: 1,
                                    child: Text(
                                      '${_index + 1} / ${widget.items.length}',
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w500,
                                        foreground: Paint()
                                          ..color = const Color(0xFFFFFFFF)
                                          ..blendMode = BlendMode.difference,
                                      ),
                                    ),
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                      ),
                      _circleAppIcon(
                        HeroAppIcons.ellipsis,
                        _runningAction
                            ? null
                            : () {
                                if (widget.onMore != null) {
                                  unawaited(_runAction(widget.onMore!));
                                } else {
                                  setState(() => _menuVisible = !_menuVisible);
                                }
                              },
                        label: AppStringKeys.momentsMore,
                        key: const ValueKey('image-viewer-more'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (_menuVisible && !playerOwnsChrome)
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (_) => setState(() => _menuVisible = false),
                child: const SizedBox.expand(),
              ),
            ),
          if (_menuVisible)
            Positioned(
              top: topChromeInsetOf(context) + 56,
              bottom: 12,
              right: 16 + _chromeInset,
              child: Align(
                alignment: Alignment.topRight,
                child: SingleChildScrollView(
                  child: _ViewerActionsMenu(
                    canCopy: DesktopClipboardImageService.canWriteImage,
                    onExtract:
                        !playerOwnsChrome && ImageTextRecognition.supported
                        ? _extractCurrentImage
                        : null,
                    messageActions: _currentMessageId == null
                        ? null
                        : widget.messageActions,
                    onCopy: () => unawaited(_copyCurrentImage()),
                    onSave: () => unawaited(_saveCurrentImage()),
                    onViewInChat: () => unawaited(_viewInChat()),
                    onReply: widget.messageActions?.onReply == null
                        ? null
                        : () => unawaited(_viewInChat(reply: true)),
                    onShowMetadata: _currentMetadata == null
                        ? null
                        : () => unawaited(_showMetadata()),
                    onDismiss: () => setState(() => _menuVisible = false),
                  ),
                ),
              ),
            ),
          if (widget.primaryActionLabel != null &&
              widget.onPrimaryAction != null &&
              !playerOwnsChrome)
            Positioned(
              left: 22 + _chromeInset,
              right: 22 + _chromeInset,
              bottom: MediaQuery.paddingOf(context).bottom + 18,
              child: Opacity(
                opacity: _chromeVisible ? 1 - progress : 0,
                child: IgnorePointer(
                  ignoring: !_chromeVisible,
                  child: AppInteractiveSurface(
                    semanticLabel: widget.primaryActionLabel,

                    borderRadius: BorderRadius.circular(AppRadius.card),
                    onTap: _runningAction
                        ? null
                        : () => unawaited(_runAction(widget.onPrimaryAction!)),
                    child: Container(
                      key: const ValueKey('image-viewer-primary-action'),
                      height: 48,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: AppTheme.brand,
                        borderRadius: BorderRadius.circular(AppRadius.card),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x55000000),
                            blurRadius: 18,
                            offset: Offset(0, 6),
                          ),
                        ],
                      ),
                      child: _runningAction
                          ? const AppActivityIndicator(
                              size: 20,
                              color: Color(0xFFFFFFFF),
                            )
                          : Text(
                              widget.primaryActionLabel!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: AppTheme.onBrand,
                                fontSize: 16,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _circleAppIcon(
    AppIconData name,
    VoidCallback? onTap, {
    required String label,
    Key? key,
  }) => LabeledTap(
    key: key,
    label: AppStrings.t(label),
    onTap: onTap,
    borderRadius: BorderRadius.circular(20),
    child: Container(
      width: 40,
      height: 40,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: const Color(0xFFFFFFFF).withValues(alpha: 0.18),
        shape: BoxShape.circle,
      ),
      child: _DifferenceGlyph(name, size: 18),
    ),
  );
}

/// Paints an icon glyph white with a difference blend, so it inverts against
/// the image under it: black over light photos, white over dark ones. A plain
/// white glyph vanished on light images behind the translucent white circle.
class _DifferenceGlyph extends StatelessWidget {
  const _DifferenceGlyph(this.icon, {required this.size});

  final AppIconData icon;
  final double size;

  @override
  Widget build(BuildContext context) {
    final data = icon.data;
    return SizedBox.square(
      dimension: size,
      child: Center(
        child: Text(
          String.fromCharCode(data.codePoint),
          textDirection: TextDirection.ltr,
          style: TextStyle(
            inherit: false,
            fontFamily: data.fontFamily,
            package: data.fontPackage,
            fontFamilyFallback: data.fontFamilyFallback,
            fontSize: size,
            height: 1,
            leadingDistribution: TextLeadingDistribution.even,
            foreground: Paint()
              ..color = const Color(0xFFFFFFFF)
              ..blendMode = BlendMode.difference,
          ),
        ),
      ),
    );
  }
}

/// Saves a gallery image the way the viewer's own `…` menu does: into the
/// photo library on phones, into a folder the user picks on desktop. Entry
/// points that replace the built-in `…` menu — the profile featured-photo
/// sheet — call this so both menus behave identically.
Future<void> saveViewerImage(BuildContext context, TdFileRef ref) async {
  final isDesktop = isDesktopTargetPlatform(defaultTargetPlatform);
  try {
    if (isDesktop) {
      final outcome = await MediaDownloadService.saveMedia(
        file: ref,
        isVideo: false,
      );
      if (!context.mounted) return;
      final feedback = MediaDownloadService.feedbackFor(outcome);
      if (feedback != null) {
        showToast(context, feedback, visibleFor: const Duration(seconds: 2));
      }
      return;
    }
    DateTime? progressShownAt;
    final progressTimer = Timer(const Duration(milliseconds: 500), () {
      if (!context.mounted) return;
      progressShownAt = DateTime.now();
      showToast(
        context,
        AppStringKeys.chatSavingToPhotos,
        visibleFor: const Duration(milliseconds: 900),
      );
    });
    MediaLibrarySaveResult result;
    try {
      final path = await TdFileCenter.shared.pathFor(ref);
      if (path == null || !await File(path).exists()) {
        result = MediaLibrarySaveResult.failed;
      } else {
        result = await MediaLibrarySaver.savePreparedFile(
          File(path),
          isVideo: false,
        );
      }
    } finally {
      progressTimer.cancel();
    }
    if (!context.mounted) return;
    if (progressShownAt case final shownAt?) {
      final remaining =
          const Duration(milliseconds: 1400) -
          DateTime.now().difference(shownAt);
      if (remaining > Duration.zero) {
        await Future<void>.delayed(remaining);
      }
      if (!context.mounted) return;
    }
    showToast(context, switch (result) {
      MediaLibrarySaveResult.saved => AppStringKeys.chatSavedToPhotos,
      MediaLibrarySaveResult.permissionDenied =>
        AppStringKeys.chatSaveToPhotosPermissionDenied,
      MediaLibrarySaveResult.failed || MediaLibrarySaveResult.unsupported =>
        AppStringKeys.chatSaveToPhotosFailed,
    }, visibleFor: const Duration(seconds: 2));
  } catch (_) {
    if (!context.mounted) return;
    showToast(
      context,
      AppStringKeys.chatSaveToPhotosFailed,
      visibleFor: const Duration(seconds: 2),
    );
  }
}

class _ViewerPage extends StatefulWidget {
  const _ViewerPage({
    super.key,
    required this.ref,
    required this.onZoomChanged,
    required this.onPinchStart,
    this.animation,
    this.active = true,
    this.keepWarm = false,
    this.touchGestures = true,
    this.playerPage = false,
    this.metadata,
    this.chatId,
    this.messageId,
    this.accountSlot,
    this.videoTitle,
    this.videoStreamQuery,
    this.onNavigate,
    this.canNavigate,
    this.previousVideo,
    this.nextVideo,
    this.onDemandQueue,
    this.onDemandSelect,
    this.onOpenPlayer,
  });
  final TdFileRef ref;
  final TdFileRef? animation;

  /// Whether [animation] is a video to play, rather than a looping clip to
  /// preview silently.
  final bool playerPage;

  /// Facts about this page's media (size, duration), from the gallery entry
  /// point. A video page uses them for its poster ratio and scrubber labels
  /// while the stream is still resolving them.
  final MediaMetadata? metadata;

  /// Where this page's message lives, so the player can store and restore a
  /// resume position exactly like it does from the player route.
  final int? chatId;
  final int? messageId;

  /// The account this page's file belongs to (the player route's queue items
  /// carry the same), so the stream query reaches the right client.
  final int? accountSlot;

  /// The player chrome's title for this page — the caption/chat-title the
  /// player route shows. Null falls back to the file name.
  final String? videoTitle;

  /// Test hook: the player's TDLib query source.
  final TdVideoStreamQuery? videoStreamQuery;

  /// Where the player's queue step lands: the neighbouring VIDEO page of the
  /// gallery, skipping any pictures between them. The pager's own swipe is
  /// separate and still steps every object.
  final ValueChanged<int>? onNavigate;

  /// Whether that step has a neighbouring video to land on.
  final bool Function(int delta)? canNavigate;

  /// The gallery's video list around this page, so the player wears its own
  /// prev/next keys and episode list exactly as it does on the player route.
  final VideoPlaybackItem? previousVideo;
  final VideoPlaybackItem? nextVideo;
  final VideoPlaybackQueue? onDemandQueue;
  final ValueChanged<int>? onDemandSelect;

  /// Opens this page in the player route. The page itself is already the same
  /// player with the same queue keys; this is the hand-over the reader can
  /// still ask for.
  final VoidCallback? onOpenPlayer;

  /// Whether the host's raw pointer path owns pinch, pan and double tap.
  ///
  /// When true the page's own framework recognizers are switched off, so a
  /// drag at fit scale reaches the pager and the dismiss gesture instead of
  /// being consumed as a pan.
  final bool touchGestures;

  /// Whether this page is the one on screen; a PageView keeps its neighbours
  /// mounted and TickerMode stays enabled for them.
  final bool active;

  /// Whether an inactive page keeps its paused player for the swipe back.
  final bool keepWarm;
  final ValueChanged<bool> onZoomChanged;
  final VoidCallback onPinchStart;

  @override
  State<_ViewerPage> createState() => _ViewerPageState();
}

class _ViewerPageState extends State<_ViewerPage>
    with TickerProviderStateMixin, AutomaticKeepAliveClientMixin {
  /// A neighbour keeps its built page — and its paused player — so the swipe
  /// back resumes the same decoder instead of opening another one. The pager's
  /// own cache window drops a page the moment it leaves the viewport, which
  /// made every swipe pay for a fresh open.
  @override
  bool get wantKeepAlive => widget.keepWarm;

  final _controller = TransformationController();
  AnimationController? _zoomAnimation;
  final _touches = <int, Offset>{};
  bool _touchZoomActive = false;
  double _pinchStartSpan = 1;
  double _pinchStartScale = 1;
  Offset _pinchScenePoint = Offset.zero;
  File? _file;
  File? _thumbnailFile;
  int _resolutionGeneration = 0;

  double get _scale => _controller.value.getMaxScaleOnAxis();

  /// Whether the picture is zoomed in, so the host must stop paging and
  /// dismissing and let this page pan instead.
  bool get isZoomed => _touchZoomActive || _scale > 1.01;

  /// A video page plays its own surface: it does not zoom, and taps belong to
  /// the player's controls rather than to the viewer's chrome.
  bool get isVideoPage => widget.playerPage && widget.animation != null;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onTransform);
    _resolveFiles();
  }

  @override
  void didUpdateWidget(covariant _ViewerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.keepWarm != widget.keepWarm) updateKeepAlive();
    if (!_isSameFile(oldWidget.ref, widget.ref)) {
      _file = null;
      _thumbnailFile = null;
      _controller.value = Matrix4.identity();
      widget.onZoomChanged(false);
      _resolveFiles();
    }
  }

  bool _isSameFile(TdFileRef a, TdFileRef b) =>
      a.id == b.id &&
      a.localPath == b.localPath &&
      a.thumbnail?.id == b.thumbnail?.id &&
      a.thumbnail?.localPath == b.thumbnail?.localPath;

  void _resolveFiles() {
    final generation = ++_resolutionGeneration;
    final ref = widget.ref;
    TdFileCenter.shared.pathFor(ref).then((path) {
      if (!mounted || generation != _resolutionGeneration || path == null) {
        return;
      }
      setState(() => _file = File(path));
    });

    final thumbnail = ref.thumbnail;
    if (thumbnail == null || thumbnail.id == ref.id) return;
    TdFileCenter.shared.pathFor(thumbnail).then((path) {
      if (!mounted || generation != _resolutionGeneration || path == null) {
        return;
      }
      setState(() => _thumbnailFile = File(path));
    });
  }

  void _onTransform() {
    widget.onZoomChanged(isZoomed);
  }

  // A second finger can take over even when a gallery swipe or dismiss drag
  // has already won the gesture arena before the scale recognizer starts.
  void _onPointerDown(PointerDownEvent event) {
    if (isVideoPage) return;
    _zoomAnimation?.stop();
    _touches[event.pointer] = event.localPosition;
    if (_touches.length != 2) return;
    setState(() => _touchZoomActive = true);
    widget.onPinchStart();
    final points = _touches.values.take(2).toList();
    _pinchStartSpan = math.max(1, (points[1] - points[0]).distance);
    _pinchStartScale = _scale;
    _pinchScenePoint = _controller.toScene((points[0] + points[1]) / 2);
  }

  void _onPointerMove(PointerMoveEvent event, Size viewport) {
    final previous = _touches[event.pointer];
    if (previous == null) return;
    _touches[event.pointer] = event.localPosition;
    if (_touchZoomActive) {
      if (_touches.length >= 2) {
        final points = _touches.values.take(2).toList();
        final scale =
            (_pinchStartScale *
                    (points[1] - points[0]).distance /
                    _pinchStartSpan)
                .clamp(1.0, 5.0);
        _setTouchTransform(
          scale,
          (points[0] + points[1]) / 2 - _pinchScenePoint * scale,
          viewport,
        );
      } else {
        final translation = _controller.value.getTranslation();
        _setTouchTransform(
          _scale,
          Offset(translation.x, translation.y) + event.localPosition - previous,
          viewport,
        );
      }
      return;
    }
    // One finger pans a zoomed picture. At fit scale the drag belongs to the
    // host (pager or dismiss), so it is left alone here.
    if (_touches.length == 1 && _scale > 1.01) {
      final translation = _controller.value.getTranslation();
      _setTouchTransform(
        _scale,
        Offset(translation.x, translation.y) + event.localPosition - previous,
        viewport,
      );
    }
  }

  void _setTouchTransform(double scale, Offset offset, Size viewport) {
    _controller.value = Matrix4.identity()
      ..setTranslationRaw(
        offset.dx.clamp(viewport.width * (1 - scale), 0),
        offset.dy.clamp(viewport.height * (1 - scale), 0),
        0,
      )
      ..scaleByDouble(scale, scale, 1, 1);
  }

  void _onPointerEnd(PointerEvent event) {
    _touches.remove(event.pointer);
    if (_touches.isEmpty && _touchZoomActive) {
      setState(() => _touchZoomActive = false);
      _onTransform();
    }
  }

  /// The double-tap zoom Nagram uses: 3x about the point under the finger,
  /// animated, and back to fit on the next one.
  static const _doubleTapScale = 3.0;
  static const _zoomDuration = Duration(milliseconds: 250);

  void _toggleZoomAt(Offset globalFocal) {
    final render = context.findRenderObject();
    final viewport = context.size;
    if (render is! RenderBox || !render.hasSize || viewport == null) return;
    _animateZoom(render.globalToLocal(globalFocal), viewport);
  }

  /// Keeps the scene point under [focal] where the finger put it.
  ///
  /// Scaling about the origin (the old behaviour) dragged the tapped detail
  /// off towards the top-left corner, so the zoom never landed on what the
  /// reader pointed at. The translation that holds the focal point still is
  /// `focal - scene * scale`, clamped so the picture keeps covering the page.
  void _animateZoom(Offset focal, Size viewport) {
    final zooming = _scale <= 1.01;
    final next = zooming ? _doubleTapScale : 1.0;
    final scene = _controller.toScene(focal);
    final target = zooming ? focal - scene * next : Offset.zero;
    final startScale = _scale;
    final translation = _controller.value.getTranslation();
    final start = Offset(translation.x, translation.y);
    _zoomAnimation?.dispose();
    final animation = AnimationController(vsync: this, duration: _zoomDuration);
    _zoomAnimation = animation;
    animation.addListener(() {
      final t = Curves.easeOutCubic.transform(animation.value);
      _setTouchTransform(
        startScale + (next - startScale) * t,
        Offset.lerp(start, target, t)!,
        viewport,
      );
    });
    animation.addStatusListener((status) {
      if (status == AnimationStatus.completed) _onTransform();
    });
    unawaited(animation.forward());
  }

  @override
  void dispose() {
    _zoomAnimation?.dispose();
    _controller.removeListener(_onTransform);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context); // AutomaticKeepAliveClientMixin
    // Sized from the box this page is given, not MediaQuery: the viewer also
    // runs inside a desktop window and a split-layout pane, where the screen is
    // larger than the viewport and the image spilled past it.
    return LayoutBuilder(builder: _buildPage);
  }

  Widget _buildPage(BuildContext context, BoxConstraints constraints) {
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final size = constraints.biggest;
    final cacheWidth = (size.width * ratio).ceil();
    final cacheHeight = (size.height * ratio).ceil();
    Widget fittedImage(ImageProvider<Object> image) => SizedBox(
      width: size.width,
      height: size.height,
      child: Image(image: image, fit: BoxFit.contain),
    );
    Widget interactive(Widget child) {
      if (widget.touchGestures) {
        // A plain transform: pinch, pan and double tap are driven by the raw
        // pointer path. InteractiveViewer installs a ScaleGestureRecognizer
        // unconditionally — even with pan/scale disabled — and that recogniser
        // accepts any move past 36 px before the dismiss drag's 18 px slop can
        // claim it, which is what made a flick down (and a drifted tap) do
        // nothing at all.
        return AnimatedBuilder(
          animation: _controller,
          child: child,
          builder: (context, child) =>
              Transform(transform: _controller.value, child: child),
        );
      }
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onDoubleTapDown: (details) => _toggleZoomAt(details.globalPosition),
        child: InteractiveViewer(
          transformationController: _controller,
          minScale: 1,
          maxScale: 5,
          trackpadScrollCausesScale: true,
          // Keep a finite viewport-sized child for both the real image and its
          // full image and every thumbnail. Previously only a fully downloaded
          // file or an in-memory mini-thumbnail was put in InteractiveViewer,
          // so images still resolving from TDLib could not be zoomed at all.
          child: child,
        ),
      );
    }

    if (widget.animation case final animation?) {
      if (widget.playerPage) {
        // A video page is the real player, not a silent loop: it streams from
        // TDLib, plays with its own transport, and keeps the still as the
        // poster until the first frame is on screen. The page lives inside the
        // pager, so the player is told whether it is the one being watched — a
        // neighbour page off screen must not keep decoding or keep playing
        // sound.
        //
        // It is NOT wrapped in the zoom surface: a native video surface does
        // not survive an arbitrary matrix transform, and pinching is not what
        // the reader opened a video for.
        return SizedBox(
          width: size.width,
          height: size.height,
          child: VideoPlayerView(
            key: ValueKey('gallery-video-${animation.id}'),
            video: animation,
            accountSlot: widget.accountSlot,
            thumb: widget.ref,
            width: widget.metadata?.width,
            height: widget.metadata?.height,
            durationSeconds: widget.metadata?.durationSeconds,
            title: widget.videoTitle ?? widget.metadata?.fileName ?? '',
            // One player, 1:1: the default full-screen presentation with every
            // gesture it has — vertical brightness/volume, hold to speed up,
            // the dismiss drag, the chrome — and its queue keys (prev/next,
            // episode list) over the gallery's own video list. Only the swipe
            // belongs to the pager, and the viewer keeps the route, so a
            // finished clip does not pop it.
            hostOwnsRoute: true,
            onNavigate: widget.onNavigate,
            canNavigate: widget.canNavigate,
            previousVideo: widget.previousVideo,
            nextVideo: widget.nextVideo,
            onDemandQueue: widget.onDemandQueue,
            onDemandSelect: widget.onDemandSelect,
            onToggleFullscreen: widget.onOpenPlayer,
            active: widget.active,
            keepWarm: widget.keepWarm,
            sourceChatId: widget.chatId,
            messageId: widget.messageId,
            streamQuery: widget.videoStreamQuery,
          ),
        );
      }
      // A looping clip (animated avatar, GIF) keeps its silent preview inside
      // the same zoom surface as a still, exactly as before.
      return interactive(
        SizedBox(
          width: size.width,
          height: size.height,
          child: LoopingVideoView(
            file: animation,
            fallback: widget.ref,
            active: widget.active,
          ),
        ),
      );
    }
    if (_file == null) {
      if (_thumbnailFile != null) {
        return interactive(
          fittedImage(
            ResizeImage(
              FileImage(_thumbnailFile!),
              width: cacheWidth,
              height: cacheHeight,
              policy: ResizeImagePolicy.fit,
            ),
          ),
        );
      }
      if (widget.ref.miniThumb != null) {
        return Center(
          child: interactive(
            fittedImage(
              ResizeImage(
                MemoryImage(widget.ref.miniThumb!),
                width: cacheWidth,
                height: cacheHeight,
                policy: ResizeImagePolicy.fit,
              ),
            ),
          ),
        );
      }
      return const Center(
        child: AppActivityIndicator(size: 24, color: Color(0xFFFFFFFF)),
      );
    }
    return interactive(
      fittedImage(
        ResizeImage(
          FileImage(_file!),
          width: cacheWidth,
          height: cacheHeight,
          policy: ResizeImagePolicy.fit,
        ),
      ),
    );
  }
}

/// The dropdown opened by the viewer's `…` button: copy / save the current
/// image, and jump back to its chat when the entry point supplied message
/// anchors. Styled after the desktop preview window's more menu.
class _ViewerActionsMenu extends StatelessWidget {
  const _ViewerActionsMenu({
    required this.canCopy,
    required this.onExtract,
    required this.onCopy,
    required this.onSave,
    required this.onViewInChat,
    required this.onDismiss,
    this.messageActions,
    this.onReply,
    this.onShowMetadata,
  });

  final bool canCopy;
  final VoidCallback? onExtract;
  final ImageViewerMessageActions? messageActions;
  final VoidCallback onCopy;
  final VoidCallback onSave;
  final VoidCallback onViewInChat;
  final VoidCallback? onReply;
  final VoidCallback? onShowMetadata;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('image-viewer-actions-menu'),
      width: 204,
      padding: const EdgeInsets.symmetric(vertical: 5),
      decoration: BoxDecoration(
        color: const Color(0xF5222327),
        borderRadius: BorderRadius.circular(AppRadius.control),
        border: Border.all(color: const Color(0xFF3B3D42)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 16,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (messageActions != null) ...[
            _ViewerActionsMenuItem(
              key: const ValueKey('image-viewer-action-view-in-chat'),
              icon: HeroAppIcons.arrowRight,
              label: AppStringKeys.messageViewInChat.l10n(context),
              onTap: onViewInChat,
            ),
            if (onReply != null)
              _ViewerActionsMenuItem(
                key: const ValueKey('image-viewer-action-reply'),
                icon: HeroAppIcons.quoteLeft,
                label: AppStringKeys.chatInputBarReply.l10n(context),
                onTap: onReply!,
              ),
          ],
          if (onExtract case final extract?)
            _ViewerActionsMenuItem(
              key: const ValueKey('image-viewer-action-extract'),
              icon: HeroAppIcons.font,
              label: AppStringKeys.imageExtractText.l10n(context),
              onTap: extract,
            ),
          if (canCopy)
            _ViewerActionsMenuItem(
              key: const ValueKey('image-viewer-action-copy'),
              icon: HeroAppIcons.image,
              label: AppStringKeys.messageActionCopyImage.l10n(context),
              onTap: onCopy,
            ),
          _ViewerActionsMenuItem(
            key: const ValueKey('image-viewer-action-save'),
            icon: HeroAppIcons.download,
            label: AppStringKeys.messageActionSaveToPhotos.l10n(context),
            onTap: onSave,
          ),
          if (onShowMetadata != null)
            _ViewerActionsMenuItem(
              key: const ValueKey('image-viewer-action-metadata'),
              icon: HeroAppIcons.circleInfo,
              label: AppStringKeys.mediaMetadataViewInfo.l10n(context),
              onTap: onShowMetadata!,
            ),
        ],
      ),
    );
  }
}

class _ViewerActionsMenuItem extends StatelessWidget {
  const _ViewerActionsMenuItem({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final AppIconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return AppInteractiveSurface(
      semanticLabel: label,
      onTap: onTap,
      child: SizedBox(
        height: 36,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11),
          child: Row(
            children: [
              AppIcon(icon, size: 16, color: const Color(0xFFCACCD0)),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFFE8E9EB),
                    fontSize: 13,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
