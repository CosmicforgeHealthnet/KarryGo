import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../../core/theme/theme_extensions.dart';
import '../../core/app_mode.dart';
import '../../features/home/ui/widgets/route_geometry.dart';
import '../../features/home/ui/widgets/google_route_bounds.dart';

class DeliveryRoutePreview extends StatefulWidget {
  const DeliveryRoutePreview({
    super.key,
    required this.pickupLat,
    required this.pickupLng,
    required this.dropoffLat,
    required this.dropoffLng,
    this.polyline,
  });
  final double pickupLat, pickupLng, dropoffLat, dropoffLng;
  final String? polyline;
  @override
  State<DeliveryRoutePreview> createState() => _DeliveryRoutePreviewState();
}

class _DeliveryRoutePreviewState extends State<DeliveryRoutePreview> {
  GoogleMapController? _controller;
  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pickup = LatLng(widget.pickupLat, widget.pickupLng),
        dropoff = LatLng(widget.dropoffLat, widget.dropoffLng);
    final route = decodeRoutePolyline(
      widget.polyline,
    ).map((p) => LatLng(p.latitude, p.longitude)).toList();
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: SizedBox(
        height: 210,
        child: AppModeConfig.instance.isMock
            ? const SizedBox.shrink()
            : GoogleMap(
                initialCameraPosition: CameraPosition(target: pickup, zoom: 14),
                scrollGesturesEnabled: false,
                zoomGesturesEnabled: false,
                rotateGesturesEnabled: false,
                tiltGesturesEnabled: false,
                myLocationButtonEnabled: false,
                zoomControlsEnabled: false,
                mapToolbarEnabled: false,
                compassEnabled: false,
                markers: {
                  Marker(
                    markerId: const MarkerId('pickup'),
                    position: pickup,
                    icon: BitmapDescriptor.defaultMarkerWithHue(
                      BitmapDescriptor.hueGreen,
                    ),
                    infoWindow: const InfoWindow(title: 'Pickup'),
                  ),
                  Marker(
                    markerId: const MarkerId('destination'),
                    position: dropoff,
                    icon: BitmapDescriptor.defaultMarkerWithHue(
                      BitmapDescriptor.hueOrange,
                    ),
                    infoWindow: const InfoWindow(title: 'Destination'),
                  ),
                },
                polylines: {
                  if (route.length > 1)
                    Polyline(
                      polylineId: const PolylineId('route'),
                      points: route,
                      color: context.palette.brandTeal600,
                      width: 4,
                    ),
                },
                onMapCreated: (controller) {
                  _controller = controller;
                  controller.moveCamera(
                    CameraUpdate.newLatLngBounds(
                      dispatchRouteBounds([pickup, dropoff]),
                      32,
                    ),
                  );
                },
              ),
      ),
    );
  }
}
