import 'json_read.dart';

class CartOption {
  const CartOption({
    required this.groupName,
    required this.optionName,
    required this.quantity,
    required this.priceDeltaMinor,
  });

  factory CartOption.fromJson(Map<String, dynamic> json) => CartOption(
    groupName: readString(json, 'group_name'),
    optionName: readString(json, 'option_name'),
    quantity: readInt(json, 'quantity'),
    priceDeltaMinor: readInt(json, 'price_delta_minor_snapshot'),
  );

  final String groupName;
  final String optionName;
  final int quantity;
  final int priceDeltaMinor;
}

class CartItem {
  const CartItem({
    required this.id,
    this.itemRef = '',
    this.variantRef = '',
    this.listingRef = '',
    this.sellUnitRef = '',
    required this.businessId,
    required this.branchId,
    required this.displayName,
    required this.variantName,
    required this.sellUnitName,
    required this.quantity,
    required this.unitPriceMinor,
    required this.pricingBasis,
    required this.expectedMeasureQuantity,
    required this.substitutionPolicy,
    required this.options,
    this.imageUrls = const [],
  });

  factory CartItem.fromJson(Map<String, dynamic> json) => CartItem(
    id: readString(json, 'id'),
    itemRef: readString(json, 'item_ref'),
    variantRef: readString(json, 'variant_ref'),
    listingRef: readString(json, 'listing_ref'),
    sellUnitRef: readString(json, 'sell_unit_ref'),
    businessId: readString(json, 'business_id'),
    branchId: readString(json, 'branch_id'),
    displayName: readString(json, 'display_name'),
    variantName: readString(json, 'variant_name'),
    sellUnitName: readString(json, 'sell_unit_name'),
    quantity: readInt(json, 'quantity'),
    unitPriceMinor: readInt(json, 'unit_price_minor_snapshot'),
    pricingBasis: readString(json, 'pricing_basis'),
    expectedMeasureQuantity: readOptionalInt(json, 'expected_measure_quantity'),
    substitutionPolicy: readString(json, 'substitution_policy'),
    options: readMaps(
      json,
      'options',
    ).map(CartOption.fromJson).toList(growable: false),
    imageUrls: readStrings(json, 'image_urls'),
  );

  /// Customer-loadable images (see CommerceMedia); may be empty.
  final List<String> imageUrls;

  final String id;
  final String itemRef;
  final String variantRef;
  final String listingRef;
  final String sellUnitRef;
  final String businessId;
  final String branchId;
  final String displayName;
  final String variantName;
  final String sellUnitName;
  final int quantity;
  final int unitPriceMinor;
  final String pricingBasis;
  final int? expectedMeasureQuantity;
  final String substitutionPolicy;
  final List<CartOption> options;

  /// The server's resolved unit snapshot already includes selected modifiers.
  /// Option deltas describe that price; adding them again overstates the cart.
  /// Measured goods are finalised when picked.
  int get estimatedTotalMinor => unitPriceMinor * quantity;

  bool get isMeasured => pricingBasis == 'VARIABLE_MEASURE';
}

class CartAddress {
  const CartAddress({
    required this.sourceAddressRef,
    required this.title,
    required this.address,
  });

  factory CartAddress.fromJson(Map<String, dynamic> json) => CartAddress(
    sourceAddressRef: readString(json, 'source_address_ref'),
    title: readString(json, 'title'),
    address: readString(json, 'address'),
  );

  final String sourceAddressRef;
  final String title;
  final String address;
}

class CartReceiver {
  const CartReceiver({required this.name, required this.phone});

  factory CartReceiver.fromJson(Map<String, dynamic> json) => CartReceiver(
    name: readString(json, 'name'),
    phone: readString(json, 'phone'),
  );

  final String name;
  final String phone;
}

enum CartStatus {
  active,
  checkoutInProgress,
  converted,
  abandoned,
  expired,
  unknown;

