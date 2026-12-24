import 'json_read.dart';

/// A verification fact the platform publishes about a vendor.
class TrustFact {
  const TrustFact({required this.dimension, required this.status});

  factory TrustFact.fromJson(Map<String, dynamic> json) => TrustFact(
    dimension: readString(json, 'dimension'),
    status: readString(json, 'status'),
  );

  final String dimension;
  final String status;

  bool get verified => status == 'VERIFIED';
}

List<TrustFact> _trust(Map<String, dynamic> json) =>
    readMaps(json, 'trust').map(TrustFact.fromJson).toList(growable: false);

class Sellability {
  const Sellability({required this.sellable, required this.reasonCode});

  factory Sellability.fromJson(Map<String, dynamic> json) => Sellability(
    sellable: readBool(json, 'sellable'),
    reasonCode: readString(json, 'reason_code'),
  );

  final bool sellable;
  final String reasonCode;
}

// --- Food -------------------------------------------------------------------

class FoodVariant {
  const FoodVariant({
    required this.id,
    required this.name,
    required this.priceOverrideMinor,
    required this.inheritsBasePrice,
  });

  factory FoodVariant.fromJson(Map<String, dynamic> json) => FoodVariant(
    id: readString(json, 'id'),
    name: readString(json, 'name'),
    priceOverrideMinor: readOptionalInt(json, 'price_override_minor'),
    inheritsBasePrice: readBool(json, 'inherits_base_price'),
  );

  final String id;
  final String name;
  final int? priceOverrideMinor;
  final bool inheritsBasePrice;
}

class FoodModifier {
  const FoodModifier({
    required this.id,
    required this.name,
    required this.priceDeltaMinor,
  });

  factory FoodModifier.fromJson(Map<String, dynamic> json) => FoodModifier(
    id: readString(json, 'id'),
    name: readString(json, 'name'),
    priceDeltaMinor: readInt(json, 'price_delta_minor'),
  );

  final String id;
  final String name;
  final int priceDeltaMinor;
}

class FoodModifierGroup {
  const FoodModifierGroup({
    required this.id,
    required this.name,
    required this.description,
    required this.minSelect,
    required this.maxSelect,
    required this.required,
    required this.modifiers,
  });

  factory FoodModifierGroup.fromJson(Map<String, dynamic> json) {
    final group = readMap(json, 'group');
    return FoodModifierGroup(
      id: readString(group, 'id'),
      name: readString(group, 'name'),
      description: readString(group, 'description'),
      minSelect: readInt(group, 'min_select'),
      maxSelect: readInt(group, 'max_select'),
      required: readBool(group, 'required'),
      modifiers: readMaps(
        json,
        'modifiers',
      ).map(FoodModifier.fromJson).toList(growable: false),
    );
  }

  final String id;
  final String name;
  final String description;
  final int minSelect;
  final int maxSelect;
  final bool required;
  final List<FoodModifier> modifiers;

  /// The fewest choices the customer must make in this group.
  int get minimumChoices => required && minSelect < 1 ? 1 : minSelect;
}

class FoodItem {
  const FoodItem({
    required this.ref,
    required this.menuRef,
    required this.name,
    required this.description,
    required this.mediaRefs,
    required this.dietaryCodes,
    required this.allergenCodes,
    required this.priceMinor,
    required this.currency,
    required this.variants,
    required this.modifierGroups,
    required this.sellability,
    required this.prepMinMinutes,
    required this.prepMaxMinutes,
  });

  factory FoodItem.fromJson(Map<String, dynamic> json, String menuRef) {
    final price = readMap(json, 'price');
    return FoodItem(
      ref: readString(json, 'ref'),
      menuRef: menuRef,
      name: readString(json, 'name'),
      description: readString(json, 'description'),
      mediaRefs: readMediaRefs(json),
      dietaryCodes: readStrings(json, 'dietary_codes'),
      allergenCodes: readStrings(json, 'allergen_codes'),
      priceMinor: readOptionalInt(price, 'effective_unit_price_minor'),
      currency: readString(price, 'currency'),
      variants: readMaps(
        json,
        'variants',
      ).map(FoodVariant.fromJson).toList(growable: false),
      modifierGroups: readMaps(
        json,
        'modifier_groups',
      ).map(FoodModifierGroup.fromJson).toList(growable: false),
      sellability: Sellability.fromJson(readMap(json, 'sellability')),
      prepMinMinutes: readInt(json, 'prep_min_minutes'),
      prepMaxMinutes: readInt(json, 'prep_max_minutes'),
    );
  }

  final String ref;
  final String menuRef;
  final String name;
  final String description;
  final List<String> mediaRefs;
  final List<String> dietaryCodes;
  final List<String> allergenCodes;
  final int? priceMinor;
  final String currency;
  final List<FoodVariant> variants;
  final List<FoodModifierGroup> modifierGroups;
  final Sellability sellability;
  final int prepMinMinutes;
  final int prepMaxMinutes;

