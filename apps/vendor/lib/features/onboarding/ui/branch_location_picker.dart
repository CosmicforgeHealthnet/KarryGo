import 'dart:async';
import 'dart:convert';
import '../../../core/theme/vendor_map_style.dart';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gm;
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import '../../../core/widgets/vendor_widgets.dart';

/// Google Maps key for address search, passed at build time with
/// --dart-define(-from-file); the map itself reads the Android manifest key.
const _mapsKey = String.fromEnvironment('GOOGLE_MAPS_API_KEY');

gm.LatLng _toGoogle(LatLng p) => gm.LatLng(p.latitude, p.longitude);

class BranchLocationPicker extends StatefulWidget {
  const BranchLocationPicker({super.key, this.initial});
  final LatLng? initial;
  @override
  State<BranchLocationPicker> createState() => _BranchLocationPickerState();
}

class _BranchLocationPickerState extends State<BranchLocationPicker> {
  gm.GoogleMapController? _map;
  late LatLng? _selected = widget.initial;
  bool _locating = false;
  String? _error;
  Future<bool> Function()? _openSettings;

  final _search = TextEditingController();
  bool _searching = false;
  Timer? _debounce;
  List<({String id, String text})> _suggestions = const [];

  void _moveTo(LatLng point) =>
      _map?.animateCamera(gm.CameraUpdate.newLatLngZoom(_toGoogle(point), 17));

  Future<void> _locate() async {
    setState(() {
      _locating = true;
      _error = null;
    });
    _openSettings = null;
    try {
      // Ask for permission first. Some phones (e.g. TECNO) report location
      // services as off when they are on, so a service check before this
      // would stop the permission prompt from ever appearing.
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.deniedForever) {
        _openSettings = Geolocator.openAppSettings;
        throw const FormatException(
          'Location access is turned off for Karryam. Allow it in settings, or place the pin on the map.',
        );
      }
      if (permission == LocationPermission.denied) {
        throw const FormatException(
          'Location permission was not granted. You can still choose the branch on the map.',
        );
      }
      final point = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 20),
        ),
      );
      if (!mounted) return;
      final selected = LatLng(point.latitude, point.longitude);
      setState(() => _selected = selected);
      _moveTo(selected);
    } on LocationServiceDisabledException {
      if (!mounted) return;
      _openSettings = Geolocator.openLocationSettings;
      setState(() => _error = 'Turn on location, or place the pin on the map.');
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error = error is FormatException
            ? error.message
            : 'Your location could not be found. Try again or choose the branch on the map.',
      );
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  /// Google Places (New) suggestions in Nigeria, fetched as the vendor types.
  void _onQuery(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () => _suggest(value));
  }

  Future<void> _suggest(String value) async {
    final query = value.trim();
    if (query.length < 3 || _mapsKey.isEmpty) {
      if (mounted) setState(() => _suggestions = const []);
      return;
    }
    setState(() => _searching = true);
    try {
      final res = await http
          .post(
            Uri.https('places.googleapis.com', '/v1/places:autocomplete'),
            headers: {
              'Content-Type': 'application/json',
              'X-Goog-Api-Key': _mapsKey,
            },
            body: jsonEncode({
              'input': query,
              'includedRegionCodes': ['ng'],
            }),
          )
          .timeout(const Duration(seconds: 10));
      final body = jsonDecode(res.body);
      final rows = res.statusCode == 200 && body is Map
          ? (body['suggestions'] as List? ?? const [])
          : const [];
      if (!mounted || _search.text.trim() != query) return;
      setState(() {
        _error = res.statusCode == 200
            ? null
            : 'Address search is unavailable right now. Place the pin on the map.';
        _suggestions = [
          for (final row in rows)
            if (row is Map && row['placePrediction'] is Map)
              (
                id: '${row['placePrediction']['placeId']}',
                text:
                    '${(row['placePrediction']['text'] as Map?)?['text'] ?? ''}',
              ),
        ];
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'We couldn’t search right now. Check your internet connection, or place the pin on the map.',
        );
      }
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _choose(({String id, String text}) place) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _searching = true;
      _suggestions = const [];
      _search.text = place.text;
    });
    try {
      final res = await http
          .get(
            Uri.https(
              'places.googleapis.com',
              '/v1/places/${Uri.encodeComponent(place.id)}',
            ),
            headers: {
              'X-Goog-Api-Key': _mapsKey,
              'X-Goog-FieldMask': 'location',
            },
          )
          .timeout(const Duration(seconds: 10));
      final location = (jsonDecode(res.body) as Map?)?['location'] as Map?;
      final lat = (location?['latitude'] as num?)?.toDouble();
      final lng = (location?['longitude'] as num?)?.toDouble();
      if (lat == null || lng == null) {
        throw const FormatException(
          'We couldn’t find that address. Place the pin on the map.',
        );
      }
      if (!mounted) return;
      final selected = LatLng(lat, lng);
      setState(() => _selected = selected);
      _moveTo(selected);
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error = error is FormatException
            ? error.message
            : 'We couldn’t search right now. Check your internet connection, or place the pin on the map.',
      );
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Branch location')),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          child: TextField(
            controller: _search,
            textInputAction: TextInputAction.search,
            onChanged: _onQuery,
            decoration: InputDecoration(
              hintText: 'Search address, e.g. 12 Allen Avenue, Ikeja',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _searching
                  ? const Padding(
                      padding: EdgeInsets.all(14),
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : null,
            ),
          ),
        ),
        Expanded(
          child: Stack(
            children: [
              gm.GoogleMap(
                style: vendorMapStyle(context),
                initialCameraPosition: gm.CameraPosition(
                  target: _toGoogle(
                    widget.initial ?? const LatLng(6.5244, 3.3792),
                  ),
                  zoom: widget.initial == null ? 11 : 16,
                ),
                onMapCreated: (controller) => _map = controller,
                onTap: (point) => setState(() {
                  _suggestions = const [];
                  _selected = LatLng(point.latitude, point.longitude);
                }),
                myLocationButtonEnabled: false,
                zoomControlsEnabled: false,
                mapToolbarEnabled: false,
                markers: {
                  if (_selected != null)
                    gm.Marker(
                      markerId: const gm.MarkerId('branch'),
                      position: _toGoogle(_selected!),
                    ),
                },
              ),
              if (_suggestions.isNotEmpty)
                Positioned(
                  left: 20,
                  right: 20,
                  top: 0,
                  child: Material(
                    elevation: 6,
                    borderRadius: BorderRadius.circular(16),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final place in _suggestions.take(5))
                          ListTile(
                            leading: const Icon(Icons.place_outlined),
                            title: Text(
                              place.text,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: () => _choose(place),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_error != null) InlineNotice(message: _error!, error: true),
                if (_error != null && _openSettings != null)
                  TextButton(
                    onPressed: () => _openSettings?.call(),
                    child: const Text('Open settings'),
                  ),
                TextButton.icon(
                  onPressed: _locating ? null : _locate,
                  icon: _locating
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.my_location_rounded),
                  label: Text(
                    _locating
                        ? 'Finding your location…'
                        : 'Use my current location',
                  ),
                ),
                PrimaryAction(
                  label: 'Confirm branch location',
                  onPressed: _selected == null || _locating
                      ? null
                      : () => Navigator.pop(context, _selected),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}
