import '../../../shared/design/customer_colors.dart';
import 'cart_access.dart';
import 'product_page.dart';
import '../../../shared/design/customer_journey.dart';
import 'widgets/catalogue_product_card.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../../../shared/widgets/figma_customer_widgets.dart';
import '../models/cart.dart';
import '../models/catalogue.dart';
import '../models/storefront.dart';
import 'cart_screen.dart';
import 'commerce_scope.dart';
import 'widgets/commerce_widgets.dart';
import '../../../shared/trip/tracking_layout.dart';

/// A shop's catalogue, filterable by category and searchable.
class ShopStoreScreen extends StatefulWidget {
  const ShopStoreScreen({
    super.key,
    required this.scope,
    required this.storefront,
    this.initialQuery,
  });

  final CommerceScope scope;
  final Storefront storefront;
  final String? initialQuery;

  @override
  State<ShopStoreScreen> createState() => _ShopStoreScreenState();
}

class _ShopStoreScreenState extends State<ShopStoreScreen> {
  late final _search = TextEditingController(text: widget.initialQuery);
  List<({String ref, String name})> _categories = const [];
  String? _category;
  List<ShopItem> _items = const [];
  bool _hasMore = false;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  Timer? _debounce;
  int _requestGeneration = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool more = false}) async {
    if (more && (_loading || _loadingMore || !_hasMore)) return;
    final generation = more ? _requestGeneration : ++_requestGeneration;
    final token = widget.scope.controller.accessToken();
    if (token == null) return;
    setState(() {
      if (more) {
        _loadingMore = true;
      } else {
        _loading = true;
        _loadingMore = false;
      }
      _error = null;
    });
    try {
      final page = await widget.scope.controller.api.getShopCatalogue(
        accessToken: token,
        branchId: widget.storefront.branchId,
        query: _search.text.trim(),
        categoryId: _category,
        offset: more ? _items.length : 0,
      );
      if (!mounted || generation != _requestGeneration) return;
      setState(() {
        final items = more ? [..._items, ...page.items] : [...page.items];
        // What can be bought comes first; out-of-stock items stay visible,
        // labelled, at the end. The sort keeps the shop's order otherwise.
        _items = [
          ...items.where((item) => item.canBuy),
          ...items.where((item) => !item.canBuy),
        ];
        _hasMore = page.hasMore;
        if (_category == null && _search.text.trim().isEmpty && !more) {
          _categories = page.categories;
        }
      });
    } catch (error) {
      if (mounted && generation == _requestGeneration) {
        setState(() => _error = error.toString());
      }
    } finally {
      if (mounted && generation == _requestGeneration) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  void _onSearch(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), _load);
  }

  /// One tile per product: its first size that can be bought, or else its
  /// first size. The other sizes are chosen in the product sheet.
  List<ShopItem> get _products {
    final seen = <String, int>{};
    final out = <ShopItem>[];
    for (final item in _items) {
      final at = seen[item.productRef];
      if (at == null) {
        seen[item.productRef] = out.length;
        out.add(item);
      } else if (!out[at].canBuy && item.canBuy) {
        out[at] = item;
      }
    }
    return out;
  }

  /// Every variant of the tapped product, so the sheet can offer them all.
  List<ShopItem> _variantsOf(ShopItem item) => _items
      .where((other) => other.productRef == item.productRef)
      .toList(growable: false);

  Future<void> _openItem(ShopItem item) async {
    final added = await openProductPage(
      context,
      ShopProductSheet(
        scope: widget.scope,
        initial: item,
        variants: _variantsOf(item),
      ),
    );
    if (added && mounted) {
      showJourneyToast(context, '${item.productName} added to your cart.');
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.scope.controller;
    final store = widget.storefront;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final cart = controller.cart(CommerceDomain.shop);
        return Scaffold(
          backgroundColor: customerColor(
            context,
            CustomerFigmaColors.surface,
            role: CustomerColorRole.surface,
          ),
          appBar: commerceAppBar(
            context,
            store.displayName,
            actions: [
              CommerceCartAction(
                scope: widget.scope,
                domain: CommerceDomain.shop,
              ),
            ],
          ),
          bottomNavigationBar: CartBar(
            itemCount: cart?.itemCount ?? 0,
            totalMinor: cart?.estimatedSubtotalMinor ?? 0,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => CartScreen(
                  scope: widget.scope,
                  domain: CommerceDomain.shop,
                ),
              ),
            ),
          ),
          body: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification.metrics.axis == Axis.vertical &&
                  _hasMore &&
                  !_loadingMore &&
                  notification.metrics.extentAfter < 300) {
                _load(more: true);
              }
              return false;
            },
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (!store.canOrder)
                  const InlineError(
                    'This shop is not taking orders right now. You can still browse.',
                    tone: JourneyTone.warning,
                  ),
                const SizedBox(height: 8),
                TextField(
                  controller: _search,
                  onChanged: _onSearch,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Search this shop',
                    prefixIcon: const Icon(Icons.search),
                    filled: true,
                    fillColor: customerColor(
                      context,
                      Colors.white,
                      role: CustomerColorRole.surface,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(28),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                if (_categories.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 40,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: const Text('All'),
                            selected: _category == null,
                            onSelected: (_) {
                              _category = null;
                              _load();
                            },
                          ),
                        ),
                        for (final category in _categories)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text(category.name),
                              selected: _category == category.ref,
                              onSelected: (_) {
                                _category = category.ref;
                                _load();
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                if (_loading)
                  const Padding(
                    padding: EdgeInsets.all(40),
                    child: CommerceMessage.loading(),
                  )
                else if (_error != null)
                  CommerceMessage(
                    icon: Icons.wifi_off_rounded,
                    title: 'Could not load this shop',
                    body: _error,
                    actionLabel: 'Try again',
                    onAction: _load,
                  )
                else if (_items.isEmpty)
                  const CommerceMessage(
                    icon: Icons.search_off,
                    title: 'No products found',
                  )
                else
                  LayoutBuilder(
                    builder: (context, box) {
                      final scale =
                          MediaQuery.textScalerOf(context).scale(16) / 16;
                      final columns = box.maxWidth < 340 || scale > 1.4 ? 1 : 2;
                      return GridView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: _products.length,
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: columns,
                          mainAxisExtent: scale > 1.4 ? 260 + scale * 100 : 292,
                          crossAxisSpacing: 18,
                          mainAxisSpacing: 24,
                        ),
                        itemBuilder: (context, index) {
                          final item = _products[index];
                          return _ShopItemTile(
                            sizes: _variantsOf(item),
                            item: item,
                            enabled: store.canOrder && item.canBuy,
                            onTap: () => _openItem(item),
                          );
                        },
                      );
                    },
                  ),
                if (_loadingMore)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: CommerceMessage.loading(),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ShopItemTile extends StatelessWidget {
  const _ShopItemTile({
    required this.item,
    required this.sizes,
    required this.enabled,
    required this.onTap,
  });
  final ShopItem item;
  final List<ShopItem> sizes;
  final bool enabled;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => CatalogueProductCard(
    title: item.productName,
    images: item.mediaRefs,
    description: [
      item.brand,
      if (sizes.length > 1) '${sizes.length} sizes' else item.variantName,
    ].where((p) => p.isNotEmpty).join(' \u00b7 '),
    price: _price,
    enabled: enabled,
    onTap: onTap,
    status: sizes.every((s) => s.stockState == 'UNAVAILABLE')
        ? 'Out of stock'
        : switch (item.stockState) {
            'PREORDER' => 'Pre-order',
            'BACKORDER' => 'Back-order',
            _ when sizes.length == 1 && item.onlyLeft != null =>
              'Only ${item.onlyLeft} left',
            _ => null,
          },
  );

  /// One size: its price. Several: the cheapest, as "From".
  String get _price {
    final prices = [
      for (final s in sizes)
        if (s.startingPriceMinor != null) s.startingPriceMinor!,
    ];
    if (prices.isEmpty) return 'Choose a size';
    final low = prices.reduce((a, b) => a < b ? a : b);
    final measured = sizes.any((s) => s.sellUnits.any((u) => u.isMeasured));
    return prices.length > 1 || item.sellUnits.length > 1 || measured
        ? 'From ${money(low)}'
        : money(low);
  }
}

