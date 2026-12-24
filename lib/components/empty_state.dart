//
//  empty_state.dart
//
//  What a page shows in place of its list: an icon, a line of text and, when
//  something can be done about it, one button. A load that failed gets its own
//  state with "Try again", so being offline never reads as "nothing here".
//

import 'package:flutter/widgets.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import 'app_icons.dart';
import 'app_interactive_surface.dart';

class AppEmptyState extends StatelessWidget {
  const AppEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.action,
    this.actionKey,
    this.onAction,
  });

  /// The list could not be loaded; [onRetry] loads it again.
  const AppEmptyState.failed({
    super.key,
    required VoidCallback onRetry,
    this.title = AppStringKeys.errorGeneric,
  }) : icon = HeroAppIcons.triangleExclamation,
       message = null,
       action = AppStringKeys.privacyRetry,
       actionKey = null,
       onAction = onRetry;

  final AppIconData icon;
  final String title;

  /// How to get out of the empty state, under the title.
  final String? message;
  final String? action;
  final Key? actionKey;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.section),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(icon, size: 38, color: c.textTertiary),
            const SizedBox(height: AppSpacing.lg),
            Text(
              title.l10n(context),
              textAlign: TextAlign.center,
              style: message == null
                  ? TextStyle(fontSize: 14, color: c.textSecondary)
                  : TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: c.textPrimary,
                    ),
            ),
            if (message != null) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                message!.l10n(context),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.35,
                  color: c.textSecondary,
                ),
              ),
            ],
            if (action != null && onAction != null) ...[
              const SizedBox(height: AppSpacing.xl),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: AppTheme.brand,
                  borderRadius: BorderRadius.circular(AppRadius.card),
                ),
                child: AppInteractiveSurface(
                  key: actionKey,
                  semanticLabel: action!.l10n(context),
                  onTap: onAction,
                  borderRadius: BorderRadius.circular(AppRadius.card),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.xxl,
                      vertical: 9,
                    ),
                    child: Text(
                      action!.l10n(context),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: AppTheme.onBrand,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