  static CartStatus fromWire(String value) => switch (value) {
    'ACTIVE' => active,
    'CHECKOUT_IN_PROGRESS' => checkoutInProgress,
    'CONVERTED' => converted,
    'ABANDONED' => abandoned,
    'EXPIRED' => expired,
    _ => unknown,
  };
}

class Cart {
  const Cart({
    required this.id,
    required this.domain,
    required this.status,
    required this.foodBranchId,
    required this.version,
    required this.items,
    required this.deliveryAddress,
    required this.receiver,
  });

  factory Cart.fromJson(Map<String, dynamic> json) {
    final address = readMap(json, 'delivery_address');
    final receiver = readMap(json, 'receiver');
    return Cart(
      id: readString(json, 'id'),
      domain: readString(json, 'domain'),
      status: CartStatus.fromWire(readString(json, 'status')),
      foodBranchId: readOptionalString(json, 'food_branch_id'),
      version: readInt(json, 'version'),
      items: readMaps(
        json,
        'items',
      ).map(CartItem.fromJson).toList(growable: false),
      deliveryAddress: address.isEmpty ? null : CartAddress.fromJson(address),
      receiver: receiver.isEmpty ? null : CartReceiver.fromJson(receiver),
    );
  }

  final String id;
  final String domain;
  final CartStatus status;
  final String? foodBranchId;
  final int version;
  final List<CartItem> items;
  final CartAddress? deliveryAddress;
  final CartReceiver? receiver;

  bool get isEmpty => items.isEmpty;
  bool get isEditable => status == CartStatus.active;
  int get itemCount => items.fold(0, (sum, item) => sum + item.quantity);
  int get estimatedSubtotalMinor =>
      items.fold(0, (sum, item) => sum + item.estimatedTotalMinor);
}

class DeliveryPreview {
  const DeliveryPreview({
    required this.serviceable,
    required this.reasonCode,
    required this.deliveryCustomerMinor,
    required this.completionMinutes,
  });

  factory DeliveryPreview.fromJson(Map<String, dynamic> json) =>
      DeliveryPreview(
        serviceable: readBool(json, 'serviceable'),
        reasonCode: readString(json, 'reason_code'),
        deliveryCustomerMinor: readInt(json, 'delivery_customer_minor'),
        completionMinutes: readInt(json, 'completion_minutes'),
      );

  final bool serviceable;
  final String reasonCode;
  final int deliveryCustomerMinor;
  final int completionMinutes;
}

/// What the customer chose for one cart line, ready to send to the server.
class CartLineRequest {
  const CartLineRequest({
    required this.itemRef,
    required this.quantity,
    this.variantRef,
    this.menuRef,
    this.listingRef,
    this.sellUnitRef,
    this.requestedMeasureRef,
    this.expectedMeasureQuantity,
    this.substitutionPolicy,
    this.options = const [],
  });

  final String itemRef;
  final int quantity;
  final String? variantRef;
  final String? menuRef;
  final String? listingRef;
  final String? sellUnitRef;
  final String? requestedMeasureRef;
  final int? expectedMeasureQuantity;
  final String? substitutionPolicy;
  final List<({String groupRef, String optionRef, int quantity})> options;

  Map<String, dynamic> toJson() => {
    'item_ref': itemRef,
    'quantity': quantity,
    if (variantRef != null) 'variant_ref': variantRef,
    if (menuRef != null) 'menu_ref': menuRef,
    if (listingRef != null) 'listing_ref': listingRef,
    if (sellUnitRef != null) 'sell_unit_ref': sellUnitRef,
    if (requestedMeasureRef != null)
      'requested_measure_ref': requestedMeasureRef,
    if (expectedMeasureQuantity != null)
      'expected_measure_quantity': expectedMeasureQuantity,
    if (substitutionPolicy != null) 'substitution_policy': substitutionPolicy,
    if (options.isNotEmpty)
      'options': [
        for (final option in options)
          {
            'group_ref': option.groupRef,
            'option_ref': option.optionRef,
            'quantity': option.quantity,
          },
      ],
  };
}
