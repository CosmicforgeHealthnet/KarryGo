import '../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import '../../../shared/design/customer_journey.dart';
import '../../../shared/design/customer_icons.dart';
import '../models/orders.dart';
import '../models/storefront.dart';
import 'commerce_scope.dart';
import 'order_tracking_screen.dart';
import 'food/food_design.dart';
import 'food/food_cart_photo.dart';
import 'widgets/commerce_widgets.dart';

class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key, required this.scope});
  final CommerceScope scope;
  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen> {
  int _filter = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.scope.controller.loadOrders();
    });
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.scope.controller,
    builder: (context, _) {
      final c = widget.scope.controller;
      final orders = c.orders
          .where(
            (o) =>
                _filter == 0 || (_filter == 1 ? !o.isTerminal : o.isTerminal),
          )
          .toList();
      return Scaffold(
        backgroundColor: customerColor(
          context,
          foodPaper,
          role: CustomerColorRole.surface,
        ),
        appBar: commerceAppBar(context, 'My orders'),
        body: RefreshIndicator(
          onRefresh: c.loadOrders,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(22, 12, 22, 28),
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  for (final entry in [
                    (0, 'All'),
                    (1, 'In progress'),
                    (2, 'Past orders'),
                  ])
                    ChoiceChip(
                      label: Text(entry.$2),
                      selected: _filter == entry.$1,
                      selectedColor: customerColor(
                        context,
                        const Color(0xFFE7F2E9),
                        role: CustomerColorRole.surface,
                      ),
                      checkmarkColor: customerColor(
                        context,
                        foodGreen,
                        role: CustomerColorRole.surface,
                      ),
                      labelStyle: TextStyle(
                        fontSize: 14,
                        color: customerColor(
                          context,
                          journeyInk,
                          role: CustomerColorRole.foreground,
                        ),
                      ),
                      onSelected: (_) => setState(() => _filter = entry.$1),
                    ),
                ],
              ),
              const SizedBox(height: 22),
              if (c.ordersLoading && c.orders.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(45),
                  child: CommerceMessage.loading(),
                )
              else if (c.ordersError != null)
                FoodMessage(
                  title: 'Your orders could not load',
                  body: c.ordersError,
                  error: true,
                  actionLabel: 'Try again',
                  onAction: c.loadOrders,
                )
              else if (orders.isEmpty)
                FoodMessage(
                  title: _filter == 1
                      ? 'Nothing on the way right now'
                      : _filter == 2
                      ? 'No past orders yet'
                      : 'Your first order starts here',
                  body: 'Your food and shopping orders will appear here.',
                )
              else
                for (final order in orders)
                  _OrderTile(scope: widget.scope, order: order),
            ],
          ),
        ),
      );
    },
  );
}

class _OrderTile extends StatelessWidget {
  const _OrderTile({required this.scope, required this.order});
  final CommerceScope scope;
  final ParentOrder order;
  @override
  Widget build(BuildContext context) {
    final names = order.vendorOrders
        .expand((v) => v.lines)
        .map((l) => l.name)
        .where((n) => n.isNotEmpty)
        .toList();
    final date = order.createdAt;
    final bad =
        order.anyNoRider ||
        order.state == 'CANCELLED' ||
        order.state == 'REJECTED';
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: JourneyCard(
        onTap: () async {
          await Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) =>
                  OrderTrackingScreen(scope: scope, orderId: order.id),
            ),
          );
          scope.controller.loadOrders();
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (order.vendorOrders.isNotEmpty &&
                    order.vendorOrders.first.lines.isNotEmpty)
                  FoodOrderPhoto(
                    branchId: order.vendorOrders.first.branchId,
                    itemRef: order.vendorOrders.first.lines.first.itemRef,
                    label: order.vendorOrders.first.lines.first.name,
                    controller: scope.controller,
                    domain: order.domain == 'FOOD'
                        ? CommerceDomain.food
                        : CommerceDomain.shop,
                    size: 64,
                  )
                else
                  const CustomerIcon(CustomerSymbol.shop, size: 32),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        order.domain == 'SHOP'
                            ? 'Shopping order'
                            : 'Food order',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: customerColor(
                            context,
                            journeyInk,
                            role: CustomerColorRole.foreground,
                          ),
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        date == null
                            ? 'View order details'
                            : MaterialLocalizations.of(
                                context,
                              ).formatMediumDate(date.toLocal()),
                        style: customerTextStyle(
                          context,
                          journeyBody,
                        ).copyWith(fontSize: 13),
                      ),
                    ],
                  ),
                ),
                const CustomerIcon(CustomerSymbol.arrow, size: 21),
              ],
            ),
            const SizedBox(height: 18),
            Text(
              names.isEmpty
                  ? 'View the items in this order'
                  : names.take(3).join(', '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: customerTextStyle(
                context,
                journeyBody,
              ).copyWith(fontSize: 15),
            ),
            const SizedBox(height: 18),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 16,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                StatusPill(
                  order.anyNoRider
                      ? 'No rider available'
                      : order.needsCustomer
                      ? 'Needs your decision'
                      : order.stateLabel,
                  tone: bad
                      ? PillTone.bad
                      : order.needsCustomer
                      ? PillTone.warning
                      : order.isTerminal
                      ? PillTone.good
                      : PillTone.neutral,
                ),
                Text(
                  money(order.approvedTotalMinor),
                  style: customerTextStyle(
                    context,
                    journeyTitle,
                  ).copyWith(fontSize: 21),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
