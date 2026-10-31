import 'package:flutter_test/flutter_test.dart';
import 'package:customer/features/commerce/models/orders.dart';

ParentOrder order(
  String status, {
  String reason = '',
  String cancelledBy = '',
}) => ParentOrder.fromJson({
  'parent_order_id': 'order-1',
  'state': 'IN_PROGRESS',
  'vendor_orders': [
    {
      'vendor_order_id': 'vendor-1',
      'status': status,
      'cancel_reason_code': reason,
      'cancelled_by': cancelledBy,
    },
  ],
});
void main() {
  test('payment and shop acceptance do not claim a rider has been found', () {
    expect(
      order('PENDING_PAYMENT').deliveryProgressTitle,
      'Confirming payment',
    );
    expect(order('PAID').deliveryProgressTitle, 'Waiting for the shop');
    expect(order('ACCEPTED').deliveryProgressTitle, 'Shop accepted your order');
    expect(
      order('ACCEPTED').deliveryProgressMessage,
      contains('not yet been confirmed'),
    );
  });
  test(
    'pickup confirmation and rider failure have distinct truthful progress',
    () {
      expect(order('PICKED_UP').deliveryProgressTitle, 'With your rider');
      expect(order('DELIVERED').deliveryProgressTitle, 'Delivered');
      final failed = order(
        'CANCELLED',
        reason: 'NO_PROVIDER_FOUND',
        cancelledBy: 'PLATFORM',
      );
      expect(failed.deliveryProgressTitle, 'No rider was available');
      expect(
        failed.deliveryProgressMessage,
        isNot(contains('refunded in full')),
      );
    },
  );
}
