import 'dart:convert';
import 'dart:math';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:http/http.dart' as http;

import '../models/basket.dart';
import '../models/cart.dart';
import '../models/catalogue.dart';
import '../models/checkout.dart';
import '../models/orders.dart';
import '../models/storefront.dart';

/// Client for vendor-service's customer commerce surface.
///
/// Every write takes an idempotency key and, where the server guards a
/// version, the version the screen last saw. Callers reuse the same key when
/// retrying one attempt, so a lost response never doubles an action.
class CommerceApi {
  CommerceApi({
    required ApiCoreConfig config,
    http.Client? client,
    this.onAuthFailure,
  }) : _config = config,
       _client = client ?? http.Client();

  final ApiCoreConfig _config;

  String get baseUrl => _config.baseUrl;
  final http.Client _client;
  final void Function()? onAuthFailure;

  static final Random _random = Random.secure();

  /// Unique per customer and attempt; the service scopes keys per customer.
  static String newIdempotencyKey() {
    final now = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final salt = _random.nextInt(1 << 32).toRadixString(36);
    return 'com-$now-$salt';
  }

  // ─── Discovery ──────────────────────────────────────────────────────────────

  Future<StorefrontPage> listStorefronts({
    required String accessToken,
    required CommerceDomain domain,
    required double latitude,
    required double longitude,
    int limit = 20,
    int offset = 0,
  }) async {
    final data = await _send(
      'GET',
      '/${domain.path}/branches',
      accessToken: accessToken,
      query: {
        'lat': '$latitude',
        'lng': '$longitude',
        'limit': '$limit',
        'offset': '$offset',
      },
    );
    return StorefrontPage.fromJson(data);
  }

  Future<FoodCatalogue> getFoodCatalogue({
    required String accessToken,
    required String branchId,
    required String capability,
    String? query,
  }) async {
    final data = await _send(
      'GET',
      '/food/branches/$branchId/catalogue',
      accessToken: accessToken,
      query: {
        'capability': capability,
        'limit': '50',
        if (query != null && query.isNotEmpty) 'q': query,
      },
    );
    return FoodCatalogue.fromJson(data);
  }

  Future<ShopCatalogue> getShopCatalogue({
    required String accessToken,
    required String branchId,
    String? query,
    String? categoryId,
    int offset = 0,
  }) async {
    final data = await _send(
      'GET',
      '/shop/branches/$branchId/catalogue',
      accessToken: accessToken,
      query: {
        'limit': '50',
        'offset': '$offset',
        if (query != null && query.isNotEmpty) 'q': query,
        if (categoryId != null && categoryId.isNotEmpty)
          'category_id': categoryId,
      },
    );
    return ShopCatalogue.fromJson(data);
  }

  Future<List<ShopItem>> getShopProduct({
    required String accessToken,
    required String branchId,
    required String productId,
  }) async {
    final data = await _send(
      'GET',
      '/shop/branches/$branchId/products/$productId',
      accessToken: accessToken,
    );
    return ShopCatalogue.fromJson(data).items;
  }

  Future<List<SearchHit>> search({
    required String accessToken,
    required CommerceDomain domain,
    required String query,
    double? latitude,
    double? longitude,
  }) async {
    final data = await _send(
      'POST',
      '/${domain.path}/search',
      accessToken: accessToken,
      body: {
        'query': query,
        'page_size': 30,
        if (latitude != null && longitude != null)
          'distance_context': {'Latitude': latitude, 'Longitude': longitude},
      },
    );
    return (data['hits'] as List? ?? const [])
        .whereType<Map>()
        .map((hit) => SearchHit.fromJson(Map<String, dynamic>.from(hit)))
        .toList(growable: false);
  }

