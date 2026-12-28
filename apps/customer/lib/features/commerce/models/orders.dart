import 'json_read.dart';

/// Reason codes Dispatch reports when no rider could be found.
const noRiderReasons = {'NO_PROVIDER_FOUND', 'REPLACEMENT_NOT_FOUND'};

class VendorOrderLine {
  const VendorOrderLine({
    required this.id,
    required this.itemRef,
    required this.variantRef,
    required this.listingRef,
    required this.sellUnitRef,
    required this.name,
    required this.quantity,
    required this.quotedTotalMinor,
    this.imageUrls = const [],
  });

  factory VendorOrderLine.fromJson(Map<String, dynamic> json) =>
      VendorOrderLine(
        id: readString(json, 'id'),
        itemRef: readString(json, 'item_ref'),
        variantRef: readString(json, 'variant_ref'),
        listingRef: readString(json, 'listing_ref'),
        sellUnitRef: readString(json, 'sell_unit_ref'),
        name: readString(json, 'item_name'),
        quantity: readInt(json, 'quantity'),
        quotedTotalMinor: readInt(json, 'quoted_total_minor'),
        imageUrls: readStrings(json, 'image_urls'),
      );

  final String id;
  final String itemRef;
  final String variantRef;
  final String listingRef;
  final String sellUnitRef;
  final String name;
  final int quantity;
  final int quotedTotalMinor;

  /// Customer-loadable images (see CommerceMedia); may be empty.
  final List<String> imageUrls;
}

/// The rider assigned to a vendor order's delivery.
class OrderRider {
  const OrderRider({required this.firstName, this.contactMasked, this.vehicle});

  factory OrderRider.fromJson(Map<String, dynamic> json) => OrderRider(
    firstName: readString(json, 'first_name'),
    contactMasked: readOptionalString(json, 'contact_masked'),
    vehicle: readOptionalString(json, 'vehicle'),
  );

  final String firstName;
  final String? contactMasked;
  final String? vehicle;

  /// The rider's first name, or a neutral fallback when none was shared.
  String get displayName => firstName.isEmpty ? 'Your rider' : firstName;
}

/// Delivery progress for one vendor order. Absent for pickup orders or before
/// the order has an active delivery assignment.
class OrderDelivery {
  const OrderDelivery({
    required this.status,
    this.deliveryType = '',
    this.missionRef = '',
    this.rider,
    this.assignedAt,
    this.arrivedAtPickupAt,
    this.pickedUpAt,
    this.deliveredAt,
    this.failedAt,
    this.updatedAt,
    this.chatReference,
    this.riderAt,
    this.destination,
  });

  factory OrderDelivery.fromJson(Map<String, dynamic> json) {
    final rider = readMap(json, 'rider');
    final riderAt = readMap(json, 'rider_location');
    final destination = readMap(json, 'destination');
    return OrderDelivery(
      status: readString(json, 'status'),
      deliveryType: readString(json, 'delivery_type'),
      // Older order reads carry the mission only inside the rider chat
      // reference ("dsp-<mission>", or the cvm_ mission for the vendor's own
      // riders); use it when mission_ref is absent.
      missionRef: readString(json, 'mission_ref').isNotEmpty
          ? readString(json, 'mission_ref')
          : (readOptionalString(json, 'chat_reference') ?? '').startsWith(
              'dsp-',
            )
          ? readOptionalString(json, 'chat_reference')!.substring(4)
          : (readOptionalString(json, 'chat_reference') ?? '').startsWith(
              'cvm_',
            )
          ? readOptionalString(json, 'chat_reference')!
          : '',
      rider: rider.isEmpty ? null : OrderRider.fromJson(rider),
      assignedAt: readTime(json, 'assigned_at'),
      arrivedAtPickupAt: readTime(json, 'arrived_at_pickup_at'),
      pickedUpAt: readTime(json, 'picked_up_at'),
      deliveredAt: readTime(json, 'delivered_at'),
      failedAt: readTime(json, 'failed_at'),
      updatedAt: readTime(json, 'updated_at'),
      chatReference: readOptionalString(json, 'chat_reference'),
      riderAt: riderAt.isEmpty
          ? null
          : (
              lat: readDouble(riderAt, 'latitude'),
              lng: readDouble(riderAt, 'longitude'),
            ),
      destination: destination.isEmpty
          ? null
          : (
              lat: readDouble(destination, 'latitude'),
              lng: readDouble(destination, 'longitude'),
            ),
    );
  }

