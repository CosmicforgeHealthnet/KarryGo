import 'package:flutter/material.dart';

import '../../../core/motion/karryam_motion.dart';
import '../../../core/theme/karryam_theme.dart';
import '../../../core/widgets/karryam_icons.dart';
import '../../../core/widgets/karryam_kit.dart';
import '../data/referral_api.dart';

/// "Referral rank #3": a teal-outlined pill with a trophy.
class ReferralRankBadge extends StatelessWidget {
  const ReferralRankBadge({
    super.key,
    required this.rank,
    this.onTap,
    this.compact = false,
    this.overMap = false,
  });

  final ReferralStanding rank;
  final VoidCallback? onTap;

  /// The smaller badge used under the driver's name.
  final bool compact;

  /// Darkens the fill so the badge reads over map labels.
  final bool overMap;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final (value, description) = switch (rank) {
      ReferralRank(:final position, :final campaign) => (
        '#$position',
        campaign,
      ),
      ReferralRankStatus.loading => ('…', 'Checking your referral rank'),
      ReferralRankStatus.unranked => (
        'Unranked',
        'You don’t have a public referral rank yet',
      ),
      ReferralRankStatus.unavailable => (
        '—',
        'Couldn’t load your referral rank',
      ),
    };
    final ranked = rank is ReferralRank;
    final fill = overMap
        ? Color.alphaBlend(
            tokens.accent.withValues(alpha: .12),
            tokens.canvas.withValues(alpha: .82),
          )
        : tokens.accent.withValues(alpha: .12);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(23.kp),
      side: BorderSide(color: tokens.accent, width: 1.5.kp),
    );
    return Tooltip(
      message: description,
      excludeFromSemantics: true,
      child: Semantics(
        button: onTap != null,
        label: ranked
            ? 'Referral rank $value in $description'
            : 'Referral rank, $value',
        excludeSemantics: true,
        onTap: onTap,
        child: KarryamPressable(
          enabled: onTap != null,
          child: Material(
            color: fill,
            shape: shape,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: Container(
                height: (compact ? 40 : 46).kp,
                padding: EdgeInsets.only(
                  left: (compact ? 12 : 16).kp,
                  right: (compact ? 16 : 20).kp,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    KarryamIcon(
                      KarryamIcons.trophy,
                      size: 22.kp,
                      color: tokens.accent,
                    ),
                    SizedBox(width: 10.kp),
                    Text(
                      'Referral rank',
                      style: KarryamType.size(
                        compact ? 16 : 18,
                        weight: FontWeight.w600,
                        color: tokens.textPrimary,
                      ),
                    ),
                    SizedBox(width: 12.kp),
                    AnimatedSwitcher(
                      duration: KarryamMotion.of(
                        context,
                        KarryamMotion.standard,
                      ),
                      transitionBuilder: KarryamMotion.fadeThrough,
                      child: Text(
                        value,
                        key: ValueKey(value),
                        style: KarryamType.size(
                          ranked ? 20 : (compact ? 15 : 16),
                          weight: FontWeight.w700,
                          color: tokens.accentText,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
