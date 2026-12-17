import 'package:customer/features/commerce/models/cart.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'food cart does not add selected modifier deltas to the resolved snapshot again',
    () {
      final item = CartItem.fromJson({
        'id': 'item-1',
        'quantity': 2,
        'unit_price_minor_snapshot': 500000,
        'options': [
          {
            'option_name': 'Extra chicken',
            'quantity': 1,
            'price_delta_minor_snapshot': 150000,
          },
        ],
      });
      expect(item.estimatedTotalMinor, 1000000);
    },
  );
  test(
    'multiple add-ons are descriptive while the frozen unit price determines the total',
    () {
      final item = CartItem.fromJson({
        'id': 'item-1',
        'quantity': 3,
        'unit_price_minor_snapshot': 700000,
        'options': [
          {
            'option_name': 'Extra chicken',
            'quantity': 2,
            'price_delta_minor_snapshot': 150000,
          },
          {
            'option_name': 'Plantain',
            'quantity': 1,
            'price_delta_minor_snapshot': 50000,
          },
        ],
      });
      expect(item.estimatedTotalMinor, 2100000);
    },
  );
}
