import 'dart:async';
import 'dart:io' show Platform;
import '../../../core/theme/vendor_map_style.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gm;
import 'package:url_launcher/url_launcher.dart';

import '../../../core/contracts/vendor_contract.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';

/// Widget tests have no map engine: draw a plain panel there instead.
final _underTest = !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');

/// Lagos, for a map with nothing to show yet.
const _lagos = gm.LatLng(6.5244, 3.3792);

gm.LatLng? stopPoint(JsonObject stop) {
  final lat = (stop['latitude'] as num?)?.toDouble();
  final lng = (stop['longitude'] as num?)?.toDouble();
  if (lat == null || lng == null || (lat == 0 && lng == 0)) return null;
  return gm.LatLng(lat, lng);
}

/// Opens Google Maps with driving directions to a stop: its map position
/// when known, otherwise its address.
Future<void> openDirections(BuildContext context, JsonObject stop) async {
  final point = stopPoint(stop);
  final address = '${stop['address'] ?? ''}'.trim();
  if (point == null && address.isEmpty) return;
  final uri = Uri.https('www.google.com', '/maps/dir/', {
    'api': '1',
    'destination': point == null
        ? address
        : '${point.latitude},${point.longitude}',
    'travelmode': 'driving',
  });
  final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) {
    await settingsFeedback(
      context,
      title: 'Couldn’t open directions',
      message: 'Install Google Maps, or copy the address instead.',
    );
  }
}

/// A rounded map with the job's stops (pickup and customer), the straight
/// line between them, and the rider's own position when location is allowed.
class RiderMap extends StatefulWidget {
  const RiderMap({
    super.key,
    this.stops = const [],
    this.height = 240,
    this.fill = false,
    this.padding = EdgeInsets.zero,
  });
  final List<JsonObject> stops;
  final double height;

  /// Fills its parent edge to edge (the rider's Home) instead of a card.
  final bool fill;

  /// Space kept clear of panels drawn over the map, so the camera centres
  /// in the visible part and the Google logo stays readable.
  final EdgeInsets padding;
  @override
  State<RiderMap> createState() => _RiderMapState();
}

class _RiderMapState extends State<RiderMap> {
  gm.GoogleMapController? _map;
  bool _located = false;

  List<gm.LatLng> get _points => [
    for (final stop in widget.stops) ?stopPoint(stop),
  ];

  @override
  void initState() {
    super.initState();
    unawaited(_checkLocation());
  }

  Future<void> _checkLocation() async {
    try {
      final permission = await Geolocator.checkPermission();
      final allowed =
          permission == LocationPermission.always ||
          permission == LocationPermission.whileInUse;
      if (mounted) setState(() => _located = allowed);
      if (allowed && _points.isEmpty) {
        final here =
            await Geolocator.getLastKnownPosition() ??
            await Geolocator.getCurrentPosition(
              locationSettings: const LocationSettings(
                timeLimit: Duration(seconds: 8),
              ),
            );
        if (mounted) {
          await _map?.moveCamera(
            gm.CameraUpdate.newLatLngZoom(
              gm.LatLng(here.latitude, here.longitude),
              14,
            ),
          );
        }
      }
    } catch (_) {
      // No location service: the map still shows the stops.
    }
  }

  @override
  void didUpdateWidget(covariant RiderMap old) {
    super.didUpdateWidget(old);
    if (old.stops.length != widget.stops.length) _fit();
  }

