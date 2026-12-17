import '../../../../shared/trip/tracking_map_style.dart';
import '../../../../shared/trip/tracking_markers.dart';
import '../../../../shared/design/customer_colors.dart';
import '../../../mock/customer_mock_scope.dart';
import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';

import 'package:cosmicforge_logistics_live_tracking/cosmicforge_logistics_live_tracking.dart';
import 'package:cosmicforge_logistics_live_tracking_google_maps/cosmicforge_logistics_live_tracking_google_maps.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

/// The trip map, shared by the truck-hauling and bike-dispatch flows.
///
/// When a [liveTrack] controller is supplied the vehicle marker glides between
/// GPS reports and rotates to its heading, rather than being redrawn at each
/// poll result. The camera follows only when the vehicle nears the edge of the
/// viewport, so the map no longer lurches on every update, and it stands down
/// as soon as the user pans.
class HaulingMapWidget extends StatefulWidget {
  const HaulingMapWidget({
    super.key,
    this.pickupLatLng,
    this.dropoffLatLng,
    this.driverLatLng,
    this.initialCenter,
    this.liveTrack,
    this.routePolyline,
    this.showDirectConnection = true,
    this.modernTracking = false,
    this.showControls = true,
    this.fullScreen = false,
    this.controlsInset = EdgeInsets.zero,
    this.vehicle = TrackingVehicle.car,
  });

  final LatLng? pickupLatLng;
  final LatLng? dropoffLatLng;

  /// Last known driver position. Used when no [liveTrack] controller is given,
  /// and as the initial framing hint when one is.
  final LatLng? driverLatLng;

  /// Default center: Lagos island
  final LatLng? initialCenter;

  /// Drives the smoothly-moving vehicle marker. Null outside an active trip.
  final LiveTrackController? liveTrack;

  /// Encoded road route for the active leg. Empty falls back to the dashed
  /// straight line between pickup and drop-off.
  final String? routePolyline;
  final bool showDirectConnection;
  final bool modernTracking;

  /// Full-screen and re-centre buttons over the map.
  final bool showControls;

  /// True on the full-screen page (no full-screen button, a close button).
  final bool fullScreen;

  /// Extra room for the buttons where the screen draws over the map (a
  /// status bar, a top bar or a bottom sheet).
  final EdgeInsets controlsInset;

  /// The vehicle drawn for the driver or rider.
  final TrackingVehicle vehicle;

  @override
  State<HaulingMapWidget> createState() => _HaulingMapWidgetState();
}

class _HaulingMapWidgetState extends State<HaulingMapWidget> {
  static const _lagosCenter = LatLng(6.5244, 3.3792);
  static const _defaultZoom = 12.0;

  final Completer<GoogleMapController> _controller = Completer();
  final LiveCameraController _camera = LiveCameraController();

  List<TrackLatLng> _route = const [];
  bool _framedOnce = false;
  TrackingMarker? _pickupIcon, _dropoffIcon, _riderIcon;

  @override
  void initState() {
    super.initState();
    _decodeRoute();
    _createMarkers();
    widget.liveTrack?.addListener(_onVehicleMoved);
  }

  Future<void> _createMarkers() async {
    final icons = await Future.wait([
      trackingStopMarker(dropoff: false, label: 'Pickup'),
      trackingStopMarker(dropoff: true, label: 'Drop-off'),
      trackingVehicleMarker(widget.vehicle),
    ]);
    if (!mounted) return;
    setState(() {
      _pickupIcon = icons[0];
      _dropoffIcon = icons[1];
      _riderIcon = icons[2];
    });
  }

  @override
  void didUpdateWidget(HaulingMapWidget old) {
    super.didUpdateWidget(old);

    if (old.liveTrack != widget.liveTrack) {
      old.liveTrack?.removeListener(_onVehicleMoved);
      widget.liveTrack?.addListener(_onVehicleMoved);
    }
    if (old.routePolyline != widget.routePolyline) {
      _decodeRoute();
    }
    // Frame the trip once the endpoints are known. Re-framing on every driver
    // update is what used to make the map jump every few seconds.
    if (old.pickupLatLng != widget.pickupLatLng ||
        old.dropoffLatLng != widget.dropoffLatLng) {
      _framedOnce = false;
      _frameTrip();
    }
  }

  @override
  void dispose() {
    widget.liveTrack?.removeListener(_onVehicleMoved);
    super.dispose();
  }

  void _decodeRoute() {
    final encoded = widget.routePolyline;
    final decoded = encoded == null || encoded.isEmpty
        ? const <TrackLatLng>[]
        : TrackGeo.decodePolyline(encoded);
    // Feeding the route to the controller keeps the marker on the road
    // between fixes instead of cutting corners.
    widget.liveTrack?.setRoute(decoded);
    if (mounted) {
      setState(() => _route = decoded);
    } else {
      _route = decoded;
    }
  }

  void _onVehicleMoved() {
    if (!mounted) return;
    // Repaint for the interpolated position, then let the camera decide
    // whether it needs to move at all.
    setState(() {});
    unawaited(_followVehicle());
  }

