import 'package:flutter/material.dart';

import '../../../../core/motion/karryam_motion.dart';
import '../../../../core/theme/karryam_theme.dart';
import '../../../earnings/models/earnings_insights.dart';

/// "Good evening" for [now]'s hour.
String homeGreeting(DateTime now) {
  final hour = now.hour;
  if (hour < 12) return 'Good morning';
  if (hour < 17) return 'Good afternoon';
  return 'Good evening';
}

/// "₦12.4k" / "₦850" — short naira for tight stat tiles.
String formatNairaCompact(int kobo) {
  final naira = kobo / 100;
  if (naira >= 1000000) return '₦${_trim(naira / 1000000)}m';
  if (naira >= 1000) return '₦${_trim(naira / 1000)}k';
  return '₦${naira.round()}';
}

String _trim(double v) {
  final s = v.toStringAsFixed(v >= 100 ? 0 : 1);
  return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
}

/// "4h 12m" / "35m" from seconds.
String formatOnlineTime(double seconds) {
  final minutes = (seconds / 60).floor();
  if (minutes < 60) return '${minutes}m';
  final h = minutes ~/ 60;
  final m = minutes % 60;
  return m == 0 ? '${h}h' : '${h}h ${m}m';
}

/// Greeting line with the driver's rating beside it.
class HomeGreeting extends StatelessWidget {
  const HomeGreeting({
    super.key,
    required this.firstName,
    required this.rating,
    this.now,
  });

  final String firstName;

  /// Zero means no ratings yet; the chip is hidden then.
  final double rating;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final text = Theme.of(context).textTheme;
    final name = firstName.trim();
    return Row(
      children: [
        Expanded(
          child: Text(
            name.isEmpty
                ? homeGreeting(now ?? DateTime.now())
                : '${homeGreeting(now ?? DateTime.now())}, $name',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: text.bodyMedium?.copyWith(
              color: tokens.textSecondary,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        if (rating > 0)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: tokens.warningSurface,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.star_rounded, size: 14, color: tokens.warning),
                const SizedBox(width: 3),
                Text(
                  rating.toStringAsFixed(1),
                  style: text.labelMedium?.copyWith(
                    color: tokens.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Today's trips, online time and earnings per hour, from the real report.
class HomeTodayStats extends StatelessWidget {
  const HomeTodayStats({
    super.key,
    required this.insights,
    required this.loading,
  });

  final EarningsInsights? insights;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final data = insights;
    final perHour = data?.earningsPerOnlineHourKobo;
    final tiles = [
      _StatTile(
        icon: Icons.route_rounded,
        iconColor: tokens.accent,
        label: 'Trips',
        loading: loading,
        value: data == null
            ? null
            : KarryamCountUp(
                value: data.tripsCompleted,
                format: (v) => '$v',
                style: _valueStyle(context),
              ),
      ),
      _StatTile(
        icon: Icons.timer_outlined,
        iconColor: tokens.highlight,
        label: 'Online',
        loading: loading,
        value: data == null
            ? null
            : Text(
                formatOnlineTime(data.onlineTimeSeconds),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _valueStyle(context),
              ),
      ),
      _StatTile(
        icon: Icons.speed_rounded,
        iconColor: tokens.warning,
        label: 'Per hour',
        loading: loading,
        value: data == null
            ? null
            : perHour == null
            ? Text('—', style: _valueStyle(context))
            : KarryamCountUp(
                value: perHour.round(),
                format: formatNairaCompact,
                style: _valueStyle(context),
              ),
      ),
    ];
    return Row(
      children: [
        for (var i = 0; i < tiles.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(
            child: KarryamReveal(index: 1 + i, child: tiles[i]),
          ),
        ],
      ],
    );
  }

  static TextStyle? _valueStyle(BuildContext context) =>
      Theme.of(context).textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.w700,
        fontFeatures: const [FontFeature.tabularFigures()],
      );
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.loading,
    required this.value,
  });

  final IconData icon;
  final Color iconColor;
  final String label;
  final bool loading;
  final Widget? value;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        color: tokens.glassFill,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: tokens.glassBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 15, color: iconColor),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: tokens.textSecondary),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          AnimatedSwitcher(
            duration: KarryamMotion.of(context, KarryamMotion.standard),
            transitionBuilder: KarryamMotion.fadeThrough,
            layoutBuilder: KarryamMotion.topLayout,
            child: loading
                ? const Padding(
                    key: ValueKey('loading'),
                    padding: EdgeInsets.symmetric(vertical: 4),
                    child: KarryamShimmer(
                      child: KarryamSkeleton(width: 44, height: 14, radius: 6),
                    ),
                  )
                : KeyedSubtree(
                    key: const ValueKey('value'),
                    child:
                        value ??
                        Text('—', style: HomeTodayStats._valueStyle(context)),
                  ),
          ),
        ],
      ),
    );
  }
}
