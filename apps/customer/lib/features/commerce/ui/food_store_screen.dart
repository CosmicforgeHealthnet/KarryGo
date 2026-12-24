import '../../../shared/design/customer_colors.dart';
import 'food/food_design.dart';
import '../../../shared/design/customer_icons.dart';
import 'cart_access.dart';
import '../../../shared/design/customer_journey.dart';
import 'package:flutter/material.dart';
import 'product_page.dart';

import '../../../shared/widgets/figma_customer_widgets.dart';
import '../models/cart.dart';
import '../models/catalogue.dart';
import '../models/storefront.dart';
import 'cart_screen.dart';
import 'commerce_scope.dart';
import 'widgets/commerce_widgets.dart';

const _capabilityLabels = {
  'RESTAURANT': 'Restaurant menu',
  'FAST_FOOD': 'Fast food',
};

/// A restaurant's menu.
class FoodStoreScreen extends StatefulWidget {
  const FoodStoreScreen({
    super.key,
    required this.scope,
    required this.storefront,
    this.initialQuery,
  });

  final CommerceScope scope;
  final Storefront storefront;
  final String? initialQuery;

  @override
  State<FoodStoreScreen> createState() => _FoodStoreScreenState();
}

class _FoodStoreScreenState extends State<FoodStoreScreen> {
  late String _capability = widget.storefront.capabilities.isNotEmpty
      ? widget.storefront.capabilities.first
      : 'RESTAURANT';
  late Future<FoodCatalogue> _catalogue = _load(chooseAvailableCategory: true);
  late final _menuSearch = TextEditingController(text: widget.initialQuery);
  String? _section;
  @override
  void dispose() {
    _menuSearch.dispose();
    super.dispose();
  }

  Future<FoodCatalogue> _load({bool chooseAvailableCategory = false}) async {
    final token = widget.scope.controller.accessToken();
    if (token == null) throw 'Please sign in again.';
    Future<FoodCatalogue> fetch(String capability) =>
        widget.scope.controller.api.getFoodCatalogue(
          accessToken: token,
          branchId: widget.storefront.branchId,
          capability: capability,
        );
    final catalogue = await fetch(_capability);
    bool hasItems(FoodCatalogue value) => value.menus.any(
      (menu) => menu.sections.any((section) => section.items.isNotEmpty),
    );
    if (chooseAvailableCategory && !hasItems(catalogue)) {
      for (final capability in widget.storefront.capabilities) {
        if (capability == _capability) continue;
        try {
          final alternative = await fetch(capability);
          if (hasItems(alternative)) {
            _capability = capability;
            return alternative;
          }
        } catch (_) {
          // Keep the loaded menu available if another category cannot load.
        }
      }
    }
    return catalogue;
  }

  void _reload() {
    final catalogue = _load();
    setState(() {
      _catalogue = catalogue;
    });
  }