  void _fit() {
    final points = _points;
    final map = _map;
    if (map == null || points.isEmpty) return;
    if (points.length == 1) {
      unawaited(
        map.moveCamera(gm.CameraUpdate.newLatLngZoom(points.first, 15)),
      );
      return;
    }
    var south = points.first.latitude, north = south;
    var west = points.first.longitude, east = west;
    for (final p in points) {
      south = p.latitude < south ? p.latitude : south;
      north = p.latitude > north ? p.latitude : north;
      west = p.longitude < west ? p.longitude : west;
      east = p.longitude > east ? p.longitude : east;
    }
    unawaited(
      map.moveCamera(
        gm.CameraUpdate.newLatLngBounds(
          gm.LatLngBounds(
            southwest: gm.LatLng(south, west),
            northeast: gm.LatLng(north, east),
          ),
          56,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    final points = _points;
    final stops = [
      for (final stop in widget.stops)
        if (stopPoint(stop) != null) stop,
    ];
    return Container(
      height: widget.fill ? null : widget.height,
      margin: widget.fill ? null : const EdgeInsets.only(bottom: 24),
      clipBehavior: widget.fill ? Clip.none : Clip.antiAlias,
      decoration: widget.fill
          ? null
          : BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: st.line),
            ),
      child: _underTest
          ? ColoredBox(color: st.tint)
          : !widget.fill
          ? _googleMap(st, points, stops)
          : Stack(
              children: [
                Positioned.fill(child: _googleMap(st, points, stops)),
                // Back to where I am, above the panel at the bottom.
                Positioned(
                  right: 16,
                  bottom: widget.padding.bottom + 8,
                  child: Material(
                    color: st.card,
                    shape: const CircleBorder(),
                    elevation: 4,
                    shadowColor: Colors.black38,
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: _centring ? null : _recentre,
                      child: SizedBox(
                        width: 48,
                        height: 48,
                        child: Center(
                          child: _centring
                              ? SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.4,
                                    color: st.teal,
                                  ),
                                )
                              : Icon(
                                  Icons.my_location_rounded,
                                  size: 22,
                                  color: st.teal,
                                  semanticLabel: 'Show where I am',
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  bool _centring = false;

  /// Moves the map back to the rider's own position.
  Future<void> _recentre() async {
    setState(() => _centring = true);
    try {
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return;
      }
      final here =
          await Geolocator.getLastKnownPosition() ??
          await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
              timeLimit: Duration(seconds: 8),
            ),
          );
      if (!mounted) return;
      if (!_located) setState(() => _located = true);
      await _map?.animateCamera(
        gm.CameraUpdate.newLatLngZoom(
          gm.LatLng(here.latitude, here.longitude),
          16,
        ),
      );
    } catch (_) {
      // No fix right now; the rider can try again.
    } finally {
      if (mounted) setState(() => _centring = false);
    }
  }

  Widget _googleMap(
    SettingsStyle st,
    List<gm.LatLng> points,
    List<JsonObject> stops,
  ) => gm.GoogleMap(
    style: vendorMapStyle(context),
    initialCameraPosition: gm.CameraPosition(
      target: points.isEmpty ? _lagos : points.first,
      zoom: points.isEmpty ? 12 : 14,
    ),
    onMapCreated: (controller) {
      _map = controller;
      // Let the first frame lay out before fitting the stops.
      Future<void>.delayed(const Duration(milliseconds: 250), _fit);
    },
    myLocationEnabled: _located,
    myLocationButtonEnabled: false,
    padding: widget.padding,
    zoomControlsEnabled: false,
    mapToolbarEnabled: false,
    compassEnabled: false,
    markers: {
      for (final (i, stop) in stops.indexed)
        gm.Marker(
          markerId: gm.MarkerId('stop-$i'),
          position: stopPoint(stop)!,
          icon: gm.BitmapDescriptor.defaultMarkerWithHue(
            stop['stop_type'] == 'PICKUP'
                ? gm.BitmapDescriptor.hueCyan
                : gm.BitmapDescriptor.hueRed,
          ),
          infoWindow: gm.InfoWindow(
            title: stop['stop_type'] == 'PICKUP' ? 'Pick up' : 'Deliver to',
            snippet: '${stop['address'] ?? ''}',
          ),
        ),
    },
    polylines: {
      if (points.length > 1)
        gm.Polyline(
          polylineId: const gm.PolylineId('route'),
          points: points,
          width: 4,
          color: const Color(0xFF00A3A3),
          patterns: [gm.PatternItem.dash(18), gm.PatternItem.gap(10)],
        ),
    },
    // The map pans and zooms even inside the scrolling page.
    gestureRecognizers: {
      Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
    },
  );
}

/// Tells a rider when location is off, not allowed, or the GPS signal is
/// weak, with the one action that fixes it. Shows nothing when all is well.
class RiderLocationNotice extends StatefulWidget {
  const RiderLocationNotice({super.key, this.pill = false});

  /// A small amber pill floating over the map, instead of a notice card.
  final bool pill;
  @override
  State<RiderLocationNotice> createState() => _RiderLocationNoticeState();
}

class _RiderLocationNoticeState extends State<RiderLocationNotice>
    with WidgetsBindingObserver {
  String? _problem; // off, denied, forever, weak

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_check());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_check());
  }

  Future<void> _check() async {
    String? problem;
    try {
      final permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.deniedForever) {
        problem = 'forever';
      } else if (permission == LocationPermission.denied) {
        problem = 'denied';
      } else if (!await Geolocator.isLocationServiceEnabled()) {
        problem = 'off';
      } else {
        final here = await Geolocator.getLastKnownPosition();
        if (here != null && here.accuracy > 100) problem = 'weak';
      }
    } catch (_) {
      problem = null;
    }
    if (mounted) setState(() => _problem = problem);
  }

  Future<void> _fix() async {
    switch (_problem) {
      case 'denied':
        await Geolocator.requestPermission();
      case 'forever':
        await Geolocator.openAppSettings();
      case 'off':
        await Geolocator.openLocationSettings();
    }
    await _check();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.pill) {
      return switch (_problem) {
        'denied' => RiderAlertPill('Allow location', onTap: _fix),
        'forever' => RiderAlertPill(
          'Location is blocked. Open settings',
          onTap: _fix,
        ),
        'off' => RiderAlertPill('Location is off. Turn it on', onTap: _fix),
        'weak' => const RiderAlertPill('Weak GPS signal. Move to an open spot'),
        _ => const SizedBox.shrink(),
      };
    }
    return _card();
  }

  Widget _card() => switch (_problem) {
    'denied' => GrowNotice(
      'Allow location so the map can show where you are.',
      title: 'Location not allowed',
      tone: GrowTone.attention,
      action: 'Allow',
      onAction: _fix,
    ),
    'forever' => GrowNotice(
      'Location is turned off for Karryam. Turn it on in settings.',
      title: 'Location not allowed',
      tone: GrowTone.attention,
      action: 'Open settings',
      onAction: _fix,
    ),
    'off' => GrowNotice(
      'Turn on location so the map can show where you are.',
      title: 'Location is off',
      tone: GrowTone.attention,
      action: 'Turn on',
      onAction: _fix,
    ),
    'weak' => const GrowNotice(
      'Your GPS signal is weak. Move to an open spot for a better fix.',
      tone: GrowTone.attention,
    ),
    _ => const SizedBox.shrink(),
  };
}

/// A small amber alert floating over the rider's map. Tapping it fixes the
/// problem when there is something to do.
class RiderAlertPill extends StatelessWidget {
  const RiderAlertPill(this.text, {super.key, this.onTap});
  final String text;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Material(
        color: st.amberTint,
        borderRadius: BorderRadius.circular(999),
        elevation: 2,
        shadowColor: Colors.black26,
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.error_outline_rounded, size: 18, color: st.amber),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    text,
                    style: st.t(13, w: FontWeight.w600, c: st.amber),
                  ),
                ),
                if (onTap != null) ...[
                  const SizedBox(width: 4),
                  Icon(Icons.chevron_right_rounded, size: 18, color: st.amber),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
