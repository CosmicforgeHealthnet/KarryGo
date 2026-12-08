import 'package:flutter_test/flutter_test.dart';
import 'package:customer/features/dispatch/models/dispatch_models.dart';

void main() {
  test(
    'shop delivery pickup belongs to shop; parcel pickup belongs to sender',
    () {
      for (final kind in ['commerce_manifest', 'commerce']) {
        expect(
          DispatchBooking.fromJson({
            'id': 'booking',
            'customer_id': 'customer',
            'pickup_address': 'Shop',
            'pickup_lat': 7.0,
            'pickup_lng': 6.0,
            'dropoff_address': 'Home',
            'dropoff_lat': 7.1,
            'dropoff_lng': 6.1,
            'created_at': '2026-12-08T12:00:00Z',
            'package_type': kind,
          }).isShopDelivery,
          isTrue,
        );
      }
      expect(
        DispatchBooking.fromJson({
          'id': 'booking',
          'customer_id': 'customer',
          'pickup_address': 'Shop',
          'pickup_lat': 7.0,
          'pickup_lng': 6.0,
          'dropoff_address': 'Home',
          'dropoff_lat': 7.1,
          'dropoff_lng': 6.1,
          'created_at': '2026-12-08T12:00:00Z',
          'package_type': 'documents',
        }).isShopDelivery,
        isFalse,
      );
    },
  );
}