  Future<void> _followVehicle() async {
    if (!_controller.isCompleted) return;
    final map = await _controller.future;
    await _camera.onVehicleMoved(map, widget.liveTrack?.renderedPosition);
  }

  Future<void> _frameTrip() async {
    if (_framedOnce || !_controller.isCompleted) return;
    if (widget.pickupLatLng == null && widget.dropoffLatLng == null) return;
    _framedOnce = true;

    final map = await _controller.future;
    if (widget.modernTracking) {
      final points = [
        if (_vehiclePosition() != null) _vehiclePosition()!.toGoogleMaps(),
        if (widget.pickupLatLng != null) widget.pickupLatLng!,
        if (widget.dropoffLatLng != null) widget.dropoffLatLng!,
      ];
      if (points.isEmpty) return;
      var south = points.first.latitude,
          north = south,
          west = points.first.longitude,
          east = west;
      for (final p in points) {
        if (p.latitude < south) south = p.latitude;
        if (p.latitude > north) north = p.latitude;
        if (p.longitude < west) west = p.longitude;
        if (p.longitude > east) east = p.longitude;
      }
      final midLat = (south + north) / 2, midLng = (west + east) / 2;
      if (north - south < .004) {
        south = midLat - .002;
        north = midLat + .002;
      }
      if (east - west < .004) {
        west = midLng - .002;
        east = midLng + .002;
      }
      await map.animateCamera(
        CameraUpdate.newLatLngBounds(
          LatLngBounds(
            southwest: LatLng(south, west),
            northeast: LatLng(north, east),
          ),
          48,
        ),
      );
      return;
    }
    await fitTripBounds(
      map,
      vehicle: _vehiclePosition(),
      pickup: widget.pickupLatLng?.toTrackLatLng(),
      dropoff: widget.dropoffLatLng?.toTrackLatLng(),
    );
  }

  /// The position to draw the vehicle at: the interpolated one when tracking
  /// is live, otherwise whatever the caller last passed in.
  TrackLatLng? _vehiclePosition() {
    final live = widget.liveTrack?.renderedPosition;
    if (live != null) return live;
    return widget.driverLatLng?.toTrackLatLng();
  }

  Set<Marker> _buildMarkers() {
    final vehicle = _vehiclePosition();
    final pickup = _pickupIcon, dropoff = _dropoffIcon, rider = _riderIcon;
    return {
      if (widget.pickupLatLng != null && pickup != null)
        Marker(
          markerId: const MarkerId('pickup'),
          position: widget.pickupLatLng!,
          anchor: pickup.anchor,
          icon: pickup.icon,
          zIndexInt: 1,
        ),
      if (widget.dropoffLatLng != null && dropoff != null)
        Marker(
          markerId: const MarkerId('dropoff'),
          position: widget.dropoffLatLng!,
          anchor: dropoff.anchor,
          icon: dropoff.icon,
          zIndexInt: 1,
        ),
      if (vehicle != null && vehicle.hasFix && rider != null)
        Marker(
          markerId: const MarkerId('rider'),
          position: vehicle.toGoogleMaps(),
          anchor: rider.anchor,
          flat: true,
          icon: rider.icon,
          rotation: widget.liveTrack?.renderedBearing ?? 0,
          zIndexInt: 3,
        ),
    };
  }

  /// A dotted link from a pin to where the road route starts or ends, so the
  /// line always meets the pin even when the address is off the road.
  Polyline? _connector(String id, LatLng? pin, TrackLatLng? routeEnd) {
    if (pin == null || routeEnd == null) return null;
    final gap = TrackGeo.haversineKm(pin.toTrackLatLng(), routeEnd) * 1000;
    if (gap < 12) return null;
    return Polyline(
      polylineId: PolylineId(id),
      points: [pin, routeEnd.toGoogleMaps()],
      color: const Color(0xFF6B7A73),
      width: 4,
      patterns: [PatternItem.dot, PatternItem.gap(8)],
      zIndex: 0,
    );
  }

