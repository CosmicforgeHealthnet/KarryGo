import 'dart:convert';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:customer/features/auth/data/customer_auth_api.dart';
import 'package:customer/features/auth/data/customer_session_store.dart';
import 'package:customer/features/auth/models/customer_auth_models.dart';
import 'package:customer/features/auth/state/customer_auth_controller.dart';
import 'package:customer/features/commerce/data/commerce_api.dart';
import 'package:customer/features/commerce/models/cart.dart';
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
          config: const ApiCoreConfig(baseUrl: 'http://localhost:8109/api/v1/media-files'),
          sessionStore: MemoryCustomerSessionStore(),
          client: MockClient((_) async => http.Response('{}', 500)),
        ),
      );
}

http.Response ok(Object data, {int status = 200}) =>
    http.Response(jsonEncode({'success': true, 'data': data}), status);

/// A scripted backend for one checkout. [planStatus] and [sessionStatus]
/// steer which branch of the flow the controller takes.
class _FakeBackend {
  _FakeBackend({this.sessionStatus = 'VALIDATED', this.planStatus = 'PLANNED', this.walletKobo = 1000000});

  final String sessionStatus;
  final String planStatus;
  final int walletKobo;
  final List<String> calls = [];
  int cartVersion = 1;
  bool cartHasItem = false;

  Map<String, dynamic> cart() => {
    'id': 'cart-1',
    'domain': 'FOOD',
    'status': 'ACTIVE',
    'food_branch_id': 'branch-1',
    'version': cartVersion,
    'delivery_address': {'source_address_ref': 'loc-1', 'title': 'Home', 'address': '1 Allen Ave'},
    'items': [
      if (cartHasItem)
        {'id': 'item-1', 'branch_id': 'branch-1', 'display_name': 'Jollof', 'quantity': 1, 'unit_price_minor_snapshot': 300000},
    ],
  };

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path;
    calls.add('${request.method} $path');
    if (path.endsWith('/customer/me')) return ok({'id': 'cust-1', 'phone': '+2348000000000', 'onboarding_status': 'complete'});
    if (path.endsWith('/wallets/me')) return ok({'available_kobo': walletKobo});
    if (path.endsWith('/commerce/carts') && request.method == 'POST') return ok(cart());
    if (path.endsWith('/carts/cart-1/items') && request.method == 'POST') {
      cartHasItem = true;
      cartVersion++;
      return ok(cart());
    }
    if (path.endsWith('/carts/cart-1')) return ok(cart());
    if (path.endsWith('/checkout-sessions')) {
      return ok({'id': 'sess-1', 'cart_id': 'cart-1', 'status': sessionStatus, 'failure_code': sessionStatus == 'FAILED' ? 'STOCK_UNAVAILABLE' : '', 'groups': []}, status: 201);
    }
    if (path.endsWith('/checkout-sessions/sess-1/cancel')) return ok({'id': 'sess-1', 'status': 'CANCELLED'});
    if (path.endsWith('/fulfilment-plan')) {
      return ok({
        'id': 'plan-1',
        'status': planStatus,
        'groups': [
          {'business_id': 'v-1', 'branch_id': 'branch-1', 'serviceable': planStatus == 'PLANNED', 'reason_code': planStatus == 'PLANNED' ? 'SERVICEABLE' : 'OUT_OF_SERVICE_AREA'},
        ],
        'missions': [],
      });
    }
    if (path.endsWith('/checkout/sess-1/quotes')) {
      return ok({'quote_id': 'q-1', 'quote_fingerprint': 'fp-1', 'state': 'QUOTED', 'final_payable_minor': 350000, 'max_authorized_total_minor': 350000}, status: 201);
    }
    if (path.endsWith('/quotes/q-1/approve')) {
      return ok({'quote_id': 'q-1', 'quote_fingerprint': 'fp-1', 'state': 'APPROVED', 'final_payable_minor': 350000, 'max_authorized_total_minor': 350000});
    }
    if (path.endsWith('/quotes/q-1/payment')) {
      return ok({
        'order': {'parent_order_id': 'order-1', 'state': 'CREATED', 'domain': 'FOOD', 'vendor_orders': []},
        'payment': {'parent_order_id': 'order-1', 'state': 'HELD'},
      });
    }
    if (path.endsWith('/orders/order-1')) {
      return ok({'parent_order_id': 'order-1', 'state': 'IN_PROGRESS', 'domain': 'FOOD', 'vendor_orders': []});
    }
    if (path.endsWith('/commerce/orders')) return ok({'orders': []});
    return http.Response(jsonEncode({'success': false, 'error': {'code': 'not_found', 'message': 'no route $path'}}), 404);
  }
}

