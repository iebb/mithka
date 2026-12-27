import 'dart:io' show Platform;
import 'dart:ui';

import 'package:flutter/material.dart';
// The HarmonyOS SDK still exports ScrollCacheExtent only from rendering.
// ignore: unnecessary_import
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:mithka/l10n/app_localizations.dart';

import '../components/app_icons.dart';
import '../components/desktop_affordances.dart';
import '../components/photo_avatar.dart';
import '../components/settings_window_chrome.dart';
import '../components/ui_components.dart';
import '../theme/app_motion.dart';
import '../theme/app_theme.dart';
import 'call_elapsed_text.dart';
import 'desktop_call_media.dart';
import 'group_call_controller.dart';

class GroupCallScreen extends StatefulWidget {
  const GroupCallScreen({super.key, required this.controller});

  final GroupCallController controller;

  @override
  State<GroupCallScreen> createState() => _GroupCallScreenState();
}

class _GroupCallScreenState extends State<GroupCallScreen> {
  @override
  Widget build(BuildContext context) {
    final session = widget.controller.session;
    if (session == null) return const SizedBox.shrink();
    final participants = widget.controller.participants;
    final hasVideo = participants.any((participant) => participant.hasVideo);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Material(
        color: const Color(0xFF101720),
        child: Stack(
          fit: StackFit.expand,
          children: [
            _backdrop(participants),
            SafeArea(
              child: Column(
                children: [
                  _topBar(session.title, participants.length),
                  Expanded(
                    child: participants.isEmpty
                        ? _joiningState(session)
                        : _participantGrid(participants, hasVideo: hasVideo),
                  ),
                  CallElapsedText(
                    startedAt: session.startedAt,
                    style: const TextStyle(
                      color: Color(0xFFFFFFFF),
                      fontSize: 17,
                    ),
                  ),
                  const SizedBox(height: 14),
                  _controls(),
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _backdrop(List<GroupCallParticipant> participants) {
    final photo = participants
        .where((participant) => participant.photo != null)
        .map((participant) => participant.photo)
        .firstOrNull;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (photo != null)
          // Boundary outside the filter: every participant update repaints this
          // screen, and without it the full-viewport gaussian is rastered again
          // on each one instead of being re-composited.
          RepaintBoundary(
            child: ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: 42, sigmaY: 42),
              child: Transform.scale(
                scale: 1.18,
                child: TDImage(photo: photo, cornerRadius: 0),
              ),
            ),
          )
        else
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [Color(0xFF526272), Color(0xFF111820)],
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
              ),
            ),
          ),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0x8A22303D), Color(0xD90A0F14)],
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
            ),
          ),
        ),
      ],
    );
  }

  Widget _topBar(String title, int participantCount) {
    return Padding(
      // A window that draws its own caption buttons floats them over this
      // corner, so the bar keeps its trailing actions clear of them.
      padding: EdgeInsets.fromLTRB(
        16,
        8,
        16 + settingsWindowChromeInset(context),
        10,
      ),
      child: Row(
        children: [
          _GlassButton(
            icon: HeroAppIcons.pictureInPicture,
            tooltip: AppStrings.t(AppStringKeys.videoPlayerPictureInPicture),
            onTap: widget.controller.minimize,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (participantCount > 0)
                  Text(
                    AppStrings.plural(
                      AppStringKeys.chatMemberCount,
                      participantCount,
                    ),
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.66),
                      fontSize: 12,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          _GlassButton(
            icon: HeroAppIcons.users,
            tooltip: AppStrings.t(AppStringKeys.chatInfoGroupMembers),
            onTap: _showParticipants,
          ),
          const SizedBox(width: 10),
          _GlassButton(
            key: const ValueKey('groupCallVideoToggle'),
            icon: HeroAppIcons.video,
            tooltip: AppStrings.t(
              widget.controller.isVideoEnabled
                  ? AppStringKeys.callDisableVideo
                  : AppStringKeys.callEnableVideo,
            ),
            onTap: () => widget.controller.setVideoEnabled(
              !widget.controller.isVideoEnabled,
              front: widget.controller.useFrontCamera,
            ),
          ),
          if (widget.controller.isVideoEnabled) ...[
            const SizedBox(width: 10),
            _GlassButton(
              icon: HeroAppIcons.rotate,
              tooltip: AppStrings.t(AppStringKeys.callCamera),
              onTap: widget.controller.switchCamera,
            ),
          ],
        ],
      ),
    );
  }

  Widget _joiningState(ActiveGroupCall session) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const AppActivityIndicator(size: 30, color: Colors.white),
          const SizedBox(height: 16),
          Text(
            AppStrings.t(AppStringKeys.callConnecting),
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.78),
              fontSize: 15,
            ),
          ),
        ],
      ),
    );
  }

  Widget _participantGrid(
    List<GroupCallParticipant> participants, {
    required bool hasVideo,
  }) {
    if (!hasVideo) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 430, maxHeight: 500),
          child: GridView.builder(
            shrinkWrap: true,
            padding: const EdgeInsets.symmetric(horizontal: 34, vertical: 12),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: participants.length == 1 ? 1 : 2,
              mainAxisExtent: 154,
              crossAxisSpacing: 22,
              mainAxisSpacing: 12,
            ),
            itemCount: participants.length,
            itemBuilder: (_, index) => _draggableParticipant(
              participants[index],
              compactVoiceTile: true,
            ),
          ),
        ),
      );
    }

    final columns = participants.length <= 2 ? 1 : 2;
    return GridView.builder(
      // Roughly one tile row. A tile scrolled just off-screen keeps its platform
      // view instead of destroying the EGL renderer — rebuilding one costs tens
      // of milliseconds and drops every frame for that endpoint until it lands.
      scrollCacheExtent: const ScrollCacheExtent.pixels(260),
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        crossAxisSpacing: 6,
        mainAxisSpacing: 6,
        childAspectRatio: columns == 1 ? 1.18 : 0.78,
      ),
      itemCount: participants.length,
      itemBuilder: (_, index) => _draggableParticipant(participants[index]),
    );
  }

  Widget _draggableParticipant(
    GroupCallParticipant participant, {
    bool compactVoiceTile = false,
  }) {
    final tile = _ParticipantTile(
      participant: participant,
      controller: widget.controller,
      compactVoiceTile: compactVoiceTile,
    );
    return DragTarget<String>(
      // Without a key the grid matches tiles by index, so a reorder leaves the
      // platform view bound to the previous participant's video endpoint.
      key: ValueKey(participant.key),
      onWillAcceptWithDetails: (details) => details.data != participant.key,
      onAcceptWithDetails: (details) {
        widget.controller.moveParticipant(details.data, participant.key);
      },
      builder: (context, candidates, _) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: candidates.isEmpty
              ? null
              : Border.all(color: Colors.white, width: 2),
        ),
        child: LongPressDraggable<String>(
          data: participant.key,
          feedback: Material(
            color: Colors.transparent,
            child: SizedBox(width: 170, height: 210, child: tile),
          ),
          childWhenDragging: Opacity(opacity: 0.34, child: tile),
          child: tile,
        ),
      ),
    );
  }

  Widget _controls() {
    final controller = widget.controller;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _SquareCallButton(
            icon: controller.isMuted
                ? HeroAppIcons.microphoneSlash
                : HeroAppIcons.microphone,
            label: AppStringKeys.callMute,
            toggled: controller.isMuted,
            background: controller.isMuted
                ? Colors.white.withValues(alpha: 0.28)
                : Colors.white,
            foreground: controller.isMuted ? Colors.white : Colors.black,
            onTap: controller.toggleMute,
          ),
          // A desktop has no earpiece to switch from.
          if (controller.desktop == null)
            _SquareCallButton(
              icon: controller.isSpeaker
                  ? HeroAppIcons.volumeHigh
                  : HeroAppIcons.volumeXmark,
              label: AppStringKeys.callSpeakerphone,
              toggled: controller.isSpeaker,
              background: controller.isSpeaker
                  ? Colors.white
                  : Colors.white.withValues(alpha: 0.28),
              foreground: controller.isSpeaker ? Colors.black : Colors.white,
              onTap: controller.toggleSpeaker,
            ),
          _SquareCallButton(
            icon: HeroAppIcons.phoneSlash,
            label: AppStringKeys.callHangUp,
            background: const Color(0xFFFF3851),
            onTap: controller.end,
          ),
        ],
      ),
    );
  }

  void _showParticipants() {
    final participants = widget.controller.participants;
    showAppModalSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF202A34),
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: ListView.separated(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
          itemCount: participants.length,
          separatorBuilder: (_, _) =>
              Divider(color: Colors.white.withValues(alpha: 0.08), height: 1),
          itemBuilder: (_, index) {
            final participant = participants[index];
            return ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              leading: PhotoAvatar(
                title: participant.name,
                photo: participant.photo,
                size: 42,
              ),
              title: Text(
                participant.name,
                style: const TextStyle(color: Colors.white),
              ),
              trailing: AppIcon(
                participant.isMuted
                    ? HeroAppIcons.microphoneSlash
                    : HeroAppIcons.microphone,
                size: 19,
                color: participant.isSpeaking
                    ? const Color(0xFF31D17C)
                    : Colors.white.withValues(alpha: 0.55),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ParticipantTile extends StatelessWidget {
  const _ParticipantTile({
    required this.participant,
    required this.controller,
    required this.compactVoiceTile,
  });

  final GroupCallParticipant participant;
  final GroupCallController controller;
  final bool compactVoiceTile;

  @override
  Widget build(BuildContext context) {
    if (compactVoiceTile || !participant.hasVideo) {
      return _voiceTile();
    }
    final role = participant.isCurrentUser
        ? 'group:local'
        : 'group:${participant.videoEndpointId}';
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.lg),
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Colors.black),
          if (controller.desktop case final desktop?)
            DesktopCallVideoView(
              video: desktop.video(role),
              mirror: participant.isCurrentUser,
            )
          else if (Platform.isAndroid)
            AndroidView(
              viewType: 'mithka/video_view',
              creationParams: {'role': role},
              creationParamsCodec: const StandardMessageCodec(),
            )
          else if (Platform.isIOS)
            UiKitView(
              viewType: 'mithka/group_video_view',
              creationParams: {'role': role},
              creationParamsCodec: const StandardMessageCodec(),
            )
          else
            _voiceTile(),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  Colors.transparent,
                  Colors.black.withValues(alpha: 0.64),
                ],
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0.56, 1],
              ),
            ),
          ),
          Positioned(
            left: 12,
            right: 44,
            bottom: 11,
            child: Text(
              participant.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Positioned(right: 10, bottom: 9, child: _micBadge()),
        ],
      ),
    );
  }

  Widget _voiceTile() {
    return Container(
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: compactVoiceTile
            ? Colors.transparent
            : Colors.black.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: EdgeInsets.all(participant.isSpeaking ? 3 : 0),
                decoration: const BoxDecoration(
                  color: Color(0xFF31D17C),
                  shape: BoxShape.circle,
                ),
                child: PhotoAvatar(
                  title: participant.name,
                  photo: participant.photo,
                  size: compactVoiceTile ? 78 : 92,
                ),
              ),
              Positioned(right: -3, bottom: -3, child: _micBadge()),
            ],
          ),
          const SizedBox(height: 11),
          Text(
            participant.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _micBadge() {
    final active = participant.isSpeaking && !participant.isMuted;
    return Container(
      width: 28,
      height: 28,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: participant.isMuted
            ? const Color(0xFFFF5570)
            : active
            ? const Color(0xFF31D17C)
            : const Color(0xFF5B6672),
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white.withValues(alpha: 0.72)),
      ),
      child: AppIcon(
        participant.isMuted
            ? HeroAppIcons.microphoneSlash
            : HeroAppIcons.microphone,
        size: 15,
        color: Colors.white,
      ),
    );
  }
}

class _GlassButton extends StatelessWidget {
  const _GlassButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final AppIconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return DesktopTooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            width: 46,
            height: 46,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.28),
              borderRadius: BorderRadius.circular(AppRadius.card),
            ),
            child: AppIcon(icon, size: 23, color: Colors.white),
          ),
        ),
      ),
    );
  }
}

class _SquareCallButton extends StatelessWidget {
  const _SquareCallButton({
    required this.icon,
    required this.label,
    this.toggled,
    required this.background,
    required this.onTap,
    this.foreground = Colors.white,
  });

  final AppIconData icon;
  final Color background;
  final Color foreground;
  final String label;

  /// The on/off state for a control that keeps one name in both states.
  final bool? toggled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final name = label.l10n(context);
    return DesktopTooltip(
      message: name,
      child: Semantics(
        button: true,
        toggled: toggled,
        label: name,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            width: 66,
            height: 66,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(AppRadius.xl),
            ),
            child: AppIcon(icon, size: 29, color: foreground),
          ),
        ),
      ),
    );
  }
}
