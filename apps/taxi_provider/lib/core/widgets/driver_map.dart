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
import 'karryam_icons.dart';
import 'karryam_kit.dart';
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
    this.showStopLabel = true,
    this.locationUnavailable = false,
    this.padding = EdgeInsets.zero,
    this.beacon = true,
    this.beaconOverlay,
    this.beaconOverlaySize = 0,
  });

  /// Pulses rings around the cab.
  final bool beacon;

  /// Drawn centred on the cab in place of the pulse rings, at
  /// [beaconOverlaySize] logical pixels square. Unlike the rings it is shown
  /// with ambient motion off too, so it should settle to a still look itself.
  final Widget? beaconOverlay;
  final double beaconOverlaySize;
  final ProviderBooking? booking;
  final bool online;
  final bool locationUnavailable;

  /// Receives each fix and lets other widgets re-centre the camera.
  final DriverLocation? location;

  /// Display the current target's address above its pin.
  final bool showStopLabel;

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
    {"elementType":"geometry","stylers":[{"color":"#1F1F1F"}]},
    {"elementType":"labels.icon","stylers":[{"visibility":"off"}]},
    {"elementType":"labels.text.fill","stylers":[{"color":"#8A8A8A"}]},
    {"elementType":"labels.text.stroke","stylers":[{"color":"#1F1F1F"}]},
    {"featureType":"road","elementType":"geometry","stylers":[{"color":"#2F2F2F"}]},
    {"featureType":"road","elementType":"geometry.stroke","stylers":[{"color":"#383838"}]},
    {"featureType":"road.arterial","elementType":"geometry","stylers":[{"color":"#292929"}]},
    {"featureType":"road.highway","elementType":"geometry","stylers":[{"color":"#2F2F2F"}]},
    {"featureType":"poi","elementType":"labels","stylers":[{"visibility":"off"}]},
    {"featureType":"poi.park","elementType":"geometry","stylers":[{"color":"#232D25"}]},
    {"featureType":"water","elementType":"geometry","stylers":[{"color":"#1B302C"}]}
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
  ({BitmapDescriptor icon, Offset anchor})? _stopIcon;
  ({String text, double dpr, bool dark})? _stopStyle;

  bool get _onTrip => widget.booking?.status == BookingStatus.inProgress;
  BookingStop? get _target =>
      _onTrip ? widget.booking?.dropoff : widget.booking?.pickup;
  LatLng? get _targetPosition {
    final stop = _target;
    return stop == null ? null : LatLng(stop.lat, stop.lng);
  }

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
    TaxiMarkerIcon.load(dpr)
        .then((icon) {
          if (mounted) setState(() => _taxiIcon = icon);
        })
        .catchError((Object _) {});
    _loadStopMarker();
  }

  void _loadStopMarker() {
    final stop = _target;
    final tokens = KarryamDesignTokens.of(context);
    final style = (
      text: widget.showStopLabel && widget.booking?.status.isActive == true
          ? stop?.address.trim() ?? ''
          : '',
      dpr: MediaQuery.devicePixelRatioOf(context),
      dark: tokens.dark,
    );
    if (stop == null || style == _stopStyle) return;
    _stopStyle = style;
    _stopIcon = null;
    StopMarker.draw(
          dpr: style.dpr,
          address: style.text,
          accent: tokens.accent,
          background: tokens.canvas,
          foreground: tokens.textPrimary,
        )
        .then((icon) {
          if (mounted && style == _stopStyle) setState(() => _stopIcon = icon);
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
    if (!_centered) _frameLeg();
  }

  void _recenter() {
    final at = _position;
    if (at != null) _move(CameraUpdate.newLatLngZoom(at, 16));
  }

  Future<void> _move(CameraUpdate update) async {
    final map = _map;
    if (map == null) return;
    try {
      if (KarryamMotion.reduced(context)) {
        await map.moveCamera(update);
      } else {
        await map.animateCamera(update);
      }
    } catch (_) {
      // The platform view can disappear while a camera command is in flight.
    }
  }

  // Frame once per leg, then let the driver pan and zoom freely.
  void _frameLeg() {
    if (_map == null) return;
    final from = widget.locationUnavailable ? null : _position;
    final to = _targetPosition;
    _centered = from != null;
    if (to == null) {
      if (from != null) _recenter();
      return;
    }
    if (from == null ||
        widget.booking?.status.isActive != true ||
        Geolocator.distanceBetween(
              from.latitude,
              from.longitude,
              to.latitude,
              to.longitude,
            ) <
            120) {
      _move(CameraUpdate.newLatLngZoom(to, 16));
      return;
    }
    _move(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(
          southwest: LatLng(
            math.min(from.latitude, to.latitude),
            math.min(from.longitude, to.longitude),
          ),
          northeast: LatLng(
            math.max(from.latitude, to.latitude),
            math.max(from.longitude, to.longitude),
          ),
        ),
        56,
      ),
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
    if (_enabled &&
        ((widget.online && !oldWidget.online) ||
            (oldWidget.locationUnavailable && !widget.locationUnavailable))) {
      _locate();
    }
    if (oldWidget.padding != widget.padding) {
      // The map shifts to its new centre, which may not report as a move.
      _anchor = null;
      _remeasure?.cancel();
      if (_enabled) {
        _remeasure = Timer(const Duration(milliseconds: 250), _measure);
      }
    }
    _loadStopMarker();
    if (oldWidget.booking?.id != widget.booking?.id ||
        (oldWidget.booking?.status == BookingStatus.inProgress) != _onTrip) {
      _frameLeg();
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
    final target = _targetPosition;
    final dropoff = widget.booking?.dropoff;
    if (!_enabled) {
      return Stack(
        fit: StackFit.expand,
        children: [
          CustomPaint(painter: _MapPlaceholder(colors.border, colors.surface)),
          // Kept inside the map's padding so cards and sheets never cover
          // it, and scaled down rather than overflowing a short card.
          Padding(
            padding: widget.padding,
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: 18.kp,
                    vertical: 14.kp,
                  ),
                  decoration: BoxDecoration(
                    color: KarryamDesignTokens.of(context).surface,
                    borderRadius: BorderRadius.circular(18.kp),
                    border: Border.all(
                      color: KarryamDesignTokens.of(context).border,
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      KarryamIcon(
                        KarryamIcons.pin,
                        size: 24.kp,
                        color: KarryamDesignTokens.of(context).textSecondary,
                      ),
                      SizedBox(height: 8.kp),
                      Text(
                        'Map unavailable',
                        style: KarryamType.size(
                          17,
                          weight: FontWeight.w600,
                          color: KarryamDesignTokens.of(context).textPrimary,
                        ),
                      ),
                      SizedBox(height: 4.kp),
                      Text(
                        'Trip addresses remain available.',
                        style: KarryamType.size(
                          14,
                          color: KarryamDesignTokens.of(context).textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }
    final me = widget.locationUnavailable ? null : _shownPosition;
    final map = GoogleMap(
      initialCameraPosition: CameraPosition(
        target: target ?? me ?? const LatLng(6.5244, 3.3792),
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
        _frameLeg();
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
      // A dashed bearing to the real stop, distinct from a road route.
      polylines: {
        if (target != null &&
            me != null &&
            widget.booking?.status.isActive == true)
          Polyline(
            polylineId: const PolylineId('stop-guide'),
            points: [me, target],
            color: _onTrip ? colors.primary : colors.text,
            width: 5,
            patterns: [PatternItem.dash(18), PatternItem.gap(10)],
          ),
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
        if (target != null)
          Marker(
            markerId: const MarkerId('current_stop'),
            position: target,
            icon:
                _stopIcon?.icon ??
                BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueCyan),
            anchor: _stopIcon?.anchor ?? const Offset(.5, 1),
            infoWindow: InfoWindow(
              title: _onTrip ? 'Drop-off' : 'Pickup',
              snippet: _target?.address,
            ),
          ),
        if (!_onTrip && dropoff != null && dropoff != _target)
          Marker(
            markerId: const MarkerId('dropoff'),
            position: LatLng(dropoff.lat, dropoff.lng),
            infoWindow: InfoWindow(title: 'Drop-off', snippet: dropoff.address),
          ),
      },
    );
    final overlay = widget.beaconOverlay;
    final beacon =
        !widget.beacon ||
            me == null ||
            !_ready ||
            (overlay == null && !KarryamMotion.ambient(context))
        ? null
        : _project(me);
    final beaconSize = overlay == null ? _beaconSize : widget.beaconOverlaySize;
    return Stack(
      fit: StackFit.expand,
      children: [
        map,
        if (widget.locationUnavailable && widget.booking == null)
          IgnorePointer(
            child: Padding(
              padding: widget.padding,
              child: Center(
                child: CustomPaint(
                  size: Size.square(80.kp),
                  painter: _LostFixPainter(
                    KarryamDesignTokens.of(context).textSecondary,
                  ),
                ),
              ),
            ),
          ),
        if (beacon != null)
          Positioned(
            left: beacon.dx - beaconSize / 2,
            top: beacon.dy - beaconSize / 2,
            child: IgnorePointer(
              child:
                  overlay ??
                  KarryamPulseRings(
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

/// No position yet: a dashed grey ring around a dot, where the cab would be.
class _LostFixPainter extends CustomPainter {
  const _LostFixPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final unit = size.width / 80;
    final ring = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2 * unit;
    final r = 30 * unit;
    final circumference = 2 * math.pi * r;
    final dash = 4 * unit, gap = 6 * unit;
    for (var d = 0.0; d < circumference; d += dash + gap) {
      canvas.drawArc(
        Rect.fromCircle(center: c, radius: r),
        d / r,
        dash / r,
        false,
        ring,
      );
    }
    canvas.drawCircle(c, 9 * unit, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_LostFixPainter old) => old.color != color;
}
