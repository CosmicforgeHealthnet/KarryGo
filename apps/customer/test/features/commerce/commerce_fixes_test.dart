import 'dart:convert';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:customer/features/auth/data/customer_auth_api.dart';
import 'package:customer/features/auth/data/customer_session_store.dart';
import 'package:customer/features/auth/models/customer_auth_models.dart';
import 'package:customer/features/auth/state/customer_auth_controller.dart';
import 'package:customer/features/commerce/data/commerce_api.dart';
import 'package:customer/features/commerce/data/commerce_media.dart';
import 'package:customer/features/commerce/models/catalogue.dart';
import 'package:customer/features/commerce/models/checkout.dart';
import 'package:customer/features/commerce/models/orders.dart';
import 'package:customer/features/commerce/models/storefront.dart';
import 'package:customer/features/commerce/state/commerce_controller.dart';
import 'package:customer/features/media/data/media_file_api.dart';
import 'package:customer/features/media/data/media_upload_service.dart';
import 'package:customer/features/wallet/data/wallet_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _StubMediaUploadService extends MediaUploadService {
  _StubMediaUploadService()
    : super(
        api: MediaFileApi(
          config: const ApiCoreConfig(
            baseUrl: 'http://localhost:8109/api/v1/media-files',
          ),
          sessionStore: MemoryCustomerSessionStore(),
          client: MockClient((_) async => http.Response('{}', 500)),
        ),
      );
}

http.Response ok(Object data, {int status = 200}) =>
    http.Response(jsonEncode({'success': true, 'data': data}), status);

http.Response fail(int status, String code) => http.Response(
  jsonEncode({
    'success': false,
    'error': {'code': code, 'message': code},
  }),
  status,
);

typedef Handler = http.Response? Function(http.Request request);

Future<CommerceController> buildController(
  Handler handler,
  List<http.Request> requests, {
  String phone = '+2348000000000',
}) async {
  final client = MockClient((request) async {
    requests.add(request);
    final path = request.url.path;
    if (path.endsWith('/customer/me')) {
      return ok({
        'id': 'cust-1',
        'phone': phone,
        'onboarding_status': 'complete',
      });
    }
    if (path.endsWith('/wallets/me')) return ok({'available_kobo': 1000000});
    return handler(request) ?? fail(404, 'not_found');
  });
  final store = MemoryCustomerSessionStore();
  await store.saveSession(
    CustomerSession(
      accessToken: 'access-1',
      refreshToken: 'refresh-1',
      expiresAt: DateTime.now().add(const Duration(hours: 1)),
      customer: CustomerProfile(
        id: 'cust-1',
        phone: phone,
        onboardingStatus: 'complete',
      ),
    ),
  );
  final auth = CustomerAuthController(
    api: CustomerAuthApi(
      config: ApiCoreConfig(baseUrl: 'http://localhost:8101/api/v1/customer'),
      client: client,
    ),
    sessionStore: store,
    mediaUploadService: _StubMediaUploadService(),
  );
  await auth.initialize();
  return CommerceController(
    api: CommerceApi(
      config: ApiCoreConfig(baseUrl: 'https://api.test/api/v1/commerce'),
      client: client,
    ),
    authController: auth,
    walletApi: WalletApi(
      config: ApiCoreConfig(
        baseUrl: 'http://localhost:8105/api/v1/payment-wallet',
      ),
      client: client,
    ),
  );
}

Map<String, dynamic> cartJson({List<Map<String, dynamic>> items = const []}) =>
    {
      'id': 'cart-1',
      'domain': 'SHOP',
      'status': 'ACTIVE',
      'version': 1,
      'delivery_address': {
        'source_address_ref': 'loc-1',
        'title': 'Home',
        'address': '1 Allen Ave',
      },
      'items': items,
    };

