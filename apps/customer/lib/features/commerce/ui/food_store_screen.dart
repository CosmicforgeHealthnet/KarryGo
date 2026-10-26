import 'package:flutter/material.dart';

import '../../../shared/widgets/figma_customer_widgets.dart';
import '../models/cart.dart';
import '../models/catalogue.dart';
import '../models/storefront.dart';
import 'cart_screen.dart';
import 'commerce_scope.dart';
import 'widgets/commerce_widgets.dart';

const _capabilityLabels = {'RESTAURANT': 'Restaurant menu', 'FAST_FOOD': 'Fast food'};

/// A restaurant's menu.
class FoodStoreScreen extends StatefulWidget {
  const FoodStoreScreen({super.key, required this.scope, required this.storefront});

  final CommerceScope scope;
  final Storefront storefront;

  @override
  State<FoodStoreScreen> createState() => _FoodStoreScreenState();
}

class _FoodStoreScreenState extends State<FoodStoreScreen> {
  late String _capability = widget.storefront.capabilities.isNotEmpty
      ? widget.storefront.capabilities.first
      : 'RESTAURANT';
  late Future<FoodCatalogue> _catalogue = _load();

  Future<FoodCatalogue> _load() async {
    final token = widget.scope.controller.accessToken();
    if (token == null) throw 'Please sign in again.';
    return widget.scope.controller.api.getFoodCatalogue(
      accessToken: token,
      branchId: widget.storefront.branchId,
      capability: _capability,
    );
  }

  void _reload() => setState(() => _catalogue = _load());

