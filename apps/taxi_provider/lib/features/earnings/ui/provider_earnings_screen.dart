import '../../../core/motion/karryam_motion.dart';
import '../../../core/theme/karryam_theme.dart';
import '../../../core/widgets/karryam_icons.dart';
import '../../../core/widgets/karryam_kit.dart';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';

import '../../../core/format/money_format.dart';
import '../../auth/state/provider_auth_controller.dart';
import '../../home/data/provider_api.dart';
import '../../home/models/provider_booking.dart';
import '../models/earnings_insights.dart';
import '../models/earnings_series.dart';
import 'earnings_chart.dart';

/// The driver's report for a chosen window.
class ProviderEarningsScreen extends StatefulWidget {
  const ProviderEarningsScreen({
    super.key,
    required this.api,
    required this.authController,
    required this.loadTrips,
  });

  final ProviderApi api;

  /// The driver's finished trips, newest first; they feed the chart.
  final Future<List<ProviderBooking>> Function() loadTrips;
  final ProviderAuthController authController;

  @override
  State<ProviderEarningsScreen> createState() => _ProviderEarningsScreenState();
}

class _ProviderEarningsScreenState extends State<ProviderEarningsScreen> {
  EarningsInsights? _insights;

  /// Null when trip history couldn't be read; the report still shows.
  EarningsSeries? _series;
  bool _loading = true;
  String? _error;
  int _days = 7;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final request = ++_request;
    final token = widget.authController.state.accessToken;
    if (token == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // Whole calendar days, so "Today" means since midnight here, on the
      // home screen and in the chart alike.
      final now = DateTime.now();
      final days = _days;
      // Both at once; the history never throws, so a failed report surfaces
      // as its own error.
      final loadingSeries = _loadSeries(days, now);
      final data = await widget.api.getEarningsInsights(
        accessToken: token,
        from: EarningsSeries.startOf(days, now),
        until: now,
      );
      final series = await loadingSeries;
      if (!mounted || request != _request) return;
      setState(() {
        _insights = EarningsInsights.fromJson(data);
        _series = series;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted || request != _request) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  Future<EarningsSeries?> _loadSeries(int days, DateTime now) async {
    try {
      return EarningsSeries.from(
        await widget.loadTrips(),
        days: days,
        now: now,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final safe = MediaQuery.paddingOf(context);
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          RefreshIndicator(
            color: tokens.accent,
            onRefresh: _load,
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                28.kp,
                safe.top + 28.kp,
                28.kp,
                safe.bottom + 160.kp,
              ),
              children: [
                Text(
                  'EARNINGS',
                  style: KarryamType.size(
                    15,
                    weight: FontWeight.w600,
                    letterSpacing: 2.6,
                    color: tokens.textSecondary,
                  ),
                ),
                SizedBox(height: 16.kp),
                Text(
                  'Every trip adds up.',
                  style: KarryamType.size(
                    40,
                    weight: FontWeight.w600,
                    letterSpacing: -1,
                    height: 1.14,
                    color: tokens.textPrimary,
                  ),
                ),
                SizedBox(height: 10.kp),
                Text(
                  'Your driving performance at a glance.',
                  style: KarryamType.size(19, color: tokens.textSecondary),
                ),
                SizedBox(height: 20.kp),
                KarryamSegments<int>(
                  selected: _days,
                  options: const {
                    1: 'Today',
                    7: 'Last 7 days',
                    30: 'Last 30 days',
                  },
                  onChanged: (option) {
                    if (option == _days) return;
                    setState(() => _days = option);
                    _load();
                  },
                ),
                if (_loading)
                  const _EarningsSkeleton()
                else if (_error != null)
                  Padding(
                    padding: EdgeInsets.only(top: 24.kp),
                    child: Text(
                      _error!,
                      style: KarryamType.size(16, color: tokens.danger),
                    ),
                  )
                else if (_insights != null)
                  // Keyed by the window, so switching period replays the
                  // cascade and the total rolls up afresh.
                  Column(
                    key: ValueKey(_days),
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(height: 24.kp),
                      KarryamReveal(child: _GrossCard(insights: _insights!)),
                      if (_series case final series?) ...[
                        SizedBox(height: 20.kp),
                        KarryamReveal(
                          index: 1,
                          child: EarningsChart(
                            series: series,
                            short: _days == 30,
                          ),
                        ),
                      ],
                      _StatGrid(insights: _insights!, compact: _days == 30),
                    ],
                  ),
              ],
            ),
          ),
          // The list fades out under the floating navigation.
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 200.kp + safe.bottom,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0, .62],
                    colors: [tokens.canvas.withValues(alpha: 0), tokens.canvas],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Gross for the period on the brand gradient, with a soft teal glow.
class _GrossCard extends StatelessWidget {
  const _GrossCard({required this.insights});

  final EarningsInsights insights;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final soft = Colors.white.withValues(alpha: .85);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        gradient: tokens.brandGradient,
        borderRadius: BorderRadius.circular(30.kp),
        border: Border.all(color: tokens.border),
      ),
      child: Stack(
        children: [
          Positioned(
            right: -60.kp,
            top: -70.kp,
            width: 240.kp,
            height: 240.kp,
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  stops: const [0, .7],
                  colors: [
                    tokens.accent.withValues(alpha: .16),
                    tokens.accent.withValues(alpha: 0),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 30.kp, vertical: 28.kp),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Gross earnings',
                  style: KarryamType.size(18, color: soft),
                ),
                SizedBox(height: 8.kp),
                KarryamCountUp(
                  value: insights.grossEarningsKobo,
                  format: (v) =>
                      formatNaira(v).replaceFirst(RegExp(r'\.00$'), ''),
                  duration: const Duration(milliseconds: 1200),
                  style: KarryamType.size(
                    48,
                    weight: FontWeight.w800,
                    letterSpacing: -1,
                    color: Colors.white,
                  ),
                ),
                SizedBox(height: 10.kp),
                Text(
                  '${insights.tripsCompleted} completed '
                  '${insights.tripsCompleted == 1 ? 'trip' : 'trips'}',
                  style: KarryamType.size(17, color: soft),
                ),
                if (!insights.isLedger) ...[
                  SizedBox(height: 12.kp),
                  Text(
                    'Trip totals, not a withdrawable balance.',
                    style: KarryamType.size(
                      15,
                      color: Colors.white.withValues(alpha: .7),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Metric tiles, two to a row.
class _StatGrid extends StatelessWidget {
  const _StatGrid({required this.insights, this.compact = false});

  final EarningsInsights insights;

  /// Smaller tiles, so a month's eight stats fit on screen.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    String naira(num kobo) =>
        formatNaira(kobo.round()).replaceFirst(RegExp(r'\.00$'), '');
    final tiles = <(String, String, KarryamIconData)>[
      ('Completed trips', '${insights.tripsCompleted}', KarryamIcons.car),
      (
        'Active trip time',
        '${(insights.activeTripTimeSeconds / 3600).toStringAsFixed(1)} h',
        KarryamIcons.route,
      ),
      (
        'Online',
        '${insights.onlineHours.toStringAsFixed(1)} h',
        KarryamIcons.clock,
      ),
      if (insights.utilizationPercent != null)
        (
          'Utilisation',
          '${insights.utilizationPercent!.toStringAsFixed(0)}%',
          KarryamIcons.gauge,
        ),
      if (insights.earningsPerOnlineHourKobo != null)
        (
          'Per online hour',
          naira(insights.earningsPerOnlineHourKobo!),
          KarryamIcons.coins,
        ),
      if (insights.averageTripDurationMinutes != null)
        (
          'Avg trip',
          '${insights.averageTripDurationMinutes!.toStringAsFixed(0)} min',
          KarryamIcons.timer,
        ),
      (
        'Customer cancels',
        '${insights.cancelledByCustomer}',
        KarryamIcons.useroff,
      ),
      ('Your cancels', '${insights.cancelledByProvider}', KarryamIcons.xc),
    ];
    final gap = (compact ? 12 : 14).kp;
    return Padding(
      padding: EdgeInsets.only(top: (compact ? 16 : 20).kp),
      child: Column(
        children: [
          for (var row = 0; row < tiles.length; row += 2) ...[
            if (row > 0) SizedBox(height: gap),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = row; i < row + 2; i++) ...[
                    if (i > row) SizedBox(width: gap),
                    Expanded(
                      child: i < tiles.length
                          ? KarryamReveal(
                              index: 1 + i,
                              child: _MetricTile(
                                label: tiles[i].$1,
                                value: tiles[i].$2,
                                icon: tiles[i].$3,
                                compact: compact,
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
    required this.label,
    required this.value,
    required this.icon,
    required this.compact,
  });

  final String label;
  final String value;
  final KarryamIconData icon;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final box = (compact ? 40 : 46).kp;
    return KarryamCard(
      padding: compact
          ? EdgeInsets.symmetric(horizontal: 20.kp, vertical: 16.kp)
          : EdgeInsets.symmetric(horizontal: 22.kp, vertical: 20.kp),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: box,
            height: box,
            decoration: BoxDecoration(
              color: tokens.accent.withValues(alpha: .16),
              borderRadius: BorderRadius.circular(14.kp),
            ),
            alignment: Alignment.center,
            child: KarryamIcon(
              icon,
              size: (compact ? 21 : 24).kp,
              strokeWidth: 2.1,
              color: tokens.accentText,
            ),
          ),
          SizedBox(height: (compact ? 10 : 16).kp),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: KarryamType.size(
                compact ? 24 : 26,
                weight: FontWeight.w700,
                color: tokens.textPrimary,
              ),
            ),
          ),
          SizedBox(height: 4.kp),
          Text(label, style: KarryamType.size(16, color: tokens.textSecondary)),
        ],
      ),
    );
  }
}

/// The shape of the report, shimmering, while it loads.
class _EarningsSkeleton extends StatelessWidget {
  const _EarningsSkeleton();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Loading earnings',
      child: Padding(
        padding: EdgeInsets.only(top: 24.kp),
        child: KarryamShimmer(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              KarryamSkeleton(height: 190.kp, radius: 30.kp),
              SizedBox(height: 20.kp),
              KarryamSkeleton(height: 300.kp, radius: 30.kp),
              SizedBox(height: 20.kp),
              Row(
                children: [
                  for (var i = 0; i < 2; i++) ...[
                    if (i > 0) SizedBox(width: 14.kp),
                    Expanded(
                      child: KarryamSkeleton(height: 150.kp, radius: 30.kp),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
