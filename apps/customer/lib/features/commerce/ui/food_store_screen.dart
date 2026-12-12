import '../../../shared/design/customer_colors.dart';
import 'food/food_design.dart';
import '../../../shared/design/customer_icons.dart';
import 'cart_access.dart';
import '../../../shared/design/customer_journey.dart';
import 'package:flutter/material.dart';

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
    final added = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: customerColor(
        context,
        Colors.white,
        role: CustomerColorRole.surface,
      ),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => FoodItemSheet(
        scope: widget.scope,
        storefront: widget.storefront,
        item: item,
      ),
    );
    if (added == true && mounted) {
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
                            Color(0xFFDEE6DB),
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
                                const Color(0xFFE4F1E8),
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
                                  const Color(0xFFE4F1E8),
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
                              const Color(0xFFE4F1E8),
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

  Future<void> _add() async {
    final controller = widget.scope.controller;
    if (controller.cartBusy(CommerceDomain.food) ||
        !widget.storefront.canOrder ||
        !_item.sellability.sellable) {
      return;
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
            for (final optionRef in entry.value)
              (groupRef: entry.key, optionRef: optionRef, quantity: 1),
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
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.92,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                    children: [
                      if (_item.mediaRefs.isNotEmpty) ...[
                        FoodPhoto(
                          refs: _item.mediaRefs,
                          height: 205,
                          label: _item.name,
                          radius: 22,
                        ),
                        const SizedBox(height: 22),
                      ],
                      Text(
                        _item.name,
                        style: customerTextStyle(
                          context,
                          journeyTitle,
                        ).copyWith(fontSize: 24),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        money(_unitPrice),
                        style: customerTextStyle(
                          context,
                          journeyTitle,
                        ).copyWith(fontSize: 22),
                      ),
                      if (_item.description.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          _item.description,
                          style: TextStyle(
                            color: customerColor(
                              context,
                              CustomerFigmaColors.muted,
                              role: CustomerColorRole.foreground,
                            ),
                          ),
                        ),
                      ],
                      if (_item.prepMaxMinutes > 0)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            'Ready in about ${_item.prepMinMinutes}-${_item.prepMaxMinutes} min',
                            style: TextStyle(
                              color: customerColor(
                                context,
                                CustomerFigmaColors.muted,
                                role: CustomerColorRole.foreground,
                              ),
                              fontSize: 15,
                            ),
                          ),
                        ),
                      if (_item.dietaryCodes.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 14),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final code in _item.dietaryCodes)
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const FoodSymbol('leaf', size: 17),
                                    const SizedBox(width: 5),
                                    Text(
                                      code.replaceAll('_', ' ').toLowerCase(),
                                      style: customerTextStyle(
                                        context,
                                        journeyBody,
                                      ).copyWith(fontSize: 14),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                        ),
                      if (_item.allergenCodes.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 16),
                          child: JourneyNotice(
                            'Contains ${_item.allergenCodes.map((c) => c.replaceAll('_', ' ').toLowerCase()).join(', ')}.',
                            title: 'Allergen information',
                            tone: JourneyTone.warning,
                          ),
                        ),
                      if (_item.variants.length > 1) ...[
                        const CommerceSectionTitle('Choose a size'),
                        for (final variant in _item.variants)
                          FoodOption(
                            title: variant.name,
                            price: money(_item.unitPriceFor(variant)),
                            selected: _variant == variant,
                            radio: true,
                            enabled: !busy,
                            onTap: () => setState(() => _variant = variant),
                          ),
                      ],
                      for (final group in _item.modifierGroups) ...[
                        CommerceSectionTitle(group.name),
                        Text(
                          _groupRule(group),
                          style: TextStyle(
                            color: customerColor(
                              context,
                              CustomerFigmaColors.muted,
                              role: CustomerColorRole.foreground,
                            ),
                            fontSize: 15,
                          ),
                        ),
                        if (group.description.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              group.description,
                              style: customerTextStyle(
                                context,
                                journeyBody,
                              ).copyWith(fontSize: 14),
                            ),
                          ),
                        for (final modifier in group.modifiers)
                          FoodOption(
                            title: modifier.name,
                            price: modifier.priceDeltaMinor == 0
                                ? 'Included'
                                : '+${money(modifier.priceDeltaMinor)}',
                            selected:
                                _chosen[group.id]?.contains(modifier.id) ??
                                false,
                            radio: group.maxSelect == 1,
                            enabled: !busy,
                            onTap: () => _toggle(group, modifier),
                          ),
                      ],
                      const SizedBox(height: 20),
                      if (controller.cartError != null)
                        InlineError(controller.cartError!),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              'Quantity',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                color: customerColor(
                                  context,
                                  journeyInk,
                                  role: CustomerColorRole.foreground,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 24),
                          QuantityStepper(
                            value: _quantity,
                            onChanged: busy
                                ? null
                                : (v) => setState(() => _quantity = v),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      JourneyButton(
                        label: incomplete == null
                            ? 'Add to cart - ${money(_unitPrice * _quantity)}'
                            : 'Choose ${incomplete.name}',
                        busy: busy,
                        onPressed:
                            incomplete == null &&
                                !busy &&
                                widget.storefront.canOrder &&
                                _item.sellability.sellable
                            ? _add
                            : null,
                      ),
                    ],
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