  /// Null when the key is absent, empty, or carries no status.
  static OrderDelivery? maybeFromJson(Map<String, dynamic> json) {
    if (json.isEmpty) return null;
    final delivery = OrderDelivery.fromJson(json);
    return delivery.status.isEmpty ? null : delivery;
  }

  static const searching = 'searching';
  static const assigned = 'assigned';
  static const atPickup = 'at_pickup';
  static const pickedUp = 'picked_up';
  static const delivered = 'delivered';
  static const failed = 'failed';
  static const returning = 'returning';
  static const returned = 'returned';
  static const platformDelivery = 'PLATFORM';
  static const vendorOwnedDelivery = 'VENDOR_OWN';

  final String status;
  final String deliveryType;
  final String missionRef;
  final OrderRider? rider;
  final DateTime? assignedAt;
  final DateTime? arrivedAtPickupAt;
  final DateTime? pickedUpAt;
  final DateTime? deliveredAt;
  final DateTime? failedAt;
  final DateTime? updatedAt;

  /// The customer's chat with the current rider, while one is shown.
  final String? chatReference;

  /// Where the shop's own rider is, while they carry the order and their app
  /// has reported recently. Karryam riders are tracked through Dispatch.
  final ({double lat, double lng})? riderAt;

  /// The drop-off the shop's own rider is heading to.
  final ({double lat, double lng})? destination;

  /// The shop's own rider is on the way and can be shown on a map.
  bool get ownRiderOnMap =>
      isVendorOwned && status == pickedUp && destination != null;

  /// A rider search or ride is still under way.
  bool get isActive => rank >= 0;
  bool get isDelivered => status == delivered;
  bool get isFailed => status == failed;
  bool get isReturning => status == returning;
  bool get isReturned => status == returned;
  bool get isReturn => isReturning || isReturned;
  // The order read does not always name the delivery type; the vendor's own
  // riders carry cvm_ mission references and Karryam riders everything else.
  bool get isVendorOwned =>
      deliveryType == vendorOwnedDelivery ||
      (deliveryType.isEmpty && missionRef.startsWith('cvm_'));
  bool get isPlatform =>
      deliveryType == platformDelivery ||
      (deliveryType.isEmpty && missionRef.isNotEmpty && !isVendorOwned);

  bool get canShowDeliveryCode => status == pickedUp && missionRef.isNotEmpty;

  /// How far an active delivery has got; -1 when not active.
  int get rank => switch (status) {
    searching => 0,
    assigned => 1,
    atPickup => 2,
    pickedUp => 3,
    _ => -1,
  };
}

/// One shop's part of an order. Each shop's part progresses on its own.
class VendorOrder {
  const VendorOrder({
    required this.id,
    required this.businessId,
    required this.branchId,
    required this.status,
    required this.cancelReasonCode,
    required this.cancelledBy,
    required this.customerPayableMinor,
    required this.refundAllocatedMinor,
    required this.version,
    required this.lines,
    this.delivery,
    this.scheduledFor,
    this.shopDeliveryOutcome = '',
  });

