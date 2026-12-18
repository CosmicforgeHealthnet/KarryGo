import 'dart:async';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:cosmicforge_logistics_live_tracking/cosmicforge_logistics_live_tracking.dart';
import 'package:flutter/material.dart';
import '../../../shared/trip/tracking_markers.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../../core/config/customer_app_config.dart';
import '../../dispatch/data/dispatch_api.dart';
import '../../dispatch/models/dispatch_models.dart';
import '../../hauling/ui/widgets/hauling_map_widget.dart';
import '../../hauling/ui/widgets/live_trip_scope.dart';
import '../data/commerce_delivery_handover_api.dart';

/// Live map for a restaurant or shop order delivered by a Karryam rider: the
/// road route and the rider moving on it. The order only knows its mission, so
/// the customer's own Dispatch booking is resolved first and then read like a
/// parcel booking.
class FoodLiveMap extends StatefulWidget {
  const FoodLiveMap({
    super.key,
    required this.missionRef,
    required this.accessToken,
    this.storeName,
    this.shop = false,
    this.fill = false,
  });

  /// Fills its parent (full-screen tracking) instead of a 280-high card.
  final bool fill;

  final String missionRef;

  /// The restaurant or shop, labelled on the pickup pin.
  final String? storeName;

  /// A grocery order: a bag in the pickup pin instead of a fork and knife.
  final bool shop;
  final String? Function() accessToken;

  @override
  State<FoodLiveMap> createState() => _FoodLiveMapState();
}

class _FoodLiveMapState extends State<FoodLiveMap> {
  final _config = CustomerAppConfig.fromEnvironment();
  late final _dispatch = DispatchApi(
    config: ApiCoreConfig(baseUrl: _config.dispatchApiBaseUrl),
  );
  late final _handover = CommerceDeliveryHandoverApi(
    dispatchApiBaseUrl: _config.dispatchApiBaseUrl,
  );

  String? _bookingId;
  DispatchBooking? _booking;
  ProviderLocation? _rider;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _refresh();
    _poll = Timer.periodic(const Duration(seconds: 5), (_) => _refresh());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    final token = widget.accessToken();
    if (token == null || token.isEmpty) return;
    try {
      final id = _bookingId ??= await _handover.bookingFor(
        missionRef: widget.missionRef,
        accessToken: token,
      );
      final booking = await _dispatch.getBooking(
        accessToken: token,
        bookingId: id,
      );
      final rider = await _dispatch.getBookingLocation(
        accessToken: token,
        bookingId: id,
      );
      if (mounted) {
        setState(() {
          _booking = booking;
          _rider = rider;
        });
      }
    } catch (_) {
      // The map is a companion to the order screen; it stays hidden until the
      // delivery can be read.
    }
  }

  @override
  Widget build(BuildContext context) {
    final booking = _booking;
    if (booking == null) return const SizedBox.shrink();
    final rider = _rider;
    final hasRider = rider != null && rider.hasFix;
    final beforePickup = booking.status.isBeforePickup;
    final pickup = TrackLatLng(booking.pickupLat, booking.pickupLng);
    final dropoff = TrackLatLng(booking.dropoffLat, booking.dropoffLng);
    final map = LiveTripScope(
            vehicle: hasRider ? rider.asTrackPoint : null,
            leg: beforePickup ? TripLeg.toPickup : TripLeg.toDropoff,
            origin: beforePickup && hasRider
                ? TrackLatLng(rider.lat, rider.lng)
                : pickup,
            destination: beforePickup ? pickup : dropoff,
            routePolyline: booking.activeRoutePolyline,
            speedKmh: 18,
            builder: (context, tracking) => HaulingMapWidget(
              pickupLatLng: LatLng(booking.pickupLat, booking.pickupLng),
              dropoffLatLng: LatLng(booking.dropoffLat, booking.dropoffLng),
              driverLatLng: hasRider ? LatLng(rider.lat, rider.lng) : null,
              liveTrack: tracking.controller,
              routePolyline: booking.activeRoutePolyline,
              showDirectConnection: false,
              modernTracking: true,
              vehicle: TrackingVehicle.bike,
              beforePickup: beforePickup,
              nextLegPolyline: booking.routeDropoffPolyline,
              pickupLabel: widget.storeName ?? 'Pickup',
              dropoffLabel: 'You',
              pickupIcon: widget.shop
                  ? Icons.shopping_bag_rounded
                  : Icons.restaurant_rounded,
              // Full screen: keep the map buttons clear of the back button
              // and the tracking sheet.
              controlsInset: widget.fill
                  ? EdgeInsets.only(
                      top: MediaQuery.paddingOf(context).top + 56,
                      bottom: MediaQuery.sizeOf(context).height * .08,
                    )
                  : EdgeInsets.zero,
            ),
          );
    if (widget.fill) return map;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: SizedBox(height: 280, child: map),
      ),
    );
  }
}
