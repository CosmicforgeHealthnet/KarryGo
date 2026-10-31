import '../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import '../../../shared/design/customer_icons.dart';
import '../../../shared/design/customer_journey.dart';
import '../models/storefront.dart';
import 'commerce_scope.dart';
import 'cart_screen.dart';

Future<void> openCustomerCarts(
  BuildContext context,
  CommerceScope scope,
) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: AnimatedBuilder(
        animation: scope.controller,
        builder: (context, _) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Your carts', style: customerTextStyle(context, journeyTitle)),
            const SizedBox(height: 12),
            Text(
              'Food and groceries have separate carts. Pick one to continue.',
              style: customerTextStyle(context, journeyBody),
            ),
            const SizedBox(height: 24),
            for (final domain in CommerceDomain.values)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: JourneyCard(
                  onTap: () {
                    final navigator = Navigator.of(context);
                    navigator.pop();
                    navigator.push(
                      MaterialPageRoute(
                        builder: (_) =>
                            CartScreen(scope: scope, domain: domain),
                      ),
                    );
                  },
                  child: Row(
                    children: [
                      CustomerIcon(
                        domain == CommerceDomain.food
                            ? CustomerSymbol.food
                            : CustomerSymbol.shop,
                        size: 30,
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              domain == CommerceDomain.food
                                  ? 'Food cart'
                                  : 'Shopping cart',
                              style: customerTextStyle(
                                context,
                                journeyTitle,
                              ).copyWith(fontSize: 20),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '${scope.controller.cart(domain)?.itemCount ?? 0} items',
                              style: customerTextStyle(context, journeyBody),
                            ),
                          ],
                        ),
                      ),
                      const CustomerIcon(CustomerSymbol.arrow),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  ),
);

class CommerceCartAction extends StatelessWidget {
  const CommerceCartAction({
    super.key,
    required this.scope,
    required this.domain,
  });
  final CommerceScope scope;
  final CommerceDomain domain;
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: scope.controller,
    builder: (context, _) {
      final count = scope.controller.cart(domain)?.itemCount ?? 0;
      return IconButton(
        tooltip: 'Open cart',
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => CartScreen(scope: scope, domain: domain),
          ),
        ),
        icon: Badge(
          isLabelVisible: count > 0,
          label: Text('$count'),
          backgroundColor: customerColor(
            context,
            const Color(0xFFBA3B3B),
            role: CustomerColorRole.surface,
          ),
          textColor: customerColor(
            context,
            Colors.white,
            role: CustomerColorRole.foreground,
          ),
          child: const CustomerIcon(CustomerSymbol.cart),
        ),
      );
    },
  );
}
