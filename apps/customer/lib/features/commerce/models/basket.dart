import 'cart.dart';
import 'json_read.dart';

/// How far the optimiser may stray from the item the customer chose.
enum SubstitutionAllowance {
  exactOnly('EXACT_ONLY', 'Same item, same shop'),
  sameProductAnyVendor('SAME_PRODUCT_ANY_VENDOR', 'Same item, any shop'),
  equivalentProduct('EQUIVALENT_PRODUCT', 'Similar items allowed');

  const SubstitutionAllowance(this.wire, this.label);

  final String wire;
  final String label;
}

/// One line of a basket requirement: what to buy and how much of it.
class BasketRequirement {
  const BasketRequirement({
    required this.ref,
    required this.quantity,
    this.productRef = '',
    this.variantRef = '',
    this.listingRef = '',
    this.sellUnitRef = '',
    this.substitution = SubstitutionAllowance.exactOnly,
  });

  factory BasketRequirement.fromCartItem(CartItem item) => BasketRequirement(
    ref: item.id,
    quantity: item.quantity,
    productRef: item.itemRef,
    variantRef: item.variantRef,
    listingRef: item.listingRef,
    sellUnitRef: item.sellUnitRef,
  );

  factory BasketRequirement.fromJson(Map<String, dynamic> json) =>
      BasketRequirement(
        ref: readString(json, 'ref'),
        quantity: readInt(json, 'quantity'),
        productRef: readString(json, 'product_ref'),
        variantRef: readString(json, 'variant_ref'),
        listingRef: readString(json, 'listing_ref'),
        sellUnitRef: readString(json, 'sell_unit_ref'),
        substitution: SubstitutionAllowance.values.firstWhere(
          (a) => a.wire == readString(json, 'substitution'),
          orElse: () => SubstitutionAllowance.exactOnly,
        ),
      );

  final String ref;
  final int quantity;
  final String productRef;
  final String variantRef;
  final String listingRef;
  final String sellUnitRef;
  final SubstitutionAllowance substitution;

  Map<String, dynamic> toJson() => {
    'ref': ref,
    'quantity': quantity,
    if (productRef.isNotEmpty) 'product_ref': productRef,
    if (variantRef.isNotEmpty) 'variant_ref': variantRef,
    if (listingRef.isNotEmpty) 'listing_ref': listingRef,
    if (sellUnitRef.isNotEmpty) 'sell_unit_ref': sellUnitRef,
    'substitution': substitution.wire,
  };
}

class BasketLine {
  const BasketLine({
    required this.displayName,
    required this.brand,
    required this.quantity,
    required this.lineTotalMinor,
  });

  factory BasketLine.fromJson(Map<String, dynamic> json) => BasketLine(
    displayName: readString(json, 'display_name'),
    brand: readString(json, 'brand'),
    quantity: readInt(json, 'quantity'),
    lineTotalMinor: readInt(json, 'line_total_minor'),
  );

  final String displayName;
  final String brand;
  final int quantity;
  final int lineTotalMinor;
}

class BasketSwap {
  const BasketSwap({
    required this.fromName,
    required this.toName,
    required this.unitPriceDeltaMinor,
    required this.vendorChanged,
  });

  factory BasketSwap.fromJson(Map<String, dynamic> json) => BasketSwap(
    fromName: readString(json, 'from_display_name'),
    toName: readString(json, 'to_display_name'),
    unitPriceDeltaMinor: readInt(json, 'unit_price_delta_minor'),
    vendorChanged: readBool(json, 'vendor_changed'),
  );

  final String fromName;
  final String toName;
  final int unitPriceDeltaMinor;
  final bool vendorChanged;
}

/// One way to buy the basket, as priced by vendor-service.
class BasketVariant {
  const BasketVariant({
    required this.proposalId,
    required this.objective,
    required this.merchandiseTotalMinor,
    required this.deliveryTotalMinor,
    required this.finalDeliveredTotalMinor,
    required this.vendorCount,
    required this.lines,
    required this.swaps,
    required this.reasons,
  });

