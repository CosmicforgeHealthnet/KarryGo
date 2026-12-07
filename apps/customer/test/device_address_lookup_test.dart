import 'package:customer/features/hauling/data/device_address_lookup.dart';
import 'package:customer/features/hauling/data/places_api.dart';
import 'package:customer/shared/location_address.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geocoding/geocoding.dart';

void main() {
  test('a house number and coordinates are not a readable address', () {
    for (final address in [
      '23',
      '12B',
      '6.5244, 3.3792',
      'Current location',
      '',
    ]) {
      expect(isReadableAddress(address), isFalse, reason: address);
    }
    expect(isReadableAddress('12 ?b? Road, ?k?j?'), isTrue);
  });
  test(
    'device placemark combines house number, street and area without duplicate city',
    () {
      expect(
        formatDeviceAddress(
          const Placemark(
            name: '23',
            subThoroughfare: '23',
            thoroughfare: 'Admiralty Way',
            subLocality: 'Lekki',
            locality: 'Lagos',
            administrativeArea: 'Lagos',
            country: 'Nigeria',
          ),
        ),
        '23 Admiralty Way, Lekki, Lagos, Nigeria',
      );
      expect(
        formatDeviceAddress(
          const Placemark(name: '23', street: '23', locality: 'Lagos'),
        ),
        isNull,
      );
    },
  );
  test(
    'a device address resolves a pin even when no web-service key is available',
    () async {
      final api = PlacesApi(
        apiKey: '',
        deviceAddressLookup: (lat, lng) async {
          expect(lat, 6.5244);
          expect(lng, 3.3792);
          return '23 Test Street, Lagos';
        },
      );
      expect(await api.reverseGeocode(6.5244, 3.3792), '23 Test Street, Lagos');
    },
  );
  test(
    'numeric or unavailable native results still require full-address entry',
    () async {
      for (final result in ['23', null]) {
        final api = PlacesApi(
          apiKey: '',
          deviceAddressLookup: (_, _) async => result,
        );
        expect(await api.reverseGeocode(6.5244, 3.3792), isNull);
      }
      final api = PlacesApi(
        apiKey: '',
        deviceAddressLookup: (_, _) async => throw Exception('unavailable'),
      );
      expect(await api.reverseGeocode(6.5244, 3.3792), isNull);
    },
  );
}
