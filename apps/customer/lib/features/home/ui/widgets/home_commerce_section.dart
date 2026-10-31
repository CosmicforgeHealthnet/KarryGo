import '../../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import '../../../../shared/design/customer_icons.dart';
import '../../../commerce/models/storefront.dart';
import '../../../commerce/ui/cart_access.dart';
import '../../../commerce/ui/commerce_scope.dart';
import '../../../commerce/ui/orders_screen.dart';
import '../../../commerce/ui/order_tracking_screen.dart';
import 'customer_home_content.dart';

class HomeCommerceSection extends StatefulWidget {
  const HomeCommerceSection({super.key, required this.scope});
  final CommerceScope scope;
  @override
  State<HomeCommerceSection> createState() => _HomeCommerceSectionState();
}

class _HomeCommerceSectionState extends State<HomeCommerceSection> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.scope.controller.loadOrders();
        for (final domain in CommerceDomain.values) {
          if (widget.scope.controller.cart(domain) == null) {
            widget.scope.controller.openCart(domain);
          }
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.scope.controller,
    builder: (context, _) {
      final controller = widget.scope.controller;
      final active = controller.orders.where((o) => !o.isTerminal).toList();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Carts & orders',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: customerColor(
                      context,
                      Color(0xFF092339),
                      role: CustomerColorRole.foreground,
                    ),
                  ),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => OrdersScreen(scope: widget.scope),
                  ),
                ),
                child: const Text('View orders'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Material(
            color: customerColor(context, Colors.white, role: CustomerColorRole.surface),
            borderRadius: BorderRadius.circular(20),
            child: InkWell(
              onTap: () => openCustomerCarts(context, widget.scope),
              borderRadius: BorderRadius.circular(20),
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Row(
                  children: [
                    const CustomerIcon(CustomerSymbol.cart, size: 26),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Your carts',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: customerColor(
                                context,
                                Color(0xFF092339),
                                role: CustomerColorRole.foreground,
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Food: ${controller.cart(CommerceDomain.food)?.itemCount ?? 0}  ·  Shopping: ${controller.cart(CommerceDomain.shop)?.itemCount ?? 0}',
                            style: TextStyle(
                              fontSize: 14,
                              color: customerColor(
                                context,
                                Color(0xFF677784),
                                role: CustomerColorRole.foreground,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const CustomerIcon(CustomerSymbol.arrow, size: 20),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          for (final order in active.take(2))
            HomeBookingCard(
              title: order.deliveryProgressTitle,
              destination: order.address,
              onTap: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => OrderTrackingScreen(
                      scope: widget.scope,
                      orderId: order.id,
                    ),
                  ),
                );
                controller.loadOrders();
              },
            ),
          if (controller.ordersError != null)
            TextButton(
              onPressed: controller.loadOrders,
              child: const Text('Orders could not load. Try again.'),
            ),
        ],
      );
    },
  );
}
