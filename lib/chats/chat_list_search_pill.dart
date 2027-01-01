//
//  chat_list_search_pill.dart
//
//  The tappable search pill a chat list shows above its rows: the main list
//  (which also reserves scroll space for it) and the archive. One widget and
//  one set of metrics, so the two screens cannot drift apart in height, fill
//  or radius.
//

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:mithka/l10n/app_localizations.dart';

import '../components/app_icons.dart';
import '../components/app_interactive_surface.dart';
import '../platform/adaptive_platform.dart';
import '../theme/app_theme.dart';

/// The pill's geometry, shared with a list that allocates scroll space for it.
class ChatListSearchMetrics {
  const ChatListSearchMetrics._();

  /// The pill row's extent outside the touch layout (and inside desktop
  /// sidebars): the header padding above and below plus the control height.
  static const pillExtent =
      AppSpacing.md + AppMetric.searchHeight + AppSpacing.sm;

  /// The height the placeholder's own font asks for.
  ///
  /// The default stays 33pt; accessibility text and tall custom fonts grow the
  /// visual — and the space the list allocates for it — together instead of
  /// clipping.
  static double visualHeight(BuildContext context, String placeholderKey) {
    final style = AppTextStyle.forSystemBoldTextMeasurement(
      DefaultTextStyle.of(context).style.merge(const TextStyle(fontSize: 16)),
      boldText: MediaQuery.boldTextOf(context),
    );
    final painter = TextPainter(
      text: TextSpan(text: placeholderKey.l10n(context), style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.maybeLocaleOf(context),
      maxLines: 1,
    )..layout();
    final height = math.max(AppMetric.chatSearchHeight(), painter.height + 8);
    painter.dispose();
    return height;
  }

  static double slotExtent(
    BuildContext context, {
    required bool desktopSidebar,
    String placeholderKey = AppStringKeys.topicChatSearch,
  }) => isTouchTargetPlatform() && !desktopSidebar
      ? math.max(pillExtent, visualHeight(context, placeholderKey) + 17)
      : pillExtent;
}

/// The search entry a chat list draws above its rows.
///
/// Both lists push their own scoped search page from [onTap], so the archive's
/// pill opens the archive's search and the main list's pill opens the main
/// one — the pill itself stays the same.
class ChatListSearchPill extends StatelessWidget {
  const ChatListSearchPill({
    super.key,
    required this.onTap,
    this.placeholderKey = AppStringKeys.topicChatSearch,
    this.keyPrefix = 'chat-list',
    this.desktopSidebar = false,
    this.topOverlap = 0,
  });

  final VoidCallback onTap;

  /// What the field says it searches. The archive names itself here, so the
  /// entry reads as the archive's search before it is even opened.
  final String placeholderKey;

  /// Key namespace (`<prefix>-inline-search`, `-search-hit`, `-search-visual`)
  /// so two pills on one screen stay distinguishable.
  final String keyPrefix;

  final bool desktopSidebar;

  /// How much of the search slot tucks under the folder strip's transparent
  /// hit lane; the pill keeps the same visual gap under the painted strip.
  final double topOverlap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final placeholder = placeholderKey.l10n(context);
    final hit = AppInteractiveSurface(
      key: ValueKey('$keyPrefix-search-hit'),
      borderRadius: BorderRadius.circular(
        isTouchTargetPlatform() && !desktopSidebar
            ? AppRadius.card
            : AppRadius.control,
      ),
      onTap: onTap,
      child: Container(
        height: isTouchTargetPlatform() && !desktopSidebar
            ? ChatListSearchMetrics.visualHeight(context, placeholderKey)
            : AppMetric.searchHeight,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
        decoration: BoxDecoration(
          color: c.searchFill,
          borderRadius: BorderRadius.circular(
            isTouchTargetPlatform() && !desktopSidebar
                ? AppRadius.card
                : AppRadius.control,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AppIcon(
              HeroAppIcons.magnifyingGlass,
              size: isTouchTargetPlatform() && !desktopSidebar
                  ? AppMetric.chatSearchIcon()
                  : AppMetric.searchIcon,
              color: c.textTertiary,
            ),
            const SizedBox(width: AppSpacing.sm),
            Flexible(
              child: Text(
                placeholder,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: isTouchTargetPlatform() ? 16 : AppTextSize.callout,
                  color: c.textTertiary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return Container(
      key: ValueKey('$keyPrefix-inline-search'),
      color: c.listHeaderTint,
      padding: isTouchTargetPlatform() && !desktopSidebar
          ? const EdgeInsets.symmetric(horizontal: 16)
          : EdgeInsets.fromLTRB(
              AppSpacing.lg,
              math.max(0.0, AppSpacing.md - topOverlap),
              AppSpacing.lg,
              AppSpacing.sm,
            ),
      child: isTouchTargetPlatform() && !desktopSidebar
          ? Builder(
              builder: (context) {
                final slot = ChatListSearchMetrics.slotExtent(
                  context,
                  desktopSidebar: desktopSidebar,
                  placeholderKey: placeholderKey,
                );
                final pill = ChatListSearchMetrics.visualHeight(
                  context,
                  placeholderKey,
                );
                final top = math.max(0.0, (slot - pill) / 2 - topOverlap);
                return SizedBox(
                  height: math.max(pill, slot - topOverlap),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: Padding(
                      padding: EdgeInsets.only(top: top),
                      child: hit,
                    ),
                  ),
                );
              },
            )
          : hit,
    );
  }
}