  Future<void> _openItem(FoodItem item) async {
    final added = await openProductPage(
      context,
      FoodItemSheet(
        scope: widget.scope,
        storefront: widget.storefront,
        item: item,
      ),
    );
    if (added && mounted) {
      showJourneyToast(context, '${item.name} added to your cart.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.scope.controller;
    final store = widget.storefront;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final cart = controller.cart(CommerceDomain.food);
        final cartHere = cart != null && cart.foodBranchId == store.branchId;
        return Scaffold(
          backgroundColor: customerColor(
            context,
            CustomerFigmaColors.surface,
            role: CustomerColorRole.surface,
          ),
          appBar: commerceAppBar(
            context,
            'Menu',
            actions: [
              CommerceCartAction(
                scope: widget.scope,
                domain: CommerceDomain.food,
              ),
            ],
          ),
          bottomNavigationBar: cartHere
              ? CartBar(
                  itemCount: cart.itemCount,
                  totalMinor: cart.estimatedSubtotalMinor,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => CartScreen(
                        scope: widget.scope,
                        domain: CommerceDomain.food,
                      ),
                    ),
                  ),
                )
              : null,
          body: FutureBuilder<FoodCatalogue>(
            future: _catalogue,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const CommerceMessage.loading();
              }
              if (snapshot.hasError) {
                return FoodMessage(
                  title: 'Could not load the menu',
                  error: true,
                  body: snapshot.error.toString(),
                  actionLabel: 'Try again',
                  onAction: _reload,
                );
              }
              final catalogue = snapshot.data!;
              final sections = [
                for (final menu in catalogue.menus)
                  for (final section in menu.sections)
                    if (section.items.isNotEmpty)
                      (
                        id: '${menu.ref}:${section.ref}',
                        name: section.name.isEmpty ? menu.name : section.name,
                        items: section.items,
                      ),
              ];
              final query = _menuSearch.text.trim().toLowerCase();
              final visible = sections
                  .where((s) => _section == null || s.id == _section)
                  .map(
                    (s) => (
                      name: s.name,
                      items: s.items
                          .where(
                            (item) =>
                                query.isEmpty ||
                                '${item.name} ${item.description}'
                                    .toLowerCase()
                                    .contains(query),
                          )
                          .toList(),
                    ),
                  )
                  .where((s) => s.items.isNotEmpty)
                  .toList();
              return ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  _StoreHeader(storefront: store, trust: catalogue.trust),
                  const SizedBox(height: 18),
                  TextField(
                    controller: _menuSearch,
                    onChanged: (_) => setState(() {}),
                    style: customerTextStyle(context, journeyBody).copyWith(
                      color: customerColor(
                        context,
                        journeyInk,
                        role: CustomerColorRole.foreground,
                      ),
                    ),
                    decoration: InputDecoration(
                      hintText: 'Find something on the menu',
                      prefixIcon: Padding(
                        padding: EdgeInsets.all(14),
                        child: CustomerIcon(
                          CustomerSymbol.search,
                          color: customerColor(
                            context,
                            foodGreen,
                            role: CustomerColorRole.foreground,
                          ),
                        ),
                      ),
                      suffixIcon: query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Clear menu search',
                              onPressed: () {
                                _menuSearch.clear();
                                setState(() {});
                              },
                              icon: const CustomerIcon(
                                CustomerSymbol.close,
                                size: 19,
                              ),
                            ),
                      filled: true,
                      fillColor: customerColor(
                        context,
                        Colors.white,
                        role: CustomerColorRole.surface,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(18),
                        borderSide: BorderSide(
                          color: customerColor(
                            context,
                            Color(0xFFDBE6E6),
                            role: CustomerColorRole.border,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (sections.length > 1) ...[
                    const SizedBox(height: 14),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              selectedColor: customerColor(
                                context,
                                const Color(0xFFE4F1F1),
                                role: CustomerColorRole.surface,
                              ),
                              checkmarkColor: customerColor(
                                context,
                                foodGreen,
                                role: CustomerColorRole.surface,
                              ),
                              labelStyle: TextStyle(
                                color: customerColor(
                                  context,
                                  journeyInk,
                                  role: CustomerColorRole.foreground,
                                ),
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                              label: const Text('Full menu'),
                              selected: _section == null,
                              onSelected: (_) =>
                                  setState(() => _section = null),
                            ),
                          ),
                          for (final section in sections)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                selectedColor: customerColor(
                                  context,
                                  const Color(0xFFE4F1F1),
                                  role: CustomerColorRole.surface,
                                ),
                                checkmarkColor: customerColor(
                                  context,
                                  foodGreen,
                                  role: CustomerColorRole.surface,
                                ),
                                labelStyle: TextStyle(
                                  color: customerColor(
                                    context,
                                    journeyInk,
                                    role: CustomerColorRole.foreground,
                                  ),
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                                label: Text(section.name),
                                selected: _section == section.id,
                                onSelected: (_) =>
                                    setState(() => _section = section.id),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],

                  if (store.capabilities.length > 1) ...[
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final capability in store.capabilities)
                          ChoiceChip(
                            selectedColor: customerColor(
                              context,
                              const Color(0xFFE4F1F1),
                              role: CustomerColorRole.surface,
                            ),
                            checkmarkColor: customerColor(
                              context,
                              foodGreen,
                              role: CustomerColorRole.surface,
                            ),
                            labelStyle: TextStyle(
                              color: customerColor(
                                context,
                                journeyInk,
                                role: CustomerColorRole.foreground,
                              ),
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                            label: Text(
                              _capabilityLabels[capability] ?? capability,
                            ),
                            selected: capability == _capability,
                            onSelected: (_) {
                              _capability = capability;
                              _reload();
                            },
                          ),
                      ],
                    ),
                  ],
                  if (catalogue.isEmpty)
                    const FoodMessage(
                      title: 'Nothing on the menu right now',
                      body: 'Check back later.',
                    ),
                  if (!catalogue.isEmpty && visible.isEmpty)
                    JourneyCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const FoodSymbol('restaurant', size: 38),
                          const SizedBox(height: 16),
                          Text(
                            'Nothing on this menu matches yet.',
                            style: customerTextStyle(context, journeyBody),
                          ),
                          TextButton(
                            onPressed: () {
                              _menuSearch.clear();
                              setState(() => _section = null);
                            },
                            child: const Text('Show the full menu'),
                          ),
                        ],
                      ),
                    ),
                  for (final section in visible) ...[
                    CommerceSectionTitle(section.name),
                    const SizedBox(height: 6),
                    for (final item in section.items)
                      _FoodItemTile(
                        item: item,
                        enabled: store.canOrder && item.sellability.sellable,
                        onTap: () => _openItem(item),
                      ),
                  ],
                ],
              );
            },
          ),
        );
      },
    );
  }
}