  Future<List<String>> suggestions({
    required String accessToken,
    required CommerceDomain domain,
    required String query,
  }) async {
    final data = await _send(
      'GET',
      '/${domain.path}/search/suggestions',
      accessToken: accessToken,
      query: {'q': query, 'limit': '8'},
    );
    return (data['suggestions'] as List? ?? const [])
        .whereType<Map>()
        .map((s) => s['text']?.toString() ?? '')
        .where((text) => text.isNotEmpty)
        .toList(growable: false);
  }

  // ─── Cart ───────────────────────────────────────────────────────────────────

  /// Returns the customer's active cart for the domain, creating it if needed.
  Future<Cart> openCart({
    required String accessToken,
    required CommerceDomain domain,
  }) async {
    final data = await _send(
      'POST',
      '/carts',
      accessToken: accessToken,
      idempotencyKey: newIdempotencyKey(),
      body: {'domain': domain.wire},
    );
    return Cart.fromJson(data);
  }

  Future<Cart> getCart({
    required String accessToken,
    required String cartId,
  }) async => Cart.fromJson(
    await _send('GET', '/carts/$cartId', accessToken: accessToken),
  );

  Future<Cart> addCartItem({
    required String accessToken,
    required Cart cart,
    required CartLineRequest line,
    required String idempotencyKey,
  }) async => Cart.fromJson(
    await _send(
      'POST',
      '/carts/${cart.id}/items',
      accessToken: accessToken,
      idempotencyKey: idempotencyKey,
      version: cart.version,
      body: line.toJson(),
    ),
  );

  Future<Cart> updateCartItem({
    required String accessToken,
    required Cart cart,
    required String itemId,
    required int quantity,
    required String idempotencyKey,
  }) async => Cart.fromJson(
    await _send(
      'PATCH',
      '/carts/${cart.id}/items/$itemId',
      accessToken: accessToken,
      idempotencyKey: idempotencyKey,
      version: cart.version,
      body: {'quantity': quantity},
    ),
  );

  Future<Cart> removeCartItem({
    required String accessToken,
    required Cart cart,
    required String itemId,
    required String idempotencyKey,
  }) async => Cart.fromJson(
    await _send(
      'DELETE',
      '/carts/${cart.id}/items/$itemId',
      accessToken: accessToken,
      idempotencyKey: idempotencyKey,
      version: cart.version,
    ),
  );

  Future<Cart> clearCart({
    required String accessToken,
    required Cart cart,
    required String idempotencyKey,
  }) async => Cart.fromJson(
    await _send(
      'DELETE',
      '/carts/${cart.id}/items',
      accessToken: accessToken,
      idempotencyKey: idempotencyKey,
      version: cart.version,
    ),
  );

  /// [addressRef] is the id of one of the customer's saved locations.
  Future<Cart> setDeliveryAddress({
    required String accessToken,
    required Cart cart,
    required String addressRef,
    required String idempotencyKey,
  }) async => Cart.fromJson(
    await _send(
      'PUT',
      '/carts/${cart.id}/delivery-address',
      accessToken: accessToken,
      idempotencyKey: idempotencyKey,
      version: cart.version,
      body: {'address_ref': addressRef},
    ),
  );

  Future<Cart> setReceiver({
    required String accessToken,
    required Cart cart,
    required String name,
    required String phone,
    required String idempotencyKey,
  }) async => Cart.fromJson(
    await _send(
      'PUT',
      '/carts/${cart.id}/receiver',
      accessToken: accessToken,
      idempotencyKey: idempotencyKey,
      version: cart.version,
      body: {'name': name, 'phone': phone},
    ),
  );

  Future<Cart> clearReceiver({
    required String accessToken,
    required Cart cart,
    required String idempotencyKey,
  }) async => Cart.fromJson(
    await _send(
      'DELETE',
      '/carts/${cart.id}/receiver',
      accessToken: accessToken,
      idempotencyKey: idempotencyKey,
      version: cart.version,
    ),
  );

