import '../../../../shared/design/customer_colors.dart';
import '../../../../shared/design/customer_icons.dart';
import 'package:flutter/material.dart';
import '../../../commerce/models/orders.dart';
import '../../../auth/models/customer_auth_models.dart';
import '../../../commerce/models/basket.dart';
import '../../../commerce/ui/basket/recurring_baskets_screen.dart';
import '../../../commerce/models/catalogue.dart';
import '../../../commerce/models/storefront.dart';
import '../../../commerce/ui/commerce_scope.dart';
import '../../../commerce/ui/commerce_home_screen.dart';
import '../../../commerce/ui/commerce_search_screen.dart';
import '../../../commerce/ui/food/food_design.dart';
import '../../../commerce/ui/food_store_screen.dart';
import '../../../commerce/ui/location_picker_sheet.dart';
import '../../../commerce/ui/order_tracking_screen.dart';
import '../../../commerce/ui/shop_store_screen.dart';
import '../../../commerce/ui/store_rating.dart';
import 'customer_home_content.dart';

const _ink = Color(0xFF092339), _muted = Color(0xFF677784);

/// Live content under the services: orders on their way, a nudge to rate the
/// last delivery, a quick way back to the last store, then stores nearby.
/// Each block appears only when it has something real to show.
class HomeCommerceSection extends StatefulWidget {
  const HomeCommerceSection({
    super.key,
    required this.scope,
    this.savedPlaces,
    this.onTrips,
  });
  final Widget? savedPlaces;
  final VoidCallback? onTrips;
  final CommerceScope scope;
  @override
  State<HomeCommerceSection> createState() => _HomeCommerceSectionState();
}

class _HomeCommerceSectionState extends State<HomeCommerceSection> {
  Future<List<RecurringBasket>>? _baskets;
  Future<List<RecurringBasket>> _loadBaskets() async {
    final controller = widget.scope.controller;
    final token = controller.accessToken();
    if (token == null) return [];
    return controller.api.listRecurringBaskets(accessToken: token);
  }

