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
    this.beforePickup = false,
    this.nextLegPolyline,
    this.showLabels,
    this.pickupLabel = 'Pickup',
    this.dropoffLabel = 'Drop-off',
    this.pickupIcon,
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

  /// True while the vehicle is still on its way to the pickup: the next stop
  /// is the pickup, and [nextLegPolyline] shows the rest of the journey.
  final bool beforePickup;

  /// The road from pickup to drop-off, drawn grey before the pickup.
  final String? nextLegPolyline;

  /// Stop labels; by default only on the full-screen map, where they fit.
  final bool? showLabels;
  final String pickupLabel, dropoffLabel;

  /// Shown inside the pickup pin, e.g. a restaurant or a shop.
  final IconData? pickupIcon;

  @override
  State<HaulingMapWidget> createState() => _HaulingMapWidgetState();
}

class _HaulingMapWidgetState extends State<HaulingMapWidget> {
  static const _lagosCenter = LatLng(6.5244, 3.3792);
  static const _defaultZoom = 12.0;

  final Completer<GoogleMapController> _controller = Completer();
  final LiveCameraController _camera = LiveCameraController();

  List<TrackLatLng> _route = const [], _nextLeg = const [];
  bool _framedOnce = false;
  TrackingMarker? _pickupIcon, _dropoffIcon, _riderIcon;

  @override
  void initState() {
    super.initState();
    _decodeRoute();
    _createMarkers();
    widget.liveTrack?.addListener(_onVehicleMoved);
  }

  bool get _labels => widget.showLabels ?? widget.fullScreen;