const _substitutionChoices = {
  'EXACT_ONLY': 'Keep this exact item',
  'VENDOR_SUGGEST_AND_APPROVE': 'Ask me about a replacement',
  'CONTACT_FIRST': 'Contact me first',
  'AUTO_REFUND': 'Refund me',
};

/// Choose variant, pack size, amount and replacement preference.
class ShopProductSheet extends StatefulWidget {
  const ShopProductSheet({
    super.key,
    required this.scope,
    required this.initial,
    required this.variants,
  });

  final CommerceScope scope;
  final ShopItem initial;
  final List<ShopItem> variants;

  @override
  State<ShopProductSheet> createState() => _ShopProductSheetState();
}

class _ShopProductSheetState extends State<ShopProductSheet> {
  late ShopItem _item = widget.initial;
  late ShopSellUnit? _unit = widget.initial.sellUnits.firstOrNull;
  late int _quantity = _unit?.minimumOrderQuantity ?? 1;
  final _measure = TextEditingController();
  String _substitution = 'EXACT_ONLY';

  void _selectVariant(ShopItem item) => setState(() {
    _item = item;
    _unit = item.sellUnits.firstOrNull;
    _quantity = _unit?.minimumOrderQuantity ?? 1;
  });

  void _selectUnit(ShopSellUnit unit) => setState(() {
    _unit = unit;
    _quantity = unit.minimumOrderQuantity;
  });

