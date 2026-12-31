//
//  call_microphone_notice.dart
//

import 'package:flutter/material.dart';
import 'package:mithka_call/mithka_call.dart';

import '../components/app_icons.dart';
import '../components/app_interactive_surface.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import 'desktop_call_media.dart';

/// Says that nobody hears the user. The call goes ahead without the
/// microphone, and nothing else tells.
class CallMicrophoneNotice extends StatefulWidget {
  const CallMicrophoneNotice({super.key, required this.media});
  final DesktopCallMedia media;

  @override
  State<CallMicrophoneNotice> createState() => _CallMicrophoneNoticeState();
}

class _CallMicrophoneNoticeState extends State<CallMicrophoneNotice>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Coming back from the system settings.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final denied =
        widget.media.permission(CallPermission.microphone) ==
        CallPermissionState.denied;
    if (!denied) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: AppInteractiveSurface(
        key: const Key('callMicrophoneDenied'),
        onTap: () =>
            widget.media.openPermissionSettings(CallPermission.microphone),
        borderRadius: BorderRadius.circular(AppRadius.card),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 14),
          decoration: BoxDecoration(
            color: AppTheme.tagRed,
            borderRadius: BorderRadius.circular(AppRadius.card),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const AppIcon(
                HeroAppIcons.microphoneSlash,
                size: 15,
                color: Colors.white,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  AppStrings.t(
                    AppStringKeys.composerMicrophonePermissionSettings,
                  ),
                  style: const TextStyle(fontSize: 13, color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