  Future<void> _openBaskets() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RecurringBasketsScreen(scope: widget.scope),
      ),
    );
    if (mounted) setState(() => _baskets = _loadBaskets());
  }

  bool _recommendationsLoading = true;
  bool _recommendationsError = false;
  List<({SearchHit hit, CommerceDomain domain})> _recommendations = [];

  @override
  void initState() {
    super.initState();
    _baskets = _loadBaskets();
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
      List<SavedLocation> saved;
      try {
        saved = await controller.loadSavedLocations();
      } catch (_) {
        if (mounted)
          setState(() {
            _recommendationsLoading = false;
            _recommendationsError = true;
          });
        return;
      }
      if (!mounted) return;
      if (saved.isEmpty) {
        setState(() => _recommendationsLoading = false);
        return;
      }
      controller.setLocation(browseLocationFor(saved.first));
    }
    await Future.wait([
      for (final domain in CommerceDomain.values)
        if (controller.storefronts(domain).storefronts.isEmpty)
          controller.loadStorefronts(domain),
    ]);
    await _loadRecommendations();
  }

  Future<void> _loadRecommendations() async {
    if (!mounted) return;
    setState(() {
      _recommendationsLoading = true;
      _recommendationsError = false;
    });
    try {
      final controller = widget.scope.controller;
      final results = await Future.wait([
        controller.search(CommerceDomain.food, ''),
        controller.search(CommerceDomain.shop, ''),
      ]);
      final food = results[0];
      final shop = results[1];
      if (!mounted) return;
      final meals = food
          .where((h) => h.available && _store(h.branchRef)?.canOrder == true)
          .take(4)
          .toList();
      final groceries = shop
          .where((h) => h.available && _store(h.branchRef)?.canOrder == true)
          .take(4)
          .toList();
      setState(() {
        _recommendations = [
          for (var i = 0; i < 4; i++) ...[
            if (i < meals.length) (hit: meals[i], domain: CommerceDomain.food),
            if (i < groceries.length)
              (hit: groceries[i], domain: CommerceDomain.shop),
          ],
        ];
      });
    } catch (_) {
      if (mounted)
        setState(() {
          _recommendationsError = true;
          _recommendations = [];
        });
    } finally {
      if (mounted) setState(() => _recommendationsLoading = false);
    }
  }

  Storefront? _store(String branchId) {
    for (final domain in CommerceDomain.values) {
      for (final s in widget.scope.controller.storefronts(domain).storefronts) {
        if (s.branchId == branchId) return s;
      }
    }
    return null;
  }

  void _openStore(Storefront store, CommerceDomain domain, {String? query}) =>
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => domain == CommerceDomain.food
              ? FoodStoreScreen(
                  scope: widget.scope,
                  storefront: store,
                  initialQuery: query,
                )
              : ShopStoreScreen(
                  scope: widget.scope,
                  storefront: store,
                  initialQuery: query,
                ),
        ),
      );

  bool _adding = false;

  Future<void> _quickAdd(
    Storefront store,
    CommerceDomain domain,
    String ref,
    String name,
  ) async {
    if (_adding || !store.canOrder) return;
    final controller = widget.scope.controller;
    final token = controller.accessToken();
    if (token == null) return;
    setState(() => _adding = true);
    try {
      bool? added;
      if (domain == CommerceDomain.food) {
        FoodItem? item;
        for (final capability
            in (store.capabilities.isEmpty
                ? const ['RESTAURANT']
                : store.capabilities)) {
          final catalogue = await controller.api.getFoodCatalogue(
            accessToken: token,
            branchId: store.branchId,
            capability: capability,
          );
          item = catalogue.menus
              .expand((m) => m.sections)
              .expand((s) => s.items)
              .where((i) => i.ref == ref)
              .firstOrNull;
          if (item != null) break;
        }
        if (!mounted) return;
        if (item == null) {
          _openStore(store, domain, query: name);
          return;
        }
        final selected = item;
        added = await showModalBottomSheet<bool>(
          context: context,
          isScrollControlled: true,
          showDragHandle: true,
          builder: (_) => FoodItemSheet(
            scope: widget.scope,
            storefront: store,
            item: selected,
          ),
        );
      } else {
        final page = await controller.api.getShopCatalogue(
          accessToken: token,
          branchId: store.branchId,
          query: name,
          categoryId: null,
          offset: 0,
        );
        final variants = page.items.where((i) => i.productRef == ref).toList();
        if (!mounted) return;
        if (variants.isEmpty) {
          _openStore(store, domain, query: name);
          return;
        }
        added = await showModalBottomSheet<bool>(
          context: context,
          isScrollControlled: true,
          showDragHandle: true,
          builder: (_) => ShopProductSheet(
            scope: widget.scope,
            initial: variants.first,
            variants: variants,
          ),
        );
      }
      if (added == true && mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$name added to your cart.')));
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not load this product. Please try again.'),
          ),
        );
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _openOrder(ParentOrder order) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            OrderTrackingScreen(scope: widget.scope, orderId: order.id),
      ),
    );
    if (!mounted) return;
    widget.scope.controller.loadOrders();
  }

  Widget _title(
    BuildContext context,
    String text, {
    String? action,
    VoidCallback? onTap,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Row(
      children: [
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: customerColor(
                context,
                _ink,
                role: CustomerColorRole.foreground,
              ),
            ),
          ),
        ),
        if (onTap != null)
          TextButton(onPressed: onTap, child: Text(action ?? 'See all →')),
      ],
    ),
  );

  Widget _row(List<Storefront> stores, CommerceDomain domain) => LayoutBuilder(
    builder: (context, constraints) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < stores.length; i++) ...[
            if (i > 0) const SizedBox(width: 12),
            _NearbyCard(
              width: MediaQuery.textScalerOf(context).scale(14) > 18
                  ? constraints.maxWidth * .85
                  : (constraints.maxWidth - 12) / 2,
              store: stores[i],
              shop: domain == CommerceDomain.shop,
              onTap: () => _openStore(stores[i], domain),
            ),
          ],
        ],
      ),
    ),
  );

  Widget _sectionState({
    required String message,
    required IconData icon,
    bool loading = false,
    VoidCallback? retry,
  }) => Container(
    padding: const EdgeInsets.all(16),
    decoration: _cardDecoration(context),
    child: Row(
      children: [
        if (loading)
          const SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        else
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: Theme.of(
                context,
              ).colorScheme.primary.withValues(alpha: .08),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(
              icon,
              color: Theme.of(context).colorScheme.primary,
              size: 23,
            ),
          ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            message,
            style: const TextStyle(fontSize: 13, height: 1.4),
          ),
        ),
        if (retry != null)
          TextButton(onPressed: retry, child: const Text('Retry')),
      ],
    ),
  );

  void _browseFood() => Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) =>
          CommerceHomeScreen(scope: widget.scope, domain: CommerceDomain.food),
    ),
  );

  Widget _recentOrders(List<ParentOrder> recent) {
    final controller = widget.scope.controller;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _title(
          context,
          'Recent Orders',
          action: 'See history \u2192',
          onTap: recent.isEmpty ? null : widget.onTrips,
        ),
        if (recent.isNotEmpty)
          for (final order in recent.take(1))
            _RecentOrderCard(order: order, onTap: () => _openOrder(order))
        else if (controller.ordersLoading)
          _sectionState(
            message: 'Loading orders...',
            icon: Icons.receipt_long_outlined,
            loading: true,
          )
        else if (controller.ordersError != null)
          _sectionState(
            message: 'Could not load order history.',
            icon: Icons.cloud_off_outlined,
            retry: () {
              controller.loadOrders();
            },
          )
        else
          _HomeEmptyCard(
            title: 'No orders yet',
            message: 'Your completed orders will appear here.',
            icon: Icons.receipt_long_outlined,
            action: 'Browse food',
            onAction: _browseFood,
          ),
        const SizedBox(height: 24),
      ],
    );
  }

  Future<void> _browseRecommendations() async {
    final domain = await showModalBottomSheet<CommerceDomain>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.restaurant_outlined),
              title: const Text('Browse food'),
              onTap: () => Navigator.pop(context, CommerceDomain.food),
            ),
            ListTile(
              leading: const Icon(Icons.shopping_basket_outlined),
              title: const Text('Browse groceries'),
              onTap: () => Navigator.pop(context, CommerceDomain.shop),
            ),
          ],
        ),
      ),
    );
    if (domain != null && mounted)
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) =>
              CommerceSearchScreen(scope: widget.scope, domain: domain),
        ),
      );
  }

  Widget _recommendedSection() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _title(context, 'Recommended for You', onTap: _browseRecommendations),
      if (_recommendationsLoading)
        _sectionState(
          message: 'Finding products…',
          icon: Icons.shopping_basket_outlined,
          loading: true,
        )
      else if (_recommendationsError)
        _sectionState(
          message: 'Could not load recommendations.',
          icon: Icons.cloud_off_outlined,
          retry: _start,
        )
      else if (_recommendations.isEmpty)
        _HomeEmptyCard(
          title: 'Find your next favourite',
          message: 'No products to recommend yet.',
          icon: Icons.restaurant_menu_rounded,
          action: 'Explore food and groceries',
          onAction: _browseRecommendations,
        )
      else
        SizedBox(
          height:
              292 +
              (MediaQuery.textScalerOf(context).scale(14) - 14)
                      .clamp(0.0, 40.0)
                      .toDouble() *
                  13,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _recommendations.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, index) {
              final entry = _recommendations[index];
              final hit = entry.hit;
              final store = _store(hit.branchRef);
              return SizedBox(
                width: (MediaQuery.sizeOf(context).width * .64).clamp(
                  240.0,
                  340.0,
                ),
                child: Material(
                  color: Theme.of(context).colorScheme.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: store == null
                        ? null
                        : () =>
                              _openStore(store, entry.domain, query: hit.name),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FutureBuilder<List<String>>(
                          future: hit.imageUrls.isEmpty
                              ? widget.scope.controller.catalogueMediaFor(
                                  entry.domain,
                                  hit.branchRef,
                                  hit.itemRef,
                                  hit.name,
                                )
                              : null,
                          builder: (context, snapshot) => FoodPhoto(
                            refs: snapshot.data ?? hit.imageUrls,
                            label: hit.name,
                            height: 140,
                            radius: 0,
                            fallbackSymbol: entry.domain == CommerceDomain.food
                                ? CustomerSymbol.food
                                : CustomerSymbol.shop,
                          ),
                        ),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  hit.name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  hit.brand.isEmpty
                                      ? (store?.displayName ?? '')
                                      : hit.brand,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12),
                                ),
                                if (store != null)
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: StoreRatingBadge(
                                      branchId: store.branchId,
                                    ),
                                  ),
                                const Spacer(),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        hit.priceMinor == null
                                            ? 'View price'
                                            : '₦${(hit.priceMinor! / 100).toStringAsFixed(hit.priceMinor! % 100 == 0 ? 0 : 2)}',
                                        style: const TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    if (store != null)
                                      IconButton.filled(
                                        tooltip: 'Add to cart',
                                        style: IconButton.styleFrom(
                                          backgroundColor: Theme.of(
                                            context,
                                          ).colorScheme.primary,
                                          foregroundColor: Theme.of(
                                            context,
                                          ).colorScheme.onPrimary,
                                        ),
                                        onPressed: store.canOrder && !_adding
                                            ? () => _quickAdd(
                                                store,
                                                entry.domain,
                                                hit.itemRef,
                                                hit.name,
                                              )
                                            : null,
                                        icon: const Icon(Icons.add),
                                        constraints: const BoxConstraints(
                                          minWidth: 48,
                                          minHeight: 48,
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      const SizedBox(height: 24),
    ],
  );

  Widget _nearbySection(
    String title,
    CommerceDomain domain,
    List<Storefront> stores,
  ) {
    final controller = widget.scope.controller;
    final state = controller.storefronts(domain);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _title(
          context,
          title,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) =>
                  CommerceHomeScreen(scope: widget.scope, domain: domain),
            ),
          ),
        ),
        if (stores.isNotEmpty)
          _row(stores, domain)
        else if (state.loading)
          _sectionState(
            message: 'Finding stores nearby…',
            icon: Icons.storefront_outlined,
            loading: true,
          )
        else if (state.error != null)
          _sectionState(
            message: 'Could not load stores.',
            icon: Icons.cloud_off_outlined,
            retry: () {
              controller.loadStorefronts(domain);
            },
          )
        else
          _sectionState(
            message: controller.location == null
                ? 'Choose a delivery location to find nearby stores.'
                : 'No stores available nearby yet.',
            icon: Icons.storefront_outlined,
          ),
        const SizedBox(height: 24),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.scope.controller,
    builder: (context, _) {
      final controller = widget.scope.controller;
      final active = controller.orders.where((o) => !o.isTerminal).toList();
      final restaurants = controller
          .storefronts(CommerceDomain.food)
          .storefronts
          .take(8)
          .toList();
      final shops = controller
          .storefronts(CommerceDomain.shop)
          .storefronts
          .take(8)
          .toList();
      final recent = controller.orders.where((o) => o.isTerminal).toList()
        ..sort(
          (a, b) => (b.createdAt ?? DateTime(0)).compareTo(
            a.createdAt ?? DateTime(0),
          ),
        );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (active.isNotEmpty) ...[
            _title(
              context,
              'Active Orders',
              action: 'View all →',
              onTap: widget.onTrips,
            ),
            for (final order in active.take(2))
              _ActiveCommerceCard(order: order, onTap: () => _openOrder(order)),
          ],
          if (recent.isNotEmpty ||
              controller.ordersLoading ||
              controller.ordersError != null)
            _recentOrders(recent),
          _recommendedSection(),
          if (recent.any(
            (o) => o.vendorOrders.any(
              (v) =>
                  (v.status == 'DELIVERED' || v.status == 'COMPLETED') &&
                  v.lines.isNotEmpty &&
                  _store(v.branchId) != null,
            ),
          )) ...[
            _title(context, 'Order Again', onTap: widget.onTrips),
            Container(
              decoration: _cardDecoration(context),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (final order
                      in recent
                          .where(
                            (o) => o.vendorOrders.any(
                              (v) =>
                                  v.status == 'DELIVERED' ||
                                  v.status == 'COMPLETED',
                            ),
                          )
                          .take(2))
                    for (final vendor
                        in order.vendorOrders
                            .where(
                              (v) =>
                                  v.status == 'DELIVERED' ||
                                  v.status == 'COMPLETED',
                            )
                            .take(1))
                      if (_store(vendor.branchId) case final Storefront store)
                        for (final line in vendor.lines.take(1)) ...[
                          _OrderAgainCard(
                            store: store,
                            productImages: line.imageUrls,
                            name: line.name,
                            priceMinor: line.quotedTotalMinor,
                            orderedAt: order.createdAt,
                            shop: order.domain.toUpperCase() == 'SHOP',
                            onTap: () => _quickAdd(
                              store,
                              order.domain.toUpperCase() == 'SHOP'
                                  ? CommerceDomain.shop
                                  : CommerceDomain.food,
                              line.itemRef,
                              line.name,
                            ),
                          ),
                          Divider(
                            height: 1,
                            indent: 12,
                            endIndent: 12,
                            color: Theme.of(
                              context,
                            ).colorScheme.outlineVariant.withValues(alpha: .4),
                          ),
                        ],
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],
          if (widget.savedPlaces != null) widget.savedPlaces!,
          _nearbySection(
            'Popular Restaurants Near You',
            CommerceDomain.food,
            restaurants,
          ),
          _nearbySection('Nearby Grocery Stores', CommerceDomain.shop, shops),
          _title(context, 'Regular Baskets'),
          FutureBuilder<List<RecurringBasket>>(
            future: _baskets,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return _sectionState(
                  message: 'Loading baskets…',
                  icon: Icons.shopping_basket_outlined,
                  loading: true,
                );
              }
              if (snapshot.hasError) {
                return _sectionState(
                  message: 'Could not load baskets.',
                  icon: Icons.cloud_off_outlined,
                  retry: () => setState(() => _baskets = _loadBaskets()),
                );
              }
              final count = snapshot.data?.length ?? 0;
              return Card(
                elevation: 0,
                child: ListTile(
                  leading: const Icon(Icons.shopping_basket_outlined),
                  title: Text(
                    count == 0
                        ? 'Create your regular basket'
                        : '$count saved baskets',
                  ),
                  subtitle: Text(
                    count == 0
                        ? 'Save your everyday essentials for repeat orders.'
                        : 'Manage your scheduled grocery orders.',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _openBaskets,
                ),
              );
            },
          ),
          const SizedBox(height: 24),
          if (recent.isEmpty &&
              !controller.ordersLoading &&
              controller.ordersError == null)
            _recentOrders(recent),
        ],
      );
    },
  );
}