  factory VendorOrder.fromJson(Map<String, dynamic> json) => VendorOrder(
    id: readString(json, 'vendor_order_id'),
    businessId: readString(json, 'business_id'),
    branchId: readString(json, 'branch_id'),
    status: readString(json, 'status'),
    cancelReasonCode: readString(json, 'cancel_reason_code'),
    cancelledBy: readString(json, 'cancelled_by'),
    customerPayableMinor: readInt(json, 'customer_payable_minor'),
    refundAllocatedMinor: readInt(json, 'refund_allocated_minor'),
    version: readInt(json, 'version'),
    lines: readMaps(
      json,
      'lines',
    ).map(VendorOrderLine.fromJson).toList(growable: false),
    delivery: OrderDelivery.maybeFromJson(readMap(json, 'delivery')),
    scheduledFor: readTime(json, 'scheduled_for'),
    shopDeliveryOutcome: readString(readMap(json, 'shop_delivery'), 'outcome'),
  );

  final String id;
  final String businessId;
  final String branchId;
  final String status;
  final String cancelReasonCode;
  final String cancelledBy;
  final int customerPayableMinor;
  final int refundAllocatedMinor;
  final int version;
  final List<VendorOrderLine> lines;

  /// Platform rider progress; null when there is none to show.
  final OrderDelivery? delivery;

  /// When the customer asked for delivery; null means as soon as possible.
  final DateTime? scheduledFor;

  /// The shop marked its own delivery done: WAITING (for the customer's
  /// answer), CONFIRMED, AUTO_CONFIRMED or DISPUTED. Empty otherwise.
  final String shopDeliveryOutcome;

  /// The shop says it delivered; the customer is asked to confirm.
  bool get awaitsDeliveryAnswer => shopDeliveryOutcome == 'WAITING';

  /// Scheduled for later and the shop has not started it yet.
  bool get waitingForSlot =>
      scheduledFor != null &&
      const {'CREATED', 'PAID', 'SENT_TO_VENDOR'}.contains(status);

  bool get cancelledForNoRider =>
      status == 'CANCELLED' &&
      cancelledBy == 'PLATFORM' &&
      noRiderReasons.contains(cancelReasonCode);

  bool get isTerminal => const {
    'COMPLETED',
    'DELIVERED',
    'CANCELLED',
    'REJECTED',
    'REFUNDED',
    'PARTIALLY_REFUNDED',
  }.contains(status);

  /// The customer may withdraw until the goods leave the vendor.
  bool get customerCancellable => const {
    'CREATED',
    'PENDING_PAYMENT',
    'PAID',
    'SENT_TO_VENDOR',
    'ACCEPTED',
    'PREPARING',
    'PICKING',
    'PACKING',
    'READY_FOR_PICKUP',
  }.contains(status);

  bool get awaitingCustomer =>
      status == 'SUBSTITUTION_REQUIRED' || status == 'AWAITING_CUSTOMER';

  /// Customer-facing progress step, 0..4, used by the tracker.
  int get progressStep => switch (status) {
    'CREATED' || 'PENDING_PAYMENT' || 'PAID' || 'SENT_TO_VENDOR' => 0,
    'ACCEPTED' => 1,
    'PREPARING' ||
    'PICKING' ||
    'SUBSTITUTION_REQUIRED' ||
    'AWAITING_CUSTOMER' ||
    'PACKING' => 2,
    'READY' ||
    'READY_FOR_PICKUP' ||
    'HANDED_OVER' ||
    'PICKED_UP' ||
    'DELIVERING' => 3,
    'DELIVERED' || 'COMPLETED' => 4,
    _ => 0,
  };

  String get statusLabel {
    if (!isTerminal && status != 'REFUND_PENDING') {
      if (delivery?.isReturning == true) {
        return 'Returning to shop';
      }
      if (delivery?.isReturned == true) {
        return 'Returned to shop';
      }
    }
    return switch (status) {
      'CREATED' || 'PENDING_PAYMENT' => 'Confirming payment',
      'PAID' || 'SENT_TO_VENDOR' => 'Waiting for the shop',
      'ACCEPTED' => 'Shop accepted your order',
      'PREPARING' => 'Being prepared',
      'PICKING' => 'Items being picked',
      'SUBSTITUTION_REQUIRED' || 'AWAITING_CUSTOMER' => 'Needs your decision',
      'PACKING' => 'Being packed',
      'READY' || 'READY_FOR_PICKUP' => 'Ready for the rider',
      'HANDED_OVER' || 'PICKED_UP' => 'Picked up by the rider',
      'DELIVERING' => 'On the way',
      'DELIVERED' => 'Delivered',
      'COMPLETED' => 'Completed',
      'CANCELLED' =>
        cancelledForNoRider ? 'Cancelled: no rider available' : 'Cancelled',
      'REJECTED' => 'Declined by the shop',
      'REFUND_PENDING' => 'Refund in progress',
      'REFUNDED' => 'Refunded',
      'PARTIALLY_REFUNDED' => 'Partly refunded',
      _ => 'Processing',
    };
  }
}

