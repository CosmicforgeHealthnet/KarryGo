import 'package:flutter_test/flutter_test.dart';
import 'package:customer/features/hauling/data/places_api.dart';
import 'package:customer/features/hauling/data/device_address_lookup.dart';

void main() {
  test(
    'typed street search uses device result when web key is unavailable',
    () async {
      final api = PlacesApi(
        apiKey: '',
        devicePlaceSearch: (query) async {
          expect(query, 'Admiralty Way Lagos');
          return const [
            DevicePlace(
              latitude: 6.4474,
              longitude: 3.4723,
              address: '12 Admiralty Way, Lekki, Lagos, Nigeria',
            ),
          ];
        },
      );
      final suggestions = await api.autocomplete('Admiralty Way Lagos');
      expect(suggestions.single.description, contains('Admiralty Way'));
      final pin = await api.getLatLng(suggestions.single.placeId);
      expect(pin, (lat: 6.4474, lng: 3.4723));
    },
  );
  test(
    'unavailable device search preserves an actionable lookup failure',
    () async {
      final api = PlacesApi(apiKey: '', devicePlaceSearch: (_) async => []);
      expect(
        api.autocomplete('Admiralty Way Lagos'),
        throwsA(isA<PlacesApiException>()),
      );
      expect(await api.getLatLng('device:NaN,3'), isNull);
      expect(await api.getLatLng('device:91,3'), isNull);
      expect(await api.getLatLng('device:invalid'), isNull);
    },
  );
  test('number-only labels do not become search suggestions', () async {
    final api = PlacesApi(
      apiKey: '',
      devicePlaceSearch: (_) async => const [
        DevicePlace(latitude: 6.4474, longitude: 3.4723, address: '23'),
      ],
    );
    expect(await api.autocomplete('23 Lagos'), isEmpty);
  });
}