  /// A non-binding delivery estimate. Returns null when the cart is not ready
  /// for one yet (no address, or nothing deliverable).
  Future<DeliveryPreview?> deliveryPreview({
    required String accessToken,
    required String cartId,
  }) async {
    try {
      return DeliveryPreview.fromJson(
        await _send(
          'GET',
          '/carts/$cartId/delivery-preview',
          accessToken: accessToken,
        ),
      );
    } on ApiException catch (error) {
      if (error.statusCode == 422 ||
          error.statusCode == 409 ||
          error.statusCode == 404) {
        return null;
      }
      rethrow;
    }
  }

  // ─── Checkout ───────────────────────────────────────────────────────────────

  Future<CheckoutSession> startCheckout({
    required String accessToken,
    required Cart cart,
    required String idempotencyKey,
  }) async => CheckoutSession.fromJson(
    await _send(
      'POST',
      '/checkout-sessions',
      accessToken: accessToken,
      idempotencyKey: idempotencyKey,
      version: cart.version,
      body: {'cart_id': cart.id},
    ),
  );

  Future<CheckoutSession> getCheckout({
    required String accessToken,
    required String sessionId,
  }) async => CheckoutSession.fromJson(
    await _send(
      'GET',
      '/checkout-sessions/$sessionId',
      accessToken: accessToken,
    ),
  );

  Future<CheckoutSession> cancelCheckout({
    required String accessToken,
    required String sessionId,
    required String idempotencyKey,
  }) async => CheckoutSession.fromJson(
    await _send(
      'POST',
      '/checkout-sessions/$sessionId/cancel',
      accessToken: accessToken,
      idempotencyKey: idempotencyKey,
    ),
  );

  Future<FulfilmentPlan> planDelivery({
    required String accessToken,
    required String sessionId,
    required DeliverySpeed speed,
  }) async => FulfilmentPlan.fromJson(
    await _send(
      'POST',
      '/checkout/$sessionId/fulfilment-plan',
      accessToken: accessToken,
      body: {'fulfilment_preference': speed.wire},
    ),
  );

  Future<CommerceQuote> createQuote({
    required String accessToken,
    required String sessionId,
    required String planId,
    required String idempotencyKey,
    String? couponCode,
  }) async => CommerceQuote.fromJson(
    await _send(
      'POST',
      '/checkout/$sessionId/quotes',
      accessToken: accessToken,
      idempotencyKey: idempotencyKey,
      body: {
        'fulfilment_plan_id': planId,
        if (couponCode != null && couponCode.isNotEmpty)
          'coupon_code': couponCode,
      },
    ),
  );

  Future<CommerceQuote> approveQuote({
    required String accessToken,
    required CommerceQuote quote,
    required String idempotencyKey,
    DateTime? scheduledFor,
  }) async => CommerceQuote.fromJson(
    await _send(
      'POST',
      '/quotes/${quote.id}/approve',
      accessToken: accessToken,
      idempotencyKey: idempotencyKey,
      body: {
        'quote_fingerprint': quote.fingerprint,
        if (scheduledFor != null)
          'scheduled_for': scheduledFor.toUtc().toIso8601String(),
      },
    ),
  );

  /// Pays for an approved quote from the wallet. This also creates the order.
  Future<({ParentOrder order, PaymentOperation payment})> payQuote({
    required String accessToken,
    required CommerceQuote quote,
    required String idempotencyKey,
  }) async {
    final data = await _send(
      'POST',
      '/quotes/${quote.id}/payment',
      accessToken: accessToken,
      idempotencyKey: idempotencyKey,
      body: {'quote_fingerprint': quote.fingerprint},
    );
    return (
      order: ParentOrder.fromJson(
        Map<String, dynamic>.from(data['order'] as Map? ?? const {}),
      ),
      payment: PaymentOperation.fromJson(
        Map<String, dynamic>.from(data['payment'] as Map? ?? const {}),
      ),
    );
  }

  // ─── Orders ─────────────────────────────────────────────────────────────────

