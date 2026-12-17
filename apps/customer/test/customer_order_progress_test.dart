import 'package:flutter_test/flutter_test.dart';
import 'package:customer/features/commerce/models/orders.dart';

ParentOrder order(
  String status, {
  String reason = '',
  String cancelledBy = '',
  Map<String, dynamic>? delivery,
}) => ParentOrder.fromJson({
  'parent_order_id': 'order-1',
  'state': 'IN_PROGRESS',
  'vendor_orders': [
    {
      'vendor_order_id': 'vendor-1',
      'status': status,
      'cancel_reason_code': reason,
      'cancelled_by': cancelledBy,
      'delivery': ?delivery,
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
      'The shop has accepted your order. '
      'We will show your rider here once one is assigned.',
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
  test('delivery block parses rider details and timestamps', () {
    final parsed = order(
      'READY_FOR_PICKUP',
      delivery: {
        'status': 'assigned',
        'rider': {
          'first_name': 'Bisi',
          'contact_masked': '+234******0002',
          'vehicle': 'Red Honda Ace (KJA123XY)',
        },
        'assigned_at': '2026-11-01T10:00:00Z',
        'updated_at': '2026-11-01T10:01:00Z',
      },
    );
    final delivery = parsed.vendorOrders.single.delivery!;
    expect(delivery.status, OrderDelivery.assigned);
    expect(delivery.rider!.firstName, 'Bisi');
    expect(delivery.rider!.contactMasked, '+234******0002');
    expect(delivery.rider!.vehicle, 'Red Honda Ace (KJA123XY)');
    expect(delivery.assignedAt, DateTime.utc(2026, 11, 1, 10).toLocal());
    expect(delivery.pickedUpAt, isNull);
    expect(parsed.activeRider!.firstName, 'Bisi');
  });
  test(
    'physical return replaces active delivery without promising a refund',
    () {
      for (final status in ['returning', 'returned']) {
        final tracked = order('DELIVERING', delivery: {'status': status});
        final label = status == 'returned'
            ? 'Returned to shop'
            : 'Returning to shop';
        expect(tracked.deliveryProgressTitle, label);
        expect(tracked.vendorOrders.single.statusLabel, label);
        expect(tracked.activeRider, isNull);
        expect(tracked.activeDelivery, isNull);
        expect(tracked.allDelivered, isFalse);
        expect(tracked.vendorOrders.single.status, 'DELIVERING');
        expect(tracked.deliveryProgressMessage, isNot(contains('refunded')));
      }
      final pending = order('REFUND_PENDING', delivery: {'status': 'returned'});
      expect(pending.vendorOrders.single.statusLabel, 'Refund in progress');
      final closed = order('REFUNDED', delivery: {'status': 'returned'});
      expect(closed.vendorOrders.single.statusLabel, 'Refunded');
      expect(closed.hasReturnedDelivery, isFalse);
    },
  );
  test('a returned shop part does not mark another delivery returned', () {
    final parent = ParentOrder.fromJson({
      'parent_order_id': 'mixed',
      'state': 'IN_PROGRESS',
      'vendor_orders': [
        {
          'vendor_order_id': 'returned',
          'status': 'DELIVERING',
          'delivery': {'status': 'returned'},
        },
        {
          'vendor_order_id': 'active',
          'status': 'DELIVERING',
          'delivery': {
            'status': 'picked_up',
            'rider': {'first_name': 'Bisi'},
          },
        },
      ],
    });
    expect(parent.deliveryProgressTitle, 'Part of your order was returned');
    expect(parent.activeDelivery?.status, OrderDelivery.pickedUp);
    expect(parent.activeRider?.firstName, 'Bisi');
    expect(parent.vendorOrders.last.statusLabel, 'On the way');
  });
  test('missing or empty delivery block parses as null', () {
    expect(order('ACCEPTED').vendorOrders.single.delivery, isNull);
    expect(
      order('ACCEPTED', delivery: {}).vendorOrders.single.delivery,
      isNull,
    );
    final searching = order('ACCEPTED', delivery: {'status': 'searching'});
    expect(searching.vendorOrders.single.delivery!.rider, isNull);
    expect(searching.activeRider, isNull);
  });
  test('rider progress drives the title and message', () {
    final rider = {'first_name': 'Bisi', 'vehicle': 'Red Honda Ace (KJA123XY)'};
    final searching = order('ACCEPTED', delivery: {'status': 'searching'});
    expect(searching.deliveryProgressTitle, 'Finding a rider');
    expect(
      searching.deliveryProgressMessage,
      'We are finding a rider to collect your order from the shop.',
    );

    final assigned = order(
      'PREPARING',
      delivery: {'status': 'assigned', 'rider': rider},
    );
    expect(assigned.deliveryProgressTitle, 'Rider assigned');
    expect(
      assigned.deliveryProgressMessage,
      'Bisi is on the way to the shop. Vehicle: Red Honda Ace (KJA123XY).',
    );
    expect(assigned.deliveryProgressMessage, isNot(contains('not')));

    final unnamed = order(
      'PREPARING',
      delivery: {
        'status': 'assigned',
        'rider': {'first_name': ''},
      },
    );
    expect(
      unnamed.deliveryProgressMessage,
      'Your rider is on the way to the shop.',
    );

    final atPickup = order(
      'READY_FOR_PICKUP',
      delivery: {'status': 'at_pickup', 'rider': rider},
    );
    expect(atPickup.deliveryProgressTitle, 'Rider at the shop');
    expect(
      atPickup.deliveryProgressMessage,
      'Bisi has arrived at the shop to collect your order.',
    );

    final pickedUp = order(
      'PICKED_UP',
      delivery: {'status': 'picked_up', 'rider': rider},
    );
    expect(pickedUp.deliveryProgressTitle, 'On the way');
    expect(
      pickedUp.deliveryProgressMessage,
      'Bisi has your order and is on the way to you.',
    );

    final delivered = order('DELIVERED', delivery: {'status': 'delivered'});
    expect(delivered.deliveryProgressTitle, 'Delivered');
    expect(delivered.deliveryProgressMessage, 'Your delivery is complete.');
    expect(delivered.activeDelivery, isNull);

    final failed = order('READY_FOR_PICKUP', delivery: {'status': 'failed'});
    expect(failed.deliveryProgressTitle, 'Delivery problem');
    expect(failed.deliveryFailed, isTrue);
    expect(failed.activeRider, isNull);
  });
  test('the most advanced active delivery wins across shops', () {
    final parent = ParentOrder.fromJson({
      'parent_order_id': 'order-2',
      'state': 'IN_PROGRESS',
      'vendor_orders': [
        {
          'vendor_order_id': 'a',
          'status': 'ACCEPTED',
          'delivery': {'status': 'searching'},
        },
        {
          'vendor_order_id': 'b',
          'status': 'READY_FOR_PICKUP',
          'delivery': {
            'status': 'at_pickup',
            'rider': {'first_name': 'Tunde'},
          },
        },
      ],
    });
    expect(parent.activeDelivery!.status, OrderDelivery.atPickup);
    expect(parent.deliveryProgressTitle, 'Rider at the shop');
    expect(parent.activeRider!.displayName, 'Tunde');
  });
  test('earlier states still take precedence over rider progress', () {
    final paying = order('PENDING_PAYMENT', delivery: {'status': 'searching'});
    expect(paying.deliveryProgressTitle, 'Confirming payment');
    final deciding = order(
      'SUBSTITUTION_REQUIRED',
      delivery: {'status': 'assigned'},
    );
    expect(deciding.deliveryProgressTitle, 'Your decision is needed');
  });
  test('status fallback never claims no rider exists', () {
    for (final status in [
      'PENDING_PAYMENT',
      'PAID',
      'ACCEPTED',
      'PREPARING',
      'READY_FOR_PICKUP',
    ]) {
      final message = order(status).deliveryProgressMessage;
      expect(message, isNot(contains('not yet confirmed')));
      expect(message, isNot(contains('is not confirmed')));
    }
    expect(
      order('READY_FOR_PICKUP').deliveryProgressTitle,
      'Ready for rider pickup',
    );
  });
}