class _StoreHeader extends StatelessWidget {
  const _StoreHeader({required this.storefront, required this.trust});
  final Storefront storefront;
  final List<TrustFact> trust;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (storefront.mediaRefs.isNotEmpty) ...[
        FoodPhoto(
          refs: storefront.mediaRefs,
          height: 184,
          label: storefront.displayName,
          radius: 18,
        ),
        const SizedBox(height: 18),
      ],
      Text(
        storefront.displayName,
        style: const TextStyle(
          fontSize: 27,
          fontWeight: FontWeight.w700,
          letterSpacing: -.8,
        ),
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 12,
        runSpacing: 8,
        children: [
          Text(
            storefront.distanceLabel,
            style: TextStyle(
              fontSize: 14,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          Text(
            storefront.canOrder
                ? 'Open now'
                : storefront.isOpen
                ? 'Orders paused'
                : 'Closed now',
            style: TextStyle(
              fontSize: 14,
              color: storefront.canOrder
                  ? customerColor(
                      context,
                      foodGreen,
                      role: CustomerColorRole.foreground,
                    )
                  : Theme.of(context).colorScheme.error,
            ),
          ),
          if (trust.any((f) => f.verified))
            const CustomerIcon(CustomerSymbol.shield, size: 18),
        ],
      ),
      if (!storefront.canOrder)
        Padding(
          padding: EdgeInsets.only(top: 12),
          child: JourneyNotice(
            storefront.isOpen
                ? 'This store has paused orders. You can still browse the menu.'
                : 'This store is not open right now. You can still browse the menu.',
            tone: JourneyTone.warning,
          ),
        ),
    ],
  );
}

class _FoodItemTile extends StatelessWidget {
  const _FoodItemTile({
    required this.item,
    required this.enabled,
    required this.onTap,
  });
  final FoodItem item;
  final bool enabled;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) =>
      FoodMealCard(item: item, enabled: enabled, onTap: onTap);
}

/// Choose size, add-ons and quantity for one dish, then add it to the cart.
class FoodItemSheet extends StatefulWidget {
  const FoodItemSheet({
    super.key,
    required this.scope,
    required this.storefront,
    required this.item,
  });

  final CommerceScope scope;
  final Storefront storefront;
  final FoodItem item;

  @override
  State<FoodItemSheet> createState() => _FoodItemSheetState();
}

class _FoodItemSheetState extends State<FoodItemSheet> {
  late FoodVariant? _variant = widget.item.variants.isEmpty
      ? null
      : widget.item.variants.first;
  final Map<String, Set<String>> _chosen = {};
  int _quantity = 1;

  FoodItem get _item => widget.item;

  int get _unitPrice {
    var total = _item.unitPriceFor(_variant);
    for (final group in _item.modifierGroups) {
      for (final modifier in group.modifiers) {
        if (_chosen[group.id]?.contains(modifier.id) ?? false) {
          total += modifier.priceDeltaMinor;
        }
      }
    }
    return total;
  }

  /// The first add-on group whose choices are out of range, if any.
  FoodModifierGroup? get _incompleteGroup {
    for (final group in _item.modifierGroups) {
      final count = _chosen[group.id]?.length ?? 0;
      if (count < group.minimumChoices) return group;
      if (group.maxSelect > 0 && count > group.maxSelect) return group;
    }
    return null;
  }

  void _toggle(FoodModifierGroup group, FoodModifier modifier) {
    setState(() {
      final chosen = _chosen.putIfAbsent(group.id, () => <String>{});
      if (chosen.contains(modifier.id)) {
        chosen.remove(modifier.id);
      } else if (group.maxSelect == 1) {
        chosen
          ..clear()
          ..add(modifier.id);
      } else if (group.maxSelect == 0 || chosen.length < group.maxSelect) {
        chosen.add(modifier.id);
      }
    });
  }

