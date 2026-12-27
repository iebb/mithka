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

  /// Breathing room above and below the pill inside the continuous header
  /// wash when the search row sits directly under the folder tab strip. The
  /// strip's single divider sits at the bottom of its 44pt lane, so 4pt of
  /// header wash separates that divider from the search pill.
  static const double underTabsTopInset = AppSpacing.xs;
  static const double underTabsBottomInset = AppSpacing.xs;

  static double underTabsSlotExtent(
    BuildContext context, {
    String placeholderKey = AppStringKeys.topicChatSearch,
  }) =>
      visualHeight(context, placeholderKey) +
      underTabsTopInset +
      underTabsBottomInset;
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
    this.underFolderTabs = false,
  });

  final VoidCallback onTap;

  /// What the field says it searches. The archive names itself here, so the
  /// entry reads as the archive's search before it is even opened.
  final String placeholderKey;

  /// Key namespace (`<prefix>-inline-search`, `-search-hit`, `-search-visual`)
  /// so two pills on one screen stay distinguishable.
  final String keyPrefix;

  final bool desktopSidebar;

  /// Set when the pill sits directly under the folder tab strip: uses the
  /// compact slot that pairs with the lane's continuous header wash.
  final bool underFolderTabs;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final placeholder = placeholderKey.l10n(context);
    final hit = GestureDetector(
      key: ValueKey('$keyPrefix-search-hit'),
      behavior: HitTestBehavior.opaque,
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
          : const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.md,
              AppSpacing.lg,
              AppSpacing.sm,
            ),
      child: isTouchTargetPlatform() && !desktopSidebar
          ? Builder(
              builder: (context) {
                final slot = underFolderTabs
                    ? ChatListSearchMetrics.underTabsSlotExtent(
                        context,
                        placeholderKey: placeholderKey,
                      )
                    : ChatListSearchMetrics.slotExtent(
                        context,
                        desktopSidebar: desktopSidebar,
                        placeholderKey: placeholderKey,
                      );
                final pill = ChatListSearchMetrics.visualHeight(
                  context,
                  placeholderKey,
                );
                final top = underFolderTabs
                    ? ChatListSearchMetrics.underTabsTopInset
                    : math.max(0.0, (slot - pill) / 2);
                return SizedBox(
                  height: slot,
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