class ParentOrder {
  const ParentOrder({
    required this.id,
    required this.domain,
    required this.state,
    required this.currency,
    required this.approvedTotalMinor,
    required this.productSubtotalMinor,
    required this.deliverySubtotalMinor,
    required this.feeSubtotalMinor,
    required this.discountTotalMinor,
    required this.address,
    this.addressRef = '',
    required this.receiverName,
    required this.receiverPhone,
    required this.createdAt,
    required this.vendorOrders,
  });

  factory ParentOrder.fromJson(Map<String, dynamic> json) {
    final receiver = readMap(json, 'receiver_snapshot');
    return ParentOrder(
      id: readString(json, 'parent_order_id'),
      domain: readString(json, 'domain'),
      state: readString(json, 'state'),
      currency: readString(json, 'currency'),
      approvedTotalMinor: readInt(json, 'customer_approved_total_minor'),
      productSubtotalMinor: readInt(json, 'product_subtotal_minor'),
      deliverySubtotalMinor: readInt(json, 'delivery_subtotal_minor'),
      feeSubtotalMinor: readInt(json, 'fee_subtotal_minor'),
      discountTotalMinor: readInt(json, 'discount_total_minor'),
      address: readString(readMap(json, 'address_snapshot'), 'address'),
      addressRef: readString(
        readMap(json, 'address_snapshot'),
        'source_address_ref',
      ),
      receiverName: readString(receiver, 'receiver_name'),
      receiverPhone: readString(receiver, 'receiver_phone'),
      createdAt: readTime(json, 'created_at'),
      vendorOrders: readMaps(
        json,
        'vendor_orders',
      ).map(VendorOrder.fromJson).toList(growable: false),
    );
  }

  final String id;
  final String domain;
  final String state;
  final String currency;
  final int approvedTotalMinor;
  final int productSubtotalMinor;
  final int deliverySubtotalMinor;
  final int feeSubtotalMinor;
  final int discountTotalMinor;
  final String address;

  /// Saved-location id the order was delivered to.
  final String addressRef;
  final String receiverName;
  final String receiverPhone;
  final DateTime? createdAt;
  final List<VendorOrder> vendorOrders;

  static const terminalStates = {
    'COMPLETED',
    'PARTIALLY_COMPLETED',
    'CANCELLED',
    'REFUNDED',
    'PARTIALLY_REFUNDED',
  };

  /// List views may omit vendor orders; then the parent state decides.
  bool get isTerminal => vendorOrders.isEmpty
      ? terminalStates.contains(state)
      : vendorOrders.every((v) => v.isTerminal);

  /// Delivery may still be changed while no shop has handed goods over.
  bool get deliveryChangeable =>
      vendorOrders.isNotEmpty &&
      vendorOrders.any((v) => !v.isTerminal) &&
      vendorOrders.every((v) => v.isTerminal || v.customerCancellable);
  bool get anyNoRider => vendorOrders.any((v) => v.cancelledForNoRider);
  bool get needsCustomer => vendorOrders.any((v) => v.awaitingCustomer);
  bool get awaitingRider => vendorOrders.any((v) => v.status == 'ACCEPTED');

