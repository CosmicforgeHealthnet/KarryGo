import '../../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import '../../../commerce/models/storefront.dart';
import '../../../commerce/ui/commerce_scope.dart';
import '../../../commerce/ui/food/food_design.dart';
import '../../../commerce/ui/food_store_screen.dart';
import '../../../commerce/ui/location_picker_sheet.dart';
import '../../../commerce/ui/order_tracking_screen.dart';
import '../../../commerce/ui/store_rating.dart';
import 'customer_home_content.dart';

const _ink = Color(0xFF092339), _muted = Color(0xFF677784);

/// Live content under the services: orders on their way, then restaurants
/// near the customer. Carts live behind the header cart button.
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
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  Future<void> _start() async {
    if (!mounted) return;
    final controller = widget.scope.controller;
    controller.loadOrders();
    for (final domain in CommerceDomain.values) {
      if (controller.cart(domain) == null) controller.openCart(domain);
    }
    // Browse from the customer's first saved place; never prompt from home.
    if (controller.location == null) {
      final saved = await controller.loadSavedLocations();
      if (saved.isEmpty || !mounted) return;
      controller.setLocation(browseLocationFor(saved.first));
    }
    if (controller.storefronts(CommerceDomain.food).storefronts.isEmpty) {
      await controller.loadStorefronts(CommerceDomain.food);
    }
  }

  Widget _title(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w700,
        color: customerColor(context, _ink, role: CustomerColorRole.foreground),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.scope.controller,
    builder: (context, _) {
      final controller = widget.scope.controller;
      final active = controller.orders.where((o) => !o.isTerminal).toList();
      final nearby = controller
          .storefronts(CommerceDomain.food)
          .storefronts
          .take(8)
          .toList();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (active.isNotEmpty) ...[
            _title(context, 'On the way'),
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
          ],
          if (nearby.isNotEmpty) ...[
            const SizedBox(height: 8),
            _title(context, 'Restaurants near you'),
            SizedBox(
              height: 196,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                clipBehavior: Clip.none,
                itemCount: nearby.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (context, i) => _NearbyCard(
                  store: nearby[i],
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => FoodStoreScreen(
                        scope: widget.scope,
                        storefront: nearby[i],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
          ],
        ],
      );
    },
  );
}

class _NearbyCard extends StatelessWidget {
  const _NearbyCard({required this.store, required this.onTap});
  final Storefront store;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final km = store.distanceMeters / 1000;
    final distance = store.distanceMeters < 1000
        ? '${store.distanceMeters} m'
        : '${km.toStringAsFixed(km < 10 ? 1 : 0)} km';
    final name = store.brandName.isNotEmpty ? store.brandName : store.name;
    return SizedBox(
      width: 172,
      child: Material(
        color: customerColor(
          context,
          Colors.white,
          role: CustomerColorRole.surface,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(
            color: customerColor(
              context,
              const Color(0xFFE6ECE8),
              role: CustomerColorRole.border,
            ),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Stack(
                children: [
                  FoodPhoto(
                    refs: store.mediaRefs,
                    height: 112,
                    radius: 0,
                    label: name,
                  ),
                  if (!store.isOpen || !store.acceptingOrders)
                    Positioned(
                      left: 8,
                      top: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: .65),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Text(
                          'Closed',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: customerColor(
                      context,
                      _ink,
                      role: CustomerColorRole.foreground,
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                child: Row(
                  children: [
                    StoreRatingBadge(branchId: store.branchId),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        distance,
                        style: TextStyle(
                          fontSize: 12,
                          color: customerColor(
                            context,
                            _muted,
                            role: CustomerColorRole.foreground,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