  Set<Polyline> _buildPolylines() {
    // A real road route. Like ride apps, only the road still ahead is drawn:
    // the line shrinks behind the vehicle as it moves.
    if (_route.length >= 2) {
      final vehicle = _vehiclePosition();
      final ahead = vehicle != null && vehicle.hasFix
          ? TrackGeo.splitAt(vehicle, _route).$2
          : _route;
      final points = (ahead.length >= 2 ? ahead : _route)
          .map((p) => p.toGoogleMaps())
          .toList();
      final start = _route.first, end = _route.last;
      return {
        Polyline(
          polylineId: const PolylineId('route-outline'),
          points: points,
          color: const Color(0xFF0A4F2E),
          width: 9,
          zIndex: 1,
          jointType: JointType.round,
          startCap: Cap.roundCap,
          endCap: Cap.roundCap,
        ),
        Polyline(
          polylineId: const PolylineId('route'),
          points: points,
          color: const Color(0xFF1E9E5A),
          width: 6,
          zIndex: 2,
          jointType: JointType.round,
          startCap: Cap.roundCap,
          endCap: Cap.roundCap,
        ),
        ?_connector('to-pickup', widget.pickupLatLng, start),
        ?_connector('to-dropoff', widget.dropoffLatLng, end),
      };
    }

    // No route geometry (no routing key configured, or not fetched yet):
    // the original dashed straight line.
    if ((!widget.showDirectConnection && !widget.modernTracking) ||
        widget.pickupLatLng == null ||
        widget.dropoffLatLng == null) {
      return const {};
    }
    return {
      Polyline(
        polylineId: const PolylineId('route'),
        points: [widget.pickupLatLng!, widget.dropoffLatLng!],
        color: customerColor(
          context,
          const Color(0xFF1E9E5A),
          role: CustomerColorRole.surface,
        ),
        width: 4,
        patterns: [PatternItem.dash(18), PatternItem.gap(10)],
      ),
    };
  }

  /// Widget tests cannot host the native map, so they get a drawn stand-in.
  static final _inWidgetTest =
      !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');

  Future<void> _recentre() async {
    if (!_controller.isCompleted) return;
    final map = await _controller.future;
    final vehicle = _vehiclePosition();
    if (vehicle != null && vehicle.hasFix && !widget.fullScreen) {
      await _camera.follow(map, vehicle);
      return;
    }
    _framedOnce = false;
    await _frameTrip();
  }

  void _openFullScreen() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => _FullScreenTripMap(
        map: HaulingMapWidget(
          pickupLatLng: widget.pickupLatLng,
          dropoffLatLng: widget.dropoffLatLng,
          driverLatLng: widget.driverLatLng,
          initialCenter: widget.initialCenter,
          liveTrack: widget.liveTrack,
          routePolyline: widget.routePolyline,
          showDirectConnection: widget.showDirectConnection,
          modernTracking: widget.modernTracking,
          fullScreen: true,
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final map = CustomerMockScope.maybeOf(context) != null && _inWidgetTest
        ? const MockRouteMap()
        : GoogleMap(
            style: Theme.of(context).brightness == Brightness.dark
                ? customerDarkMapStyle
                : trackingMapStyle,
            initialCameraPosition: CameraPosition(
              target:
                  widget.pickupLatLng ?? widget.initialCenter ?? _lagosCenter,
              zoom: _defaultZoom,
            ),
            markers: _buildMarkers(),
            polylines: _buildPolylines(),
            myLocationEnabled: false,
            zoomControlsEnabled: false,
            mapToolbarEnabled: false,
            compassEnabled: false,
            // Inside a scrolling page the map still gets drags and pinches.
            gestureRecognizers: {
              Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
            },
            // Keep pins clear of the buttons drawn over the map.
            padding: widget.showControls
                ? EdgeInsets.fromLTRB(
                    8,
                    56 + widget.controlsInset.top,
                    56,
                    8 + widget.controlsInset.bottom,
                  )
                : EdgeInsets.zero,
            // The map belongs to the user while they are touching it.
            onCameraMoveStarted: _camera.handleUserGesture,
            onMapCreated: (ctrl) {
              _controller.complete(ctrl);
              _frameTrip();
            },
          );
    if (!widget.showControls) return map;
    return Stack(
      children: [
        Positioned.fill(child: map),
        if (!widget.fullScreen)
          Positioned(
            top: 10 + widget.controlsInset.top,
            right: 10,
            child: _MapButton(
              icon: Icons.open_in_full_rounded,
              label: 'Full-screen map',
              onTap: _openFullScreen,
            ),
          ),
        Positioned(
          right: 10,
          bottom: widget.fullScreen
              ? MediaQuery.paddingOf(context).bottom + 16
              : 10 + widget.controlsInset.bottom,
          child: _MapButton(
            icon: Icons.my_location_rounded,
            label: 'Re-centre map',
            onTap: _recentre,
          ),
        ),
      ],
    );
  }
}

/// A white round button over the map, with a soft shadow.
class _MapButton extends StatelessWidget {
  const _MapButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: label,
      child: Material(
        color: scheme.surface,
        shape: const CircleBorder(),
        elevation: 3,
        shadowColor: const Color(0x33000000),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox.square(
            dimension: 44,
            child: Icon(icon, size: 21, color: scheme.onSurface),
          ),
        ),
      ),
    );
  }
}

/// The live trip map filling the screen, with a close button.
class _FullScreenTripMap extends StatelessWidget {
  const _FullScreenTripMap({required this.map});
  final Widget map;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Stack(
      children: [
        Positioned.fill(child: map),
        Positioned(
          top: MediaQuery.paddingOf(context).top + 10,
          left: 12,
          child: _MapButton(
            icon: Icons.close_rounded,
            label: 'Close map',
            onTap: () => Navigator.of(context).pop(),
          ),
        ),
      ],
    ),
  );
}
