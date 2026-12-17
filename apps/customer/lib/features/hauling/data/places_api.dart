import '../../../shared/location_address.dart';
import 'device_address_lookup.dart';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:http/http.dart' as http;

class PlaceSuggestion {
  const PlaceSuggestion({required this.placeId, required this.description});

  final String placeId;
  final String description;
}

/// Thrown when the Places API responds but with a non-OK status
/// (e.g. REQUEST_DENIED, OVER_QUERY_LIMIT, billing disabled).
/// Surfaced so the UI can show a real reason instead of "no results".
class PlacesApiException implements Exception {
  const PlacesApiException(this.status, this.message);

  final String status;
  final String message;

  @override
  String toString() => 'PlacesApiException($status): $message';
}

class PlacesApi {
  const PlacesApi({
    required this.apiKey,
    this.deviceAddressLookup,
    this.devicePlaceSearch,
  });

  final String apiKey;
  final DeviceAddressLookup? deviceAddressLookup;
  final DevicePlaceSearch? devicePlaceSearch;

  /// Autocomplete using the Places API (New).
  Future<List<PlaceSuggestion>> autocomplete(String query) async {
    if (query.trim().isEmpty) return const [];
    try {
      return await _googleAutocomplete(query);
    } on PlacesApiException {
      final places = await (devicePlaceSearch ?? searchDevicePlaces)(
        query,
      ).timeout(const Duration(seconds: 6), onTimeout: () => const []);
      if (places.isEmpty) rethrow;
      return places
          .where((place) => isReadableAddress(place.address))
          .map(
            (place) => PlaceSuggestion(
              placeId: 'device:${place.latitude},${place.longitude}',
              description: place.address,
            ),
          )
          .toList();
    }
  }