class _HomeEmptyCard extends StatelessWidget {
  const _HomeEmptyCard({
    required this.title,
    required this.message,
    required this.icon,
    required this.action,
    required this.onAction,
  });
  final String title, message, action;
  final IconData icon;
  final VoidCallback onAction;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 18),
      decoration: _cardDecoration(context),
      child: Column(
        children: [
          SizedBox(
            width: 94,
            height: 80,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  width: 76,
                  height: 76,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: colors.primary.withValues(alpha: .055),
                  ),
                ),
                Transform.rotate(
                  angle: -.12,
                  child: Container(
                    width: 45,
                    height: 53,
                    decoration: BoxDecoration(
                      color: colors.primary.withValues(alpha: .10),
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                Container(
                  width: 45,
                  height: 53,
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: colors.primary.withValues(alpha: .3),
                    ),
                  ),
                  child: Icon(icon, size: 28, color: colors.primary),
                ),
                Positioned(
                  right: 9,
                  bottom: 6,
                  child: Container(
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      color: colors.primary,
                      shape: BoxShape.circle,
                      border: Border.all(color: colors.surface, width: 3),
                    ),
                    child: Icon(
                      Icons.add_rounded,
                      color: colors.onPrimary,
                      size: 13,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: colors.onSurface,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              height: 1.4,
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: onAction,
            style: OutlinedButton.styleFrom(
              foregroundColor: colors.primary,
              side: BorderSide(color: colors.primary.withValues(alpha: .4)),
            ),
            child: Text(action),
          ),
        ],
      ),
    );
  }
}