  Future<void> _createMarkers() async {
    final icons = await Future.wait([
      trackingStopMarker(
        dropoff: false,
        label: _labels ? widget.pickupLabel : null,
        icon: widget.pickupIcon,
      ),
      trackingStopMarker(
        dropoff: true,
        label: _labels ? widget.dropoffLabel : null,
      ),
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
    if (old.routePolyline != widget.routePolyline ||
        old.nextLegPolyline != widget.nextLegPolyline) {
      _decodeRoute();
    }
    if (old.beforePickup != widget.beforePickup) {
      _framedOnce = false;
      _frameTrip();
    }
    if (old.vehicle != widget.vehicle ||
        old.pickupLabel != widget.pickupLabel ||
        old.dropoffLabel != widget.dropoffLabel) {
      _createMarkers();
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
    final next = widget.nextLegPolyline;
    final decodedNext = next == null || next.isEmpty
        ? const <TrackLatLng>[]
        : TrackGeo.decodePolyline(next);
    if (mounted) {
      setState(() {
        _route = decoded;
        _nextLeg = decodedNext;
      });
    } else {
      _route = decoded;
      _nextLeg = decodedNext;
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
      // The part happening now: the vehicle and where it goes next. Before a
      // vehicle exists, both stops.
      final vehicle = _placement()?.at;
      final next = widget.beforePickup
          ? widget.pickupLatLng
          : widget.dropoffLatLng;
      final points = [
        if (vehicle != null) vehicle.toGoogleMaps(),
        if (vehicle != null && next != null) next,
        if (vehicle == null && widget.pickupLatLng != null)
          widget.pickupLatLng!,
        if (vehicle == null && widget.dropoffLatLng != null)
          widget.dropoffLatLng!,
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
      if (north - south < .006) {
        south = midLat - .003;
        north = midLat + .003;
      }
      if (east - west < .006) {
        west = midLng - .003;
        east = midLng + .003;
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

  /// Where and how to draw the vehicle. Within 60 m of the road route it sits
  /// on the road, facing along it; further away it shows where it really is,
  /// pointing at its next stop. Never at a random angle.
  ({TrackLatLng at, double heading, TrackProjection? onRoad})? _placement() {
    final raw = _vehiclePosition();
    if (raw == null || !raw.hasFix) return null;
    final next =
        (widget.beforePickup ? widget.pickupLatLng : widget.dropoffLatLng)
            ?.toTrackLatLng();
    if (_route.length >= 2) {
      final snap = TrackGeo.snapToPath(raw, _route);
      if (snap != null && snap.offPathKm * 1000 <= 60) {
        final i = snap.segmentIndex.clamp(0, _route.length - 2);
        return (
          at: snap.point,
          heading: TrackGeo.bearingDegrees(_route[i], _route[i + 1]),
          onRoad: snap,
        );
      }
    }
    final toward = next ?? (_route.isNotEmpty ? _route.last : null);
    final heading = toward == null
        ? widget.liveTrack?.renderedBearing ?? 0
        : TrackGeo.bearingDegrees(raw, toward);
    return (at: raw, heading: heading, onRoad: null);
  }

  /// True when the vehicle is at its next stop (within 40 m): the stop's pin
  /// steps aside so the vehicle is not hidden, and the map says so.
  bool get _arrived {
    final place = _placement();
    final next =
        (widget.beforePickup ? widget.pickupLatLng : widget.dropoffLatLng)
            ?.toTrackLatLng();
    if (place == null || next == null) return false;
    return TrackGeo.haversineKm(place.at, next) * 1000 <= 40;
  }

  Set<Marker> _buildMarkers() {
    final place = _placement();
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
      if (place != null && rider != null)
        Marker(
          markerId: const MarkerId('rider'),
          position: place.at.toGoogleMaps(),
          anchor: rider.anchor,
          flat: false,
          icon: rider.icon,
          rotation: place.heading,
          zIndexInt: 3,
        ),
    };
  }

  /// A dotted link, e.g. from a pin to where the road route ends, so lines
  /// always meet their pins even when an address is off the road.
  Polyline? _dotted(String id, TrackLatLng? from, TrackLatLng? to) {
    if (from == null || to == null) return null;
    if (TrackGeo.haversineKm(from, to) * 1000 < 12) return null;
    return Polyline(
      polylineId: PolylineId(id),
      points: [from.toGoogleMaps(), to.toGoogleMaps()],
      color: const Color(0xFF6B7A73),
      width: 4,
      patterns: [PatternItem.dot, PatternItem.gap(8)],
      zIndex: 2,
    );
  }

  Set<Polyline> _road(String id, List<LatLng> points, {bool grey = false}) => {
    Polyline(
      polylineId: PolylineId('$id-outline'),
      points: points,
      color: grey ? const Color(0xFFD5DCD8) : const Color(0xFF0A4F2E),
      width: grey ? 7 : 9,
      zIndex: grey ? 0 : 3,
      jointType: JointType.round,
      startCap: Cap.roundCap,
      endCap: Cap.roundCap,
    ),
    Polyline(
      polylineId: PolylineId(id),
      points: points,
      color: grey ? const Color(0xFFB7C2BD) : const Color(0xFF1E9E5A),
      width: grey ? 4 : 6,
      zIndex: grey ? 1 : 4,
      jointType: JointType.round,
      startCap: Cap.roundCap,
      endCap: Cap.roundCap,
    ),
  };

  Set<Polyline> _buildPolylines() {
    final pickup = widget.pickupLatLng?.toTrackLatLng();
    final dropoff = widget.dropoffLatLng?.toTrackLatLng();
    final next = widget.beforePickup ? pickup : dropoff;
    final place = _placement();
    final lines = <Polyline>{};

    // Before the pickup, the rest of the journey in grey.
    if (widget.beforePickup && pickup != null && dropoff != null) {
      if (_nextLeg.length >= 2) {
        lines.addAll(
          _road('next-leg', [
            for (final p in _nextLeg) p.toGoogleMaps(),
          ], grey: true),
        );
      } else {
        lines.add(
          Polyline(
            polylineId: const PolylineId('next-leg'),
            points: [pickup.toGoogleMaps(), dropoff.toGoogleMaps()],
            color: const Color(0xFFB7C2BD),
            width: 4,
            patterns: [PatternItem.dash(16), PatternItem.gap(10)],
            zIndex: 0,
          ),
        );
      }
    }

    if (_route.length >= 2) {
      // The road for the part happening now. When the vehicle is on it, only
      // the road ahead of the vehicle; otherwise all of it, with a dotted
      // link from the vehicle.
      final snap = place?.onRoad;
      final ahead = snap == null
          ? _route
          : [snap.point, ..._route.sublist(snap.segmentIndex + 1)];
      // The whole road for this part, light, so it is always visible; the
      // road still ahead strong on top.
      lines.add(
        Polyline(
          polylineId: const PolylineId('route-whole'),
          points: [for (final p in _route) p.toGoogleMaps()],
          color: const Color(0xFFA9DDC2),
          width: 6,
          zIndex: 2,
          jointType: JointType.round,
          startCap: Cap.roundCap,
          endCap: Cap.roundCap,
        ),
      );
      if (ahead.length >= 2) {
        lines.addAll(_road('route', [for (final p in ahead) p.toGoogleMaps()]));
      }
      if (place != null && snap == null) {
        final link = _dotted('to-route', place.at, _route.first);
        if (link != null) lines.add(link);
      }
      final toNext = _dotted('to-next', _route.last, next);
      if (toNext != null) lines.add(toNext);
      if (!widget.beforePickup) {
        final fromPickup = _dotted('from-pickup', pickup, _route.first);
        if (fromPickup != null) lines.add(fromPickup);
      }
      return lines;
    }

    // No road route yet: a dashed green guide from the vehicle (or the
    // pickup) to the next stop.
    final from = place?.at ?? (widget.beforePickup ? null : pickup);
    if (from != null && next != null && widget.modernTracking) {
      lines.add(
        Polyline(
          polylineId: const PolylineId('guide'),
          points: [from.toGoogleMaps(), next.toGoogleMaps()],
          color: const Color(0xFF1E9E5A),
          width: 4,
          patterns: [PatternItem.dash(18), PatternItem.gap(10)],
          zIndex: 3,
        ),
      );
      return lines;
    }
    if (!widget.showDirectConnection || pickup == null || dropoff == null) {
      return lines;
    }
    lines.add(
      Polyline(
        polylineId: const PolylineId('route'),
        points: [pickup.toGoogleMaps(), dropoff.toGoogleMaps()],
        color: customerColor(
          context,
          const Color(0xFF1E9E5A),
          role: CustomerColorRole.surface,
        ),
        width: 4,
        patterns: [PatternItem.dash(18), PatternItem.gap(10)],
      ),
    );
    return lines;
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
          vehicle: widget.vehicle,
          beforePickup: widget.beforePickup,
          nextLegPolyline: widget.nextLegPolyline,
          pickupLabel: widget.pickupLabel,
          dropoffLabel: widget.dropoffLabel,
          pickupIcon: widget.pickupIcon,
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
            rotateGesturesEnabled: false,
            tiltGesturesEnabled: false,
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
    final arrived = _arrived;
    final who = widget.vehicle == TrackingVehicle.bike ? 'rider' : 'driver';
    final arrivedPill = Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(99),
          boxShadow: const [
            BoxShadow(
              color: Color(0x22000000),
              blurRadius: 10,
              offset: Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.check_circle_rounded,
              size: 16,
              color: Color(0xFF1E9E5A),
            ),
            const SizedBox(width: 6),
            Text(
              widget.beforePickup
                  ? 'Your $who is at the pickup'
                  : 'Your $who has arrived',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
    if (!widget.showControls) {
      if (!arrived) return map;
      return Stack(
        children: [
          Positioned.fill(child: map),
          Positioned(left: 10, top: 10, child: arrivedPill),
        ],
      );
    }
    return Stack(
      children: [
        Positioned.fill(child: map),
        if (arrived)
          Positioned(
            left: widget.fullScreen ? 66 : 10,
            top: widget.fullScreen
                ? MediaQuery.paddingOf(context).top + 14
                : 10 + widget.controlsInset.top,
            child: arrivedPill,
          ),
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