  int? get _measureValue => int.tryParse(_measure.text.trim());

  bool get _ready {
    final unit = _unit;
    if (unit == null || !_item.canBuy || _full(unit)) return false;
    if (unit.isMeasured && (_measureValue == null || _measureValue! <= 0)) {
      return false;
    }
    return true;
  }

  Future<bool> _add() async {
    final unit = _unit!;
    final added = await widget.scope.controller.addToCart(
      CommerceDomain.shop,
      CartLineRequest(
        itemRef: _item.productRef,
        quantity: _quantity,
        variantRef: _item.variantRef,
        listingRef: _item.listingRef,
        sellUnitRef: unit.id,
        requestedMeasureRef: unit.isMeasured ? unit.measureRef : null,
        expectedMeasureQuantity: unit.isMeasured ? _measureValue : null,
        substitutionPolicy: _substitution,
      ),
    );
    return added;
  }

  @override
  void dispose() {
    _measure.dispose();
    super.dispose();
  }

  /// The most this customer can add: the shop's limit and what is left.
  int _maxFor(ShopSellUnit unit) {
    var max = _item.onlyLeft ?? 100000;
    final limit = unit.maximumOrderQuantity;
    if (limit != null && limit < max) max = limit;
    // What is already in the cart counts toward both.
    final inCart =
        (widget.scope.controller.cart(CommerceDomain.shop)?.items ?? const [])
            .where(
              (i) =>
                  i.listingRef == _item.listingRef && i.sellUnitRef == unit.id,
            )
            .fold(0, (t, i) => t + i.quantity);
    max -= inCart;
    return max < unit.minimumOrderQuantity ? unit.minimumOrderQuantity : max;
  }

  /// True when the cart already holds all this customer may have.
  bool _full(ShopSellUnit unit) {
    final left = _item.onlyLeft;
    final limit = unit.maximumOrderQuantity;
    if (left == null && limit == null) return false;
    final inCart =
        (widget.scope.controller.cart(CommerceDomain.shop)?.items ?? const [])
            .where(
              (i) =>
                  i.listingRef == _item.listingRef && i.sellUnitRef == unit.id,
            )
            .fold(0, (t, i) => t + i.quantity);
    final cap = [?left, ?limit].reduce((a, b) => a < b ? a : b);
    return inCart + unit.minimumOrderQuantity > cap;
  }

  /// The stock tag and its colour.
  (String, Color) _stock(BuildContext context) => !_item.canBuy
      ? ('Sold out', Theme.of(context).colorScheme.error)
      : switch (_item.stockState) {
          'PREORDER' => ('Pre-order', const Color(0xFFB7791F)),
          'BACKORDER' => ('Back-order', const Color(0xFFB7791F)),
          _ when _item.onlyLeft != null => (
            'Only ${_item.onlyLeft} left',
            const Color(0xFFB7791F),
          ),
          _ => ('In stock', const Color(0xFF009595)),
        };