BoxDecoration _cardDecoration(BuildContext context) => BoxDecoration(
  color: customerColor(context, Colors.white, role: CustomerColorRole.surface),
  borderRadius: BorderRadius.circular(20),
  border: Border.all(
    color: customerColor(
      context,
      const Color(0xFFE6ECE8),
      role: CustomerColorRole.border,
    ),
  ),
);

String _orderDate(DateTime? date) {
  if (date == null) return 'previously';
  final days = DateTime.now().difference(date.toLocal()).inDays;
  return days <= 0
      ? 'today'
      : days == 1
      ? 'yesterday'
      : '$days days ago';
}

class _ActiveCommerceCard extends StatelessWidget {
  const _ActiveCommerceCard({required this.order, required this.onTap});
  final ParentOrder order;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final vendors = order.vendorOrders.where((v) => !v.isTerminal).toList();
    final step = vendors.isEmpty
        ? null
        : vendors.map((v) => v.progressStep).reduce((a, b) => a < b ? a : b);
    final showProgress =
        step != null &&
        !order.deliveryFailed &&
        !order.hasReturningDelivery &&
        !order.hasReturnedDelivery &&
        !order.needsCustomer;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: colors.outlineVariant),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      order.domain == 'SHOP'
                          ? Icons.shopping_basket_outlined
                          : Icons.restaurant_outlined,
                      color: colors.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        order.domain == 'SHOP' ? 'Grocery order' : 'Food order',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    Flexible(
                      child: Text(
                        order.deliveryProgressTitle,
                        textAlign: TextAlign.end,
                        style: TextStyle(
                          color: colors.primary,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  order.address.isEmpty ? 'View order details' : order.address,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                if (showProgress) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      for (var i = 0; i < 5; i++)
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 2),
                            child: Container(
                              height: 4,
                              decoration: BoxDecoration(
                                color: i <= step!
                                    ? colors.primary
                                    : colors.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  const Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Ordered', style: TextStyle(fontSize: 11)),
                      Text('Delivered', style: TextStyle(fontSize: 11)),
                    ],
                  ),
                ],
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: onTap,
                    child: const Text('Track order →'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RecentOrderCard extends StatelessWidget {
  const _RecentOrderCard({required this.order, required this.onTap});
  final ParentOrder order;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final line = order.vendorOrders.expand((v) => v.lines).firstOrNull;
    return Material(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              SizedBox(
                width: 56,
                child: FoodPhoto(
                  refs: line?.imageUrls ?? const [],
                  label: line?.name ?? 'Order',
                  height: 56,
                  radius: 10,
                  fallbackSymbol: CustomerSymbol.food,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      line?.name ?? 'Order',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                      ),
                    ),
                    Text(
                      '${_orderDate(order.createdAt)} · ${order.deliveryProgressTitle}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              Text(
                '₦${(order.approvedTotalMinor / 100).toStringAsFixed(0)}',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const Icon(Icons.chevron_right),
            ],
          ),
        ),
      ),
    );
  }
}

