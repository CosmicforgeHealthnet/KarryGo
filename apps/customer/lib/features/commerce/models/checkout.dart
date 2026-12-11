import 'json_read.dart';

// --- Checkout session -------------------------------------------------------

class CheckoutLine {
  const CheckoutLine({
    required this.displayName,
    required this.quantity,
    required this.validationStatus,
    required this.reasonCode,
    this.reasonDetail = '',
    required this.priceChanged,
    required this.unitPriceMinor,
  });

  factory CheckoutLine.fromJson(Map<String, dynamic> json) => CheckoutLine(
    displayName: readString(json, 'display_name'),
    quantity: readInt(json, 'quantity'),
    validationStatus: readString(json, 'validation_status'),
    reasonCode: readString(json, 'reason_code'),
    reasonDetail: readString(json, 'reason_detail'),
    priceChanged: readBool(json, 'price_changed'),
    unitPriceMinor: readInt(json, 'unit_price_minor'),
  );

  final String displayName;
  final int quantity;
  final String validationStatus;
  final String reasonCode;

  /// What is wrong, in words, e.g. "Only 1 left".
  final String reasonDetail;
  final bool priceChanged;
  final int unitPriceMinor;

  bool get hasProblem =>
      validationStatus == 'UNAVAILABLE' || validationStatus == 'INVALID';
}

class CheckoutSession {
  const CheckoutSession({
    required this.id,
    required this.cartId,
    required this.status,
    required this.failureCode,
    required this.priceChanged,
    required this.expiresAt,
    required this.lines,
  });

  factory CheckoutSession.fromJson(Map<String, dynamic> json) =>
      CheckoutSession(
        id: readString(json, 'id'),
        cartId: readString(json, 'cart_id'),
        status: readString(json, 'status'),
        failureCode: readString(json, 'failure_code'),
        priceChanged: readBool(json, 'price_changed'),
        expiresAt: readTime(json, 'expires_at'),
        lines: [
          for (final group in readMaps(json, 'groups'))
            ...readMaps(group, 'lines').map(CheckoutLine.fromJson),
        ],
      );

  final String id;
  final String cartId;
  final String status;
  final String failureCode;
  final bool priceChanged;
  final DateTime? expiresAt;
  final List<CheckoutLine> lines;

  bool get validated => status == 'VALIDATED';
  bool get failed =>
      status == 'FAILED' || status == 'EXPIRED' || status == 'CANCELLED';
}

// --- Fulfilment plan --------------------------------------------------------

enum DeliverySpeed {
  fastest('FASTEST', 'Fastest', 'Arrives soonest, may cost more'),
  balanced('BALANCED', 'Standard', 'A good balance of speed and price'),
  saver('SAVER', 'Saver', 'Lowest price, may take longer');

  const DeliverySpeed(this.wire, this.label, this.detail);

  final String wire;
  final String label;
  final String detail;
}

class PlanGroup {
  const PlanGroup({
    required this.businessId,
    required this.branchId,
    required this.serviceable,
    required this.reasonCode,
  });

  factory PlanGroup.fromJson(Map<String, dynamic> json) => PlanGroup(
    businessId: readString(json, 'business_id'),
    branchId: readString(json, 'branch_id'),
    serviceable: readBool(json, 'serviceable'),
    reasonCode: readString(json, 'reason_code'),
  );

  final String businessId;
  final String branchId;
  final bool serviceable;
  final String reasonCode;
}

class PlanMission {
  const PlanMission({
    required this.service,
    this.authority = '',
    required this.vehicleClass,
    required this.estimatedMinutes,
    required this.customerMinor,
  });

  factory PlanMission.fromJson(Map<String, dynamic> json) => PlanMission(
    service: readString(json, 'service'),
    authority: readString(json, 'authority'),
    vehicleClass: readString(json, 'vehicle_class'),
    estimatedMinutes: readInt(json, 'estimated_minutes'),
    customerMinor: readInt(readMap(json, 'funding'), 'customer_minor'),
  );

  final String service;
  final String authority;
  final String vehicleClass;

  bool get isVendorDelivery =>
      authority == 'VENDOR_OWN_DELIVERY' || service == 'VENDOR_OWN_DELIVERY';
  bool get isPlatformDelivery =>
      authority == 'PLATFORM_LOGISTICS' ||
      ['DISPATCH', 'TAXI', 'HAULING'].contains(service);
  final int estimatedMinutes;
  final int customerMinor;
}

class FulfilmentPlan {
  const FulfilmentPlan({
    required this.id,
    required this.status,
    required this.mode,
    required this.failureCode,
    required this.deliveryCustomerMinor,
    required this.expiresAt,
    required this.groups,
    required this.missions,
  });

