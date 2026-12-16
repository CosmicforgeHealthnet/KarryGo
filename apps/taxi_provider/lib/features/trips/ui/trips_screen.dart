import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';

import '../../../core/format/money_format.dart';
import '../../../core/motion/karryam_motion.dart';
import '../../../core/theme/karryam_theme.dart';
import '../../../core/widgets/karryam_ui.dart';
import '../../home/models/provider_booking.dart';
import '../data/trips_api.dart';
import 'trip_detail_screen.dart';

/// The Trips tab: finished and cancelled rides from the last 90 days.
class TripsScreen extends StatefulWidget {
  const TripsScreen({super.key, required this.api});
  final TripsApi api;

  @override
  State<TripsScreen> createState() => TripsScreenState();
}

class TripsScreenState extends State<TripsScreen> {
  List<ProviderBooking>? _trips;
  String? _error;

  @override
  void initState() {
    super.initState();
    reload();
  }

  /// Called when the tab is opened, so a just-finished ride shows up.
  Future<void> reload() async {
    setState(() => _error = null);
    try {
      final trips = await widget.api.listHistory();
      if (mounted) setState(() => _trips = trips);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = KarryamColors.of(context);
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
                child: const KarryamScreenHeader(
                  eyebrow: 'Activity',
                  title: 'Your trips',
                  subtitle: 'Rides and deliveries from the last 90 days.',
                ),
              ),
              TabBar(
                labelColor: colors.text,
                indicatorColor: colors.primary,
                tabs: const [
                  Tab(text: 'Completed'),
                  Tab(text: 'Cancelled'),
                ],
              ),
              Expanded(
                child: TabBarView(
                  children: [
                    _list(BookingStatus.completed),
                    _list(BookingStatus.cancelled),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _list(BookingStatus status) {
    if (_error != null && _trips == null) {
      return KarryamPlaceholder.error(message: _error!, onRetry: reload);
    }
    final trips = _trips;
    if (trips == null) return const KarryamPlaceholder.loading();
    final shown = trips.where((t) {
      if (status == BookingStatus.cancelled) {
        return t.status == BookingStatus.cancelled ||
            t.status == BookingStatus.unmatched;
      }
      return t.status == status;
    }).toList();
    return RefreshIndicator(
      onRefresh: reload,
      child: shown.isEmpty
          ? ListView(
              children: [
                KarryamPlaceholder.empty(
                  icon: Icons.route_outlined,
                  message: status == BookingStatus.completed
                      ? 'No completed trips yet.'
                      : 'No cancelled trips.',
                ),
              ],
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              itemCount: shown.length,
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (context, i) => KarryamReveal(
                index: i,
                child: TripCard(
                  trip: shown[i],
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) =>
                          TripDetailScreen(trip: shown[i], api: widget.api),
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

class TripCard extends StatelessWidget {
  const TripCard({super.key, required this.trip, this.onTap});
  final ProviderBooking trip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final text = Theme.of(context).textTheme;
    final completed = trip.status == BookingStatus.completed;
    return KarryamPanel(
      onTap: onTap,
      padding: EdgeInsets.all(tokens.space20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              KarryamChip(
                completed ? 'Completed' : 'Cancelled',
                tone: completed ? KarryamTone.good : KarryamTone.warning,
              ),
              const Spacer(),
              Icon(
                trip.isParcel
                    ? Icons.inventory_2_outlined
                    : Icons.local_taxi_outlined,
                size: 18,
                color: tokens.textSecondary,
              ),
            ],
          ),
          SizedBox(height: tokens.space24),
          Text(
            completed ? formatNaira(trip.displayFareKobo) : '—',
            style: text.headlineSmall?.copyWith(
              color: completed ? tokens.textPrimary : tokens.textSecondary,
            ),
          ),
          SizedBox(height: tokens.space4),
          Text(
            formatDateTime(trip.createdAt),
            style: text.bodyMedium?.copyWith(color: tokens.textSecondary),
          ),
          SizedBox(height: tokens.space16),
          _stop(context, Icons.trip_origin, trip.pickup?.address),
          const SizedBox(height: 6),
          _stop(context, Icons.place_outlined, trip.dropoff?.address),
        ],
      ),
    );
  }

  Widget _stop(BuildContext context, IconData icon, String? address) {
    final tokens = KarryamDesignTokens.of(context);
    return Row(
      children: [
        Icon(icon, size: 16, color: tokens.accentText),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            (address == null || address.isEmpty)
                ? 'Address not recorded'
                : address,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ],
    );
  }
}
