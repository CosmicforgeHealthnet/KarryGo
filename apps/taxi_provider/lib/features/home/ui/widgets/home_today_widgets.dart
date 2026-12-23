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
    this.onOpenTrips,
    this.onOpenEarnings,
    required this.insights,
    required this.loading,
  });

  final VoidCallback? onOpenTrips;
  final VoidCallback? onOpenEarnings;
  final EarningsInsights? insights;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final data = insights;
    final perHour = data?.earningsPerOnlineHourKobo;
    final tiles = [
      _StatTile(
        icon: Icons.directions_car_outlined,
        iconColor: tokens.textPrimary,
        onTap: onOpenTrips,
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
        icon: Icons.schedule_rounded,
        iconColor: tokens.accent,
        onTap: onOpenEarnings,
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
        icon: Icons.bar_chart_rounded,
        iconColor: tokens.accent,
        onTap: onOpenEarnings,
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
    required this.onTap,
    required this.label,
    required this.loading,
    required this.value,
  });

  final IconData icon;
  final Color iconColor;
  final VoidCallback? onTap;
  final String label;
  final bool loading;
  final Widget? value;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Material(
      color: tokens.glassFill,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: tokens.glassBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
          child: Column(
            children: [
              Icon(icon, size: 24, color: iconColor),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: AnimatedSwitcher(
                  duration: KarryamMotion.of(context, KarryamMotion.standard),
                  transitionBuilder: KarryamMotion.fadeThrough,
                  child: loading
                      ? const KarryamShimmer(
                          child: KarryamSkeleton(
                            width: 44,
                            height: 18,
                            radius: 6,
                          ),
                        )
                      : value ??
                            Text(
                              '—',
                              style: HomeTodayStats._valueStyle(context),
                            ),
                ),
              ),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(color: tokens.textSecondary),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
