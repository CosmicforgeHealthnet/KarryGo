import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../../features/home/models/provider_booking.dart';
import '../location/driver_location.dart';
import '../motion/karryam_motion.dart';
import '../theme/karryam_theme.dart';
import 'taxi_marker.dart';

/// Real map tiles and booking coordinates. No invented road route or ETA.
///
/// Shown whenever the build carries a native Maps SDK key (the platform
/// reports it over the `karryam/maps` channel); a placeholder otherwise.
/// `--dart-define=GOOGLE_MAPS_ENABLED=true|false` overrides the check.
class DriverMap extends StatefulWidget {
  const DriverMap({
    super.key,
    this.booking,
    this.online = false,
    this.location,
    this.showSelfLabel = true,
    this.padding = EdgeInsets.zero,
  });
  final ProviderBooking? booking;
  final bool online;

  /// Receives each fix and lets other widgets re-centre the camera.
  final DriverLocation? location;

  /// The "You're here" tag above the cab.
  final bool showSelfLabel;

  /// Parts of the map covered by floating controls. The map still draws
  /// there, but centres the cab and keeps its Google logo clear of them.
  final EdgeInsets padding;
  @override
  State<DriverMap> createState() => _DriverMapState();
}

class _DriverMapState extends State<DriverMap>
    with SingleTickerProviderStateMixin {
  static const _darkMapStyle = '''
  [
    {"elementType":"geometry","stylers":[{"color":"#2f2f2f"}]},
    {"elementType":"labels.icon","stylers":[{"visibility":"off"}]},
    {"elementType":"labels.text.fill","stylers":[{"color":"#8c8c8c"}]},
    {"elementType":"labels.text.stroke","stylers":[{"color":"#262626"}]},
    {"featureType":"road","elementType":"geometry","stylers":[{"color":"#3d3d3d"}]},
    {"featureType":"road","elementType":"geometry.stroke","stylers":[{"color":"#454545"}]},
    {"featureType":"poi.park","elementType":"geometry","stylers":[{"color":"#2f3a31"}]},
    {"featureType":"water","elementType":"geometry","stylers":[{"color":"#262b2e"}]}
  ]
  ''';

  static const _lightMapStyle = '''
  [
    {"elementType":"geometry","stylers":[{"color":"#efefec"}]},
    {"elementType":"labels.icon","stylers":[{"visibility":"off"}]},
    {"elementType":"labels.text.fill","stylers":[{"color":"#5c5c5c"}]},
    {"elementType":"labels.text.stroke","stylers":[{"color":"#ffffff"}]},
    {"featureType":"road","elementType":"geometry","stylers":[{"color":"#ffffff"}]},
    {"featureType":"road","elementType":"geometry.stroke","stylers":[{"color":"#e2e2de"}]},
    {"featureType":"poi.park","elementType":"geometry","stylers":[{"color":"#dcefdf"}]},
    {"featureType":"water","elementType":"geometry","stylers":[{"color":"#d6e2e6"}]}
  ]
  ''';

  GoogleMapController? _map;
  LatLng? _position;

  /// Last meaningful direction of travel; kept while standing still so the
  /// cab doesn't snap back to north at every red light.
  double _heading = 0;
  BitmapDescriptor? _taxiIcon;
  ({BitmapDescriptor icon, Size size})? _label;

  // The cab glides from its last fix to the new one instead of jumping, and
  // turns the short way round.
  late final AnimationController _glide;
  LatLng? _from;
  double _fromHeading = 0;

  // Rings pulse out from the cab, like a beacon. They are drawn by the app
  // above the map, not as map shapes: changing a map shape makes the map
  // redraw all of itself, many times a second, for as long as it is open.
  // To line them up, the map is asked once where the cab is whenever the
  // camera rests; glides are followed from there by projection.
  ({LatLng at, Offset point})? _anchor;
  double _bearing = 0;
  bool _cameraMoving = false;
  Timer? _remeasure;
  static const _beaconSize = 160.0;
  double _zoom = 13;

  // The native map paints light and empty until its first tiles arrive, and
  // the real zoom isn't known until the camera rests. Cover it until then.
  bool _ready = false;
  Timer? _readyTimer;

  void _markReady(Duration after) {
    if (_ready) return;
    _readyTimer?.cancel();
    _readyTimer = Timer(after, () {
      if (mounted) setState(() => _ready = true);
    });
  }

  Future<void> _onCameraIdle() async {
    try {
      final zoom = await _map?.getZoomLevel();
      if (zoom != null) _zoom = zoom;
    } catch (_) {
      // Keep the zoom from the last camera move.
    }
    _cameraMoving = false;
    await _measure();
    await _uncoverWhenPainted();
  }

  bool _watchingPaint = false;

  /// The camera rests before the dark tiles arrive, and white text over the
  /// still-pale map is unreadable. In dark mode, look at the map itself and
  /// lift the cover once it has actually gone dark.
  Future<void> _uncoverWhenPainted() async {
    if (_ready || _watchingPaint || !mounted) return;
    if (!KarryamColors.of(context).dark) {
      _markReady(Duration.zero);
      return;
    }
    _watchingPaint = true;
    try {
      while (mounted && !_ready) {
        final shot = await _map?.takeSnapshot();
        if (shot == null || await _isDark(shot)) break;
        await Future<void>.delayed(const Duration(milliseconds: 350));
      }
    } catch (_) {
      // Can't look: uncover rather than hide a working map.
    } finally {
      _watchingPaint = false;
    }
    if (mounted) _markReady(Duration.zero);
  }

  /// Whether nearly all of [png] is dark, judged from a tiny thumbnail.
  static Future<bool> _isDark(Uint8List png) async {
    final codec = await ui.instantiateImageCodec(png, targetWidth: 24);
    final image = (await codec.getNextFrame()).image;
    final data = await image.toByteData();
    image.dispose();
    codec.dispose();
    if (data == null) return true;
    var pale = 0;
    for (var i = 0; i < data.lengthInBytes; i += 4) {
      final sum =
          data.getUint8(i) + data.getUint8(i + 1) + data.getUint8(i + 2);
      if (sum > 450) pale++;
    }
    return pale < data.lengthInBytes / 4 * .05;
  }

  Duration _lastFrame = Duration.zero;
  final _clock = Stopwatch()..start();
  StreamSubscription<Position>? _positionSub;
  AppLifecycleListener? _lifecycle;
  bool _centered = false;
  static const _override = String.fromEnvironment('GOOGLE_MAPS_ENABLED');
  static const _channel = MethodChannel('karryam/maps');

  /// Whether a key is configured, asked once per app run.
  static Future<bool>? _configured;

  static bool get _platformSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static Future<bool> _mapsConfigured() {
    if (!_platformSupported || _override == 'false') return Future.value(false);
    if (_override == 'true') return Future.value(true);
    return _configured ??= _channel
        .invokeMethod<bool>('isConfigured')
        .then((v) => v ?? false)
        .catchError((Object _) => false);
  }

  bool _enabled = false;

  @override
  void initState() {
    super.initState();
    _glide = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..addListener(_tick);
    _mapsConfigured().then((configured) {
      if (!mounted || !configured) return;
      setState(() => _enabled = true);
      _locate();
    });
    // Coming back from the location settings screen: try again.
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (_enabled) _locate();
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2;
    final tokens = KarryamDesignTokens.of(context);
    TaxiMarkerIcon.load(dpr)
        .then((icon) {
          if (mounted) setState(() => _taxiIcon = icon);
        })
        .catchError((Object _) {});
    YouAreHereLabel.load(
          devicePixelRatio: dpr,
          background: tokens.accent,
          foreground: tokens.onAccent,
        )
        .then((label) {
          if (mounted) setState(() => _label = label);
        })
        .catchError((Object _) {});
  }

  /// Each rebuild moves the marker on the native map, so a glide is capped
  /// at about 30 a second.
  void _tick() {
    final now = _clock.elapsed;
    if (now - _lastFrame < const Duration(milliseconds: 32)) return;
    _lastFrame = now;
    if (mounted) setState(() {});
  }

  /// Where the cab is drawn right now, part-way through a glide.
  LatLng? get _shownPosition {
    final to = _position;
    final from = _from;
    if (to == null || from == null || !_glide.isAnimating) return to;
    final t = Curves.easeInOutCubic.transform(_glide.value);
    return LatLng(
      from.latitude + (to.latitude - from.latitude) * t,
      from.longitude + (to.longitude - from.longitude) * t,
    );
  }

  double get _shownHeading {
    if (!_glide.isAnimating) return _heading;
    final t = Curves.easeInOutCubic.transform(_glide.value);
    final delta = ((_heading - _fromHeading + 540) % 360) - 180;
    return (_fromHeading + delta * t) % 360;
  }

  void _apply(Position p) {
    if (!mounted) return;
    final next = LatLng(p.latitude, p.longitude);
    final first = _position == null;
    setState(() {
      _from = _shownPosition;
      _fromHeading = _shownHeading;
      _position = next;
      // Heading is only trustworthy while actually moving (~2 km/h+).
      if (p.speed > .6 && p.heading >= 0) _heading = p.heading;
    });
    if (!first && !KarryamMotion.reduced(context)) _glide.forward(from: 0);
    widget.location?.updatePosition(next);
    if (_anchor == null) _measure();
    if (!_centered && widget.booking == null) {
      _centered = true;
      _map?.animateCamera(CameraUpdate.newLatLngZoom(next, 16));
    }
  }

  void _recenter() {
    final at = _position;
    if (at == null) return;
    _map?.animateCamera(
      CameraUpdate.newCameraPosition(CameraPosition(target: at, zoom: 16)),
    );
  }

  /// Metres covered by one logical pixel at the current zoom and latitude.
  double _metresPerPixel(double latitude) =>
      156543.03392 * math.cos(latitude * math.pi / 180) / math.pow(2, _zoom);

  /// Soft resting glow under the cab.
  Circle _glow(LatLng at, Color color) => Circle(
    circleId: const CircleId('me_glow'),
    center: at,
    radius: 26 * _metresPerPixel(at.latitude),
    fillColor: color.withValues(alpha: .16),
    strokeColor: color.withValues(alpha: .35),
    strokeWidth: 1,
    zIndex: 1,
  );

  /// Asks the map where the cab is on screen.
  Future<void> _measure() async {
    final at = _position;
    final map = _map;
    if (at == null || map == null || !mounted) return;
    // Android answers in physical pixels, iOS in logical ones.
    final ratio = defaultTargetPlatform == TargetPlatform.android
        ? MediaQuery.devicePixelRatioOf(context)
        : 1.0;
    try {
      final p = await map.getScreenCoordinate(at);
      if (!mounted) return;
      setState(
        () => _anchor = (at: at, point: Offset(p.x / ratio, p.y / ratio)),
      );
    } catch (_) {
      // Without a position the rings are simply not drawn.
    }
  }

  /// Where [at] is on screen, worked out from the last measured point.
  Offset? _project(LatLng at) {
    final anchor = _anchor;
    if (anchor == null || _cameraMoving) return null;
    double mercatorY(double latitude) {
      final s = math.sin(latitude * math.pi / 180);
      return .5 - math.log((1 + s) / (1 - s)) / (4 * math.pi);
    }

    final world = 256 * math.pow(2, _zoom);
    final delta = Offset(
      (at.longitude - anchor.at.longitude) / 360 * world,
      (mercatorY(at.latitude) - mercatorY(anchor.at.latitude)) * world,
    );
    final turn = -_bearing * math.pi / 180;
    return anchor.point +
        Offset(
          delta.dx * math.cos(turn) - delta.dy * math.sin(turn),
          delta.dx * math.sin(turn) + delta.dy * math.cos(turn),
        );
  }

  Future<void> _locate() async {
    try {
      final permission = await Geolocator.checkPermission();
      if (permission != LocationPermission.always &&
          permission != LocationPermission.whileInUse) {
        return;
      }
      // With location switched off, asking for a fix makes Google Play
      // services show its "turn on location accuracy" prompt on every launch.
      // The map works without a fix, so don't ask.
      if (!await Geolocator.isLocationServiceEnabled()) return;
      final last = await Geolocator.getLastKnownPosition();
      if (last != null) _apply(last);
      // Follow the device so the cab moves as the driver drives.
      _positionSub ??=
          Geolocator.getPositionStream(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              distanceFilter: 5,
            ),
          ).listen(
            _apply,
            onError: (Object _) {
              _positionSub?.cancel();
              _positionSub = null;
            },
          );
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          timeLimit: Duration(seconds: 10),
        ),
      );
      _apply(position);
    } catch (_) {
      /* Booking markers remain usable without a device fix. */
    }
  }

  @override
  void didUpdateWidget(covariant DriverMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_enabled && widget.online && !oldWidget.online) _locate();
    if (oldWidget.padding != widget.padding) {
      // The map shifts to its new centre, which may not report as a move.
      _anchor = null;
      _remeasure?.cancel();
      if (_enabled) {
        _remeasure = Timer(const Duration(milliseconds: 250), _measure);
      }
    }
    if (oldWidget.booking?.id != widget.booking?.id) {
      final pickup = widget.booking?.pickup;
      if (pickup != null) {
        _map?.animateCamera(
          CameraUpdate.newLatLng(LatLng(pickup.lat, pickup.lng)),
        );
      }
    }
  }

  @override
  void dispose() {
    widget.location?.attachRecenter(null);
    _readyTimer?.cancel();
    _remeasure?.cancel();
    _glide.dispose();
    _positionSub?.cancel();
    _lifecycle?.dispose();
    _map?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = KarryamColors.of(context);
    final pickup = widget.booking?.pickup;
    final dropoff = widget.booking?.dropoff;
    if (!_enabled) {
      return Stack(
        fit: StackFit.expand,
        children: [
          CustomPaint(painter: _MapPlaceholder(colors.border, colors.surface)),
          Center(
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colors.card,
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.map_outlined),
                  SizedBox(height: 8),
                  Text('Map unavailable'),
                  SizedBox(height: 4),
                  Text(
                    'Trip addresses remain available.',
                    style: TextStyle(fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }
    final me = _shownPosition;
    final map = GoogleMap(
      initialCameraPosition: CameraPosition(
        target: pickup == null
            ? (_position ?? const LatLng(6.5244, 3.3792))
            : LatLng(pickup.lat, pickup.lng),
        zoom: 13,
      ),
      onCameraMoveStarted: () => setState(() => _cameraMoving = true),
      onCameraMove: (camera) {
        _zoom = camera.zoom;
        _bearing = camera.bearing;
      },
      // A tilted view adds nothing here and would skew the rings.
      tiltGesturesEnabled: false,
      onCameraIdle: _onCameraIdle,
      onMapCreated: (controller) {
        _map = controller;
        widget.location?.attachRecenter(_recenter);
        // Never stay covered if the camera doesn't report resting.
        _markReady(const Duration(seconds: 12));
        if (_position != null && !_centered && widget.booking == null) {
          _centered = true;
          controller.moveCamera(CameraUpdate.newLatLngZoom(_position!, 16));
        }
      },
      // The driver is drawn as a taxi cab instead of the blue dot.
      myLocationEnabled: false,
      myLocationButtonEnabled: false,
      zoomControlsEnabled: false,
      padding: widget.padding,
      mapToolbarEnabled: false,
      style: colors.dark ? _darkMapStyle : _lightMapStyle,
      circles: {
        if (me != null && _ready)
          _glow(me, KarryamDesignTokens.of(context).accent),
      },
      markers: {
        if (me != null && _taxiIcon != null)
          Marker(
            markerId: const MarkerId('me'),
            position: me,
            icon: _taxiIcon!,
            rotation: _shownHeading,
            flat: true,
            anchor: const Offset(.5, .5),
            zIndexInt: 2,
            infoWindow: const InfoWindow(title: 'You’re here'),
          ),
        if (me != null && _label != null && widget.showSelfLabel)
          Marker(
            markerId: const MarkerId('me_label'),
            position: me,
            icon: _label!.icon,
            // Upright, its bottom tip sitting just above the cab's nose.
            anchor: Offset(
              .5,
              1 +
                  (TaxiMarkerIcon.logicalSize.height / 2 + 4) /
                      _label!.size.height,
            ),
            zIndexInt: 3,
            consumeTapEvents: true,
          ),
        if (pickup != null)
          Marker(
            markerId: const MarkerId('pickup'),
            position: LatLng(pickup.lat, pickup.lng),
            infoWindow: InfoWindow(
              title: 'Customer pickup point',
              snippet: pickup.address,
            ),
            icon: BitmapDescriptor.defaultMarkerWithHue(
              BitmapDescriptor.hueCyan,
            ),
          ),
        if (dropoff != null)
          Marker(
            markerId: const MarkerId('dropoff'),
            position: LatLng(dropoff.lat, dropoff.lng),
            infoWindow: InfoWindow(title: 'Drop-off', snippet: dropoff.address),
          ),
      },
    );
    final beacon = me == null || !_ready || !KarryamMotion.ambient(context)
        ? null
        : _project(me);
    return Stack(
      fit: StackFit.expand,
      children: [
        map,
        if (beacon != null)
          Positioned(
            left: beacon.dx - _beaconSize / 2,
            top: beacon.dy - _beaconSize / 2,
            child: IgnorePointer(
              child: KarryamPulseRings(
                color: KarryamDesignTokens.of(context).accent,
                size: _beaconSize,
                rings: 2,
                hole: 26,
              ),
            ),
          ),
        IgnorePointer(
          child: AnimatedOpacity(
            opacity: _ready ? 0 : 1,
            duration: KarryamMotion.of(context, KarryamMotion.emphasis),
            child: ColoredBox(color: KarryamDesignTokens.of(context).canvas),
          ),
        ),
      ],
    );
  }
}

class _MapPlaceholder extends CustomPainter {
  const _MapPlaceholder(this.line, this.background);
  final Color line, background;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = background);
    final paint = Paint()
      ..color = line
      ..strokeWidth = 10;
    for (double x = -size.height; x < size.width; x += 70) {
      canvas.drawLine(
        Offset(x, 0),
        Offset(x + size.height * .4, size.height),
        paint,
      );
    }
    for (double y = 0; y < size.height; y += 85) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _MapPlaceholder old) =>
      old.line != line || old.background != background;
}
