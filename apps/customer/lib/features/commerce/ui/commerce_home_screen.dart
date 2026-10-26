import 'package:flutter/material.dart';

import '../../../shared/widgets/figma_customer_widgets.dart';
import '../models/storefront.dart';
import '../state/commerce_controller.dart';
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
  const CommerceHomeScreen({super.key, required this.scope, required this.domain});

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
      if (_scroll.position.extentAfter < 300) widget.scope.controller.loadMoreStorefronts(_domain);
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
    widget.scope.controller.setLocation(picked);
    await widget.scope.controller.loadStorefronts(_domain);
  }

  void _openStore(Storefront storefront) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => _domain == CommerceDomain.food
          ? FoodStoreScreen(scope: widget.scope, storefront: storefront)
          : ShopStoreScreen(scope: widget.scope, storefront: storefront),
    ));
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
        final list = controller.storefronts(_domain);
        final cart = controller.cart(_domain);
        final location = controller.location;
        return Scaffold(
          backgroundColor: CustomerFigmaColors.surface,
          appBar: commerceAppBar(context, title, actions: [
            IconButton(
              tooltip: 'My orders',
              icon: const Icon(Icons.receipt_long_outlined, color: CustomerFigmaColors.text),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => OrdersScreen(scope: widget.scope)),
              ),
            ),
          ]),
          bottomNavigationBar: CartBar(
            itemCount: cart?.itemCount ?? 0,
            totalMinor: cart?.estimatedSubtotalMinor ?? 0,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => CartScreen(scope: widget.scope, domain: _domain)),
            ),
          ),
          body: RefreshIndicator(
            onRefresh: () => controller.loadStorefronts(_domain),
            child: ListView(
              controller: _scroll,
              padding: const EdgeInsets.all(16),
              children: [
                CommerceCard(
                  onTap: _chooseLocation,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  child: Row(
                    children: [
                      const Icon(Icons.location_on, color: CustomerFigmaColors.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          location?.label ?? 'Choose a delivery location',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      const Text('Change', style: TextStyle(color: CustomerFigmaColors.primary)),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                CommerceCard(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => CommerceSearchScreen(scope: widget.scope, domain: _domain),
                  )),
                  child: Row(
                    children: [
                      const Icon(Icons.search, color: CustomerFigmaColors.muted),
                      const SizedBox(width: 8),
                      Text(
                        _domain == CommerceDomain.food ? 'Search dishes or restaurants' : 'Search products or shops',
                        style: const TextStyle(color: CustomerFigmaColors.muted),
                      ),
                    ],
                  ),
                ),
                CommerceSectionTitle(_domain == CommerceDomain.food ? 'Restaurants near you' : 'Shops near you'),
                ..._storefrontList(list),
              ],
            ),
          ),
        );
      },
    );
  }

  List<Widget> _storefrontList(StorefrontListState list) {
    final controller = widget.scope.controller;
    if (controller.location == null) {
      return [
        CommerceMessage(
          icon: Icons.location_off_outlined,
          title: 'Where should we deliver?',
          body: 'Choose a location to see who delivers there.',
          actionLabel: 'Choose location',
          onAction: _chooseLocation,
        ),
      ];
    }
    if (list.loading && list.storefronts.isEmpty) {
      return const [Padding(padding: EdgeInsets.all(40), child: CommerceMessage.loading())];
    }
    if (list.error != null && list.storefronts.isEmpty) {
      return [
        CommerceMessage(
          icon: Icons.wifi_off_rounded,
          title: 'Could not load ${_domain == CommerceDomain.food ? 'restaurants' : 'shops'}',
          body: list.error,
          actionLabel: 'Try again',
          onAction: () => controller.loadStorefronts(_domain),
        ),
      ];
    }
    if (list.storefronts.isEmpty) {
      return [
        CommerceMessage(
          icon: Icons.storefront_outlined,
          title: 'Nobody delivers here yet',
          body: 'Try another location.',
          actionLabel: 'Change location',
          onAction: _chooseLocation,
        ),
      ];
    }
    return [
      for (final storefront in list.storefronts)
        StorefrontCard(storefront: storefront, onTap: () => _openStore(storefront)),
      if (list.loadingMore) const Padding(padding: EdgeInsets.all(16), child: CommerceMessage.loading()),
    ];
  }
}
