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
  });
  final ProviderBooking? booking;
  final bool online;

  /// Receives each fix and lets other widgets re-centre the camera.
  final DriverLocation? location;

  /// The "You're here" tag above the cab.
  final bool showSelfLabel;
  @override
  State<DriverMap> createState() => _DriverMapState();
}

class _DriverMapState extends State<DriverMap> with TickerProviderStateMixin {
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
  late final _glide = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..addListener(_tick);
  LatLng? _from;
  double _fromHeading = 0;

  // Rings pulse out from under the cab, like a beacon.
  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  )..addListener(_tick);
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
    _syncPulse();
  }

  void _syncPulse() {
    if (_position != null && KarryamMotion.ambient(context)) {
      if (!_pulse.isAnimating) _pulse.repeat();
    } else {
      _pulse.stop();
    }
  }

  /// Rebuilds for animation at up to ~30 fps: each rebuild sends marker and
  /// circle changes to the native map, so there is no point going faster.
  void _tick() {
    final now = _clock.elapsed;
    // The slow pulse looks the same at half the rate and costs half as much.
    final gap = Duration(milliseconds: _glide.isAnimating ? 33 : 66);
    if (now - _lastFrame < gap) return;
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
    _syncPulse();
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

  Set<Circle> _pulseCircles(LatLng at, Color color) {
    final mpp = _metresPerPixel(at.latitude);
    final circles = <Circle>{
      // Soft resting glow.
      Circle(
        circleId: const CircleId('me_glow'),
        center: at,
        radius: 26 * mpp,
        fillColor: color.withValues(alpha: .16),
        strokeColor: color.withValues(alpha: .35),
        strokeWidth: 1,
        zIndex: 1,
      ),
    };
    if (_pulse.isAnimating) {
      for (final (i, offset) in const [0.0, .5].indexed) {
        final p = (_pulse.value + offset) % 1;
        final eased = Curves.easeOutCubic.transform(p);
        circles.add(
          Circle(
            circleId: CircleId('me_ring_$i'),
            center: at,
            radius: (22 + 58 * eased) * mpp,
            fillColor: color.withValues(alpha: .18 * (1 - p)),
            strokeColor: color.withValues(alpha: .55 * (1 - p)),
            strokeWidth: 2,
            zIndex: 1,
          ),
        );
      }
    }
    return circles;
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
    _glide.dispose();
    _pulse.dispose();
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
      onCameraMove: (camera) => _zoom = camera.zoom,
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
      mapToolbarEnabled: false,
      style: colors.dark ? _darkMapStyle : _lightMapStyle,
      circles: me == null || !_ready
          ? const {}
          : _pulseCircles(me, KarryamDesignTokens.of(context).accent),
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
    return Stack(
      fit: StackFit.expand,
      children: [
        map,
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