  @override
  Widget build(BuildContext context) {
    final controller = widget.scope.controller;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final unit = _unit;
        final busy = controller.cartBusy(CommerceDomain.shop);
        final price = unit?.retailPriceMinor ?? _item.startingPriceMinor;
        final measured = unit?.isMeasured ?? false;
        final full = unit != null && _full(unit);
        final (tag, tagColor) = _stock(context);
        final best = unit == null || measured || unit.priceBreaks.isEmpty
            ? null
            : unit.priceBreaks.last;
        final base = unit?.retailPriceMinor;
        final save = best != null && base != null && best.unitPriceMinor < base
            ? 'Save ${money(base - best.unitPriceMinor)} each when you buy ${best.minQuantity}+'
            : null;
        final facts = <(IconData, String, String)>[
          if (_item.variantName.isNotEmpty)
            (Icons.straighten_rounded, 'Size', _item.variantName),
          if (unit != null &&
              unit.displayName.isNotEmpty &&
              unit.displayName.toLowerCase() != _item.productName.toLowerCase())
            (Icons.inventory_2_outlined, 'Sold as', unit.displayName),
          if (_storage(_item.temperatureZone) case final zone?)
            (Icons.ac_unit_rounded, 'Storage', zone),
          if (unit?.maximumOrderQuantity != null)
            (
              Icons.shopping_basket_outlined,
              'Limit',
              'Up to ${unit!.maximumOrderQuantity} per order',
            ),
          if (unit != null && unit.minimumOrderQuantity > 1)
            (
              Icons.add_shopping_cart_rounded,
              'Minimum',
              '${unit.minimumOrderQuantity} per order',
            ),
          if (_item.categoryName.isNotEmpty)
            (Icons.category_outlined, 'Category', _item.categoryName),
        ];
        final total = unit?.unitPriceFor(_quantity);
        return ProductPage(
          photos: _item.mediaRefs,
          label: _item.productName,
          actions: [
            CommerceCartAction(
              scope: widget.scope,
              domain: CommerceDomain.shop,
            ),
          ],
          bottom: ProductAddBar(
            label: !_item.canBuy
                ? 'Unavailable'
                : full
                ? 'All left is in your cart'
                : 'Add to cart',
            total: total == null || measured ? null : money(total * _quantity),
            quantity: _quantity,
            min: unit?.minimumOrderQuantity ?? 1,
            max: unit == null ? 1 : _maxFor(unit),
            step: unit == null || unit.orderMultiple < 1
                ? 1
                : unit.orderMultiple,
            onQuantity: unit != null && _item.canBuy && !full
                ? (v) => setState(() => _quantity = v)
                : null,
            busy: busy,
            onAdd: _ready && !busy ? _add : null,
          ),
          children: [
            ProductHeader(
              brand: _item.brand,
              name: _item.productName,
              price: price == null
                  ? 'Choose a size'
                  : '${measured ? 'From ' : ''}${money(price)}',
              priceNote:
                  unit != null &&
                      unit.displayName.isNotEmpty &&
                      unit.displayName.toLowerCase() !=
                          _item.productName.toLowerCase()
                  ? 'per ${unit.displayName}'
                  : null,
              tag: tag,
              tagColor: tagColor,
              hint: save,
            ),
            if (widget.variants.length > 1) ...[
              const ProductSection('Size'),
              for (final variant in widget.variants)
                ProductOptionCard(
                  title: variant.variantName.isNotEmpty
                      ? variant.variantName
                      : 'Standard',
                  subtitle: variant.canBuy ? null : 'Sold out',
                  trailing: variant.startingPriceMinor == null
                      ? null
                      : money(variant.startingPriceMinor!),
                  selected:
                      variant.listingRef == _item.listingRef &&
                      variant.variantRef == _item.variantRef,
                  enabled: variant.canBuy && !busy,
                  onTap: () => _selectVariant(variant),
                ),
            ],
            if (_item.sellUnits.length > 1) ...[
              const ProductSection('Pack size'),
              for (final option in _item.sellUnits)
                ProductOptionCard(
                  title: option.displayName,
                  trailing: option.retailPriceMinor == null
                      ? null
                      : money(option.retailPriceMinor!),
                  selected: option == unit,
                  enabled: !busy,
                  onTap: () => _selectUnit(option),
                ),
            ],
            if (unit != null && unit.isMeasured) ...[
              const ProductSection('How much do you want?'),
              TextField(
                controller: _measure,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: 'Amount',
                  suffixText: unit.measureRef,
                  helperText:
                      'Weighed or counted when picked, so the final price may change slightly.',
                  helperMaxLines: 2,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ],
            if (unit != null && !measured && unit.priceBreaks.isNotEmpty) ...[
              const SizedBox(height: 22),
              _PriceBreaks(
                unit: unit,
                quantity: _quantity,
                max: _maxFor(unit),
                onPick: (q) => setState(() => _quantity = q),
              ),
            ],
            if (_item.description.isNotEmpty) ...[
              const ProductSection('About this product'),
              ProductReadMore(_item.description),
            ],
            if (facts.isNotEmpty) ...[
              const ProductSection('Details'),
              ProductFacts(facts),
            ],
            if (_item.handlingFlags.isNotEmpty) ...[
              const SizedBox(height: 12),
              ProductTags(_item.handlingFlags.map(_readable).toList()),
            ],
            const SizedBox(height: 22),
            _ReplacementRow(
              value: _substitution,
              onChanged: (value) => setState(() => _substitution = value),
            ),
            if (controller.cartError != null) ...[
              const SizedBox(height: 10),
              InlineError(controller.cartError!),
            ],
            const SizedBox(height: 8),
          ],
        );
      },
    );
  }
}