  /// Every shop's part has reached the customer.
  bool get allDelivered =>
      vendorOrders.isNotEmpty &&
      vendorOrders.every(
        (v) =>
            v.status == 'DELIVERED' ||
            v.status == 'COMPLETED' ||
            (v.delivery?.isDelivered ?? false),
      );

  /// A still-open shop part whose platform delivery failed.
  bool get deliveryFailed =>
      vendorOrders.any((v) => !v.isTerminal && (v.delivery?.isFailed ?? false));

  bool get hasReturningDelivery => vendorOrders.any(
    (v) => !v.isTerminal && (v.delivery?.isReturning ?? false),
  );
  bool get hasReturnedDelivery => vendorOrders.any(
    (v) => !v.isTerminal && (v.delivery?.isReturned ?? false),
  );

  /// The most advanced rider search or ride still under way, if any.
  OrderDelivery? get activeDelivery {
    OrderDelivery? best;
    for (final vendorOrder in vendorOrders) {
      final delivery = vendorOrder.delivery;
      if (vendorOrder.isTerminal || delivery == null || !delivery.isActive) {
        continue;
      }
      if (best == null || delivery.rank > best.rank) best = delivery;
    }
    return best;
  }

  /// The rider of [activeDelivery], when one has been assigned.
  OrderRider? get activeRider => activeDelivery?.rider;

  bool get _paymentPending => vendorOrders.any(
    (v) => v.status == 'PENDING_PAYMENT' || v.status == 'CREATED',
  );

  static const _riderPending =
      'We will show your rider here once one is assigned.';

  String get deliveryProgressTitle {
    if (anyNoRider) return 'No rider was available';
    if (needsCustomer) return 'Your decision is needed';
    if (vendorOrders.isEmpty) return 'Checking your order';
    if (_paymentPending) return 'Confirming payment';
    if (allDelivered) return 'Delivered';
    if (hasReturningDelivery) {
      return vendorOrders.length == 1
          ? 'Returning to shop'
          : 'Part of your order is returning to the shop';
    }
    if (hasReturnedDelivery) {
      return vendorOrders.length == 1
          ? 'Returned to shop'
          : 'Part of your order was returned';
    }
    if (deliveryFailed) return 'Delivery problem';
    if (activeDelivery case final delivery?) {
      return switch (delivery.status) {
        OrderDelivery.assigned => 'Rider assigned',
        OrderDelivery.atPickup => 'Rider at the shop',
        OrderDelivery.pickedUp => 'On the way',
        _ => 'Finding a rider',
      };
    }
    if (vendorOrders.any(
      (v) =>
          const {'HANDED_OVER', 'PICKED_UP', 'DELIVERING'}.contains(v.status),
    )) {
      return 'With your rider';
    }
    if (vendorOrders.any(
      (v) => const {'READY', 'READY_FOR_PICKUP'}.contains(v.status),
    )) {
      return 'Ready for rider pickup';
    }
    if (vendorOrders.any(
      (v) => const {'PREPARING', 'PICKING', 'PACKING'}.contains(v.status),
    )) {
      return 'Your order is being prepared';
    }
    if (awaitingRider) return 'Shop accepted your order';
    return isTerminal ? stateLabel : 'Waiting for the shop';
  }

