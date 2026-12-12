import '../../../../shared/widgets/tracking_map_style.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../../../../core/theme/theme_extensions.dart';
import '../../../availability/data/availability_models.dart';
import '../../../trips/data/trip_model.dart';
import 'route_geometry.dart';
import 'driver_pin.dart';
import 'google_route_bounds.dart';

class LiveDispatchMap extends StatefulWidget {
  const LiveDispatchMap({
    super.key,
    this.location,
    this.demo = false,
    this.online = false,
    this.trip,
    required this.stale,
    this.onRefreshLocation,
  });
  final bool demo, online, stale;
  final ProviderLocation? location;
  final TripModel? trip;
  final Future<String?> Function()? onRefreshLocation;
  @override
  State<LiveDispatchMap> createState() => _LiveDispatchMapState();
}

class _LiveDispatchMapState extends State<LiveDispatchMap> {
  GoogleMapController? _map;
  BitmapDescriptor? _riderIcon, _pickupIcon, _dropoffIcon;
  bool _locating = false;
  LatLng? get _rider => widget.location == null
      ? null
      : LatLng(widget.location!.lat, widget.location!.lng);
  LatLng? get _pickup =>
      widget.trip?.pickupLat == null || widget.trip?.pickupLng == null
      ? null
      : LatLng(widget.trip!.pickupLat!, widget.trip!.pickupLng!);
  LatLng? get _dropoff =>
      widget.trip?.dropoffLat == null || widget.trip?.dropoffLng == null
      ? null
      : LatLng(widget.trip!.dropoffLat!, widget.trip!.dropoffLng!);

  @override
  void initState() {
    super.initState();
    if (!widget.demo) _createRiderIcon();
  }

  Future<void> _createRiderIcon() async {
    final icons = await Future.wait([
      trackingMarker(color: const Color(0xFF007F78)),
      trackingMarker(label: 'Pickup', color: const Color(0xFF102D39)),
      trackingMarker(label: 'Drop-off', color: const Color(0xFF007F78)),
    ]);
    if (mounted)
      setState(() {
        _riderIcon = icons[0];
        _pickupIcon = icons[1];
        _dropoffIcon = icons[2];
      });
  }