  factory BasketVariant.fromJson(Map<String, dynamic> json) => BasketVariant(
    proposalId: readString(json, 'proposal_id'),
    objective: readString(json, 'objective'),
    merchandiseTotalMinor: readInt(json, 'merchandise_total_minor'),
    deliveryTotalMinor: readInt(json, 'delivery_total_minor'),
    finalDeliveredTotalMinor: readInt(json, 'final_delivered_total_minor'),
    vendorCount: readInt(json, 'vendor_count'),
    lines: readMaps(
      json,
      'lines',
    ).map(BasketLine.fromJson).toList(growable: false),
    swaps: readMaps(
      json,
      'substitutions',
    ).map(BasketSwap.fromJson).toList(growable: false),
    reasons: readStrings(json, 'reasons'),
  );

  final String proposalId;
  final String objective;
  final int merchandiseTotalMinor;
  final int deliveryTotalMinor;
  final int finalDeliveredTotalMinor;
  final int vendorCount;
  final List<BasketLine> lines;
  final List<BasketSwap> swaps;
  final List<String> reasons;

  bool get acceptable => proposalId.isNotEmpty;

  String get objectiveLabel => switch (objective) {
    'VALUE' => 'Best value',
    'FASTEST' => 'Fastest',
    'FEWEST_VENDORS' => 'Fewest shops',
    'QUALITY_BALANCED' => 'Balanced',
    _ => objective.isEmpty ? 'Suggested' : objective.replaceAll('_', ' '),
  };
}

class BasketOptimization {
  const BasketOptimization({
    required this.currency,
    required this.variants,
    required this.noCompleteBasket,
  });

  factory BasketOptimization.fromJson(Map<String, dynamic> json) =>
      BasketOptimization(
        currency: readString(json, 'currency'),
        variants: readMaps(
          json,
          'variants',
        ).map(BasketVariant.fromJson).toList(growable: false),
        noCompleteBasket: readBool(json, 'no_complete_basket'),
      );

  final String currency;
  final List<BasketVariant> variants;
  final bool noCompleteBasket;

  /// Variants that are cheaper than [currentMinor] merchandise, best first.
  List<BasketVariant> cheaperThan(int currentMinor) =>
      variants
          .where((v) => v.acceptable && v.merchandiseTotalMinor < currentMinor)
          .toList()
        ..sort(
          (a, b) => a.merchandiseTotalMinor.compareTo(b.merchandiseTotalMinor),
        );
}

class BasketAcceptance {
  const BasketAcceptance({
    required this.cartId,
    required this.cartVersion,
    required this.requoteRequired,
  });

  factory BasketAcceptance.fromJson(Map<String, dynamic> json) =>
      BasketAcceptance(
        cartId: readString(json, 'cart_ref'),
        cartVersion: readInt(json, 'cart_version'),
        requoteRequired: readBool(json, 'requote_required'),
      );

  final String cartId;
  final int cartVersion;
  final bool requoteRequired;
}

enum BasketCadence {
  daily('DAILY', 'Every day'),
  weekly('WEEKLY', 'Every week'),
  fortnightly('FORTNIGHTLY', 'Every two weeks'),
  monthly('MONTHLY', 'Every month');

  const BasketCadence(this.wire, this.label);

  final String wire;
  final String label;

  static BasketCadence fromWire(String value) => values.firstWhere(
    (c) => c.wire == value,
    orElse: () => BasketCadence.weekly,
  );
}

/// A saved basket vendor-service re-shops on a schedule.
class RecurringBasket {
  const RecurringBasket({
    required this.id,
    required this.name,
    required this.currency,
    required this.addressRef,
    required this.requirements,
    required this.cadence,
    required this.timezone,
    required this.localHour,
    required this.localMinute,
    required this.weekday,
    required this.dayOfMonth,
    required this.approvalPolicy,
    required this.objective,
    required this.enabled,
    required this.version,
  });

