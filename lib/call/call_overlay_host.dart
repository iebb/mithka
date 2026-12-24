import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../components/app_icons.dart';
import '../components/settings_window_chrome.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import 'call_manager.dart';
import 'call_screen.dart';
import 'group_call_screen.dart';
import 'remote_assist/remote_assist_controller.dart';
import 'remote_assist/remote_assist_views.dart';

/// Renders call surfaces above the app navigator so calls remain visible from
/// tab roots, conversations, and every other pushed page.
class GlobalCallOverlayHost extends StatelessWidget {
  const GlobalCallOverlayHost({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer<CallManager>(
      builder: (context, calls, _) {
        if (calls.groups.session != null) {
          if (calls.groups.isMinimized) {
            return _RestoreBubble(
              icon: HeroAppIcons.users,
              onTap: calls.groups.restore,
            );
          }
          return GroupCallScreen(controller: calls.groups);
        }
        final assist = context.read<RemoteAssistController?>();
        final media = calls.desktop;
        final Widget? call = calls.call == null
            ? null
            : calls.isMinimized
            ? _RestoreBubble(icon: HeroAppIcons.phone, onTap: calls.restore)
            : CallScreen(manager: calls);
        if (assist == null || media == null) {
          return call ?? const SizedBox.shrink();
        }
        return Stack(
          children: [
            if (call != null) Positioned.fill(child: call),
            Positioned.fill(
              child: RemoteAssistLayer(controller: assist, media: media),
            ),
          ],
        );
      },
    );
  }
}

/// What is left of a folded-away call.
class _RestoreBubble extends StatelessWidget {
  const _RestoreBubble({required this.icon, required this.onTap});
  final AppIconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // A window that draws its own caption buttons floats them over
    // this corner, so the bubble starts below that row.
    final captionHeight = SettingsWindowChrome.maybeOf(context) == null
        ? 0.0
        : AppMetric.windowCaptionButtonHeight;
    return Stack(
      children: [
        Positioned(
          top: MediaQuery.paddingOf(context).top + captionHeight + 12,
          right: 16,
          child: Semantics(
            button: true,
            label: AppStrings.t(AppStringKeys.callRestore),
            child: GestureDetector(
              key: const ValueKey('call-restore-bubble'),
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: Container(
                width: 58,
                height: 58,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFF253442),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.55),
                    width: 2,
                  ),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x55000000),
                      blurRadius: 16,
                      offset: Offset(0, 6),
                    ),
                  ],
                ),
                child: AppIcon(icon, size: 26, color: Colors.white),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