  String get deliveryProgressMessage {
    if (anyNoRider) {
      return 'This order was cancelled because no rider was available. Check the payment section for its refund status.';
    }
    if (needsCustomer) {
      return 'Review the update below to keep your order moving.';
    }
    if (vendorOrders.isEmpty) {
      return 'We are checking the latest payment and shop updates. $_riderPending';
    }
    if (_paymentPending) {
      return 'Payment has not yet been confirmed. $_riderPending';
    }
    if (allDelivered) return 'Your delivery is complete.';
    if (hasReturningDelivery) {
      return 'The rider is taking the undelivered order back to the shop. If you need help, report a problem below.';
    }
    if (hasReturnedDelivery) {
      return 'The undelivered order is back at the shop. Check the payment section for its current status. If you need help, report a problem below.';
    }
    if (deliveryFailed) {
      return 'Something went wrong with your delivery. We are looking into it. If you need help, report a problem below.';
    }
    if (activeDelivery case final delivery?) {
      final name = delivery.rider?.displayName ?? 'Your rider';
      return switch (delivery.status) {
        OrderDelivery.assigned => [
          '$name is on the way to the shop.',
          if (delivery.rider?.vehicle case final vehicle?) 'Vehicle: $vehicle.',
        ].join(' '),
        OrderDelivery.atPickup =>
          '$name has arrived at the shop to collect your order.',
        OrderDelivery.pickedUp =>
          '$name has your order and is on the way to you.',
        _ => 'We are finding a rider to collect your order from the shop.',
      };
    }
    if (vendorOrders.any(
      (v) =>
          const {'HANDED_OVER', 'PICKED_UP', 'DELIVERING'}.contains(v.status),
    )) {
      return 'Pickup is confirmed. Your rider is bringing your order to you.';
    }
    if (vendorOrders.any(
      (v) => const {'READY', 'READY_FOR_PICKUP'}.contains(v.status),
    )) {
      return 'The shop has your order ready. $_riderPending';
    }
    if (vendorOrders.any(
      (v) => const {'PREPARING', 'PICKING', 'PACKING'}.contains(v.status),
    )) {
      return 'The shop is working on your order. $_riderPending';
    }
    if (awaitingRider) {
      return 'The shop has accepted your order. $_riderPending';
    }
    return isTerminal
        ? 'See the details below for the final order and payment status.'
        : 'Your order is waiting for shop confirmation. $_riderPending';
  }

  String get stateLabel => switch (state) {
    'CREATED' => 'Placed',
    'IN_PROGRESS' => 'In progress',
    'COMPLETED' => 'Completed',
    'PARTIALLY_COMPLETED' => 'Partly completed',
    'CANCELLED' => 'Cancelled',
    'REFUND_PENDING' => 'Refund in progress',
    'REFUNDED' => 'Refunded',
    'PARTIALLY_REFUNDED' => 'Partly refunded',
    _ => state,
  };
}

class OrderEta {
  const OrderEta({
    required this.earliest,
    required this.latest,
    required this.delayState,
  });

  factory OrderEta.fromJson(Map<String, dynamic> json) {
    final missions = readMaps(
      json,
      'missions',
    ).where((m) => readString(m, 'status') == 'ACTIVE').toList();
    if (missions.isNotEmpty) {
      final mission = missions.first;
      return OrderEta(
        earliest: readTime(mission, 'earliest_at'),
        latest: readTime(mission, 'latest_at'),
        delayState: readString(mission, 'delay_state'),
      );
    }
    final allocations = readMaps(json, 'allocations')
        .where((a) => readString(a, 'customer_eta_status') == 'AVAILABLE')
        .toList();
    if (allocations.isEmpty) {
      return const OrderEta(earliest: null, latest: null, delayState: '');
    }
    return OrderEta(
      earliest: readTime(allocations.first, 'customer_eta_start'),
      latest: readTime(allocations.first, 'customer_eta_end'),
      delayState: '',
    );
  }

  final DateTime? earliest;
  final DateTime? latest;
  final String delayState;

  bool get available => latest != null;
  bool get delayed => delayState == 'DELAYED' || delayState == 'AT_RISK';
}

// --- Replacements ------------------------------------------------------------

class SubstitutionProposal {
  const SubstitutionProposal({
    required this.id,
    required this.vendorOrderId,
    required this.proposedQuantity,
    required this.proposedPriceMinor,
    required this.priceDifferenceMinor,
    required this.reason,
    required this.status,
    required this.expiresAt,
    required this.version,
    required this.replacementName,
    this.caseId = '',
    this.orderLineId = '',
    this.imageUrls = const [],
  });