  Future<bool> _add() async {
    final controller = widget.scope.controller;
    if (controller.cartBusy(CommerceDomain.food) ||
        !widget.storefront.canOrder ||
        !_item.sellability.sellable) {
      return false;
    }
    if (controller.wouldReplaceFoodCart(widget.storefront.branchId)) {
      final replace = await showJourneyConfirm(
        context,
        title: 'Start a new food cart?',
        message:
            'Your cart contains food from another restaurant. Remove those items and add this instead?',
        action: 'Start a new cart',
        destructive: true,
      );
      if (replace != true) return false;
      if (!await controller.clearCart(CommerceDomain.food)) return false;
    }
    final added = await controller.addToCart(
      CommerceDomain.food,
      CartLineRequest(
        itemRef: _item.ref,
        quantity: _quantity,
        variantRef: _variant?.id,
        menuRef: _item.menuRef.isEmpty ? null : _item.menuRef,
        options: [
          for (final entry in _chosen.entries)
            for (final optionRef in entry.value)
              (groupRef: entry.key, optionRef: optionRef, quantity: 1),
        ],
      ),
    );
    return added;
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.scope.controller;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final incomplete = _incompleteGroup;
        final busy = controller.cartBusy(CommerceDomain.food);
        final open = widget.storefront.canOrder && _item.sellability.sellable;
        return ProductPage(
          photos: _item.mediaRefs,
          label: _item.name,
          actions: [
            CommerceCartAction(
              scope: widget.scope,
              domain: CommerceDomain.food,
            ),
          ],
          bottom: ProductAddBar(
            label: !open
                ? 'Unavailable'
                : incomplete == null
                ? 'Add to cart'
                : 'Choose ${incomplete.name}',
            total: incomplete == null && open
                ? money(_unitPrice * _quantity)
                : null,
            quantity: _quantity,
            onQuantity: busy || !open
                ? null
                : (v) => setState(() => _quantity = v),
            busy: busy,
            onAdd: incomplete == null && !busy && open ? _add : null,
          ),
          children: [
            ProductHeader(
              brand: widget.storefront.displayName,
              name: _item.name,
              price: money(_unitPrice),
              tag: open ? null : 'Unavailable',
              tagColor: Theme.of(context).colorScheme.error,
            ),
            if (_item.description.isNotEmpty) ...[
              const SizedBox(height: 16),
              ProductReadMore(_item.description),
            ],
            if (_item.prepMaxMinutes > 0 || _item.dietaryCodes.isNotEmpty) ...[
              const SizedBox(height: 18),
              ProductFacts([
                if (_item.prepMaxMinutes > 0)
                  (
                    Icons.schedule_rounded,
                    'Ready in',
                    '${_item.prepMinMinutes}–${_item.prepMaxMinutes} min',
                  ),
                if (_item.dietaryCodes.isNotEmpty)
                  (
                    Icons.eco_outlined,
                    'Diet',
                    _item.dietaryCodes
                        .map((c) => c.replaceAll('_', ' ').toLowerCase())
                        .join(', '),
                  ),
              ]),
            ],
            if (_item.allergenCodes.isNotEmpty) ...[
              const SizedBox(height: 14),
              JourneyNotice(
                'Contains ${_item.allergenCodes.map((c) => c.replaceAll('_', ' ').toLowerCase()).join(', ')}.',
                title: 'Allergen information',
                tone: JourneyTone.warning,
              ),
            ],
            if (_item.variants.length > 1) ...[
              const ProductSection('Choose a size', note: 'Required'),
              for (final variant in _item.variants)
                ProductOptionCard(
                  title: variant.name,
                  trailing: money(_item.unitPriceFor(variant)),
                  selected: _variant == variant,
                  enabled: !busy,
                  onTap: () => setState(() => _variant = variant),
                ),
            ],
            for (final group in _item.modifierGroups) ...[
              ProductSection(group.name, note: _groupRule(group)),
              if (group.description.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    group.description,
                    style: TextStyle(
                      fontSize: 14,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              for (final modifier in group.modifiers)
                ProductOptionCard(
                  title: modifier.name,
                  trailing: modifier.priceDeltaMinor == 0
                      ? 'Included'
                      : '+${money(modifier.priceDeltaMinor)}',
                  selected: _chosen[group.id]?.contains(modifier.id) ?? false,
                  radio: group.maxSelect == 1,
                  enabled: !busy,
                  onTap: () => _toggle(group, modifier),
                ),
            ],
            if (controller.cartError != null) ...[
              const SizedBox(height: 12),
              InlineError(controller.cartError!),
            ],
          ],
        );
      },
    );
  }

  String _groupRule(FoodModifierGroup group) {
    final min = group.minimumChoices;
    final max = group.maxSelect;
    if (min > 0 && max == min) return 'Choose $min · Required';
    if (min > 0 && max > min) return 'Choose $min–$max · Required';
    if (min > 0) return 'At least $min · Required';
    if (max > 0) return 'Up to $max · Optional';
    return 'Optional';
  }
}