Future<CommerceController> _buildController(_FakeBackend backend) async {
  final client = MockClient(backend.handle);
  final sessionStore = MemoryCustomerSessionStore();
  await sessionStore.saveSession(CustomerSession(
    accessToken: 'access-1',
    refreshToken: 'refresh-1',
    expiresAt: DateTime.now().add(const Duration(hours: 1)),
    customer: const CustomerProfile(id: 'cust-1', phone: '+2348000000000', onboardingStatus: 'complete'),
  ));
  final auth = CustomerAuthController(
    api: CustomerAuthApi(config: ApiCoreConfig(baseUrl: 'http://localhost:8101/api/v1/customer'), client: client),
    sessionStore: sessionStore,
    mediaUploadService: _StubMediaUploadService(),
  );
  await auth.initialize();
  return CommerceController(
    api: CommerceApi(config: ApiCoreConfig(baseUrl: 'http://localhost:8112/api/v1/commerce'), client: client),
    authController: auth,
    walletApi: WalletApi(config: ApiCoreConfig(baseUrl: 'http://localhost:8105/api/v1/payment-wallet'), client: client),
  );
}

void main() {
  const line = CartLineRequest(itemRef: 'food-1', quantity: 1);

  test('checkout runs from cart to a placed order', () async {
    final backend = _FakeBackend();
    final controller = await _buildController(backend);
    expect(await controller.addToCart(CommerceDomain.food, line), isTrue);
    expect(controller.cart(CommerceDomain.food)!.itemCount, 1);

    await controller.beginCheckout(CommerceDomain.food);
    expect(controller.checkout.step, CheckoutStep.review);
    expect(controller.checkout.quote!.finalPayableMinor, 350000);
    expect(controller.checkout.walletShort, isFalse);

    await controller.placeOrder();
    expect(controller.checkout.step, CheckoutStep.placed);
    expect(controller.checkout.order!.id, 'order-1');
    expect(backend.calls, containsAllInOrder([
      'POST /api/v1/commerce/checkout-sessions',
      'POST /api/v1/commerce/checkout/sess-1/fulfilment-plan',
      'POST /api/v1/commerce/checkout/sess-1/quotes',
      'POST /api/v1/commerce/quotes/q-1/approve',
      'POST /api/v1/commerce/quotes/q-1/payment',
    ]));
  });

  test('a short wallet blocks payment', () async {
    final controller = await _buildController(_FakeBackend(walletKobo: 1000));
    await controller.addToCart(CommerceDomain.food, line);
    await controller.beginCheckout(CommerceDomain.food);
    expect(controller.checkout.step, CheckoutStep.review);
    expect(controller.checkout.walletShort, isTrue);
  });

  test('an undeliverable plan stops before pricing', () async {
    final backend = _FakeBackend(planStatus: 'UNSERVICEABLE');
    final controller = await _buildController(backend);
    await controller.addToCart(CommerceDomain.food, line);
    await controller.beginCheckout(CommerceDomain.food);
    expect(controller.checkout.step, CheckoutStep.cannotDeliver);
    expect(controller.checkout.plan!.unserviceable.single.reasonCode, 'OUT_OF_SERVICE_AREA');
    expect(backend.calls.where((call) => call.contains('/quotes')), isEmpty);
  });

  test('a failed stock check asks for cart changes and releases the session on leave', () async {
    final backend = _FakeBackend(sessionStatus: 'FAILED');
    final controller = await _buildController(backend);
    await controller.addToCart(CommerceDomain.food, line);
    await controller.beginCheckout(CommerceDomain.food);
    expect(controller.checkout.step, CheckoutStep.needsCartChanges);

    await controller.abandonCheckout();
    expect(controller.checkout.step, CheckoutStep.idle);
    expect(backend.calls, contains('POST /api/v1/commerce/checkout-sessions/sess-1/cancel'));
  });

  test('a food cart from another restaurant is detected before adding', () async {
    final controller = await _buildController(_FakeBackend());
    await controller.addToCart(CommerceDomain.food, line);
    expect(controller.wouldReplaceFoodCart('branch-1'), isFalse);
    expect(controller.wouldReplaceFoodCart('branch-2'), isTrue);
  });
}