  factory SubstitutionProposal.fromJson(Map<String, dynamic> json) {
    final replacement = readMap(json, 'replacement');
    final name = readString(json, 'replacement_name');
    return SubstitutionProposal(
      id: readString(json, 'proposal_id'),
      vendorOrderId: readString(json, 'vendor_order_id'),
      caseId: readString(json, 'case_id'),
      orderLineId: readString(json, 'order_line_id'),
      proposedQuantity: readInt(json, 'proposed_quantity'),
      proposedPriceMinor: readInt(json, 'proposed_price_minor'),
      priceDifferenceMinor: readInt(json, 'price_difference_minor'),
      reason: readString(json, 'reason'),
      status: readString(json, 'status'),
      expiresAt: readTime(json, 'expires_at'),
      version: readInt(json, 'version'),
      replacementName: name.isNotEmpty
          ? name
          : [
              readString(replacement, 'product_name'),
              readString(replacement, 'variant_name'),
            ].where((part) => part.isNotEmpty).join(' - '),
      imageUrls: [
        ...readStrings(json, 'image_urls'),
        ...readStrings(replacement, 'image_urls'),
      ],
    );
  }

  final String id;
  final String vendorOrderId;
  final String caseId;
  final String orderLineId;
  final int proposedQuantity;
  final int proposedPriceMinor;
  final int priceDifferenceMinor;
  final String reason;
  final String status;
  final DateTime? expiresAt;
  final int version;
  final String replacementName;
  final List<String> imageUrls;

  bool get pending => status == 'PENDING';
  bool get expired => expiresAt != null && expiresAt!.isBefore(DateTime.now());
}

class SubstitutionCase {
  const SubstitutionCase({
    required this.id,
    required this.parentOrderId,
    required this.vendorOrderId,
    required this.unavailableQuantity,
    required this.state,
    required this.reason,
    required this.deadlineAt,
    required this.version,
    required this.orderLineId,
  });

  factory SubstitutionCase.fromJson(Map<String, dynamic> json) {
    return SubstitutionCase(
      id: readString(json, 'case_id'),
      parentOrderId: readString(json, 'parent_order_id'),
      vendorOrderId: readString(json, 'vendor_order_id'),
      unavailableQuantity: readInt(json, 'unavailable_quantity'),
      state: readString(json, 'state'),
      reason: readString(json, 'reason'),
      deadlineAt: readTime(json, 'deadline_at'),
      version: readInt(json, 'version'),
      orderLineId: readString(json, 'order_line_id'),
    );
  }

  final String id;
  final String parentOrderId;
  final String vendorOrderId;
  final int unavailableQuantity;
  final String state;
  final String reason;
  final DateTime? deadlineAt;
  final int version;

  /// The order line that ran short; its name comes from the order itself.
  final String orderLineId;

  bool get needsDecision => state == 'OPEN' || state == 'AWAITING_CUSTOMER';
}

// --- Support cases -----------------------------------------------------------

enum SupportCategory {
  wrongItem('WRONG_ITEM_OR_MEAL', 'Wrong item or meal'),
  missingItem('MISSING_ITEM', 'Missing item'),
  unauthorizedSubstitution(
    'UNAUTHORIZED_SUBSTITUTION',
    'Replaced without asking',
  ),
  damaged('DAMAGED_OR_SPOILT_PRODUCT', 'Damaged or spoilt'),
  quality('QUALITY_ISSUE', 'Quality problem'),
  vendorDelay('VENDOR_DELAY', 'Shop took too long'),
  deliveryDelay('DELIVERY_DELAY', 'Delivery was late'),
  pickupDispute('PICKUP_DISPUTE', 'Pickup problem'),
  handoverDispute('RECEIVER_HANDOVER_DISPUTE', 'Not handed to the receiver'),
  refundProblem('REFUND_PROBLEM', 'Refund problem'),
  vendorDelivery('VENDOR_OWNED_DELIVERY_ISSUE', "Shop's own delivery problem");

  const SupportCategory(this.wire, this.label);

  final String wire;
  final String label;

  static SupportCategory? fromWire(String value) {
    for (final category in values) {
      if (category.wire == value) return category;
    }
    return null;
  }
}