  Future<void> _openItem(FoodItem item) async {
    final added = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => FoodItemSheet(scope: widget.scope, storefront: widget.storefront, item: item),
    );
    if (added == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${item.name} added to your cart')));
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
          backgroundColor: CustomerFigmaColors.surface,
          appBar: commerceAppBar(context, store.displayName),
          bottomNavigationBar: cartHere
              ? CartBar(
                  itemCount: cart.itemCount,
                  totalMinor: cart.estimatedSubtotalMinor,
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => CartScreen(scope: widget.scope, domain: CommerceDomain.food),
                  )),
                )
              : null,
          body: FutureBuilder<FoodCatalogue>(
            future: _catalogue,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) return const CommerceMessage.loading();
              if (snapshot.hasError) {
                return CommerceMessage(
                  icon: Icons.restaurant_menu,
                  title: 'Could not load the menu',
                  body: snapshot.error.toString(),
                  actionLabel: 'Try again',
                  onAction: _reload,
                );
              }
              final catalogue = snapshot.data!;
              return ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  _StoreHeader(storefront: store, trust: catalogue.trust),
                  if (store.capabilities.length > 1) ...[
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final capability in store.capabilities)
                          ChoiceChip(
                            label: Text(_capabilityLabels[capability] ?? capability),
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
                    const CommerceMessage(
                      icon: Icons.no_food_outlined,
                      title: 'Nothing on the menu right now',
                      body: 'Check back later.',
                    ),
                  for (final menu in catalogue.menus)
                    for (final section in menu.sections)
                      if (section.items.isNotEmpty) ...[
                        CommerceSectionTitle(section.name.isNotEmpty ? section.name : menu.name),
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
  Widget build(BuildContext context) {
    final verified = trust.where((fact) => fact.verified).length;
    return CommerceCard(
      child: Row(
        children: [
          CommerceImage(refs: storefront.mediaRefs, size: 72),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(storefront.displayName, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                if (storefront.description.isNotEmpty)
                  Text(storefront.description, style: const TextStyle(color: CustomerFigmaColors.muted)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    StatusPill(storefront.canOrder ? 'Open now' : 'Not taking orders',
                        tone: storefront.canOrder ? PillTone.good : PillTone.bad),
                    if (verified > 0) const StatusPill('Verified', tone: PillTone.good),
                    StatusPill(storefront.distanceLabel),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FoodItemTile extends StatelessWidget {
  const _FoodItemTile({required this.item, required this.enabled, required this.onTap});

  final FoodItem item;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Opacity(
        opacity: enabled ? 1 : 0.5,
        child: CommerceCard(
          onTap: enabled ? onTap : null,
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                    if (item.description.isNotEmpty)
                      Text(item.description, maxLines: 2, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: CustomerFigmaColors.muted, fontSize: 13)),
                    const SizedBox(height: 6),
                    Text(item.priceMinor == null ? '' : money(item.priceMinor!),
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    if (!item.sellability.sellable)
                      const Text('Unavailable', style: TextStyle(color: Color(0xFFC62828), fontSize: 12)),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              CommerceImage(refs: item.mediaRefs, size: 72, icon: Icons.fastfood_outlined),
            ],
          ),
        ),
      ),
    );
  }
}

/// Choose size, add-ons and quantity for one dish, then add it to the cart.
class FoodItemSheet extends StatefulWidget {
  const FoodItemSheet({super.key, required this.scope, required this.storefront, required this.item});

  final CommerceScope scope;
  final Storefront storefront;
  final FoodItem item;

  @override
  State<FoodItemSheet> createState() => _FoodItemSheetState();
}

class _FoodItemSheetState extends State<FoodItemSheet> {
  late FoodVariant? _variant = widget.item.variants.isEmpty ? null : widget.item.variants.first;
  final Map<String, Set<String>> _chosen = {};
  int _quantity = 1;

  FoodItem get _item => widget.item;

  int get _unitPrice {
    var total = _item.unitPriceFor(_variant);
    for (final group in _item.modifierGroups) {
      for (final modifier in group.modifiers) {
        if (_chosen[group.id]?.contains(modifier.id) ?? false) total += modifier.priceDeltaMinor;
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

  Future<void> _add() async {
    final controller = widget.scope.controller;
    if (controller.wouldReplaceFoodCart(widget.storefront.branchId)) {
      final replace = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Start a new cart?'),
          content: const Text('Your cart has food from another restaurant. Clear it and add this instead?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep my cart')),
            TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Start new cart')),
          ],
        ),
      );
      if (replace != true) return;
      if (!await controller.clearCart(CommerceDomain.food)) return;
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
            for (final optionRef in entry.value) (groupRef: entry.key, optionRef: optionRef, quantity: 1),
        ],
      ),
    );
    if (added && mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.scope.controller;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final incomplete = _incompleteGroup;
        final busy = controller.cartBusy(CommerceDomain.food);
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                    children: [
                      Text(_item.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                      if (_item.description.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(_item.description, style: const TextStyle(color: CustomerFigmaColors.muted)),
                      ],
                      if (_item.prepMaxMinutes > 0)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text('Ready in about ${_item.prepMinMinutes}-${_item.prepMaxMinutes} min',
                              style: const TextStyle(color: CustomerFigmaColors.muted, fontSize: 13)),
                        ),
                      if (_item.allergenCodes.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text('Contains: ${_item.allergenCodes.join(', ').toLowerCase()}',
                              style: const TextStyle(fontSize: 13)),
                        ),
                      if (_item.variants.length > 1) ...[
                        const CommerceSectionTitle('Choose a size'),
                        ChoiceList<FoodVariant>(
                          options: _item.variants,
                          selected: _variant,
                          onChanged: (variant) => setState(() => _variant = variant),
                          title: (variant) => variant.name,
                          trailing: (variant) => Text(money(_item.unitPriceFor(variant))),
                        ),
                      ],
                      for (final group in _item.modifierGroups) ...[
                        CommerceSectionTitle(group.name),
                        Text(
                          _groupRule(group),
                          style: const TextStyle(color: CustomerFigmaColors.muted, fontSize: 13),
                        ),
                        for (final modifier in group.modifiers)
                          CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            controlAffinity: ListTileControlAffinity.leading,
                            value: _chosen[group.id]?.contains(modifier.id) ?? false,
                            onChanged: (_) => _toggle(group, modifier),
                            title: Text(modifier.name),
                            secondary: Text(modifier.priceDeltaMinor == 0 ? 'Free' : '+${money(modifier.priceDeltaMinor)}'),
                          ),
                      ],
                      const SizedBox(height: 16),
                      Center(
                        child: QuantityStepper(value: _quantity, onChanged: (v) => setState(() => _quantity = v)),
                      ),
                      if (controller.cartError != null) InlineError(controller.cartError!),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                  child: FigmaPrimaryButton(
                    label: incomplete == null
                        ? 'Add to cart  ${money(_unitPrice * _quantity)}'
                        : 'Choose ${incomplete.name}',
                    isLoading: busy,
                    onPressed: incomplete == null && !busy ? _add : null,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  String _groupRule(FoodModifierGroup group) {
    final min = group.minimumChoices;
    final max = group.maxSelect;
    if (min > 0 && max == min) return 'Choose $min (required)';
    if (min > 0 && max > min) return 'Choose $min to $max (required)';
    if (min > 0) return 'Choose at least $min (required)';
    if (max > 0) return 'Optional, up to $max';
    return 'Optional';
  }
}