  Future<List<ParentOrder>> listOrders({
    required String accessToken,
    int limit = 50,
  }) async {
    final data = await _send(
      'GET',
      '/orders',
      accessToken: accessToken,
      query: {'limit': '$limit'},
    );
    return (data['orders'] as List? ?? const [])
        .whereType<Map>()
        .map((order) => ParentOrder.fromJson(Map<String, dynamic>.from(order)))
        .toList(growable: false);
  }

  /// The customer's own ratings on one order (one per shop or restaurant).
  Future<List<Map<String, dynamic>>> orderReviews({
    required String accessToken,
    required String orderId,
  }) async {
    final data = await _send(
      'GET',
      '/orders/$orderId/reviews',
      accessToken: accessToken,
    );
    final items = data['items'];
    return items is List
        ? items.whereType<Map>().map(Map<String, dynamic>.from).toList()
        : const [];
  }

  /// Rates the shop or restaurant behind one delivered vendor order.
  Future<void> submitOrderReview({
    required String accessToken,
    required String orderId,
    required String vendorOrderId,
    required int rating,
    List<String> tags = const [],
    String comment = '',
  }) async {
    await _send(
      'POST',
      '/orders/$orderId/reviews',
      accessToken: accessToken,
      idempotencyKey: newIdempotencyKey(),
      body: {
        'vendor_order_id': vendorOrderId,
        'rating': rating,
        'tags': tags,
        'comment': comment,
      },
    );
  }

  /// Average rating and count for each rated branch.
  Future<Map<String, ({double average, int count})>> branchRatings({
    required String accessToken,
    required List<String> branchIds,
  }) async {
    if (branchIds.isEmpty) return const {};
    final data = await _send(
      'GET',
      '/branch-ratings',
      accessToken: accessToken,
      query: {'branch_ids': branchIds.take(100).join(',')},
    );
    final items = data['items'];
    return {
      if (items is List)
        for (final item in items.whereType<Map>())
          item['branch_id'].toString(): (
            average: (item['average'] as num?)?.toDouble() ?? 0,
            count: (item['count'] as num?)?.toInt() ?? 0,
          ),
    };
  }

  Future<ParentOrder> getOrder({
    required String accessToken,
    required String orderId,
  }) async => ParentOrder.fromJson(
    await _send('GET', '/orders/$orderId', accessToken: accessToken),
  );

  Future<PaymentOperation> getOrderPayment({
    required String accessToken,
    required String orderId,
  }) async => PaymentOperation.fromJson(
    await _send('GET', '/orders/$orderId/payment', accessToken: accessToken),
  );

  Future<OrderEta> getOrderEta({
    required String accessToken,
    required String orderId,
  }) async => OrderEta.fromJson(
    await _send('GET', '/orders/$orderId/eta', accessToken: accessToken),
  );

  Future<void> cancelVendorOrder({
    required String accessToken,
    required VendorOrder vendorOrder,
    required String idempotencyKey,
    String? reasonCode,
  }) async {
    await _send(
      'POST',
      '/vendor-orders/${vendorOrder.id}/cancel',
      accessToken: accessToken,
      idempotencyKey: idempotencyKey,
      version: vendorOrder.version,
      body: {'reason_code': ?reasonCode},
    );
  }

  /// Answers "Did you get your order?" for a delivery the shop marked done.
  Future<void> answerShopDelivery({
    required String accessToken,
    required VendorOrder vendorOrder,
    required String idempotencyKey,
    required bool received,
    String note = '',
  }) async {
    await _send(
      'POST',
      '/vendor-orders/${vendorOrder.id}/delivery-answer',
      accessToken: accessToken,
      idempotencyKey: idempotencyKey,
      body: {'received': received, 'note': note},
    );
  }

  // ─── Replacements ───────────────────────────────────────────────────────────

  Future<List<SubstitutionCase>> listSubstitutionCases({
    required String accessToken,
  }) async {
    final list = await _sendList(
      'GET',
      '/substitution-cases',
      accessToken: accessToken,
    );
    return list.map(SubstitutionCase.fromJson).toList(growable: false);
  }

