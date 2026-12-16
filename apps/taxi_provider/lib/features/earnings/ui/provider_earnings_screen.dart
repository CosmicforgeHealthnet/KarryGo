import '../../../core/motion/karryam_motion.dart';
import '../../../core/theme/karryam_theme.dart';
import '../../../core/widgets/karryam_ui.dart';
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
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: RefreshIndicator(
          color: KarryamColors.of(context).primary,
          onRefresh: _load,
          child: ListView(
            padding: EdgeInsets.fromLTRB(20, 16, 20, 32),
            children: [
              const KarryamScreenHeader(
                eyebrow: 'Earnings',
                title: 'Every trip adds up.',
                subtitle: 'Your driving performance at a glance.',
              ),
              SizedBox(height: 14),
              KarryamSegmentedControl<int>(
                value: _days,
                options: const [
                  (1, 'Today'),
                  (7, 'Last 7 days'),
                  (30, 'Last 30 days'),
                ],
                onChanged: (option) {
                  setState(() => _days = option);
                  _load();
                },
              ),
              SizedBox(height: 18),

              if (_loading)
                const _EarningsSkeleton()
              else if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(
                    color: KarryamColors.of(context).danger,
                    fontSize: 13,
                  ),
                )
              else if (_insights != null)
                // Keyed by the window, so switching period replays the
                // cascade and the total rolls up afresh.
                Column(
                  key: ValueKey(_days),
                  children: [
                    KarryamReveal(child: _GrossCard(insights: _insights!)),
                    SizedBox(height: 14),
                    if (_series case final series?) ...[
                      KarryamReveal(
                        index: 1,
                        child: EarningsChart(series: series),
                      ),
                      SizedBox(height: 14),
                    ],
                    _StatGrid(insights: _insights!),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GrossCard extends StatelessWidget {
  const _GrossCard({required this.insights});

  final EarningsInsights insights;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(tokens.space20),
      decoration: BoxDecoration(
        gradient: tokens.brandGradient,
        borderRadius: BorderRadius.circular(tokens.radiusCard),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Gross earnings',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.85),
              fontSize: 13,
            ),
          ),
          SizedBox(height: 6),
          KarryamCountUp(
            value: insights.grossEarningsKobo,
            format: formatNaira,
            duration: const Duration(milliseconds: 1200),
            style: TextStyle(
              color: Colors.white,
              fontSize: 30,
              fontWeight: FontWeight.w900,
            ),
          ),
          SizedBox(height: 8),
          Text(
            '${insights.tripsCompleted} completed '
            '${insights.tripsCompleted == 1 ? 'trip' : 'trips'}',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.85),
              fontSize: 12.5,
            ),
          ),
          if (!insights.isLedger) ...[
            SizedBox(height: 10),
            Text(
              'Trip totals, not a withdrawable balance.',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.7),
                fontSize: 11.5,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _StatGrid extends StatelessWidget {
  const _StatGrid({required this.insights});

  final EarningsInsights insights;

  @override
  Widget build(BuildContext context) {
    final tiles = <(String, String, IconData)>[
      (
        'Completed trips',
        '${insights.tripsCompleted}',
        Icons.local_taxi_outlined,
      ),
      (
        'Active trip time',
        '${(insights.activeTripTimeSeconds / 3600).toStringAsFixed(1)} h',
        Icons.route_rounded,
      ),
      (
        'Online',
        '${insights.onlineHours.toStringAsFixed(1)} h',
        Icons.schedule_rounded,
      ),
      if (insights.utilizationPercent != null)
        (
          'Utilisation',
          '${insights.utilizationPercent!.toStringAsFixed(0)}%',
          Icons.speed_rounded,
        ),
      if (insights.earningsPerOnlineHourKobo != null)
        (
          'Per online hour',
          formatNaira(insights.earningsPerOnlineHourKobo!.round()),
          Icons.payments_outlined,
        ),
      if (insights.averageTripDurationMinutes != null)
        (
          'Avg trip',
          '${insights.averageTripDurationMinutes!.toStringAsFixed(0)} min',
          Icons.timer_outlined,
        ),
      (
        'Customer cancels',
        '${insights.cancelledByCustomer}',
        Icons.person_off_outlined,
      ),
      (
        'Your cancels',
        '${insights.cancelledByProvider}',
        Icons.cancel_outlined,
      ),
    ];

    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        for (final (i, tile) in tiles.indexed)
          SizedBox(
            width: (MediaQuery.sizeOf(context).width - 52) / 2,
            child: KarryamReveal(
              index: 1 + i,
              child: KarryamMetricTile(
                label: tile.$1,
                value: tile.$2,
                icon: tile.$3,
              ),
            ),
          ),
      ],
    );
  }
}

/// The shape of the report, shimmering, while it loads.
class _EarningsSkeleton extends StatelessWidget {
  const _EarningsSkeleton();

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final tileWidth = (MediaQuery.sizeOf(context).width - 52) / 2;
    return Semantics(
      label: 'Loading earnings',
      child: KarryamShimmer(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            KarryamSkeleton(height: 132, radius: tokens.radiusCard),
            const SizedBox(height: 14),
            KarryamSkeleton(height: 264, radius: tokens.radiusCard),
            const SizedBox(height: 14),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (var i = 0; i < 4; i++)
                  KarryamSkeleton(
                    width: tileWidth,
                    height: 112,
                    radius: tokens.radiusCard,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
