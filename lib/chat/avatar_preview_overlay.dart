//
//  avatar_preview_overlay.dart
//
//  The full-screen avatar preview shown when a group member's avatar is held:
//  a large rounded-square photo above a compact action panel.
//

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../components/app_icons.dart';
import '../components/app_interactive_surface.dart';
import '../components/photo_avatar.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_motion.dart';
import '../theme/app_theme.dart';

class AvatarPreviewMenuAction {
  const AvatarPreviewMenuAction({
    required this.id,
    required this.label,
    required this.icon,
    required this.onSelected,
  });

  final String id;
  final String label;
  final AppIconData icon;
  final VoidCallback onSelected;
}

class AvatarPreviewData {
  const AvatarPreviewData({
    required this.title,
    required this.photo,
    required this.actions,
    this.isDeleted = false,
    this.accountSlot,
  });

  final String title;
  final TdFileRef? photo;
  final List<AvatarPreviewMenuAction> actions;
  final bool isDeleted;

  /// The account that owns [photo]. File ids are per-account, so the preview
  /// resolves them from this slot even if another account is active.
  final int? accountSlot;
}

/// Opens the avatar preview above the current route. The overlay owns both the
/// large photo and the action panel; the route animation drives their entrance
/// and exit together.
Future<void> showAvatarPreviewOverlay(
  BuildContext context, {
  required AvatarPreviewData data,
}) {
  final reduceMotion = AppMotion.isReduced(context);
  final barrierLabel = AppStrings.t(AppStringKeys.confirmCancel);
  return Navigator.of(context, rootNavigator: true).push(
    PageRouteBuilder<void>(
      opaque: false,
      barrierDismissible: true,
      barrierColor: Colors.transparent,
      barrierLabel: barrierLabel,
      transitionDuration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 190),
      reverseTransitionDuration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 150),
      pageBuilder: (routeContext, animation, secondaryAnimation) =>
          AvatarPreviewOverlay(data: data, animation: animation),
      transitionsBuilder: (context, animation, secondaryAnimation, child) =>
          child,
    ),
  );
}

/// Android's overshoot interpolator with the light tension the preview uses.
class _AvatarPreviewOpenCurve extends Curve {
  const _AvatarPreviewOpenCurve();

  @override
  double transformInternal(double t) {
    const tension = 1.02;
    final u = t - 1.0;
    return u * u * ((tension + 1.0) * u + tension) + 1.0;
  }
}

class _AvatarPreviewCloseCurve extends Curve {
  const _AvatarPreviewCloseCurve();

  @override
  double transformInternal(double t) {
    // Ease out quint, the close motion of the preview.
    final u = 1.0 - t;
    return 1.0 - u * u * u * u * u;
  }
}

class AvatarPreviewOverlay extends StatefulWidget {
  const AvatarPreviewOverlay({
    super.key,
    required this.data,
    required this.animation,
  });

  final AvatarPreviewData data;
  final Animation<double> animation;

  @override
  State<AvatarPreviewOverlay> createState() => _AvatarPreviewOverlayState();
}

class _AvatarPreviewOverlayState extends State<AvatarPreviewOverlay> {
  late final int _activeSlotAtMount;
  StreamSubscription<int>? _slotSub;

  @override
  void initState() {
    super.initState();
    _activeSlotAtMount = TdClient.shared.activeSlot;
    _slotSub = TdClient.shared.subscribeActiveSlotChanges().listen((slot) {
      final ownerSlot = widget.data.accountSlot ?? _activeSlotAtMount;
      if (!mounted || slot == ownerSlot) return;
      Navigator.of(context).maybePop();
    });
  }

  @override
  void dispose() {
    _slotSub?.cancel();
    super.dispose();
  }

