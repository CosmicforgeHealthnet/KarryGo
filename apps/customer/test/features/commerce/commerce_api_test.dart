import 'dart:convert';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:customer/features/commerce/data/commerce_api.dart';
import 'package:customer/features/commerce/models/cart.dart';
import 'package:customer/features/commerce/models/checkout.dart';
import 'package:customer/features/commerce/models/orders.dart';
import 'package:customer/features/commerce/models/storefront.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response ok(Object data, {int status = 200}) =>
    http.Response(jsonEncode({'success': true, 'data': data}), status);

Map<String, dynamic> cartJson({int version = 3, List<Map<String, dynamic>> items = const []}) => {
  'id': 'cart-1',
  'domain': 'FOOD',
  'status': 'ACTIVE',
  'food_branch_id': 'branch-1',
  'version': version,
  'items': items,
};

void main() {
  late List<http.Request> requests;

  CommerceApi buildApi(Future<http.Response> Function(http.Request) handler) {
    requests = [];
    return CommerceApi(
      config: ApiCoreConfig(baseUrl: 'http://localhost:8112/api/v1/commerce'),
      client: MockClient((request) {
        requests.add(request);
        return handler(request);
      }),
    );
  }

  test('lists storefronts for a location and domain', () async {
    final api = buildApi((_) async => ok({
          'storefronts': [
            {
              'branch_id': 'b-1', 'business_id': 'v-1', 'name': 'Ikeja Kitchen', 'brand_name': 'Mama Put',
              'media_refs': [], 'capabilities': ['RESTAURANT'], 'address_line1': '1 Allen Ave', 'city': 'Lagos',
              'region': 'Lagos', 'latitude': 6.6, 'longitude': 3.35, 'distance_meters': 1450, 'is_open': true,
              'accepting_orders': true, 'pickup_enabled': false, 'verified_brand': true,
            },
          ],
          'limit': 20,
          'offset': 0,
          'has_more': false,
        }));
    final page = await api.listStorefronts(
      accessToken: 't', domain: CommerceDomain.food, latitude: 6.5, longitude: 3.3);

    final uri = requests.single.url;
    expect(uri.path, '/api/v1/commerce/food/branches');
    expect(uri.queryParameters['lat'], '6.5');
    expect(requests.single.headers['Authorization'], 'Bearer t');
    final store = page.storefronts.single;
    expect(store.displayName, 'Mama Put');
    expect(store.canOrder, isTrue);
    expect(store.distanceLabel, '1.5 km');
  });

  test('cart writes carry an idempotency key and the cart version', () async {
    final api = buildApi((_) async => ok(cartJson(version: 4)));
    final cart = Cart.fromJson(cartJson());
    final updated = await api.addCartItem(
      accessToken: 't',
      cart: cart,
      idempotencyKey: 'key-1',
      line: const CartLineRequest(
        itemRef: 'item-1',
        quantity: 2,
        variantRef: 'v-1',
        options: [(groupRef: 'g-1', optionRef: 'm-1', quantity: 1)],
      ),
    );

    final request = requests.single;
    expect(request.method, 'POST');
    expect(request.url.path, '/api/v1/commerce/carts/cart-1/items');
    expect(request.headers['Idempotency-Key'], 'key-1');
    expect(request.headers['If-Match'], '"3"');
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    expect(body['item_ref'], 'item-1');
    expect(body['quantity'], 2);
    expect(body['options'], [
      {'group_ref': 'g-1', 'option_ref': 'm-1', 'quantity': 1},
    ]);
    expect(updated.version, 4);
  });

  test('cart quantity change uses PATCH', () async {
    final api = buildApi((_) async => ok(cartJson()));
    await api.updateCartItem(
      accessToken: 't', cart: Cart.fromJson(cartJson()), itemId: 'i-1', quantity: 3, idempotencyKey: 'k');
    expect(requests.single.method, 'PATCH');
    expect(jsonDecode(requests.single.body), {'quantity': 3});
  });

  test('delivery preview treats a not-ready cart as no estimate', () async {
    final api = buildApi((_) async => http.Response(jsonEncode({'code': 'DELIVERY_PREVIEW_NOT_READY'}), 422));
    expect(await api.deliveryPreview(accessToken: 't', cartId: 'cart-1'), isNull);
  });

  test('server errors surface as ApiException with the server message', () async {
    final api = buildApi((_) async => http.Response(
          jsonEncode({
            'success': false,
            'error': {'code': 'conflict', 'message': 'This cart can no longer be changed.'},
          }),
          409,
        ));
    expect(
      () => api.clearCart(accessToken: 't', cart: Cart.fromJson(cartJson()), idempotencyKey: 'k'),
      throwsA(isA<ApiException>()
          .having((e) => e.statusCode, 'status', 409)
          .having((e) => e.message, 'message', 'This cart can no longer be changed.')),
    );
  });

  test('an unserviceable plan exposes the reason per shop', () async {
    final api = buildApi((_) async => ok({
          'id': 'plan-1',
          'status': 'UNSERVICEABLE',
          'failure_code': 'GROUP_UNSERVICEABLE',
          'groups': [
            {'business_id': 'v-1', 'branch_id': 'b-1', 'serviceable': false, 'reason_code': 'OUT_OF_SERVICE_AREA'},
          ],
          'missions': [],
        }));
    final plan = await api.planDelivery(accessToken: 't', sessionId: 's-1', speed: DeliverySpeed.fastest);
    expect(jsonDecode(requests.single.body), {'fulfilment_preference': 'FASTEST'});
    expect(plan.planned, isFalse);
    expect(plan.unserviceable.single.reasonCode, 'OUT_OF_SERVICE_AREA');
  });

  test('paying a quote returns the order and the payment', () async {
    final api = buildApi((_) async => ok({
          'order': {'parent_order_id': 'o-1', 'state': 'CREATED', 'domain': 'FOOD', 'vendor_orders': []},
          'payment': {'parent_order_id': 'o-1', 'state': 'HELD'},
        }));
    const quote = CommerceQuote(
      id: 'q-1', fingerprint: 'fp', state: 'APPROVED', expired: false, currency: 'NGN',
      productSubtotalMinor: 0, deliverySubtotalMinor: 0, feeSubtotalMinor: 0, taxSubtotalMinor: 0,
      discountTotalMinor: 0, subsidyTotalMinor: 0, finalPayableMinor: 500000, maxAuthorizedTotalMinor: 500000,
      expiresAt: null, address: '',
    );
    final result = await api.payQuote(accessToken: 't', quote: quote, idempotencyKey: 'pay-1');
    expect(requests.single.url.path, '/api/v1/commerce/quotes/q-1/payment');
    expect(jsonDecode(requests.single.body), {'quote_fingerprint': 'fp'});
    expect(result.order.id, 'o-1');
    expect(result.payment.held, isTrue);
  });

  test('a no-rider cancellation is recognised on the order', () async {
    final api = buildApi((_) async => ok({
          'parent_order_id': 'o-1',
          'state': 'CANCELLED',
          'domain': 'FOOD',
          'vendor_orders': [
            {
              'vendor_order_id': 'vo-1', 'status': 'CANCELLED', 'cancelled_by': 'PLATFORM',
              'cancel_reason_code': 'NO_PROVIDER_FOUND', 'version': 4, 'lines': [],
            },
          ],
        }));
    final order = await api.getOrder(accessToken: 't', orderId: 'o-1');
    expect(order.anyNoRider, isTrue);
    expect(order.vendorOrders.single.statusLabel, 'Cancelled: no rider available');
    expect(order.isTerminal, isTrue);
  });

  test('substitution cases parse the customer view', () async {
    final api = buildApi((_) async => ok([
          {
            'case_id': 'case-1', 'parent_order_id': 'o-1', 'vendor_order_id': 'vo-1', 'order_line_id': 'line-1',
            'unavailable_quantity': 2, 'state': 'AWAITING_CUSTOMER', 'reason': 'Out of stock', 'version': 2,
          },
        ]));
    final cases = await api.listSubstitutionCases(accessToken: 't');
    expect(cases.single.needsDecision, isTrue);
    expect(cases.single.orderLineId, 'line-1');

    final decideApi = buildApi((_) async => ok(<String, dynamic>{'case_id': 'case-1', 'state': 'APPROVED', 'version': 3}));
    await decideApi.decideSubstitutionCase(
      accessToken: 't', substitutionCase: cases.single, accept: true, idempotencyKey: 'k');
    expect(requests.single.url.path, '/api/v1/commerce/substitution-cases/case-1/accept');
    expect(requests.single.headers['If-Match'], '"2"');
  });

  test('a problem report sends the category and lines', () async {
    final api = buildApi((_) async => ok({'link_ref': 'l-1', 'category': 'MISSING_ITEM', 'status': 'open'}, status: 201));
    final reported = await api.reportProblem(
      accessToken: 't',
      orderId: 'o-1',
      vendorOrderId: 'vo-1',
      category: SupportCategory.missingItem,
      description: 'The drink was missing.',
      lineIds: const ['line-1'],
      idempotencyKey: 'k',
    );
    expect(jsonDecode(requests.single.body), {
      'category': 'MISSING_ITEM',
      'description': 'The drink was missing.',
      'vendor_order_ref': 'vo-1',
      'line_refs': ['line-1'],
    });
    expect(reported.categoryLabel, 'Missing item');
  });
}