  factory RecurringBasket.fromJson(Map<String, dynamic> json) =>
      RecurringBasket(
        id: readString(json, 'template_id'),
        name: readString(json, 'name'),
        currency: readString(json, 'currency'),
        addressRef: readString(json, 'address_ref'),
        requirements: readMaps(
          json,
          'requirements',
        ).map(BasketRequirement.fromJson).toList(growable: false),
        cadence: BasketCadence.fromWire(readString(json, 'cadence')),
        timezone: readString(json, 'timezone'),
        localHour: readInt(json, 'local_hour'),
        localMinute: readInt(json, 'local_minute'),
        weekday: readInt(json, 'weekday'),
        dayOfMonth: readInt(json, 'day_of_month'),
        approvalPolicy: readString(json, 'approval_policy'),
        objective: readString(json, 'objective'),
        enabled: readBool(json, 'enabled'),
        version: readInt(json, 'version'),
      );

  final String id;
  final String name;
  final String currency;
  final String addressRef;
  final List<BasketRequirement> requirements;
  final BasketCadence cadence;
  final String timezone;
  final int localHour;
  final int localMinute;
  final int weekday;
  final int dayOfMonth;
  final String approvalPolicy;
  final String objective;
  final bool enabled;
  final int version;

  int get itemCount => requirements.fold(0, (sum, r) => sum + r.quantity);
}

/// Body for creating or updating a recurring basket.
class RecurringBasketDraft {
  const RecurringBasketDraft({
    required this.name,
    required this.currency,
    required this.addressRef,
    required this.requirements,
    required this.cadence,
    required this.timezone,
    this.localHour = 9,
    this.localMinute = 0,
    this.weekday = 1,
    this.dayOfMonth = 1,
    this.approvalPolicy = 'ALWAYS_ASK',
    this.objective = 'VALUE',
    this.enabled = true,
  });

  final String name;
  final String currency;
  final String addressRef;
  final List<BasketRequirement> requirements;
  final BasketCadence cadence;
  final String timezone;
  final int localHour;
  final int localMinute;
  final int weekday;
  final int dayOfMonth;
  final String approvalPolicy;
  final String objective;
  final bool enabled;

  Map<String, dynamic> toJson() => {
    'name': name,
    'currency': currency,
    'address_ref': addressRef,
    'requirements': [for (final r in requirements) r.toJson()],
    'cadence': cadence.wire,
    'timezone': timezone,
    'local_hour': localHour,
    'local_minute': localMinute,
    if (cadence == BasketCadence.weekly || cadence == BasketCadence.fortnightly)
      'weekday': weekday,
    if (cadence == BasketCadence.monthly) 'day_of_month': dayOfMonth,
    'approval_policy': approvalPolicy,
    'objective': objective,
    'enabled': enabled,
  };
}

/// One scheduled (or on-demand) run of a recurring basket.
class BasketOccurrence {
  const BasketOccurrence({
    required this.id,
    required this.occurrenceAt,
    required this.state,
    required this.proposalId,
    required this.optimizedTotalMinor,
    required this.reason,
  });

  factory BasketOccurrence.fromJson(Map<String, dynamic> json) =>
      BasketOccurrence(
        id: readString(json, 'generation_id'),
        occurrenceAt: readTime(json, 'occurrence_at'),
        state: readString(json, 'state'),
        proposalId: readString(json, 'proposal_id'),
        optimizedTotalMinor: readInt(
          readMap(json, 'comparison'),
          'optimized_final_total_minor',
        ),
        reason: readString(json, 'reason'),
      );

  final String id;
  final DateTime? occurrenceAt;
  final String state;
  final String proposalId;
  final int optimizedTotalMinor;
  final String reason;

  bool get needsApproval =>
      proposalId.isNotEmpty &&
      (state == 'PROPOSED' || state == 'AWAITING_APPROVAL');

  String get stateLabel => switch (state) {
    'PROPOSED' || 'AWAITING_APPROVAL' => 'Waiting for you',
    'AUTO_APPROVED' => 'Added automatically',
    'UNFULFILLABLE' => 'Could not be shopped',
    _ => state.replaceAll('_', ' ').toLowerCase(),
  };
}