class OrderSupportCase {
  const OrderSupportCase({
    required this.linkRef,
    required this.category,
    required this.vendorOrderRef,
    required this.status,
    required this.resolution,
    required this.refundStatus,
    required this.createdAt,
  });

  factory OrderSupportCase.fromJson(Map<String, dynamic> json) =>
      OrderSupportCase(
        linkRef: readString(json, 'link_ref'),
        category: readString(json, 'category'),
        vendorOrderRef: readString(json, 'vendor_order_ref'),
        status: readString(json, 'status'),
        resolution: readString(json, 'resolution'),
        refundStatus: readString(json, 'refund_status'),
        createdAt: readTime(json, 'created_at'),
      );

  final String linkRef;
  final String category;
  final String vendorOrderRef;
  final String status;
  final String resolution;
  final String refundStatus;
  final DateTime? createdAt;

  String get categoryLabel =>
      SupportCategory.fromWire(category)?.label ?? category;
}

// --- Commercial changes -------------------------------------------------------

/// The cart vendor-service rebuilds from a placed order for a change.
class ChangeCart {
  const ChangeCart({required this.cartId, required this.cartVersion});

  factory ChangeCart.fromJson(Map<String, dynamic> json) => ChangeCart(
    cartId: readString(json, 'cart_id'),
    cartVersion: readInt(json, 'cart_version'),
  );

  final String cartId;
  final int cartVersion;
}

class CommercialChange {
  const CommercialChange({
    required this.id,
    required this.state,
    required this.deltaMinor,
    required this.replacementFingerprint,
    this.parentOrderId = '',
    this.currency = '',
    this.originalTotalMinor = 0,
    this.replacementTotalMinor = 0,
    this.replacementAddress = '',
    this.replacementMode = '',
    this.replacementExpiresAt,
    this.walletStatus = '',
  });

  factory CommercialChange.fromJson(Map<String, dynamic> json) {
    final quote = readMap(json, 'replacement_quote');
    final total = readInt(quote, 'final_payable_minor');
    return CommercialChange(
      id: readString(json, 'change_id'),
      parentOrderId: readString(json, 'parent_order_id'),
      state: readString(json, 'state'),
      deltaMinor: readInt(json, 'delta_minor'),
      currency: readString(json, 'currency'),
      originalTotalMinor: readInt(json, 'original_total_minor'),
      replacementFingerprint: readString(quote, 'quote_fingerprint'),
      replacementTotalMinor: total != 0 ? total : readInt(quote, 'total_minor'),
      replacementAddress: readString(
        readMap(quote, 'address_snapshot'),
        'address',
      ),
      replacementMode: readString(quote, 'selected_fulfilment_mode'),
      replacementExpiresAt: readTime(quote, 'expires_at'),
      walletStatus: readString(json, 'wallet_status'),
    );
  }

  final String id;
  final String parentOrderId;
  final String state;
  final int deltaMinor;
  final String currency;
  final int originalTotalMinor;
  final String replacementFingerprint;
  final int replacementTotalMinor;
  final String replacementAddress;
  final String replacementMode;
  final DateTime? replacementExpiresAt;
  final String walletStatus;

  /// The replacement is priced and waits for the customer's decision.
  bool get awaitingApproval =>
      (state == 'AWAITING_CUSTOMER_APPROVAL' || state == 'REQUOTE_READY') &&
      replacementFingerprint.isNotEmpty;

  /// Still being priced; poll until [awaitingApproval] or a final state.
  bool get pricing =>
      state == 'CHANGE_REQUESTED' ||
      ((state == 'AWAITING_CUSTOMER_APPROVAL' || state == 'REQUOTE_READY') &&
          replacementFingerprint.isEmpty);
  bool get approved => state == 'APPROVED';
  bool get applied => state == 'APPLIED';
  bool get closed =>
      state == 'APPLIED' || state == 'REJECTED' || state == 'EXPIRED';
}
