import 'package:flutter/material.dart';

import '../../../core/theme/karryam_theme.dart';
import '../../../core/widgets/driver_map.dart';
import '../../../core/widgets/karryam_kit.dart';
import '../../../core/widgets/karryam_ui.dart' show humanize;
import '../../home/models/provider_booking.dart';
import '../data/trips_api.dart';
import 'trips_screen.dart' show tripFare;

/// One finished ride: route, fare and the passenger's review.
class TripDetailScreen extends StatefulWidget {
  const TripDetailScreen({super.key, required this.trip, required this.api});
  final ProviderBooking trip;
  final TripsApi api;

  @override
  State<TripDetailScreen> createState() => _TripDetailScreenState();
}

class _TripDetailScreenState extends State<TripDetailScreen> {
  TripReview? _review;
  bool _loadingReview = true;

  @override
  void initState() {
    super.initState();
    if (widget.trip.status == BookingStatus.completed) {
      widget.api
          .passengerReview(widget.trip.id)
          .then((r) => _review = r, onError: (_) => null)
          .whenComplete(() {
            if (mounted) setState(() => _loadingReview = false);
          });
    } else {
      _loadingReview = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final trip = widget.trip;
    final tokens = KarryamDesignTokens.of(context);
    final safe = MediaQuery.paddingOf(context);
    final completed = trip.status == BookingStatus.completed;
    final pickup = trip.pickup?.address ?? '';
    final dropoff = trip.dropoff?.address ?? '';
    return Scaffold(
      backgroundColor: tokens.canvas,
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          28.kp,
          safe.top + 20.kp,
          28.kp,
          safe.bottom + 40.kp,
        ),
        children: [
          KarryamHeader(
            'Trip ${trip.shortId}',
            arrow: true,
            trailing: KarryamTag(
              completed
                  ? 'Completed'
                  : trip.status == BookingStatus.unmatched
                  ? 'Not matched'
                  : 'Cancelled',
              kind: completed ? KarryamChipKind.mint : KarryamChipKind.red,
            ),
          ),
          SizedBox(height: 20.kp),
          Container(
            height: 250.kp,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24.kp),
              border: Border.all(color: tokens.border),
            ),
            child: DriverMap(
              booking: trip,
              beacon: false,
              showStopLabel: false,
            ),
          ),
          SizedBox(height: 12.kp),
          KarryamCard(
            padding: EdgeInsets.symmetric(horizontal: 20.kp, vertical: 18.kp),
            child: KarryamRoute(
              from: pickup.isEmpty ? 'Address not recorded' : pickup,
              to: dropoff.isEmpty ? 'Address not recorded' : dropoff,
              labels: ('Pickup', 'Drop-off'),
            ),
          ),
          SizedBox(height: 22.kp),
          Text('Trip details', style: KarryamType.h3(tokens.textPrimary)),
          SizedBox(height: 12.kp),
          KarryamCard(
            padding: EdgeInsets.symmetric(horizontal: 22.kp, vertical: 10.kp),
            child: Column(
              children: [
                _row(
                  'Type',
                  trip.isParcel ? 'Parcel delivery' : 'Passenger ride',
                ),
                if (trip.vehicleClass.isNotEmpty)
                  _row('Vehicle class', humanize(trip.vehicleClass)),
                if (trip.distanceKm != null)
                  _row('Distance', '${trip.distanceKm!.toStringAsFixed(1)} km'),
                if (trip.durationMinutes != null)
                  _row('Duration', '${trip.durationMinutes} min'),
                if (completed) _fare(tripFare(trip.displayFareKobo)),
              ],
            ),
          ),
          if (completed) ...[SizedBox(height: 12.kp), _reviewCard(tokens)],
        ],
      ),
    );
  }

  Widget _reviewCard(KarryamDesignTokens tokens) {
    final title = Text(
      'Passenger review',
      style: KarryamType.size(
        19,
        weight: FontWeight.w600,
        color: tokens.textPrimary,
      ),
    );
    final review = _review;
    final rating = review?.rating;
    return KarryamCard(
      padding: EdgeInsets.symmetric(horizontal: 22.kp, vertical: 18.kp),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: title),
              if (_loadingReview)
                SizedBox.square(
                  dimension: 20.kp,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: tokens.accent,
                  ),
                )
              else if (rating != null)
                Semantics(
                  label: '$rating out of 5 stars',
                  child: ExcludeSemantics(
                    child: Text(
                      '★' * rating.clamp(0, 5),
                      style: KarryamType.size(
                        22,
                        color: tokens.warning,
                      ).copyWith(letterSpacing: 3.kp),
                    ),
                  ),
                ),
            ],
          ),
          if (!_loadingReview && review == null) ...[
            SizedBox(height: 6.kp),
            Text(
              'The passenger has not reviewed this trip.',
              style: KarryamType.size(17, color: tokens.textSecondary),
            ),
          ],
          if (review != null && review.text.isNotEmpty) ...[
            SizedBox(height: 10.kp),
            Text(
              review.text,
              style: KarryamType.size(
                17,
                color: tokens.textSecondary,
              ).copyWith(height: 1.4),
            ),
          ],
        ],
      ),
    );
  }

  Widget _row(String label, String value) {
    final tokens = KarryamDesignTokens.of(context);
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 9.kp),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: KarryamType.size(18, color: tokens.textSecondary)),
          SizedBox(width: 12.kp),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: KarryamType.size(
                18,
                weight: FontWeight.w500,
                color: tokens.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _fare(String value) {
    final tokens = KarryamDesignTokens.of(context);
    return Container(
      margin: EdgeInsets.only(top: 6.kp),
      padding: EdgeInsets.only(top: 14.kp, bottom: 9.kp),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: tokens.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              'Fare',
              style: KarryamType.size(
                21,
                weight: FontWeight.w600,
                color: tokens.textPrimary,
              ),
            ),
          ),
          Text(
            value,
            style: KarryamType.size(
              21,
              weight: FontWeight.w700,
              color: tokens.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
