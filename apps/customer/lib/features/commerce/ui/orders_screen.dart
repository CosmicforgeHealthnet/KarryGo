import 'package:flutter/material.dart';

import '../../../shared/widgets/figma_customer_widgets.dart';
import '../models/orders.dart';
import 'commerce_scope.dart';
import 'order_tracking_screen.dart';
import 'widgets/commerce_widgets.dart';

/// The customer's food and shop orders, newest first.
class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key, required this.scope});

  final CommerceScope scope;

  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.scope.controller.loadOrders());
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.scope.controller;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final orders = controller.orders;
        return Scaffold(
          backgroundColor: CustomerFigmaColors.surface,
          appBar: commerceAppBar(context, 'My orders'),
          body: RefreshIndicator(
            onRefresh: controller.loadOrders,
            child: orders.isEmpty
                ? ListView(
                    children: [
                      const SizedBox(height: 80),
                      if (controller.ordersLoading)
                        const CommerceMessage.loading()
                      else if (controller.ordersError != null)
                        CommerceMessage(
                          icon: Icons.wifi_off_rounded,
                          title: 'Could not load your orders',
                          body: controller.ordersError,
                          actionLabel: 'Try again',
                          onAction: controller.loadOrders,
                        )
                      else
                        const CommerceMessage(
                          icon: Icons.receipt_long_outlined,
                          title: 'No orders yet',
                          body: 'Your food and shop orders will appear here.',
                        ),
                    ],
                  )
                : ListView(
                    padding: const EdgeInsets.all(16),
                    children: [for (final order in orders) _OrderTile(scope: widget.scope, order: order)],
                  ),
          ),
        );
      },
    );
  }
}

class _OrderTile extends StatelessWidget {
  const _OrderTile({required this.scope, required this.order});

  final CommerceScope scope;
  final ParentOrder order;

  @override
  Widget build(BuildContext context) {
    final items = order.vendorOrders.expand((v) => v.lines).map((line) => line.name).toList();
    final tone = order.anyNoRider || order.state == 'CANCELLED'
        ? PillTone.bad
        : order.needsCustomer
            ? PillTone.warning
            : order.isTerminal
                ? PillTone.good
                : PillTone.neutral;
    final label = order.anyNoRider
        ? 'No rider: refunded'
        : order.needsCustomer
            ? 'Needs your decision'
            : order.stateLabel;
    final created = order.createdAt;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: CommerceCard(
        onTap: () => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => OrderTrackingScreen(scope: scope, orderId: order.id),
        )),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(order.domain == 'SHOP' ? Icons.shopping_bag_outlined : Icons.restaurant_outlined,
                    color: CustomerFigmaColors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    created == null
                        ? 'Order'
                        : '${MaterialLocalizations.of(context).formatMediumDate(created)}, '
                            '${TimeOfDay.fromDateTime(created).format(context)}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                StatusPill(label, tone: tone),
              ],
            ),
            const SizedBox(height: 8),
            Text(items.take(3).join(', ') + (items.length > 3 ? ' +${items.length - 3} more' : ''),
                maxLines: 2, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: CustomerFigmaColors.muted)),
            const SizedBox(height: 6),
            Text(money(order.approvedTotalMinor), style: const TextStyle(fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }
}
