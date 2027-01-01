//
//  chat_notice_bar.dart
//
//  One line above the messages: something to know, something to do, or both.
//

import 'package:flutter/widgets.dart';

import '../components/app_icons.dart';
import '../components/app_interactive_surface.dart';
import '../components/labeled_tap.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';

class ChatNoticeAction {
  const ChatNoticeAction(this.label, this.onTap, {this.destructive = false});

  final String label;
  final VoidCallback onTap;
  final bool destructive;
}

class ChatNoticeBar extends StatelessWidget {
  const ChatNoticeBar({
    super.key,
    this.icon,
    this.text,
    this.actions = const [],
    this.onTap,
    this.onDismiss,
  });

  final AppIconData? icon;

  /// Without it the [actions] share the whole width.
  final String? text;
  final List<ChatNoticeAction> actions;

  /// The whole line is one button.
  final VoidCallback? onTap;
  final VoidCallback? onDismiss;

  Widget _action(ChatNoticeAction action) => AppInteractiveSurface(
    onTap: action.onTap,
    borderRadius: BorderRadius.circular(AppRadius.md),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Text(
        action.label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w500,
          color: action.destructive ? AppTheme.tagRed : AppTheme.brand,
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final text = this.text;
    Widget line = Row(
      children: [
        const SizedBox(width: 14),
        if (icon != null) ...[
          AppIcon(icon!, size: 18, color: AppTheme.brand),
          const SizedBox(width: 10),
        ],
        if (text != null)
          Expanded(
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, height: 1.2, color: c.textPrimary),
            ),
          ),
        for (final action in actions)
          if (text == null)
            Expanded(child: _action(action))
          else
            _action(action),
        if (onTap != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: AppIcon(
              HeroAppIcons.chevronRight,
              size: 14,
              color: c.textTertiary,
            ),
          )
        else if (onDismiss == null)
          const SizedBox(width: 6),
      ],
    );
    if (onTap != null) line = AppInteractiveSurface(onTap: onTap, child: line);
    return Container(
      height: 40,
      decoration: BoxDecoration(
        color: c.navBar,
        border: Border(top: BorderSide(color: c.divider, width: 0.5)),
      ),
      child: onDismiss == null
          ? line
          : Row(
              children: [
                Expanded(child: line),
                LabeledTap(
                  label: AppStrings.t(AppStringKeys.musicPlayerClose),
                  onTap: onDismiss,
                  child: SizedBox(
                    width: 40,
                    height: 40,
                    child: Center(
                      child: AppIcon(
                        HeroAppIcons.xmark,
                        size: 16,
                        color: c.textSecondary,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
              ],
            ),
    );
  }
}
