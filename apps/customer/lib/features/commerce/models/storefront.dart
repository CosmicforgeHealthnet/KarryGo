/// Which half of the commerce marketplace a screen is browsing.
enum CommerceDomain {
  food('food', 'FOOD'),
  shop('shop', 'SHOP');

  const CommerceDomain(this.path, this.wire);

  /// Path segment under the commerce API base: `/food/...` or `/shop/...`.
  final String path;

  /// Value used in request bodies such as cart creation.
  final String wire;
}

/// One branch a customer can order from at their location.
class Storefront {
  const Storefront({
    required this.branchId,
    required this.businessId,
    required this.name,
    required this.brandName,
    required this.description,
    required this.mediaRefs,
    required this.capabilities,
    required this.addressLine1,
    required this.city,
    required this.region,
    required this.latitude,
    required this.longitude,
    required this.distanceMeters,
    required this.isOpen,
    required this.acceptingOrders,
    required this.pickupEnabled,
    required this.verifiedBrand,
  });

  factory Storefront.fromJson(Map<String, dynamic> json) {
    return Storefront(
      branchId: json['branch_id'] as String? ?? '',
      businessId: json['business_id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      brandName: json['brand_name'] as String? ?? '',
      description: json['description'] as String? ?? '',
      mediaRefs: (json['media_refs'] as List? ?? const [])
          .map((ref) => ref.toString())
          .toList(growable: false),
      capabilities: (json['capabilities'] as List? ?? const [])
          .map((capability) => capability.toString())
          .toList(growable: false),
      addressLine1: json['address_line1'] as String? ?? '',
      city: json['city'] as String? ?? '',
      region: json['region'] as String? ?? '',
      latitude: (json['latitude'] as num?)?.toDouble() ?? 0,
      longitude: (json['longitude'] as num?)?.toDouble() ?? 0,
      distanceMeters: (json['distance_meters'] as num?)?.toInt() ?? 0,
      isOpen: json['is_open'] as bool? ?? false,
      acceptingOrders: json['accepting_orders'] as bool? ?? false,
      pickupEnabled: json['pickup_enabled'] as bool? ?? false,
      verifiedBrand: json['verified_brand'] as bool? ?? false,
    );
  }

  final String branchId;
  final String businessId;
  final String name;
  final String brandName;
  final String description;
  final List<String> mediaRefs;
  final List<String> capabilities;
  final String addressLine1;
  final String city;
  final String region;
  final double latitude;
  final double longitude;
  final int distanceMeters;
  final bool isOpen;
  final bool acceptingOrders;
  final bool pickupEnabled;
  final bool verifiedBrand;

  /// A storefront is orderable only while open and taking orders.
  bool get canOrder => isOpen && acceptingOrders;

  String get displayName => brandName.isNotEmpty ? brandName : name;

  String get distanceLabel {
    if (distanceMeters < 1000) return '$distanceMeters m';
    // Round to the nearest 100 m in integers; 1450 m is 1.5 km, not 1.4.
    final tenths = (distanceMeters / 100).round();
    return '${tenths ~/ 10}.${tenths % 10} km';
  }
}

class StorefrontPage {
  const StorefrontPage({
    required this.storefronts,
    required this.limit,
    required this.offset,
    required this.hasMore,
  });

  factory StorefrontPage.fromJson(Map<String, dynamic> json) {
    return StorefrontPage(
      storefronts: (json['storefronts'] as List? ?? const [])
          .whereType<Map>()
          .map((item) => Storefront.fromJson(Map<String, dynamic>.from(item)))
          .toList(growable: false),
      limit: (json['limit'] as num?)?.toInt() ?? 0,
      offset: (json['offset'] as num?)?.toInt() ?? 0,
      hasMore: json['has_more'] as bool? ?? false,
    );
  }

  final List<Storefront> storefronts;
  final int limit;
  final int offset;
  final bool hasMore;
}
