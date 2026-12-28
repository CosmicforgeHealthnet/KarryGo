import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';

import '../../../core/format/money_format.dart';
import '../../../core/motion/karryam_motion.dart';
import '../../../core/theme/karryam_theme.dart';
import '../../../core/widgets/karryam_icons.dart';
import '../../../core/widgets/karryam_kit.dart';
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
  bool _cancelled = false;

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
    final tokens = KarryamDesignTokens.of(context);
    final safe = MediaQuery.paddingOf(context);
    return Scaffold(
      backgroundColor: tokens.canvas,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(28.kp, safe.top + 20.kp, 28.kp, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Activity',
                  style: KarryamType.size(17, color: tokens.textSecondary),
                ),
                SizedBox(height: 4.kp),
                Text('Your trips', style: KarryamType.h1(tokens.textPrimary)),
                SizedBox(height: 6.kp),
                Text(
                  'Rides and deliveries from the last 90 days.',
                  style: KarryamType.size(18, color: tokens.textSecondary),
                ),
                SizedBox(height: 22.kp),
                KarryamSegments<bool>(
                  options: const {false: 'Completed', true: 'Cancelled'},
                  selected: _cancelled,
                  onChanged: (v) => setState(() => _cancelled = v),
                ),
              ],
            ),
          ),
          Expanded(child: _list()),
        ],
      ),
    );
  }

  Widget _list() {
    final tokens = KarryamDesignTokens.of(context);
    if (_error != null && _trips == null) {
      return KarryamPlaceholder.error(message: _error!, onRetry: reload);
    }
    final trips = _trips;
    if (trips == null) return const KarryamPlaceholder.loading();
    final shown = trips.where((t) {
      if (_cancelled) {
        return t.status == BookingStatus.cancelled ||
            t.status == BookingStatus.unmatched;
      }
      return t.status == BookingStatus.completed;
    }).toList();
    return RefreshIndicator(
      color: tokens.accent,
      onRefresh: reload,
      child: shown.isEmpty
          ? ListView(
              padding: EdgeInsets.only(
                bottom: MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                KarryamPlaceholder.empty(
                  icon: KarryamIcons.route,
                  message: _cancelled
                      ? 'No cancelled trips.'
                      : 'No completed trips yet.',
                ),
              ],
            )
          : ListView.separated(
              key: ValueKey(_cancelled),
              // The bottom inset already includes the floating navigation.
              padding: EdgeInsets.fromLTRB(
                28.kp,
                18.kp,
                28.kp,
                MediaQuery.paddingOf(context).bottom + 24.kp,
              ),
              itemCount: shown.length,
              separatorBuilder: (_, _) => SizedBox(height: 12.kp),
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

/// "Today, 4:15 PM", "Yesterday, 6:40 PM" or "12 Dec, 9:05 AM".
String tripWhen(DateTime? time, {DateTime? now}) {
  if (time == null) return 'Date not recorded';
  final today = now ?? DateTime.now();
  final day = DateTime(time.year, time.month, time.day);
  final diff = DateTime(today.year, today.month, today.day).difference(day);
  final clock = tripClock(time);
  if (diff.inDays == 0) return 'Today, $clock';
  if (diff.inDays == 1) return 'Yesterday, $clock';
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${time.day} ${months[time.month - 1]}, $clock';
}

/// "4:15 PM".
String tripClock(DateTime time) {
  final hour = time.hour % 12 == 0 ? 12 : time.hour % 12;
  final minute = time.minute.toString().padLeft(2, '0');
  return '$hour:$minute ${time.hour < 12 ? 'AM' : 'PM'}';
}

/// "₦4,500" without kobo when the amount is whole.
String tripFare(int kobo) {
  final text = formatNaira(kobo);
  return text.endsWith('.00') ? text.substring(0, text.length - 3) : text;
}

String _place(String? address) =>
    (address == null || address.isEmpty) ? 'Address not recorded' : address;

class TripCard extends StatelessWidget {
  const TripCard({super.key, required this.trip, this.onTap});
  final ProviderBooking trip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final completed = trip.status == BookingStatus.completed;
    final heading = KarryamType.size(
      20,
      weight: FontWeight.w600,
      color: tokens.textPrimary,
    );
    return KarryamCard(
      onTap: onTap,
      padding: EdgeInsets.symmetric(horizontal: 20.kp, vertical: 18.kp),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          KarryamIconTile(
            size: 52,
            radius: 16,
            child: KarryamIcon(
              trip.isParcel ? KarryamIcons.box : KarryamIcons.car,
              size: 26.kp,
              color: tokens.accent,
            ),
          ),
          SizedBox(width: 16.kp),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        tripWhen(trip.createdAt),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: heading,
                      ),
                    ),
                    SizedBox(width: 8.kp),
                    Text(
                      completed ? tripFare(trip.displayFareKobo) : '—',
                      style: completed
                          ? heading
                          : heading.copyWith(color: tokens.textSecondary),
                    ),
                  ],
                ),
                SizedBox(height: 12.kp),
                KarryamRoute(
                  from: _place(trip.pickup?.address),
                  to: _place(trip.dropoff?.address),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