  /// Unit price for a chosen variant, before add-ons.
  int unitPriceFor(FoodVariant? variant) {
    if (variant != null &&
        !variant.inheritsBasePrice &&
        variant.priceOverrideMinor != null) {
      return variant.priceOverrideMinor!;
    }
    return priceMinor ?? 0;
  }
}

class FoodMenuSection {
  const FoodMenuSection({
    required this.ref,
    required this.name,
    required this.items,
  });

  final String ref;
  final String name;
  final List<FoodItem> items;
}

class FoodMenu {
  const FoodMenu({
    required this.ref,
    required this.name,
    required this.sections,
  });

  factory FoodMenu.fromJson(Map<String, dynamic> json) {
    final ref = readString(json, 'ref');
    return FoodMenu(
      ref: ref,
      name: readString(json, 'name'),
      sections: readMaps(json, 'sections')
          .map(
            (section) => FoodMenuSection(
              ref: readString(section, 'ref'),
              name: readString(section, 'name'),
              items: readMaps(section, 'items')
                  .map((item) => FoodItem.fromJson(item, ref))
                  .toList(growable: false),
            ),
          )
          .toList(growable: false),
    );
  }

  final String ref;
  final String name;
  final List<FoodMenuSection> sections;
}

class FoodCatalogue {
  const FoodCatalogue({
    required this.branchRef,
    required this.capability,
    required this.menus,
    required this.trust,
    required this.hasMore,
  });

  factory FoodCatalogue.fromJson(Map<String, dynamic> json) => FoodCatalogue(
    branchRef: readString(json, 'branch_ref'),
    capability: readString(json, 'capability'),
    menus: readMaps(
      json,
      'menus',
    ).map(FoodMenu.fromJson).toList(growable: false),
    trust: _trust(json),
    hasMore: readBool(readMap(json, 'pagination'), 'has_more'),
  );

  final String branchRef;
  final String capability;
  final List<FoodMenu> menus;
  final List<TrustFact> trust;
  final bool hasMore;

  bool get isEmpty =>
      menus.every((menu) => menu.sections.every((s) => s.items.isEmpty));
}

// --- Shop -------------------------------------------------------------------

class ShopSellUnit {
  const ShopSellUnit({
    required this.id,
    required this.displayName,
    required this.measureRef,
    required this.measurementMode,
    required this.retailEnabled,
    required this.retailPriceMinor,
    required this.minimumOrderQuantity,
    required this.orderMultiple,
    this.maximumOrderQuantity,
    this.priceBreaks = const [],
  });

  factory ShopSellUnit.fromJson(Map<String, dynamic> json) => ShopSellUnit(
    id: readString(json, 'id'),
    displayName: readString(json, 'display_name'),
    measureRef: readString(json, 'measure_ref'),
    measurementMode: readString(json, 'measurement_mode'),
    retailEnabled: readBool(json, 'retail_enabled'),
    retailPriceMinor: readOptionalInt(json, 'retail_price_minor'),
    minimumOrderQuantity: readOptionalInt(json, 'minimum_order_quantity') ?? 1,
    orderMultiple: readOptionalInt(json, 'order_multiple') ?? 1,
    maximumOrderQuantity: readOptionalInt(json, 'maximum_order_quantity'),
    priceBreaks: readMaps(
      json,
      'price_breaks',
    ).map(ShopPriceBreak.fromJson).toList(),
  );

  final String id;
  final String displayName;
  final String measureRef;
  final String measurementMode;
  final bool retailEnabled;
  final int? retailPriceMinor;
  final int minimumOrderQuantity;
  final int orderMultiple;

  /// The most one order may hold, when the shop sets a limit.
  final int? maximumOrderQuantity;

  /// "Buy more, pay less each" bands, lowest quantity first.
  final List<ShopPriceBreak> priceBreaks;

  /// The band a quantity reaches, if any.
  ShopPriceBreak? breakFor(int quantity) {
    ShopPriceBreak? best;
    for (final b in priceBreaks) {
      if (quantity >= b.minQuantity &&
          (b.maxQuantity == null || quantity <= b.maxQuantity!) &&
          (retailPriceMinor == null || b.unitPriceMinor < retailPriceMinor!)) {
        best = b;
      }
    }
    return best;
  }

  /// What one costs at this quantity: the band price once reached.
  int? unitPriceFor(int quantity) =>
      breakFor(quantity)?.unitPriceMinor ?? retailPriceMinor;

  /// Weighed or measured goods are priced on the measured amount, so the
  /// customer states how much they expect.
  bool get isMeasured => measurementMode.startsWith('VARIABLE_');
}

class ShopPriceBreak {
  const ShopPriceBreak({
    required this.minQuantity,
    required this.unitPriceMinor,
    this.maxQuantity,
  });

