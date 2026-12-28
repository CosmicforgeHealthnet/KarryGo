import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../../shared/trip/tracking_markers.dart';
import '../../hauling/ui/widgets/hauling_map_widget.dart';
import '../models/orders.dart';

/// Full-screen map for an order the shop delivers with its own rider: the
/// rider (from their app's last report) and the drop-off. The order screen
/// refreshes every few seconds, which moves the rider.
class OwnRiderLiveMap extends StatelessWidget {
  const OwnRiderLiveMap({super.key, required this.delivery});

  final OrderDelivery delivery;

  @override
  Widget build(BuildContext context) {
    final drop = delivery.destination!;
    final rider = delivery.riderAt;
    return HaulingMapWidget(
      dropoffLatLng: LatLng(drop.lat, drop.lng),
      driverLatLng: rider == null ? null : LatLng(rider.lat, rider.lng),
      // A straight guide line: the shop's rider has no planned road route.
      showDirectConnection: rider != null,
      modernTracking: true,
      vehicle: TrackingVehicle.bike,
      beforePickup: false,
      pickupLabel: 'Shop',
      dropoffLabel: 'You',
      controlsInset: EdgeInsets.only(
        top: MediaQuery.paddingOf(context).top + 56,
        bottom: MediaQuery.sizeOf(context).height * .08,
      ),
    );
  }
}
