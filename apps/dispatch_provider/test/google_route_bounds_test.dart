import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:dispatch_provider/features/home/ui/widgets/google_route_bounds.dart';

void main() {
  test('camera bounds contain pickup, destination and rider', () {
    final points = [
      const LatLng(6.5, 3.3),
      const LatLng(6.6, 3.4),
      const LatLng(6.4, 3.5),
    ];
    final bounds = dispatchRouteBounds(points);
    for (final point in points) {
      expect(bounds.contains(point), isTrue);
    }
  });
  test('same pickup and destination have nonzero camera bounds', () {
    final bounds = dispatchRouteBounds([
      const LatLng(6.5, 3.3),
      const LatLng(6.5, 3.3),
    ]);
    expect(bounds.northeast.latitude, greaterThan(bounds.southwest.latitude));
    expect(bounds.northeast.longitude, greaterThan(bounds.southwest.longitude));
  });
}
