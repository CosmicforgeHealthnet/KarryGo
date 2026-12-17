import 'package:flutter_test/flutter_test.dart';
import 'package:vendor/features/orders/state/order_actions.dart';

void main() {
  test('vendor cannot manually assert a vendor-owned delivery', () {
    final actions = availableOrderActions({
      'version': 1,
      'status': 'DELIVERING',
      'delivery_responsibility': 'VENDOR_OWN_DELIVERY',
    });
    expect(actions.any((a) => a.route == 'delivered'), isFalse);
  });
  test('non-delivery collection retains its existing completion action', () {
    final actions = availableOrderActions({
      'version': 1,
      'status': 'DELIVERING',
      'delivery_responsibility': 'NONE',
    });
    expect(actions.any((a) => a.route == 'delivered'), isTrue);
  });
}
