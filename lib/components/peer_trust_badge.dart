import 'package:flutter/widgets.dart';

import '../l10n/app_localizations.dart';
import '../tdlib/peer_trust.dart';
import '../theme/app_theme.dart';
import 'app_icons.dart';

/// The mark after a name: a blue tick for a verified peer, a red word for one
/// Telegram reported as a scam or an impostor.
class PeerTrustBadge extends StatelessWidget {
  const PeerTrustBadge(this.trust, {super.key, this.size = 15});

  final PeerTrust trust;
  final double size;

  /// Room a list row keeps for the badge and the gap before it.
  static double widthIn(PeerTrust trust) => switch (trust) {
    PeerTrust.none => 0,
    PeerTrust.verified => 19,
    PeerTrust.scam || PeerTrust.fake => 58,
  };

  @override
  Widget build(BuildContext context) {
    final label = AppStrings.t(switch (trust) {
      PeerTrust.scam => AppStringKeys.peerTrustScam,
      PeerTrust.fake => AppStringKeys.peerTrustFake,
      _ => AppStringKeys.peerTrustVerified,
    });
    return switch (trust) {
      PeerTrust.none => const SizedBox.shrink(),
      PeerTrust.verified => Semantics(
        label: label,
        image: true,
        child: AppIcon(
          HeroAppIcons.checkBadge,
          size: size,
          color: AppTheme.brand,
        ),
      ),
      PeerTrust.scam || PeerTrust.fake => Container(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
        decoration: BoxDecoration(
          border: Border.all(color: AppTheme.tagRed),
          borderRadius: BorderRadius.circular(3),
        ),
        child: Text(
          label,
          maxLines: 1,
          style: TextStyle(
            fontSize: size * 0.68,
            height: 1.15,
            fontWeight: FontWeight.w500,
            color: AppTheme.tagRed,
          ),
        ),
      ),
    };
  }
}

/// Says what the scam or fake mark means; nothing for other peers.
class PeerTrustWarning extends StatelessWidget {
  const PeerTrustWarning(this.trust, {super.key});

  final PeerTrust trust;

  @override
  Widget build(BuildContext context) {
    if (!trust.isWarning) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.tagRed.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppIcon(
            HeroAppIcons.triangleExclamation,
            size: 18,
            color: AppTheme.tagRed,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              AppStrings.t(
                trust == PeerTrust.scam
                    ? AppStringKeys.peerTrustScamExplain
                    : AppStringKeys.peerTrustFakeExplain,
              ),
              style: AppTextStyle.footnote(
                context.colors.textPrimary,
              ).copyWith(height: 1.35),
            ),
          ),
        ],
      ),
    );
  }
}