  factory ShopPriceBreak.fromJson(Map<String, dynamic> json) => ShopPriceBreak(
    minQuantity: readOptionalInt(json, 'min_quantity') ?? 1,
    maxQuantity: readOptionalInt(json, 'max_quantity'),
    unitPriceMinor: readOptionalInt(json, 'unit_price_minor') ?? 0,
  );

  final int minQuantity;
  final int? maxQuantity;
  final int unitPriceMinor;
}

class ShopItem {
  const ShopItem({
    required this.categoryRef,
    required this.categoryName,
    required this.productRef,
    this.mediaRefs = const [],
    required this.productName,
    this.description = '',
    required this.brand,
    this.temperatureZone = '',
    required this.variantRef,
    required this.variantName,
    required this.listingRef,
    required this.startingPriceMinor,
    required this.sellable,
    required this.stockState,
    this.onlyLeft,
    required this.sellUnits,
    required this.handlingFlags,
  });

  factory ShopItem.fromJson(Map<String, dynamic> json) {
    final sellability = readMap(json, 'sellability');
    return ShopItem(
      categoryRef: readString(json, 'category_ref'),
      categoryName: readString(json, 'category_name'),
      productRef: readString(json, 'product_ref'),
      mediaRefs: readMediaRefs(json),
      productName: readString(json, 'product_name'),
      description: readString(json, 'description'),
      brand: readString(json, 'brand'),
      temperatureZone: readString(json, 'temperature_zone'),
      variantRef: readString(json, 'variant_ref'),
      variantName: readString(json, 'variant_name'),
      listingRef: readString(json, 'listing_ref'),
      startingPriceMinor: readOptionalInt(json, 'starting_price_minor'),
      sellable: readBool(sellability, 'sellable'),
      stockState: readString(sellability, 'stock_state'),
      onlyLeft: (sellability['only_left'] as num?)?.toInt(),
      sellUnits: readMaps(json, 'sell_units')
          .map(ShopSellUnit.fromJson)
          .where((unit) => unit.retailEnabled)
          .toList(growable: false),
      handlingFlags: readStrings(json, 'handling_flags'),
    );
  }

  final String categoryRef;
  final String categoryName;
  final String productRef;
  final List<String> mediaRefs;
  final String productName;

  /// What the shop wrote about the product.
  final String description;
  final String brand;

  /// How it is kept: AMBIENT, CHILLED or FROZEN.
  final String temperatureZone;
  final String variantRef;
  final String variantName;
  final String listingRef;
  final int? startingPriceMinor;
  final bool sellable;
  final String stockState;

  /// Set only when the shop is running low (5 or fewer); the most a customer
  /// can add to the cart.
  final int? onlyLeft;
  final List<ShopSellUnit> sellUnits;
  final List<String> handlingFlags;

  bool get canBuy => sellable && sellUnits.isNotEmpty;
}

class ShopCatalogue {
  const ShopCatalogue({
    required this.items,
    required this.trust,
    required this.hasMore,
  });

  factory ShopCatalogue.fromJson(Map<String, dynamic> json) => ShopCatalogue(
    items: readMaps(
      json,
      'items',
    ).map(ShopItem.fromJson).toList(growable: false),
    trust: _trust(json),
    hasMore: readBool(json, 'has_more'),
  );

  final List<ShopItem> items;
  final List<TrustFact> trust;
  final bool hasMore;

  /// Categories in first-seen order, for the filter row.
  List<({String ref, String name})> get categories {
    final seen = <String>{};
    final result = <({String ref, String name})>[];
    for (final item in items) {
      if (item.categoryRef.isNotEmpty && seen.add(item.categoryRef)) {
        result.add((ref: item.categoryRef, name: item.categoryName));
      }
    }
    return result;
  }
}

// --- Search -----------------------------------------------------------------

class SearchHit {
  const SearchHit({
    required this.branchRef,
    required this.itemRef,
    required this.name,
    required this.brand,
    required this.priceMinor,
    required this.distanceMeters,
    required this.available,
    this.imageUrls = const [],
  });

  factory SearchHit.fromJson(Map<String, dynamic> json) => SearchHit(
    branchRef: readString(json, 'branch_ref'),
    itemRef:
        readOptionalString(json, 'food_item_ref') ??
        readString(json, 'product_ref'),
    name: readString(json, 'name'),
    brand: readString(json, 'brand'),
    priceMinor: readOptionalInt(json, 'price_minor'),
    distanceMeters: readOptionalInt(json, 'distance_meters'),
    available: !const {
      'UNAVAILABLE',
      'OUT_OF_STOCK',
    }.contains(readString(json, 'availability_status')),
    imageUrls: readStrings(json, 'image_urls'),
  );

  final String branchRef;
  final String itemRef;
  final String name;
  final String brand;
  final int? priceMinor;
  final int? distanceMeters;
  final bool available;

  /// Customer-loadable images (see CommerceMedia); may be empty.
  final List<String> imageUrls;
}