  factory FulfilmentPlan.fromJson(Map<String, dynamic> json) => FulfilmentPlan(
    id: readString(json, 'id'),
    status: readString(json, 'status'),
    mode: readString(json, 'mode'),
    failureCode: readString(json, 'failure_code'),
    deliveryCustomerMinor: readInt(
      readMap(json, 'delivery_funding'),
      'customer_minor',
    ),
    expiresAt: readTime(json, 'expires_at'),
    groups: readMaps(
      json,
      'groups',
    ).map(PlanGroup.fromJson).toList(growable: false),
    missions: readMaps(
      json,
      'missions',
    ).map(PlanMission.fromJson).toList(growable: false),
  );

  final String id;
  final String status;
  final String mode;
  final String failureCode;
  final int deliveryCustomerMinor;
  final DateTime? expiresAt;
  final List<PlanGroup> groups;
  final List<PlanMission> missions;

  bool get planned => status == 'PLANNED';
  List<PlanGroup> get unserviceable =>
      groups.where((g) => !g.serviceable).toList();
  int get estimatedMinutes => missions.fold(
    0,
    (longest, m) => m.estimatedMinutes > longest ? m.estimatedMinutes : longest,
  );
}

// --- Quote ------------------------------------------------------------------

class QuoteLine {
  const QuoteLine({
    required this.itemRef,
    required this.quantity,
    required this.quotedTotalMinor,
  });

  factory QuoteLine.fromJson(Map<String, dynamic> json) => QuoteLine(
    itemRef: readString(json, 'item_ref'),
    quantity: readInt(json, 'quantity'),
    quotedTotalMinor: readInt(json, 'quoted_total_minor'),
  );

  final String itemRef;
  final int quantity;
  final int quotedTotalMinor;
}

class CommerceQuote {
  const CommerceQuote({
    required this.id,
    required this.fingerprint,
    required this.state,
    required this.expired,
    required this.currency,
    required this.productSubtotalMinor,
    required this.deliverySubtotalMinor,
    required this.feeSubtotalMinor,
    required this.taxSubtotalMinor,
    required this.discountTotalMinor,
    required this.subsidyTotalMinor,
    required this.finalPayableMinor,
    required this.maxAuthorizedTotalMinor,
    required this.expiresAt,
    required this.address,
  });

  factory CommerceQuote.fromJson(Map<String, dynamic> json) => CommerceQuote(
    id: readString(json, 'quote_id'),
    fingerprint: readString(json, 'quote_fingerprint'),
    state: readString(json, 'state'),
    expired: readBool(json, 'expired'),
    currency: readString(json, 'currency'),
    productSubtotalMinor: readInt(json, 'product_subtotal_minor'),
    deliverySubtotalMinor: readInt(json, 'delivery_subtotal_minor'),
    feeSubtotalMinor: readInt(json, 'fee_subtotal_minor'),
    taxSubtotalMinor: readInt(json, 'tax_subtotal_minor'),
    discountTotalMinor: readInt(json, 'discount_total_minor'),
    subsidyTotalMinor: readInt(json, 'subsidy_total_minor'),
    finalPayableMinor: readInt(json, 'final_payable_minor'),
    maxAuthorizedTotalMinor: readInt(json, 'max_authorized_total_minor'),
    expiresAt: readTime(json, 'expires_at'),
    address: readString(readMap(json, 'address_snapshot'), 'address'),
  );

  final String id;
  final String fingerprint;
  final String state;
  final bool expired;
  final String currency;
  final int productSubtotalMinor;
  final int deliverySubtotalMinor;
  final int feeSubtotalMinor;
  final int taxSubtotalMinor;
  final int discountTotalMinor;
  final int subsidyTotalMinor;
  final int finalPayableMinor;
  final int maxAuthorizedTotalMinor;
  final DateTime? expiresAt;
  final String address;

  bool get approved => state == 'APPROVED';

  /// Weighed goods may be charged up to this ceiling once picked.
  bool get mayVary => maxAuthorizedTotalMinor > finalPayableMinor;
}

// --- Payment ----------------------------------------------------------------

class PaymentOperation {
  const PaymentOperation({
    required this.parentOrderId,
    required this.state,
    required this.failureCode,
  });

  factory PaymentOperation.fromJson(Map<String, dynamic> json) =>
      PaymentOperation(
        parentOrderId: readString(json, 'parent_order_id'),
        state: readString(json, 'state'),
        failureCode: readString(json, 'failure_code'),
      );

  final String parentOrderId;
  final String state;
  final String failureCode;

  bool get held => state == 'HELD';
  bool get failed =>
      state == 'FAILED' || state == 'COMPENSATING' || state == 'COMPENSATED';
  bool get pending => !held && !failed;
}