  double _progress() {
    final animation = widget.animation;
    final value = animation.value.clamp(0.0, 1.0);
    if (animation.status == AnimationStatus.reverse) {
      final closing = 1.0 - value;
      return 1.0 - const _AvatarPreviewCloseCurve().transform(closing);
    }
    return const _AvatarPreviewOpenCurve().transform(value);
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final reduceMotion = AppMotion.isReduced(context);
    return AnimatedBuilder(
      animation: widget.animation,
      builder: (context, _) {
        final value = reduceMotion ? 1.0 : _progress();
        final fade = value.clamp(0.0, 1.0);
        final c = context.colors;
        return AvatarPreviewSurface(
          key: const ValueKey('avatarPreviewOverlay'),
          child: LayoutBuilder(
            builder: (context, constraints) {
              return Stack(
                children: [
                  Positioned.fill(
                    child: GestureDetector(
                      key: const ValueKey('avatarPreviewBackdrop'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => Navigator.of(context).maybePop(),
                      child: BackdropFilter(
                        filter: ui.ImageFilter.blur(
                          sigmaX: 16 * fade,
                          sigmaY: 16 * fade,
                        ),
                        child: ColoredBox(
                          color: Colors.black.withValues(alpha: 0.32 * fade),
                        ),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: Opacity(
                      opacity: fade,
                      child: Transform.scale(
                        scale: 0.7 + 0.3 * value,
                        child: SafeArea(
                          child: LayoutBuilder(
                            builder: (context, safe) {
                              final width = safe.maxWidth;
                              final height = safe.maxHeight;
                              final menuHeight = data.actions.length * 48 + 16;
                              final maxAvatarSize = math.max(
                                0.0,
                                math.min(width, height) - 24,
                              );
                              final minAvatarSize = math.min(
                                60.0,
                                maxAvatarSize,
                              );
                              final avatarSize = (height - menuHeight - 48)
                                  .clamp(minAvatarSize, maxAvatarSize);
                              final verticalOffset =
                                  (height - avatarSize - menuHeight - 48) / 2;
                              final avatarTop = verticalOffset + 8;
                              final menuTop =
                                  verticalOffset + 8 + avatarSize + 4;
                              return Stack(
                                children: [
                                  Positioned(
                                    top: avatarTop,
                                    left: (width - avatarSize) / 2,
                                    width: avatarSize,
                                    height: avatarSize,
                                    child: Transform.translate(
                                      offset: Offset(0, 40 * (1 - value)),
                                      child: _AvatarPreviewPhoto(
                                        data: data,
                                        size: avatarSize,
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    top: menuTop,
                                    left: 4,
                                    right: 4,
                                    child: Transform.translate(
                                      offset: Offset(0, -70 * (1 - value)),
                                      child: Transform.scale(
                                        scale: 0.95 + 0.05 * value,
                                        child: Align(
                                          alignment:
                                              AlignmentDirectional.topStart,
                                          child: _AvatarPreviewMenu(
                                            data: data,
                                            width: math.min(width - 8, 212),
                                            contextColors: c,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

/// Project-owned full-screen surface for the preview route.
class AvatarPreviewSurface extends StatelessWidget {
  const AvatarPreviewSurface({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.transparent,
      child: SizedBox.expand(
        child: DefaultTextStyle(
          style: TextStyle(color: context.colors.textPrimary, fontSize: 16),
          child: child,
        ),
      ),
    );
  }
}

class _AvatarPreviewPhoto extends StatelessWidget {
  const _AvatarPreviewPhoto({required this.data, required this.size});

  final AvatarPreviewData data;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('avatarPreviewAvatar'),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.30),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: PhotoAvatar(
        title: data.title,
        photo: data.photo,
        size: size,
        square: true,
        cornerRadius: 12,
        isDeleted: data.isDeleted,
        allowAnimation: false,
        accountSlot: data.accountSlot,
      ),
    );
  }
}

class _AvatarPreviewMenu extends StatelessWidget {
  const _AvatarPreviewMenu({
    required this.data,
    required this.width,
    required this.contextColors,
  });

  final AvatarPreviewData data;
  final double width;
  final AppColors contextColors;

  @override
  Widget build(BuildContext context) {
    final c = contextColors;
    return Container(
      key: const ValueKey('avatarPreviewMenu'),
      width: width,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.20),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: Container(
            decoration: BoxDecoration(
              color: c.navBar.withValues(alpha: 0.92),
              borderRadius: BorderRadius.circular(12),
            ),
            padding: const EdgeInsets.all(8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final action in data.actions)
                  AppInteractiveSurface(
                    key: ValueKey('avatar-preview-menu-${action.id}'),
                    semanticLabel: action.label,
                    isButton: true,
                    borderRadius: BorderRadius.circular(10),
                    onTap: () {
                      Navigator.of(context).pop();
                      action.onSelected();
                    },
                    child: SizedBox(
                      height: 48,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 18),
                        child: Row(
                          children: [
                            AppIcon(
                              action.icon,
                              size: 24,
                              color: c.textPrimary,
                            ),
                            const SizedBox(width: 19),
                            Expanded(
                              child: Text(
                                action.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 16,
                                  color: c.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