  Future<SubstitutionCase> decideSubstitutionCase({
    required String accessToken,
    required SubstitutionCase substitutionCase,
    required bool accept,
    required String idempotencyKey,
  }) async => SubstitutionCase.fromJson(
    await _send(
      'POST',
      '/substitution-cases/${substitutionCase.id}/${accept ? 'accept' : 'reject'}',
      accessToken: accessToken,
      idempotencyKey: idempotencyKey,
      version: substitutionCase.version,
    ),
  );

  Future<SubstitutionProposal> getSubstitution({
    required String accessToken,
    required String proposalId,
  }) async => SubstitutionProposal.fromJson(
    await _send('GET', '/substitutions/$proposalId', accessToken: accessToken),
  );

  Future<SubstitutionProposal> decideSubstitution({
    required String accessToken,
    required SubstitutionProposal proposal,
    required bool approve,
    required String idempotencyKey,
  }) async => SubstitutionProposal.fromJson(
    await _send(
      'POST',
      '/substitutions/${proposal.id}/${approve ? 'approve' : 'reject'}',
      accessToken: accessToken,
      idempotencyKey: idempotencyKey,
      version: proposal.version,
    ),
  );

  /// Replacement proposals across an order's vendor orders.
  Future<List<SubstitutionProposal>> listOrderSubstitutions({
    required String accessToken,
    required String orderId,
  }) async => _proposals(
    await _request(
      'GET',
      '/orders/$orderId/substitutions',
      accessToken: accessToken,
    ),
  );

  /// Replacement proposals for one shortage case.

  Future<List<SubstitutionProposal>> listCaseProposals({
    required String accessToken,
    required String caseId,
  }) async => _proposals(
    await _request(
      'GET',
      '/substitution-cases/$caseId/proposals',
      accessToken: accessToken,
    ),
  );

  static List<SubstitutionProposal> _proposals(Object? data) {
    final list = data is Map ? data['proposals'] : data;
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((p) => SubstitutionProposal.fromJson(Map<String, dynamic>.from(p)))
        .toList(growable: false);
  }

  // ─── Problems ───────────────────────────────────────────────────────────────

  Future<OrderSupportCase> reportProblem({
    required String accessToken,
    required String orderId,
    required String vendorOrderId,
    required SupportCategory category,
    required String description,
    required List<String> lineIds,
    required String idempotencyKey,
  }) async => OrderSupportCase.fromJson(
    await _send(
      'POST',
      '/orders/$orderId/support-cases',
      accessToken: accessToken,
      idempotencyKey: idempotencyKey,
      body: {
        'category': category.wire,
        'description': description,
        'vendor_order_ref': vendorOrderId,
        'line_refs': lineIds,
      },
    ),
  );

  Future<List<OrderSupportCase>> listProblems({
    required String accessToken,
    required String orderId,
  }) async {
    final data = await _send(
      'GET',
      '/orders/$orderId/support-cases',
      accessToken: accessToken,
    );
    return (data['cases'] as List? ?? const [])
        .whereType<Map>()
        .map((c) => OrderSupportCase.fromJson(Map<String, dynamic>.from(c)))
        .toList(growable: false);
  }

  // ─── After-order changes ────────────────────────────────────────────────────

  Future<CommercialChange> requestChange({
    required String accessToken,
    required String orderId,
    required String sessionId,
    required String planId,
    required String idempotencyKey,
  }) async => CommercialChange.fromJson(
    await _send(
      'POST',
      '/orders/$orderId/commercial-changes',
      accessToken: accessToken,
      idempotencyKey: idempotencyKey,
      body: {'checkout_session_id': sessionId, 'fulfilment_plan_id': planId},
    ),
  );

  /// Creates (or returns) the server-owned cart a change is priced from.
  /// 409 means the order is past its change window.
  Future<ChangeCart> openChangeCart({
    required String accessToken,
    required String orderId,
    required String idempotencyKey,
  }) async => ChangeCart.fromJson(
    await _send(
      'POST',
      '/orders/$orderId/change-cart',
      accessToken: accessToken,
      idempotencyKey: idempotencyKey,
      body: const {},
    ),
  );

