import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

/// Where the driver is, shared between the map (which tracks it) and the
/// home screen (which shows it as an address with a re-centre button).
class DriverLocation extends ChangeNotifier {
  static const _channel = MethodChannel('karryam/maps');

  /// Moves shorter than this keep the current address.
  static const _regeocodeMeters = 120.0;

  LatLng? _position;
  String? _address;
  LatLng? _geocodedAt;
  bool _geocoding = false;
  VoidCallback? _recenter;

  LatLng? get position => _position;

  /// A short street address, or null while it is looked up (or if the
  /// phone's geocoder has nothing).
  String? get address => _address;

  /// Called by the map with each fix.
  void updatePosition(LatLng position) {
    _position = position;
    notifyListeners();
    final last = _geocodedAt;
    if (last == null ||
        Geolocator.distanceBetween(
              last.latitude,
              last.longitude,
              position.latitude,
              position.longitude,
            ) >
            _regeocodeMeters) {
      _lookUp(position);
    }
  }

  Future<void> _lookUp(LatLng at) async {
    if (_geocoding) return;
    _geocoding = true;
    try {
      final text = await _channel.invokeMethod<String>('reverseGeocode', {
        'lat': at.latitude,
        'lng': at.longitude,
      });
      _geocodedAt = at;
      if (text != null && text.trim().isNotEmpty) {
        _address = text.trim();
        notifyListeners();
      }
    } catch (_) {
      // No geocoder: the coordinates are shown instead.
    } finally {
      _geocoding = false;
    }
  }

  /// The map registers how to bring the camera back to the driver.
  void attachRecenter(VoidCallback? recenter) => _recenter = recenter;

  bool get canRecenter => _recenter != null && _position != null;

  void recenter() => _recenter?.call();
}