/// "If unavailable: Keep this item ▾" — one line instead of four choices.
class _ReplacementRow extends StatelessWidget {
  const _ReplacementRow({required this.value, required this.onChanged});
  final String value;
  final ValueChanged<String> onChanged;

  Future<void> _choose(BuildContext context) async {
    final colors = Theme.of(context).colorScheme;
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      backgroundColor: trackingMenuColor(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                'If this item is unavailable',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: colors.onSurface,
                ),
              ),
            ),
            for (final entry in _substitutionChoices.entries)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                title: Text(entry.value),
                trailing: entry.key == value
                    ? Icon(Icons.check_rounded, color: colors.primary)
                    : null,
                onTap: () => Navigator.of(sheet).pop(entry.key),
              ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
    if (picked != null) onChanged(picked);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: dark ? const Color(0xFF222927) : const Color(0xFFF3F6F5),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _choose(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Row(
            children: [
              Icon(
                Icons.swap_horiz_rounded,
                size: 20,
                color: colors.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Text(
                'If unavailable',
                style: TextStyle(fontSize: 14, color: colors.onSurfaceVariant),
              ),
              const Spacer(),
              Flexible(
                flex: 3,
                child: Text(
                  _substitutionChoices[value] ?? '',
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: colors.onSurface,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.expand_more_rounded,
                size: 20,
                color: colors.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Buy more, pay less": each band as a row, the one the basket reaches
/// highlighted, and a nudge toward the next one. Tap a row to jump to it.
class _PriceBreaks extends StatelessWidget {
  const _PriceBreaks({
    required this.unit,
    required this.quantity,
    required this.max,
    required this.onPick,
  });
  final ShopSellUnit unit;
  final int quantity, max;
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final active = unit.breakFor(quantity);
    final next = unit.priceBreaks
        .where((b) => b.minQuantity > quantity && b.minQuantity <= max)
        .firstOrNull;
    final base = unit.retailPriceMinor;
    return Container(
      decoration: BoxDecoration(
        color: colors.primary.withValues(alpha: dark ? .12 : .06),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: colors.primary.withValues(alpha: .18)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.sell_outlined, size: 18, color: colors.primary),
              const SizedBox(width: 8),
              Text(
                'Buy more, pay less',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: colors.onSurface,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final b in unit.priceBreaks)
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: b.minQuantity <= max ? () => onPick(b.minQuantity) : null,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: identical(b, active)
                      ? colors.primary
                      : colors.surface.withValues(alpha: dark ? .4 : .9),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        b.maxQuantity == null
                            ? 'Buy ${b.minQuantity} or more'
                            : 'Buy ${b.minQuantity}\u2013${b.maxQuantity}',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: identical(b, active)
                              ? colors.onPrimary
                              : colors.onSurface,
                        ),
                      ),
                    ),
                    Text(
                      '${money(b.unitPriceMinor)} each',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: identical(b, active)
                            ? colors.onPrimary
                            : colors.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (next != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 2, 2, 6),
              child: Text(
                base == null
                    ? 'Add ${next.minQuantity - quantity} more to pay ${money(next.unitPriceMinor)} each'
                    : 'Add ${next.minQuantity - quantity} more and save ${money(base - next.unitPriceMinor)} on each',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: colors.onSurfaceVariant,
                ),
              ),
            )
          else if (active != null && base != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 2, 2, 6),
              child: Text(
                'You save ${money((base - active.unitPriceMinor) * quantity)}',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: colors.primary,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

String _readable(String code) {
  final t = code.replaceAll('_', ' ').toLowerCase();
  return t.isEmpty ? t : t[0].toUpperCase() + t.substring(1);
}

String? _storage(String zone) => switch (zone) {
  'CHILLED' => 'Keep chilled',
  'FROZEN' => 'Keep frozen',
  'AMBIENT' => 'Room temperature',
  _ => null,
};
