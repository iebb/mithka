//
//  bot_topic_prompt.dart
//
//  The reference client's bot-forum "new thread" affordances, shared by the
//  dedicated topic surface and the routed chat view: an informational service
//  bubble that explains typing a message starts a thread, and a floating
//  "new topic" island that opens the create-topic dialog.
//

import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../components/app_icons.dart';
import '../components/app_interactive_surface.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';

/// The card glyph's diameter.
const double botTopicCardGlyphSize = 44;

/// The badge drawn inside the card glyph at its default size.
const double botTopicCardBadgeSize = botTopicCardGlyphSize * 0.42;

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
              const _BotTopicPlusGlyph(size: botTopicCardGlyphSize),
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
/// live from the card itself (via the chat view's own card key) so it tracks
/// the real height at any text scale or locale; this is only the fallback
/// before first layout.
const double botTopicIslandCardHeightFallback = 161;

/// The card's height for the current locale, text scale and width, measured
/// with the same text styles the card builds with.
///
/// The transcript's tail spacer needs this height BEFORE the card has laid
/// out: the card mounts only once the transcript is ready, so the first frame
/// reserves whatever this returns. A fixed constant that misses the real
/// height parks the newest message too low (overlapping the card) or too high
/// until something re-docks the feed; measuring the text the card is about to
/// draw lands it right the first time.
double botTopicIslandCardHeight(BuildContext context) {
  final media = MediaQuery.of(context);
  final textScaler = media.textScaler;
  final direction = Directionality.of(context);
  final cardWidth = math.min(
    media.size.width - 2 * AppSpacing.lg,
    AppMetric.maxBannerWidth,
  );
  final textWidth = math.max(0.0, cardWidth - 2 * AppSpacing.xxl);
  // The card's own Text widgets sit under its Material, which installs the
  // theme's bodyMedium as their DefaultTextStyle; merge onto that so the
  // painter measures the same line box the card will draw.
  final baseStyle = Theme.of(context).textTheme.bodyMedium ?? const TextStyle();
  double textHeight(String key, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: AppStrings.t(key), style: baseStyle.merge(style)),
      textDirection: direction,
      textAlign: TextAlign.center,
      textScaler: textScaler,
    )..layout(maxWidth: textWidth);
    final height = painter.height;
    painter.dispose();
    return height;
  }

  final titleHeight = textHeight(
    AppStringKeys.topicChatBotNewThreadTitle,
    AppTextStyle.callout(Colors.black, weight: FontWeight.bold),
  );
  final bodyHeight = textHeight(
    AppStringKeys.topicChatBotNewThreadBody,
    AppTextStyle.footnote(Colors.black),
  );
  // Mirrors BotTopicNewTopicButton's column: vertical padding, the glyph, the
  // gaps between the rows, and the trailing chevron. The +2 slack absorbs the
  // bold title line box measuring a hair taller than the painter's (1-2pt at
  // large text scales): reserving slightly more shows as an invisibly larger
  // gap, reserving less would overlap the card.
  return 2 * AppSpacing.lg +
      botTopicCardGlyphSize +
      AppSpacing.md +
      titleHeight +
      AppSpacing.xs +
      bodyHeight +
      AppSpacing.sm +
      AppIconSize.md +
      2;
}

/// The card's fixed bottom inset inside the overlay.
const double botTopicIslandBottomInset = 12;

/// Breathing room between the resting newest message and the island's top.
/// Matches the transcript's 8pt top gap so the feed reads as evenly padded.
const double botTopicIslandGap = 8;

class BotTopicNewTopicButton extends StatelessWidget {
  const BotTopicNewTopicButton({
    super.key,
    required this.onTap,
    this.flyBadge = true,
    this.badgeSlotKey,
  });

  final VoidCallback onTap;

  /// Extracts the glyph's plus badge for the shared-element flight.
  final bool flyBadge;

  /// The owning chat view's per-instance key for the badge slot, measured by
  /// its overlay to land the shared plus badge's flight from the corner
  /// circle. Only used when [flyBadge] is false.
  final Key? badgeSlotKey;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return DecoratedBox(
      key: const ValueKey('bot-topic-new-topic-button'),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.28),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: AppInteractiveSurface(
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
              _BotTopicPlusGlyph(
                size: botTopicCardGlyphSize,
                flyBadge: flyBadge,
                badgeSlotKey: badgeSlotKey,
              ),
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
  const _BotTopicPlusGlyph({
    required this.size,
    this.flyBadge = true,
    this.badgeSlotKey,
  });

  final double size;

  /// The plus badge can be extracted from the glyph and flown between the
  /// card and the corner circle as one continuous shared element.
  final bool flyBadge;

  /// The owning chat view's per-instance measurement key for the badge slot.
  final Key? badgeSlotKey;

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
              key: badgeSlotKey,
              right: 0,
              bottom: 0,
              child: SizedBox(
                key: const ValueKey('bot-topic-card-badge-slot'),
                width: badge,
                height: badge,
              ),
            ),
        ],
      ),
    );
  }
}
