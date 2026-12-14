//
//  bot_topic_prompt.dart
//
//  The reference client's bot-forum "new thread" affordances, shared by the
//  dedicated topic surface and the routed chat view: an informational service
//  bubble that explains typing a message starts a thread, and a floating
//  "new topic" island that opens the create-topic dialog.
//

import 'package:flutter/material.dart';
import '../components/app_icons.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';

/// The card glyph's badge slot, measured by the chat overlay to land the
/// shared plus badge's flight from the corner circle.
final GlobalKey botTopicCardBadgeSlotKey = GlobalKey();

/// The badge drawn inside the card glyph at its default 44pt size.
const double botTopicCardBadgeSize = 44 * 0.42;

/// The corner circle's diameter — the jump button's 40pt slot.
const double botTopicCornerBadgeSize = 40;

/// The plus icon inside a badge of [size], matching the glyph's 0.62 share.
double botTopicBadgePlusSize(double size) => size * 0.62;

bool showsBotTopicNewThreadPrompt({
  required ChatSummary chat,
  required bool canCreateTopics,
  required int? selectedThreadId,
}) => chat.isBotTopicChat && canCreateTopics && selectedThreadId == null;

class BotTopicNewThreadPrompt extends StatelessWidget {
  const BotTopicNewThreadPrompt({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final plate = servicePlateBackground(c);
    final ink = servicePlateForeground(plate);
    return Padding(
      key: const ValueKey('bot-topic-new-thread-prompt'),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.lg,
        AppSpacing.lg,
        AppSpacing.sm,
      ),
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: AppMetric.maxBannerWidth),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.xxl,
            vertical: AppSpacing.lg,
          ),
          decoration: BoxDecoration(
            color: plate,
            borderRadius: BorderRadius.circular(AppRadius.lg),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const _BotTopicPlusGlyph(size: 44),
              const SizedBox(height: AppSpacing.md),
              Text(
                AppStringKeys.topicChatBotNewThreadTitle.l10n(context),
                textAlign: TextAlign.center,
                style: AppTextStyle.callout(ink, weight: FontWeight.bold),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                AppStringKeys.topicChatBotNewThreadBody.l10n(context),
                textAlign: TextAlign.center,
                style: AppTextStyle.footnote(ink),
              ),
              const SizedBox(height: AppSpacing.sm),
              AppIcon(
                HeroAppIcons.chevronDown,
                size: AppIconSize.md,
                color: ink,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The floating island card's footprint over the transcript bottom is measured
/// live from the card itself ([botTopicCardKey]) so it tracks the real height
/// at any text scale or locale; this is only the fallback before first layout.
const double botTopicIslandCardHeightFallback = 161;

/// The card's fixed bottom inset inside the overlay.
const double botTopicIslandBottomInset = 12;

/// Breathing room between the resting newest message and the island's top.
/// Matches the transcript's 8pt top gap so the feed reads as evenly padded.
const double botTopicIslandGap = 8;

/// Measures the island card's live height for the scroll dock and tail.
final GlobalKey botTopicCardKey = GlobalKey();

class BotTopicNewTopicButton extends StatelessWidget {
  const BotTopicNewTopicButton({
    super.key,
    required this.onTap,
    this.flyBadge = true,
  });

  final VoidCallback onTap;

  /// Extracts the glyph's plus badge for the shared-element flight.
  final bool flyBadge;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Material(
      key: const ValueKey('bot-topic-new-topic-button'),
      color: c.card,
      elevation: 6,
      shadowColor: Colors.black.withValues(alpha: 0.28),
      borderRadius: BorderRadius.circular(AppRadius.lg),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.xxl,
            vertical: AppSpacing.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _BotTopicPlusGlyph(size: 44, flyBadge: flyBadge),
              const SizedBox(height: AppSpacing.md),
              Text(
                AppStringKeys.topicChatBotNewThreadTitle.l10n(context),
                textAlign: TextAlign.center,
                style: AppTextStyle.body(
                  c.textPrimary,
                  weight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                AppStringKeys.topicChatBotNewThreadBody.l10n(context),
                textAlign: TextAlign.center,
                style: AppTextStyle.footnote(c.textSecondary),
              ),
              const SizedBox(height: AppSpacing.sm),
              AppIcon(
                HeroAppIcons.chevronDown,
                size: AppIconSize.md,
                color: c.textTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BotTopicPlusGlyph extends StatelessWidget {
  const _BotTopicPlusGlyph({required this.size, this.flyBadge = true});

  final double size;

  /// The plus badge can be extracted from the glyph and flown between the
  /// card and the corner circle as one continuous shared element.
  final bool flyBadge;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final badge = size * 0.42;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        children: [
          Positioned.fill(
            child: Container(
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppTheme.brand.withValues(alpha: 0.16),
                shape: BoxShape.circle,
              ),
              child: AppIcon(
                HeroAppIcons.hashtag,
                size: size * 0.5,
                color: AppTheme.brand,
              ),
            ),
          ),
          if (flyBadge)
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                width: badge,
                height: badge,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppTheme.brand,
                  shape: BoxShape.circle,
                ),
                child: AppIcon(
                  HeroAppIcons.plus,
                  size: badge * 0.62,
                  color: c.onAccent,
                ),
              ),
            )
          else
            // When the badge flies, an invisible slot keeps its footprint
            // measurable so the overlay can land the flight on this exact
            // spot.
            Positioned(
              key: botTopicCardBadgeSlotKey,
              right: 0,
              bottom: 0,
              child: SizedBox(width: badge, height: badge),
            ),
        ],
      ),
    );
  }
}