  Future<CommercialChange> getChange({
    required String accessToken,
    required String orderId,
    required String changeId,
  }) async => CommercialChange.fromJson(
    await _send(
      'GET',
      '/orders/$orderId/commercial-changes/$changeId',
      accessToken: accessToken,
    ),
  );

  Future<CommercialChange> decideChange({
    required String accessToken,
    required CommercialChange change,
    required bool approve,
    required String idempotencyKey,
  }) async => CommercialChange.fromJson(
    await _send(
      'POST',
      '/commercial-changes/${change.id}/${approve ? 'approve' : 'reject'}',
      accessToken: accessToken,
      idempotencyKey: idempotencyKey,
      body: approve
          ? {'quote_fingerprint': change.replacementFingerprint}
          : const {},
    ),
  );

  // --- Basket optimisation and recurring baskets ---

  /// Prices cheaper ways to buy the customer's active shop cart.
  Future<BasketOptimization> optimizeCart({
    required String accessToken,
    SubstitutionAllowance allowance =
        SubstitutionAllowance.sameProductAnyVendor,
    DeliverySpeed? speed,
  }) async => BasketOptimization.fromJson(
    await _send(
      'POST',
      '/basket/cart/optimize',
      accessToken: accessToken,
      body: {
        'substitution_allowance': allowance.wire,
        'fulfilment_preference': ?speed?.wire,
      },
    ),
  );

  Future<BasketVariant> getBasketProposal({
    required String accessToken,
    required String proposalId,
  }) async => BasketVariant.fromJson(
    await _send(
      'GET',
      '/basket/proposals/$proposalId',
      accessToken: accessToken,
    ),
  );

  /// Rewrites the active cart to the proposal. The cart must be requoted.
  Future<BasketAcceptance> acceptBasketProposal({
    required String accessToken,
    required String proposalId,
  }) async => BasketAcceptance.fromJson(
    await _send(
      'POST',
      '/basket/proposals/$proposalId/accept',
      accessToken: accessToken,
    ),
  );

  Future<List<RecurringBasket>> listRecurringBaskets({
    required String accessToken,
  }) async {
    final data = await _send(
      'GET',
      '/basket/recurring',
      accessToken: accessToken,
    );
    return readTemplates(data);
  }

  static List<RecurringBasket> readTemplates(Map<String, dynamic> data) =>
      (data['templates'] as List? ?? const [])
          .whereType<Map>()
          .map((t) => RecurringBasket.fromJson(Map<String, dynamic>.from(t)))
          .toList(growable: false);

  Future<RecurringBasket> createRecurringBasket({
    required String accessToken,
    required RecurringBasketDraft draft,
  }) async => RecurringBasket.fromJson(
    await _send(
      'POST',
      '/basket/recurring',
      accessToken: accessToken,
      body: draft.toJson(),
    ),
  );

  Future<RecurringBasket> getRecurringBasket({
    required String accessToken,
    required String templateId,
  }) async => RecurringBasket.fromJson(
    await _send(
      'GET',
      '/basket/recurring/$templateId',
      accessToken: accessToken,
    ),
  );

  Future<RecurringBasket> updateRecurringBasket({
    required String accessToken,
    required RecurringBasket basket,
    required RecurringBasketDraft draft,
  }) async => RecurringBasket.fromJson(
    await _send(
      'PUT',
      '/basket/recurring/${basket.id}',
      accessToken: accessToken,
      query: {'expected_version': '${basket.version}'},
      body: draft.toJson(),
    ),
  );

  Future<RecurringBasket> setRecurringBasketEnabled({
    required String accessToken,
    required RecurringBasket basket,
    required bool enabled,
  }) async => RecurringBasket.fromJson(
    await _send(
      'PUT',
      '/basket/recurring/${basket.id}/state',
      accessToken: accessToken,
      query: {'expected_version': '${basket.version}'},
      body: {'enabled': enabled},
    ),
  );

