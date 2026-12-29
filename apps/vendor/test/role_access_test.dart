import 'package:flutter_test/flutter_test.dart';
import 'package:vendor/features/dashboard/ui/home_sections.dart';
import 'package:vendor/features/orders/state/order_actions.dart';

void main() {
  OrderAction step(String route) =>
      orderActions.firstWhere((a) => a.route == route);

  test('someone who only prepares gets the cooking and picking steps', () {
    bool kitchen(String code) => code == 'vendor.orders.prepare';
    for (final r in ['preparing', 'ready', 'picking', 'pack']) {
      expect(orderActionAllowed(step(r), kitchen), isTrue, reason: r);
    }
    for (final r in ['accept', 'reject', 'cancel', 'handover', 'complete']) {
      expect(orderActionAllowed(step(r), kitchen), isFalse, reason: r);
    }
  });

  test('full order access takes every step; read-only takes none', () {
    bool manager(String code) => code == 'vendor.orders.manage';
    bool analyst(String code) => code == 'vendor.orders.read';
    for (final a in orderActions) {
      expect(orderActionAllowed(a, manager), isTrue, reason: a.route);
      expect(orderActionAllowed(a, analyst), isFalse, reason: a.route);
    }
  });

  test('an order with hidden prices shows no amount', () {
    expect(orderAmount({'prices_hidden': true, 'vendor_payable_minor': 0}), '');
    expect(orderAmount({'vendor_payable_minor': 250000}), isNotEmpty);
  });
}
