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
  const PlacesApi({required this.apiKey});

  final String apiKey;

  /// Autocomplete using the Places API (New).
  Future<List<PlaceSuggestion>> autocomplete(String query) async {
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
  /// Uses the Geocoding API (separate from Places API).
  /// Returns null on any failure so the caller can fall back to a generic label.
  Future<String?> reverseGeocode(double lat, double lng) async {
    if (apiKey.isEmpty) return null;
    final uri = Uri.https('maps.googleapis.com', '/maps/api/geocode/json', {
      'latlng': '$lat,$lng',
      'key': apiKey,
    });

    late final http.Response response;
    try {
      response = await http.get(uri).timeout(const Duration(seconds: 8));
    } catch (e) {
      developer.log(
        'Reverse geocode network error',
        name: 'PlacesApi',
        error: e,
      );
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
    return (results.first as Map<String, dynamic>)['formatted_address']
        as String?;
  }
}
