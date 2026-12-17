import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:cosmicforge_logistics_live_tracking/cosmicforge_logistics_live_tracking.dart';
import 'package:customer/features/dispatch/data/dispatch_api.dart';
import 'package:customer/features/mock/customer_mock_backend.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'Mock parcel has both road routes and a rider moving along them',
    () async {
      final backend = CustomerMockBackend()..latency = Duration.zero;
      final api = DispatchApi(
        config: const ApiCoreConfig(
          baseUrl: 'https://mock.local/api/v1/customer/dispatch',
        ),
        client: backend.client('dispatch'),
      );
      final parcel = (await api.listBookings(
        accessToken: 'mock',
      )).firstWhere((b) => b.status.isActive);
      final booking = await api.getBooking(
        accessToken: 'mock',
        bookingId: parcel.id,
      );
      expect(booking.dropoffAddress, 'Lekki Phase 1, Lagos');
      final toPickup = TrackGeo.decodePolyline(booking.routePickupPolyline);
      final toDropoff = TrackGeo.decodePolyline(booking.routeDropoffPolyline);
      expect(toPickup.length, greaterThan(10));
      expect(toDropoff.length, greaterThan(10));

      final first = await api.getBookingLocation(
        accessToken: 'mock',
        bookingId: parcel.id,
      );
      expect(first.hasFix, isTrue);
      // The rider is on the road: close to one of the two routes.
      final onRoad = [toPickup, toDropoff].any(
        (leg) =>
            (TrackGeo.snapToPath(
                  TrackLatLng(first.lat, first.lng),
                  leg,
                )?.offPathKm ??
                9) <
            .02,
      );
      expect(onRoad, isTrue);

      await Future<void>.delayed(const Duration(seconds: 2));
      final later = await api.getBookingLocation(
        accessToken: 'mock',
        bookingId: parcel.id,
      );
      final moved = TrackGeo.haversineKm(
        TrackLatLng(first.lat, first.lng),
        TrackLatLng(later.lat, later.lng),
      );
      expect(moved, greaterThan(0), reason: 'the Mock rider keeps moving');
    },
  );
}