  Future<BasketOccurrence> generateRecurringBasket({
    required String accessToken,
    required String templateId,
  }) async => BasketOccurrence.fromJson(
    await _send(
      'POST',
      '/basket/recurring/$templateId/generate',
      accessToken: accessToken,
    ),
  );

  Future<List<BasketOccurrence>> listBasketOccurrences({
    required String accessToken,
    required String templateId,
  }) async {
    final data = await _send(
      'GET',
      '/basket/recurring/$templateId/occurrences',
      accessToken: accessToken,
    );
    return (data['occurrences'] as List? ?? const [])
        .whereType<Map>()
        .map((o) => BasketOccurrence.fromJson(Map<String, dynamic>.from(o)))
        .toList(growable: false);
  }

  // ─── Transport ──────────────────────────────────────────────────────────────

  Future<Map<String, dynamic>> _send(
    String method,
    String path, {
    required String accessToken,
    Map<String, dynamic>? body,
    Map<String, String>? query,
    String? idempotencyKey,
    int? version,
  }) async {
    final data = await _request(
      method,
      path,
      accessToken: accessToken,
      body: body,
      query: query,
      idempotencyKey: idempotencyKey,
      version: version,
    );
    return data is Map ? Map<String, dynamic>.from(data) : const {};
  }

  Future<List<Map<String, dynamic>>> _sendList(
    String method,
    String path, {
    required String accessToken,
  }) async {
    final data = await _request(method, path, accessToken: accessToken);
    if (data is! List) return const [];
    return data
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList(growable: false);
  }

  Future<Object?> _request(
    String method,
    String path, {
    required String accessToken,
    Map<String, dynamic>? body,
    Map<String, String>? query,
    String? idempotencyKey,
    int? version,
  }) async {
    try {
      final uri = _config.uri(path, query);
      final headers = {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        'Authorization': 'Bearer $accessToken',
        'Idempotency-Key': ?idempotencyKey,
        if (version != null) 'If-Match': '"$version"',
      };
      final encoded = body == null ? null : jsonEncode(body);
      final response = switch (method) {
        'GET' => await _client.get(uri, headers: headers),
        'POST' => await _client.post(
          uri,
          headers: headers,
          body: encoded ?? '{}',
        ),
        'PUT' => await _client.put(
          uri,
          headers: headers,
          body: encoded ?? '{}',
        ),
        'PATCH' => await _client.patch(
          uri,
          headers: headers,
          body: encoded ?? '{}',
        ),
        'DELETE' => await _client.delete(uri, headers: headers, body: encoded),
        _ => throw UnsupportedError('Unsupported HTTP method: $method'),
      };

      final decoded = _decode(response);
      if (response.statusCode < 200 ||
          response.statusCode >= 300 ||
          decoded['success'] != true) {
        throw ApiException.fromErrorEnvelope(
          decoded,
          statusCode: response.statusCode,
        );
      }
      return decoded['data'];
    } on ApiException catch (error) {
      if (error.isAuthFailure) onAuthFailure?.call();
      rethrow;
    } catch (error) {
      throw ApiException.network(error);
    }
  }

  Map<String, dynamic> _decode(http.Response response) {
    if (response.body.isEmpty) return const {'success': true, 'data': {}};
    final decoded = jsonDecode(response.body);
    if (decoded is! Map) {
      return const {
        'success': false,
        'error': {'code': 'unknown', 'message': 'Unexpected response.'},
      };
    }
    final map = Map<String, dynamic>.from(decoded);
    // The delivery preview reports refusals as a bare {"code": ...} body.
    if (!map.containsKey('success') && map['code'] is String) {
      return {
        'success': false,
        'error': {
          'code': map['code'],
          'message': 'Delivery estimate unavailable.',
        },
      };
    }
    return map;
  }
}
