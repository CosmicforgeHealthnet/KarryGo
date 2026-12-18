import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:cosmicforge_logistics_live_tracking/cosmicforge_logistics_live_tracking.dart';
import '../../../hauling/ui/widgets/hauling_map_widget.dart';
import '../../../hauling/ui/widgets/live_trip_scope.dart';
import '../../models/taxi_models.dart';

class TaxiLiveMap extends StatefulWidget {
  const TaxiLiveMap({super.key, required this.booking, this.tracking});
  final TaxiBooking booking;
  final TaxiTracking? tracking;
  @override
  State<TaxiLiveMap> createState() => _TaxiLiveMapState();
}

class _TaxiLiveMapState extends State<TaxiLiveMap> {
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pickup = widget.booking.pickup,
        dropoff = widget.booking.dropoff,
        t = widget.tracking;
    if (pickup == null || dropoff == null) return const SizedBox.shrink();
    final hasDriver = t?.hasDriverLocation == true;
    final stale = t?.isLocationStale == true;
    final beforePickup = widget.booking.status.isBeforePickup;
    final vehicle = hasDriver
        ? TrackPoint(
            position: TrackLatLng(t!.driverLat!, t.driverLng!),
            headingDegrees: t.driverHeading,
            recordedAt: t.updatedAt ?? t.receivedAt,
          )
        : null;
    return LiveTripScope(
      key: ValueKey(widget.booking.id),
      vehicle: vehicle,
      leg: beforePickup ? TripLeg.toPickup : TripLeg.toDropoff,
      origin: beforePickup && hasDriver
          ? TrackLatLng(t!.driverLat!, t.driverLng!)
          : TrackLatLng(pickup.lat, pickup.lng),
      destination: beforePickup
          ? TrackLatLng(pickup.lat, pickup.lng)
          : TrackLatLng(dropoff.lat, dropoff.lng),
      builder: (context, tracking) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: SizedBox(
              height: 260,
              child: HaulingMapWidget(
                pickupLatLng: LatLng(pickup.lat, pickup.lng),
                dropoffLatLng: LatLng(dropoff.lat, dropoff.lng),
                driverLatLng: hasDriver
                    ? LatLng(t!.driverLat!, t.driverLng!)
                    : null,
                liveTrack: tracking.controller,
                showDirectConnection: false,
                modernTracking: true,
                beforePickup: beforePickup,
                dropoffLabel: widget.booking.isParcel
                    ? 'Drop-off'
                    : 'Destination',
              ),
            ),
          ),
          if (!hasDriver || stale)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  Icon(
                    stale
                        ? Icons.location_off_outlined
                        : Icons.location_searching,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      stale
                          ? 'Driver location is out of date. Waiting for an update.'
                          : "Waiting for the driver's location.",
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