void main() {
  group('ParentOrder.isTerminal', () {
    ParentOrder order(String state, [List<Map<String, dynamic>>? vendors]) =>
        ParentOrder.fromJson({
          'parent_order_id': 'o',
          'state': state,
          'vendor_orders': ?vendors,
        });

    test('uses the parent state when vendor orders are absent', () {
      for (final state in [
        'COMPLETED',
        'PARTIALLY_COMPLETED',
        'CANCELLED',
        'REFUNDED',
        'PARTIALLY_REFUNDED',
      ]) {
        expect(order(state).isTerminal, isTrue, reason: state);
      }
      expect(order('IN_PROGRESS').isTerminal, isFalse);
      expect(order('CREATED').isTerminal, isFalse);
    });

    test('uses vendor orders when present', () {
      expect(
        order('COMPLETED', [
          {'vendor_order_id': 'v', 'status': 'PREPARING'},
        ]).isTerminal,
        isFalse,
      );
    });
  });

  test('customerCancellable matches the server lifecycle', () {
    const allowed = [
      'CREATED',
      'PENDING_PAYMENT',
      'PAID',
      'SENT_TO_VENDOR',
      'ACCEPTED',
      'PREPARING',
      'PICKING',
      'PACKING',
      'READY_FOR_PICKUP',
    ];
    VendorOrder vo(String status) =>
        VendorOrder.fromJson({'vendor_order_id': 'v', 'status': status});
    for (final status in allowed) {
      expect(vo(status).customerCancellable, isTrue, reason: status);
    }
    for (final status in ['HANDED_OVER', 'PICKED_UP', 'DELIVERED', 'READY']) {
      expect(vo(status).customerCancellable, isFalse, reason: status);
    }
  });

  test('a shop-marked delivery asks the customer only while waiting', () {
    VendorOrder vo(Map<String, dynamic>? shop) => VendorOrder.fromJson({
      'vendor_order_id': 'v',
      'status': 'DELIVERED',
      'shop_delivery': ?shop,
    });
    expect(vo(null).awaitsDeliveryAnswer, isFalse);
    expect(vo({'outcome': 'WAITING'}).awaitsDeliveryAnswer, isTrue);
    expect(vo({'outcome': 'CONFIRMED'}).awaitsDeliveryAnswer, isFalse);
    expect(vo({'outcome': 'DISPUTED'}).shopDeliveryOutcome, 'DISPUTED');
  });

  test('a shop rider on the way shows on the map with the drop-off', () {
    OrderDelivery d(Map<String, dynamic> extra) => OrderDelivery.fromJson({
      'status': 'picked_up',
      'chat_reference': 'cvm_1',
      ...extra,
    });
    final onMap = d({
      'rider_location': {'latitude': 6.5, 'longitude': 3.3},
      'destination': {'latitude': 6.6, 'longitude': 3.4},
    });
    expect(onMap.ownRiderOnMap, isTrue);
    expect(onMap.riderAt?.lat, 6.5);
    expect(onMap.destination?.lng, 3.4);
    expect(d({}).ownRiderOnMap, isFalse);
  });

  test('search hits out of stock or unavailable are not available', () {
    SearchHit hit(String status) =>
        SearchHit.fromJson({'name': 'x', 'availability_status': status});
    expect(hit('UNAVAILABLE').available, isFalse);
    expect(hit('OUT_OF_STOCK').available, isFalse);
    expect(hit('AVAILABLE').available, isTrue);
  });

  test('commerce media loads https and app media paths, never http', () {
    CommerceMedia.configure(
      apiBaseUrl: 'https://api.test/api/v1/commerce',
      accessToken: () => 'tok',
    );
    expect(CommerceMedia.resolve('http://evil.test/a.png'), isNull);
    expect(CommerceMedia.resolve('media/abc'), isNull);
    expect(CommerceMedia.resolve('https://cdn.test/a.png')!.headers, isNull);
    final media = CommerceMedia.resolve('/api/v1/commerce/media/ref-1')!;
    expect(media.url, 'https://api.test/api/v1/commerce/media/ref-1');
    expect(media.headers, {'Authorization': 'Bearer tok'});
  });

  test('orderAgain loads the full order when given a summary', () async {
    final requests = <http.Request>[];
    final controller = await buildController((request) {
      final path = request.url.path;
      if (path.endsWith('/orders/o-1')) {
        return ok({
          'parent_order_id': 'o-1',
          'domain': 'SHOP',
          'state': 'COMPLETED',
          'vendor_orders': [
            {
              'vendor_order_id': 'v-1',
              'status': 'COMPLETED',
              'lines': [
                {'id': 'l-1', 'item_ref': 'p-1', 'quantity': 2},
              ],
            },
          ],
        });
      }
      if (path.endsWith('/carts')) return ok(cartJson());
      if (path.endsWith('/carts/cart-1/items')) return ok(cartJson());
      return null;
    }, requests);

    final summary = ParentOrder.fromJson({
      'parent_order_id': 'o-1',
      'domain': 'SHOP',
      'state': 'COMPLETED',
    });
    final skipped = await controller.orderAgain(summary);

    expect(skipped, 0);
    final paths = requests.map((r) => '${r.method} ${r.url.path}').toList();
    expect(
      paths,
      containsAllInOrder([
        'GET /api/v1/commerce/orders/o-1',
        'POST /api/v1/commerce/carts/cart-1/items',
      ]),
    );
  });

  test('a new quote gets fresh approval and payment keys', () async {
    final requests = <http.Request>[];
    var approvals = 0;
    final controller = await buildController((request) {
      final path = request.url.path;
      if (path.endsWith('/carts') || path.endsWith('/carts/cart-1')) {
        return ok(
          cartJson(
            items: [
              {'id': 'i-1', 'quantity': 1, 'unit_price_minor_snapshot': 100},
            ],
          ),
        );
      }
      if (path.endsWith('/checkout-sessions')) {
        return ok({'id': 's-1', 'status': 'VALIDATED'});
      }
      if (path.endsWith('/fulfilment-plan')) {
        return ok({'id': 'p-1', 'status': 'PLANNED'});
      }
      if (path.endsWith('/quotes')) {
        return ok({'quote_id': 'q-1', 'quote_fingerprint': 'fp'});
      }
      if (path.endsWith('/approve')) {
        approvals++;
        return fail(500, 'internal_error');
      }
      return null;
    }, requests);

    await controller.openCart(CommerceDomain.shop);
    await controller.beginCheckout(CommerceDomain.shop);
    await controller.placeOrder();
    await controller.applyCoupon('SAVE');
    await controller.placeOrder();

    expect(approvals, 2);
    final keys = requests
        .where((r) => r.url.path.endsWith('/approve'))
        .map((r) => r.headers['Idempotency-Key'])
        .toList();
    expect(keys[0], isNot(keys[1]));
  });

  test('search falls back to storefront catalogues when disabled', () async {
    final requests = <http.Request>[];
    final controller = await buildController((request) {
      final path = request.url.path;
      if (path.endsWith('/shop/search')) return fail(404, 'not_found');
      if (path.endsWith('/shop/branches')) {
        return ok({
          'storefronts': [
            {'branch_id': 'b-1', 'name': 'Corner Shop', 'capabilities': []},
          ],
        });
      }
      if (path.endsWith('/shop/branches/b-1/catalogue')) {
        expect(request.url.queryParameters['q'], 'rice');
        return ok({
          'items': [
            {
              'product_ref': 'p-1',
              'product_name': 'Rice',
              'sellability': {'sellable': true},
            },
          ],
        });
      }
      return null;
    }, requests);
    controller.setLocation(
      const BrowseLocation(latitude: 6.5, longitude: 3.3, label: 'Home'),
    );

    final hits = await controller.search(CommerceDomain.shop, 'rice');

    expect(hits.single.name, 'Rice');
    expect(hits.single.branchRef, 'b-1');
  });

  group('new endpoints', () {
    late List<http.Request> requests;
    CommerceApi api(Object data) {
      requests = [];
      return CommerceApi(
        config: ApiCoreConfig(baseUrl: 'https://api.test/api/v1/commerce'),
        client: MockClient((request) async {
          requests.add(request);
          return ok(data);
        }),
      );
    }

    test('lists order substitutions', () async {
      final proposals = await api({
        'proposals': [
          {
            'proposal_id': 'sp-1',
            'case_id': 'c-1',
            'replacement_name': 'Brown rice',
            'proposed_quantity': 2,
            'proposed_price_minor': 5000,
            'price_difference_minor': 500,
            'status': 'PENDING',
            'version': 3,
          },
        ],
      }).listOrderSubstitutions(accessToken: 't', orderId: 'o-1');
      expect(
        requests.single.url.path,
        '/api/v1/commerce/orders/o-1/substitutions',
      );
      final p = proposals.single;
      expect(p.replacementName, 'Brown rice');
      expect(p.caseId, 'c-1');
      expect(p.priceDifferenceMinor, 500);
      expect(p.pending, isTrue);
    });

    test('lists case proposals', () async {
      await api({
        'proposals': [],
      }).listCaseProposals(accessToken: 't', caseId: 'c-1');
      expect(
        requests.single.url.path,
        '/api/v1/commerce/substitution-cases/c-1/proposals',
      );
    });

    test('commercial change reads the replacement quote', () {
      final change = CommercialChange.fromJson({
        'change_id': 'ch-1',
        'state': 'AWAITING_CUSTOMER_APPROVAL',
        'delta_minor': 1500,
        'original_total_minor': 10000,
        'replacement_quote': {
          'quote_fingerprint': 'fp-2',
          'final_payable_minor': 11500,
          'address_snapshot': {'address': '2 New Rd'},
        },
      });
      expect(change.awaitingApproval, isTrue);
      expect(change.replacementFingerprint, 'fp-2');
      expect(change.replacementTotalMinor, 11500);
      expect(change.replacementAddress, '2 New Rd');
    });

    test('optimizes the cart and accepts a proposal', () async {
      final result = await api({
        'variants': [
          {
            'proposal_id': 'bp-1',
            'objective': 'VALUE',
            'merchandise_total_minor': 900,
            'vendor_count': 2,
          },
        ],
      }).optimizeCart(accessToken: 't');
      expect(requests.single.url.path, '/api/v1/commerce/basket/cart/optimize');
      expect(
        jsonDecode(requests.single.body)['substitution_allowance'],
        'SAME_PRODUCT_ANY_VENDOR',
      );
      expect(result.cheaperThan(1000).single.proposalId, 'bp-1');
      expect(result.cheaperThan(800), isEmpty);

      final accepted = await api({
        'cart_ref': 'cart-1',
        'cart_version': 4,
        'requote_required': true,
      }).acceptBasketProposal(accessToken: 't', proposalId: 'bp-1');
      expect(
        requests.single.url.path,
        '/api/v1/commerce/basket/proposals/bp-1/accept',
      );
      expect(accepted.requoteRequired, isTrue);
    });

    test('recurring basket endpoints', () async {
      final basketJson = {
        'template_id': 'rb-1',
        'name': 'Weekly',
        'cadence': 'WEEKLY',
        'enabled': true,
        'version': 2,
        'requirements': [
          {'ref': 'r', 'product_ref': 'p', 'quantity': 3},
        ],
      };
      final list = await api({
        'templates': [basketJson],
      }).listRecurringBaskets(accessToken: 't');
      expect(requests.single.url.path, '/api/v1/commerce/basket/recurring');
      expect(list.single.itemCount, 3);

      await api(basketJson).setRecurringBasketEnabled(
        accessToken: 't',
        basket: list.single,
        enabled: false,
      );
      expect(requests.single.method, 'PUT');
      expect(
        requests.single.url.path,
        '/api/v1/commerce/basket/recurring/rb-1/state',
      );
      expect(requests.single.url.queryParameters['expected_version'], '2');

      final occurrence = await api({
        'generation_id': 'g-1',
        'state': 'AWAITING_APPROVAL',
        'proposal_id': 'bp-2',
        'comparison': {'optimized_final_total_minor': 4200},
      }).generateRecurringBasket(accessToken: 't', templateId: 'rb-1');
      expect(occurrence.needsApproval, isTrue);
      expect(occurrence.optimizedTotalMinor, 4200);

      await api({
        'occurrences': [],
      }).listBasketOccurrences(accessToken: 't', templateId: 'rb-1');
      expect(
        requests.single.url.path,
        '/api/v1/commerce/basket/recurring/rb-1/occurrences',
      );
    });
  });

  test('a delivery change is priced from the server change cart', () async {
    final requests = <http.Request>[];
    final controller = await buildController((request) {
      final path = request.url.path;
      if (path.endsWith('/orders/o-1/change-cart')) {
        return ok({
          'cart_id': 'cc-1',
          'cart_version': 1,
          'domain': 'SHOP',
          'parent_order_id': 'o-1',
          'created': true,
        }, status: 201);
      }
      if (path.endsWith('/carts/cc-1') ||
          path.endsWith('/carts/cc-1/delivery-address')) {
        return ok({...cartJson(), 'id': 'cc-1'});
      }
      if (path.endsWith('/checkout-sessions')) {
        expect(jsonDecode(request.body)['cart_id'], 'cc-1');
        return ok({'id': 's-9', 'status': 'VALIDATED'});
      }
      if (path.endsWith('/checkout/s-9/fulfilment-plan')) {
        expect(jsonDecode(request.body)['fulfilment_preference'], 'FASTEST');
        return ok({'id': 'p-9', 'status': 'PLANNED'});
      }
      return null;
    }, requests);
    final order = ParentOrder.fromJson({
      'parent_order_id': 'o-1',
      'domain': 'SHOP',
      'state': 'IN_PROGRESS',
    });

    final prepared = await controller.prepareDeliveryChange(
      order,
      savedLocationId: 'loc-2',
      speed: DeliverySpeed.fastest,
    );

    expect(prepared.session.id, 's-9');
    expect(prepared.plan.id, 'p-9');
    final change = requests.firstWhere(
      (r) => r.url.path.endsWith('/change-cart'),
    );
    expect(change.headers['Idempotency-Key'], isNotNull);
    expect(
      requests.map((r) => r.url.path),
      isNot(contains('/api/v1/commerce/carts')),
      reason: 'the active shopping cart is never opened',
    );
    expect(
      requests.map((r) => r.url.path),
      contains('/api/v1/commerce/carts/cc-1/delivery-address'),
    );
  });

  test('a closed change window reads as a friendly message', () async {
    final controller = await buildController((request) {
      if (request.url.path.endsWith('/change-cart')) {
        return fail(409, 'conflict');
      }
      return null;
    }, []);
    final order = ParentOrder.fromJson({
      'parent_order_id': 'o-1',
      'domain': 'SHOP',
    });
    await expectLater(
      controller.prepareDeliveryChange(order, speed: DeliverySpeed.balanced),
      throwsA(
        isA<ApiException>().having(
          (e) => e.message,
          'message',
          'This order can no longer be changed.',
        ),
      ),
    );
  });
}
