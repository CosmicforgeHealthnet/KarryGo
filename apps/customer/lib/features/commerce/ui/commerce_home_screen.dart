import '../../../shared/design/customer_colors.dart';
import 'food/food_design.dart';
import 'food/food_discovery_view.dart';
import 'food/grocery_discovery_view.dart';
import 'cart_access.dart';
import '../../../shared/design/customer_icons.dart';
import 'package:flutter/material.dart';

import '../../../shared/widgets/figma_customer_widgets.dart';
import '../models/storefront.dart';
import 'cart_screen.dart';
import 'commerce_scope.dart';
import 'commerce_search_screen.dart';
import 'food_store_screen.dart';
import 'location_picker_sheet.dart';
import 'orders_screen.dart';
import 'shop_store_screen.dart';
import 'widgets/commerce_widgets.dart';

/// Shops or restaurants that deliver to the customer's chosen location.
class CommerceHomeScreen extends StatefulWidget {
  const CommerceHomeScreen({
    super.key,
    required this.scope,
    required this.domain,
  });

  final CommerceScope scope;
  final CommerceDomain domain;

  @override
  State<CommerceHomeScreen> createState() => _CommerceHomeScreenState();
}

class _CommerceHomeScreenState extends State<CommerceHomeScreen> {
  final _scroll = ScrollController();

  CommerceDomain get _domain => widget.domain;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 300) {
        widget.scope.controller.loadMoreStorefronts(_domain);
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  Future<void> _start() async {
    final controller = widget.scope.controller;
    await controller.openCart(_domain);
    if (controller.location == null) {
      final saved = await controller.loadSavedLocations();
      if (saved.isNotEmpty) {
        controller.setLocation(browseLocationFor(saved.first));
      } else if (mounted) {
        await _chooseLocation();
        return;
      }
    }
    await controller.loadStorefronts(_domain);
  }

  Future<void> _chooseLocation() async {
    final picked = await showLocationPicker(context, widget.scope);
    if (picked == null) return;
    final controller = widget.scope.controller;
    final cart = controller.cart(_domain);
    if (cart != null &&
        cart.isEditable &&
        picked.savedLocationId != null &&
        cart.deliveryAddress?.sourceAddressRef != picked.savedLocationId) {
      if (!await controller.setDeliveryAddress(
        _domain,
        picked.savedLocationId!,
      )) {
        return;
      }
    }
    controller.setLocation(picked);
    await widget.scope.controller.loadStorefronts(_domain);
  }

  void _openStore(Storefront storefront) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _domain == CommerceDomain.food
            ? FoodStoreScreen(scope: widget.scope, storefront: storefront)
            : ShopStoreScreen(scope: widget.scope, storefront: storefront),
      ),
    );
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.scope.controller;
    final title = _domain == CommerceDomain.food ? 'Order Food' : 'Shop';
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final cart = controller.cart(_domain);
        return Scaffold(
          backgroundColor: customerColor(
            context,
            CustomerFigmaColors.surface,
            role: CustomerColorRole.surface,
          ),
          appBar: commerceAppBar(
            context,
            title,
            actions: [
              CommerceCartAction(scope: widget.scope, domain: _domain),
              IconButton(
                tooltip: 'My orders',
                icon: _domain == CommerceDomain.food
                    ? FoodSymbol(
                        'receipt',
                        color: customerColor(
                          context,
                          Color(0xFF092339),
                          role: CustomerColorRole.surface,
                        ),
                      )
                    : const CustomerIcon(CustomerSymbol.trips),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => OrdersScreen(scope: widget.scope),
                  ),
                ),
              ),
            ],
          ),
          bottomNavigationBar: CartBar(
            itemCount: cart?.itemCount ?? 0,
            totalMinor: cart?.estimatedSubtotalMinor ?? 0,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) =>
                    CartScreen(scope: widget.scope, domain: _domain),
              ),
            ),
          ),
          body: RefreshIndicator(
            onRefresh: () => controller.loadStorefronts(_domain),
            child: _domain == CommerceDomain.food
                ? FoodDiscoveryView(
                    controller: controller,
                    scroll: _scroll,
                    onLocation: _chooseLocation,
                    onStore: _openStore,
                    onSearch: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => CommerceSearchScreen(
                          scope: widget.scope,
                          domain: _domain,
                        ),
                      ),
                    ),
                  )
                : GroceryDiscoveryView(
                    controller: controller,
                    scroll: _scroll,
                    onLocation: _chooseLocation,
                    onStore: _openStore,
                    onSearch: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => CommerceSearchScreen(
                          scope: widget.scope,
                          domain: _domain,
                        ),
                      ),
                    ),
                  ),
          ),
        );
      },
    );
  }
}