class _OrderAgainCard extends StatelessWidget {
  const _OrderAgainCard({
    required this.store,
    required this.productImages,
    required this.priceMinor,
    this.orderedAt,
    required this.name,
    required this.shop,
    required this.onTap,
  });
  final Storefront store;
  final List<String> productImages;
  final int priceMinor;
  final DateTime? orderedAt;
  final String name;
  final bool shop;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final large = MediaQuery.textScalerOf(context).scale(14) > 18;
    final action = OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        foregroundColor: colors.primary,
        side: BorderSide(color: colors.primary.withValues(alpha: .6)),
        minimumSize: const Size(0, 34),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        visualDensity: VisualDensity.compact,
        textStyle: const TextStyle(
          fontFamily: 'Inter',
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
      onPressed: onTap,
      icon: const Icon(Icons.autorenew_rounded, size: 16),
      label: const Text('Reorder'),
    );
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 54,
            height: 54,
            child: FoodPhoto(
              refs: productImages,
              height: 54,
              radius: 12,
              label: name,
              fallbackSymbol: shop ? CustomerSymbol.shop : CustomerSymbol.food,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: colors.onSurface,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Last ordered ${_orderDate(orderedAt)}',
                  maxLines: 2,
                  style: TextStyle(
                    fontSize: 11,
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '\u20a6${(priceMinor / 100).toStringAsFixed(0)}',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (large) action,
              ],
            ),
          ),
          if (!large) ...[const SizedBox(width: 6), action],
        ],
      ),
    );
  }
}