  Future<List<PlaceSuggestion>> _googleAutocomplete(String query) async {
    if (query.trim().isEmpty) return const [];
    if (apiKey.isEmpty) {
      throw const PlacesApiException(
        'MISSING_KEY',
        'Google Maps API key is not configured.',
      );
    }
    final uri = Uri.https(
      'places.googleapis.com',
      '/v1/places:autocomplete',
    );

    late final http.Response response;
    try {
      response = await http
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'X-Goog-Api-Key': apiKey,
            },
            body: jsonEncode({
              'input': query.trim(),
              'includedRegionCodes': ['NG'],
            }),
          )
          .timeout(const Duration(seconds: 8));
    } catch (e) {
      developer.log(
        'Places autocomplete network error',
        name: 'PlacesApi',
        error: e,
      );
      throw PlacesApiException('NETWORK_ERROR', e.toString());
    }

    if (response.statusCode == 403 || response.statusCode == 401) {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final error = body['error'] as Map<String, dynamic>?;
      final message = error?['message'] as String? ?? 'Access denied';
      developer.log(
        'Places autocomplete denied: $message',
        name: 'PlacesApi',
      );
      throw PlacesApiException('REQUEST_DENIED', message);
    }

    if (response.statusCode == 429) {
      throw const PlacesApiException(
        'OVER_QUERY_LIMIT',
        'Too many requests. Try again later.',
      );
    }

    if (response.statusCode != 200) {
      throw PlacesApiException(
        'HTTP_${response.statusCode}',
        'Places autocomplete returned HTTP ${response.statusCode}.',
      );
    }

    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final suggestions = body['suggestions'] as List<dynamic>? ?? [];
    return suggestions
        .where((s) => (s as Map<String, dynamic>)['placePrediction'] != null)
        .map((s) {
          final prediction =
              (s as Map<String, dynamic>)['placePrediction']
                  as Map<String, dynamic>;
          return PlaceSuggestion(
            placeId: prediction['placeId'] as String,
            description:
                ((prediction['text'] as Map<String, dynamic>?)?['text']
                    as String?) ??
                '',
          );
        })
        .toList();
  }

  /// Fetch coordinates for a place using the Places API (New).
  Future<({double lat, double lng})?> getLatLng(String placeId) async {
    if (placeId.startsWith('device:')) {
      final parts = placeId.substring(7).split(',');
      if (parts.length != 2) return null;
      final lat = double.tryParse(parts[0]), lng = double.tryParse(parts[1]);
      if (lat == null ||
          lng == null ||
          !lat.isFinite ||
          !lng.isFinite ||
          lat.abs() > 90 ||
          lng.abs() > 180)
        return null;
      return (lat: lat, lng: lng);
    }
    if (apiKey.isEmpty) return null;
    final uri = Uri.https(
      'places.googleapis.com',
      '/v1/places/$placeId',
    );

    late final http.Response response;
    try {
      response = await http.get(
        uri,
        headers: {
          'X-Goog-Api-Key': apiKey,
          'X-Goog-FieldMask': 'location',
        },
      ).timeout(const Duration(seconds: 8));
    } catch (e) {
      developer.log(
        'Places details network error',
        name: 'PlacesApi',
        error: e,
      );
      return null;
    }
    if (response.statusCode != 200) {
      developer.log(
        'Places details HTTP ${response.statusCode}: ${response.body}',
        name: 'PlacesApi',
      );
      return null;
    }

    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final location = body['location'] as Map<String, dynamic>?;
    if (location == null) return null;
    return (
      lat: (location['latitude'] as num).toDouble(),
      lng: (location['longitude'] as num).toDouble(),
    );
  }

  /// Reverse-geocodes coordinates to a human-readable formatted address.
  ///
  /// Tries the Geocoding API first, then falls back to the Places API (New).
  /// They are separate Google products with separate activation: autocomplete
  /// and place details here use Places, so a key that powers search can still
  /// have Geocoding switched off, and this method then returned null for every
  /// pin. Callers show the raw latitude/longitude when that happens, which is
  /// what a passenger saw instead of their pickup address. Places is already
  /// enabled wherever search works, so the fallback fixes that without needing
  /// another API turned on in the Cloud console.
  ///
  /// Returns null only when both fail, so callers still need a label for that.
  Future<String?> reverseGeocode(double lat, double lng) async {
    try {
      final address = await (deviceAddressLookup ?? lookupDeviceAddress)(
        lat,
        lng,
      ).timeout(const Duration(seconds: 5));
      if (address != null && isReadableAddress(address)) return address.trim();
    } catch (_) {
      // Continue with the web service when the platform cannot answer.
    }
    if (apiKey.isEmpty) return null;
    return await _reverseGeocodeViaGeocoding(lat, lng) ??
        await _reverseGeocodeViaPlaces(lat, lng);
  }

  /// Nearest known place to a point, used when Geocoding is unavailable.
  ///
  /// The radius is deliberately small: this answers "what is at this pin", so a
  /// wide search would name a landmark streets away and read as the wrong
  /// address. Returns the place's formatted address, not its display name — a
  /// business name is not somewhere a driver can be sent.
  Future<String?> _reverseGeocodeViaPlaces(double lat, double lng) async {
    final uri = Uri.https('places.googleapis.com', '/v1/places:searchNearby');

    late final http.Response response;
    try {
      response = await http
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'X-Goog-Api-Key': apiKey,
              'X-Goog-FieldMask': 'places.formattedAddress',
            },
            body: jsonEncode({
              'locationRestriction': {
                'circle': {
                  'center': {'latitude': lat, 'longitude': lng},
                  'radius': 200.0,
                },
              },
              'maxResultCount': 1,
            }),
          )
          .timeout(const Duration(seconds: 8));
    } catch (e) {
      developer.log(
        'Places reverse lookup network error',
        name: 'PlacesApi',
        error: e,
      );
      return null;
    }
    if (response.statusCode != 200) {
      developer.log(
        'Places reverse lookup failed: HTTP ${response.statusCode}',
        name: 'PlacesApi',
      );
      return null;
    }

    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final places = body['places'] as List<dynamic>? ?? [];
    if (places.isEmpty) return null;
    final address =
        (places.first as Map<String, dynamic>)['formattedAddress'] as String?;
    if (address == null || address.trim().isEmpty) return null;
    return address;
  }

  Future<String?> _reverseGeocodeViaGeocoding(double lat, double lng) async {
    final uri = Uri.https('maps.googleapis.com', '/maps/api/geocode/json', {
      'latlng': '$lat,$lng',
      'key': apiKey,
    });

    late final http.Response response;
    try {
      response = await http.get(uri).timeout(const Duration(seconds: 8));
    } catch (e) {
      developer.log('Reverse geocode network error', name: 'PlacesApi');
      return null;
    }
    if (response.statusCode != 200) return null;

    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final status = body['status'] as String? ?? 'UNKNOWN';
    if (status != 'OK') {
      developer.log('Reverse geocode denied: $status', name: 'PlacesApi');
      return null;
    }
    final results = body['results'] as List<dynamic>? ?? [];
    if (results.isEmpty) return null;
    final address =
        (results.first as Map<String, dynamic>)['formatted_address'] as String?;
    return address != null && isReadableAddress(address) ? address : null;
  }
}