  @override
  void didUpdateWidget(covariant LiveDispatchMap old) {
    super.didUpdateWidget(old);
    if (old.trip?.id != widget.trip?.id ||
        old.trip?.statusCode != widget.trip?.statusCode) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _fitTrip();
      });
    } else if (old.location == null && _rider != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          if (widget.trip != null) {
            _fitTrip();
          } else {
            _center();
          }
        }
      });
    }
  }

  void _center() {
    final point = _rider ?? _pickup ?? _dropoff;
    if (point != null)
      _map?.animateCamera(
        CameraUpdate.newCameraPosition(
          CameraPosition(target: point, zoom: 15.5),
        ),
      );
  }

  void _fitTrip() {
    final points = [
      if (_pickup != null) _pickup!,
      if (_dropoff != null) _dropoff!,
      if (_rider != null) _rider!,
    ];
    if (points.length < 2) {
      _center();
      return;
    }
    _map?.animateCamera(
      CameraUpdate.newLatLngBounds(dispatchRouteBounds(points), 90),
    );
  }

  Future<void> _locate() async {
    if (_locating) return;
    setState(() => _locating = true);
    final error = await widget.onRefreshLocation?.call();
    if (!mounted) return;
    setState(() => _locating = false);
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    _center();
    if (error != null)
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error)));
  }

  @override
  void dispose() {
    _map?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.palette;
    if (widget.demo)
      return const Center(
        child: SizedBox.square(dimension: 42, child: DriverPin()),
      );
    final center = _rider ?? _pickup ?? _dropoff;
    if (center == null)
      // No position yet: say why it matters and offer one clear action.
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 36),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 132,
                height: 132,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: c.brandTeal500.withValues(alpha: .08),
                ),
                child: Container(
                  width: 88,
                  height: 88,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: c.brandTeal500.withValues(alpha: .16),
                  ),
                  child: Icon(
                    Icons.location_on_rounded,
                    size: 48,
                    color: c.brandTeal600,
                  ),
                ),
              ),
              const SizedBox(height: 22),
              Text(
                'Show your area on the map',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                  color: c.text,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'We use your location to send you delivery requests nearby.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, height: 1.4, color: c.textMuted),
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _locating ? null : _locate,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 46),
                  padding: const EdgeInsets.symmetric(horizontal: 22),
                  shape: const StadiumBorder(),
                ),
                icon: _locating
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.my_location_rounded, size: 18),
                label: Text(_locating ? 'Finding you...' : 'Use my location'),
              ),
            ],
          ),
        ),
      );
    final started =
        widget.trip?.statusCode == TripStatusCode.inProgress ||
        widget.trip?.statusCode == TripStatusCode.proofSubmitted;
    final route = decodeRoutePolyline(
      started
          ? widget.trip?.routeDropoffPolyline
          : widget.trip?.routePickupPolyline,
    ).map((p) => LatLng(p.latitude, p.longitude)).toList();
    return Stack(
      children: [
        GoogleMap(
          initialCameraPosition: CameraPosition(target: center, zoom: 15.5),
          cloudMapId: null,
          style: trackingMapStyle,
          myLocationEnabled: false,
          myLocationButtonEnabled: false,
          zoomControlsEnabled: false,
          mapToolbarEnabled: false,
          compassEnabled: false,
          padding: const EdgeInsets.only(bottom: 4),
          markers: {
            if (_rider != null)
              Marker(
                markerId: const MarkerId('rider'),
                position: _rider!,
                anchor: const Offset(.5, .5),
                icon:
                    _riderIcon ??
                    BitmapDescriptor.defaultMarkerWithHue(
                      BitmapDescriptor.hueAzure,
                    ),
                infoWindow: const InfoWindow(title: 'Your location'),
                rotation: widget.location?.heading ?? 0,
                zIndexInt: 3,
              ),
            if (_pickup != null)
              Marker(
                markerId: const MarkerId('pickup'),
                position: _pickup!,
                anchor: const Offset(.5, .5),
                icon: _pickupIcon ?? BitmapDescriptor.defaultMarker,
                infoWindow: const InfoWindow(title: 'Pickup'),
              ),
            if (_dropoff != null)
              Marker(
                markerId: const MarkerId('destination'),
                position: _dropoff!,
                anchor: const Offset(.5, .5),
                icon: _dropoffIcon ?? BitmapDescriptor.defaultMarker,
                infoWindow: const InfoWindow(title: 'Destination'),
              ),
          },
          polylines: {
            if (route.length > 1)
              Polyline(
                polylineId: const PolylineId('route-outline'),
                points: route,
                color: Colors.white,
                width: 8,
              ),
            Polyline(
              polylineId: const PolylineId('road-route'),
              points: route,
              color: c.brandTeal600,
              width: 5,
            ),
          },
          onMapCreated: (controller) {
            _map = controller;
            if (widget.trip != null) _fitTrip();
          },
        ),
        Positioned(
          right: 16,
          bottom: 32,
          child: Material(
            color: c.surface,
            elevation: 3,
            borderRadius: BorderRadius.circular(18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.trip != null)
                  IconButton(
                    tooltip: 'Show pickup and destination',
                    onPressed: _fitTrip,
                    icon: const Icon(Icons.route_outlined),
                  ),
                IconButton(
                  tooltip: 'Centre on your location',
                  onPressed: _locating ? null : _locate,
                  icon: _locating
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.my_location_rounded),
                ),
              ],
            ),
          ),
        ),
        if (widget.stale)
          Positioned(
            left: 16,
            right: 76,
            top: 16,
            child: Material(
              color: c.warningSoft,
              borderRadius: BorderRadius.circular(14),
              child: const Padding(
                padding: EdgeInsets.all(12),
                child: Text('Location is out of date'),
              ),
            ),
          ),
      ],
    );
  }
}