class _NearbyCard extends StatelessWidget {
  const _NearbyCard({
    required this.store,
    required this.onTap,
    this.shop = false,
    required this.width,
  });
  final double width;
  final Storefront store;
  final VoidCallback onTap;
  final bool shop;

  @override
  Widget build(BuildContext context) {
    final km = store.distanceMeters / 1000;
    final distance = store.distanceMeters < 1000
        ? '${store.distanceMeters} m'
        : '${km.toStringAsFixed(km < 10 ? 1 : 0)} km';
    final name = store.brandName.isNotEmpty ? store.brandName : store.name;
    return SizedBox(
      width: width,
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
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Stack(
                children: [
                  FoodPhoto(
                    refs: store.mediaRefs,
                    height: 108,
                    radius: 0,
                    label: name,
                    fallbackSymbol: shop
                        ? CustomerSymbol.shop
                        : CustomerSymbol.food,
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
                padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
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
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 12),
                child: MediaQuery.textScalerOf(context).scale(14) > 18
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          StoreRatingBadge(branchId: store.branchId),
                          const SizedBox(height: 4),
                          Text(distance, style: const TextStyle(fontSize: 12)),
                        ],
                      )
                    : Row(
                        children: [
                          StoreRatingBadge(branchId: store.branchId),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              distance,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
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
