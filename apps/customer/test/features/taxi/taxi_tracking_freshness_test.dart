import 'package:flutter_test/flutter_test.dart';
import 'package:customer/features/taxi/models/taxi_models.dart';

void main() {
  test('fresh driver GPS is available and old server fixes stay stale', () {
    final fresh = TaxiTracking.fromJson({
      'location_state': 'LIVE',
      'location': {
        'available': true,
        'lat': 6.5,
        'lng': 3.4,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
    });
    expect(fresh.hasDriverLocation, isTrue);
    expect(fresh.isLocationStale, isFalse);
    final old = TaxiTracking.fromJson({
      'location_state': 'STALE',
      'location': {
        'available': true,
        'lat': 6.5,
        'lng': 3.4,
        'updated_at': DateTime.now()
            .subtract(const Duration(minutes: 2))
            .toUtc()
            .toIso8601String(),
      },
    });
    expect(old.isLocationStale, isTrue);
  });
  test(
    'unavailable and invalid GPS never become a driver at zero coordinates',
    () {
      for (final data in [
        {
          'location_state': 'UNAVAILABLE',
          'location': {'available': false},
        },
        {
          'location': {'available': true, 'lat': 0, 'lng': 0},
        },
        {
          'location': {'available': true, 'lat': 100, 'lng': 3},
        },
      ]) {
        expect(TaxiTracking.fromJson(data).hasDriverLocation, isFalse);
      }
    },
  );
}
