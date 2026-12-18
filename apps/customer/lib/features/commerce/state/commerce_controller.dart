import 'dart:async';
import '../ui/store_rating.dart';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../auth/models/customer_auth_models.dart';
import '../../auth/state/customer_auth_controller.dart';
import '../../wallet/data/wallet_api.dart';
import '../data/commerce_api.dart';
import '../data/commerce_media.dart';
import '../models/cart.dart';
import '../models/basket.dart';
import '../models/catalogue.dart';
import '../models/checkout.dart';
import '../models/orders.dart';
import '../models/storefront.dart';

/// Where the customer wants things delivered while browsing.
class BrowseLocation {
  const BrowseLocation({
    required this.latitude,
    required this.longitude,
    required this.label,
    this.savedLocationId,
  });

  final double latitude;
  final double longitude;
  final String label;

  /// Set when the location is one of the customer's saved addresses, which is
  /// what checkout needs as the delivery address.
  final String? savedLocationId;
}

class StorefrontListState {
  const StorefrontListState({
    this.storefronts = const [],
    this.loading = false,
    this.loadingMore = false,
    this.hasMore = false,
    this.error,
  });

  final List<Storefront> storefronts;
  final bool loading;
  final bool loadingMore;
  final bool hasMore;
  final String? error;
}

enum CheckoutStep {
  idle,
  validating,
  needsCartChanges,
  planning,
  cannotDeliver,
  quoting,
  review,
  paying,
  placed,
  failed,
}

class CheckoutState {
  const CheckoutState({
    this.step = CheckoutStep.idle,
    this.domain,
    this.speed = DeliverySpeed.balanced,
    this.couponCode,
    this.session,
    this.plan,
    this.quote,
    this.order,
    this.walletBalanceMinor,
    this.error,
    this.scheduledFor,
  });

  final CheckoutStep step;
  final CommerceDomain? domain;
  final DeliverySpeed speed;
  final String? couponCode;
  final CheckoutSession? session;
  final FulfilmentPlan? plan;
  final CommerceQuote? quote;
  final ParentOrder? order;
  final int? walletBalanceMinor;
  final String? error;

  /// When the customer wants it delivered; null means as soon as possible.
  final DateTime? scheduledFor;

  bool get busy =>
      step == CheckoutStep.validating ||
      step == CheckoutStep.planning ||
      step == CheckoutStep.quoting ||
      step == CheckoutStep.paying;

  bool get walletShort =>
      quote != null &&
      walletBalanceMinor != null &&
      walletBalanceMinor! < quote!.finalPayableMinor;
}

/// Thrown when an item would join a food cart that belongs to another branch.
class CartBranchConflict implements Exception {
  const CartBranchConflict();
}

/// Browsing, carts and checkout for vendor commerce. Order tracking lives in
/// [CommerceOrderController], one per open order.
class CommerceController extends ChangeNotifier {
  final _foodPhotos = <String, Future<Map<String, List<String>>>>{};
  Future<List<String>> foodMediaFor(CartItem item) async =>
      item.imageUrls.isNotEmpty
      ? item.imageUrls
      : foodMediaForRef(item.branchId, item.itemRef);
  Future<List<String>> foodMediaForRef(String branchId, String itemRef) async {
    if (itemRef.isEmpty || branchId.isEmpty) return const [];
    final catalogue = _foodPhotos.putIfAbsent(branchId, () async {
      final token = accessToken();
      if (token == null) return <String, List<String>>{};
      final stores = storefronts(CommerceDomain.food).storefronts;
      final store = stores.where((s) => s.branchId == branchId).firstOrNull;
      final capability = store?.capabilities.firstOrNull ?? 'RESTAURANT';
      try {
        final data = await api.getFoodCatalogue(
          accessToken: token,
          branchId: branchId,
          capability: capability,
        );
        return {
          for (final menu in data.menus)
            for (final section in menu.sections)
              for (final food in section.items) food.ref: food.mediaRefs,
        };
      } catch (_) {
        _foodPhotos.remove(branchId);
        return <String, List<String>>{};
      }
    });
    final media = (await catalogue)[itemRef] ?? const <String>[];
    // A photo added after the menu was first read must still appear, so an
    // item without one is looked up again next time instead of staying blank.
    if (media.isEmpty) _foodPhotos.remove(branchId);
    return media;
  }

  final _shopPhotos = <String, Future<Map<String, List<String>>>>{};
  Future<List<String>> catalogueMediaFor(
    CommerceDomain domain,
    String branch,
    String itemRef,
    String name,
  ) async {
    if (domain == CommerceDomain.food) return foodMediaForRef(branch, itemRef);
    if (branch.isEmpty || itemRef.isEmpty) return const [];
    final key = '$branch:$name';
    final data = _shopPhotos.putIfAbsent(key, () async {
      final token = accessToken();
      if (token == null) return <String, List<String>>{};
      try {
        final page = await api.getShopCatalogue(
          accessToken: token,
          branchId: branch,
          query: name,
        );
        return {for (final item in page.items) item.productRef: item.mediaRefs};
      } catch (_) {
        _shopPhotos.remove(key);
        return <String, List<String>>{};
      }
    });
    final media = (await data)[itemRef] ?? const <String>[];
    if (media.isEmpty) _shopPhotos.remove(key);
    return media;
  }

  bool _disposed = false;
  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  CommerceController({
    required CommerceApi api,
    required CustomerAuthController authController,
    required WalletApi walletApi,
    this.savedLocationsLoader,
    FlutterSecureStorage? checkoutMemory,
  }) : _api = api,
       _auth = authController,
       _walletApi = walletApi,
       _checkoutMemory = checkoutMemory ?? const FlutterSecureStorage() {
    CommerceMedia.configure(apiBaseUrl: api.baseUrl, accessToken: accessToken);
    StoreRatings.configure(api: api, accessToken: accessToken);
  }

  final CommerceApi _api;
  final CustomerAuthController _auth;

  /// Remembers the open checkout session on the phone, so a checkout left by
  /// closing the app can be cancelled when the cart is next opened instead of
  /// keeping the cart locked until the server releases it (about 10 minutes).
  final FlutterSecureStorage _checkoutMemory;

  String? _checkoutMemoryKey(CommerceDomain domain) {
    if (_auth.isMock) return null;
    final customerId = _auth.state.session?.customer.id;
    return customerId == null || customerId.isEmpty
        ? null
        : 'commerce.checkout.$customerId.${domain.wire}';
  }

  Future<void> _rememberCheckout(
    CommerceDomain domain,
    String? sessionId,
  ) async {
    final key = _checkoutMemoryKey(domain);
    if (key == null) return;
    try {
      if (sessionId == null) {
        await _checkoutMemory.delete(key: key);
      } else {
        await _checkoutMemory.write(key: key, value: sessionId);
      }
    } catch (_) {}
  }

  /// Cancels a checkout this screen is not running (the app was closed during
  /// it). Returns true when the cart should be read again.
  Future<bool> _releaseForgottenCheckout(
    CommerceDomain domain,
    Cart cart,
  ) async {
    if (cart.status != CartStatus.checkoutInProgress) return false;
    if (_checkout.session != null && _checkout.domain == domain) return false;
    final key = _checkoutMemoryKey(domain);
    if (key == null) return false;
    String? sessionId;
    try {
      sessionId = await _checkoutMemory.read(key: key);
    } catch (_) {}
    if (sessionId == null || sessionId.isEmpty) return false;
    try {
      await _api.cancelCheckout(
        accessToken: await _token(),
        sessionId: sessionId,
        idempotencyKey: CommerceApi.newIdempotencyKey(),
      );
    } catch (_) {}
    await _rememberCheckout(domain, null);
    return true;
  }

  final WalletApi _walletApi;
  final Future<List<SavedLocation>> Function()? savedLocationsLoader;

  CommerceApi get api => _api;
  WalletApi get walletApi => _walletApi;

  String get customerEmail {
    final s = _auth.state;
    return s.profileEmail.trim().isNotEmpty
        ? s.profileEmail.trim()
        : s.email.trim();
  }

  String get customerName => _auth.state.profileName.trim();

  String get customerPhone => _auth.state.phone.trim();

  BrowseLocation? _location;
  final Map<CommerceDomain, StorefrontListState> _storefronts = {};
  final Map<CommerceDomain, Cart> _carts = {};
  final Set<CommerceDomain> _cartBusy = {};
  CheckoutState _checkout = const CheckoutState();
  List<ParentOrder> _orders = const [];
  bool _ordersLoading = false;
  String? _ordersError;
  String? _cartError;

  // Keys survive a retry of the same attempt so the server can deduplicate it.
  String? _checkoutKey;
  String? _quoteKey;
  String? _approveKey;
  String? _paymentKey;

  BrowseLocation? get location => _location;
  StorefrontListState storefronts(CommerceDomain domain) =>
      _storefronts[domain] ?? const StorefrontListState();
  Cart? cart(CommerceDomain domain) => _carts[domain];
  bool cartBusy(CommerceDomain domain) => _cartBusy.contains(domain);
  String? get cartError => _cartError;
  CheckoutState get checkout => _checkout;
  List<ParentOrder> get orders => _orders;
  bool get ordersLoading => _ordersLoading;
  String? get ordersError => _ordersError;

  String? accessToken() => _auth.state.session?.accessToken;

  CustomerSession? get session => _auth.state.session;

  Future<String> _token() async {
    final token = accessToken();
    if (token == null || token.isEmpty) {
      await _auth.handleAuthFailure();
      throw const ApiException(
        code: ApiErrorCode.unauthorized,
        message: 'Please sign in again.',
      );
    }
    return token;
  }

  Future<List<SavedLocation>> loadSavedLocations() async =>
      await savedLocationsLoader?.call() ?? const <SavedLocation>[];

  // ─── Browsing ───────────────────────────────────────────────────────────────

  void setLocation(BrowseLocation location) {
    _location = location;
    _storefronts.clear();
    notifyListeners();
  }

  /// Reloads every store list already shown, so open and closed are current.
  Future<void> refreshStorefronts() async {
    await Future.wait([
      for (final domain in _storefronts.keys.toList()) loadStorefronts(domain),
    ]);
  }

  Future<void> loadStorefronts(CommerceDomain domain) async {
    final location = _location;
    if (location == null) return;
    _storefronts[domain] = StorefrontListState(
      storefronts: storefronts(domain).storefronts,
      loading: true,
    );
    notifyListeners();
    try {
      final page = await _api.listStorefronts(
        accessToken: await _token(),
        domain: domain,
        latitude: location.latitude,
        longitude: location.longitude,
      );
      _storefronts[domain] = StorefrontListState(
        storefronts: page.storefronts,
        hasMore: page.hasMore,
      );
    } catch (error) {
      _storefronts[domain] = StorefrontListState(error: errorMessage(error));
    }
    notifyListeners();
  }

  Future<void> loadMoreStorefronts(CommerceDomain domain) async {
    final location = _location;
    final current = storefronts(domain);
    if (location == null || !current.hasMore || current.loadingMore) return;
    _storefronts[domain] = StorefrontListState(
      storefronts: current.storefronts,
      hasMore: current.hasMore,
      loadingMore: true,
    );
    notifyListeners();
    try {
      final page = await _api.listStorefronts(
        accessToken: await _token(),
        domain: domain,
        latitude: location.latitude,
        longitude: location.longitude,
        offset: current.storefronts.length,
      );
      _storefronts[domain] = StorefrontListState(
        storefronts: [...current.storefronts, ...page.storefronts],
        hasMore: page.hasMore,
      );
    } catch (error) {
      _storefronts[domain] = StorefrontListState(
        storefronts: current.storefronts,
        hasMore: current.hasMore,
        error: errorMessage(error),
      );
    }
    notifyListeners();
  }

  // --- Search ---

  /// Searches the domain. When platform search is switched off (404) it falls
  /// back to searching the catalogues of nearby storefronts directly.
  /// An empty query (home recommendations) browses the open stores' menus,
  /// because platform search needs search text.
  Future<List<SearchHit>> search(CommerceDomain domain, String query) async {
    final token = await _token();
    final location = _location;
    final browsing = query.trim().isEmpty;
    if (!browsing) {
      try {
        return await _api.search(
          accessToken: token,
          domain: domain,
          query: query,
          latitude: location?.latitude,
          longitude: location?.longitude,
        );
      } on ApiException catch (error) {
        if (error.statusCode != 404) rethrow;
      }
    }
    if (storefronts(domain).storefronts.isEmpty) await loadStorefronts(domain);
    final stores = storefronts(
      domain,
    ).storefronts.where((s) => !browsing || s.canOrder).take(10);
    final pages = await Future.wait(
      stores.map((store) => _searchStore(token, domain, store, query)),
    );
    return pages.expand((hits) => hits).toList(growable: false);
  }

  Future<List<SearchHit>> _searchStore(
    String token,
    CommerceDomain domain,
    Storefront store,
    String query,
  ) async {
    try {
      if (domain == CommerceDomain.shop) {
        final page = await _api.getShopCatalogue(
          accessToken: token,
          branchId: store.branchId,
          query: query,
        );
        return [
          for (final item in page.items)
            SearchHit(
              branchRef: store.branchId,
              itemRef: item.productRef,
              name: item.productName,
              brand: item.brand.isEmpty ? store.name : item.brand,
              priceMinor: item.startingPriceMinor,
              distanceMeters: null,
              available: item.sellable,
              imageUrls: item.mediaRefs,
            ),
        ];
      }
      final catalogue = await _api.getFoodCatalogue(
        accessToken: token,
        branchId: store.branchId,
        capability: store.capabilities.firstOrNull ?? 'RESTAURANT',
        query: query,
      );
      return [
        for (final menu in catalogue.menus)
          for (final section in menu.sections)
            for (final food in section.items)
              SearchHit(
                branchRef: store.branchId,
                itemRef: food.ref,
                name: food.name,
                brand: store.name,
                priceMinor: food.priceMinor,
                distanceMeters: null,
                available: food.sellability.sellable,
                imageUrls: food.mediaRefs,
              ),
      ];
    } catch (_) {
      return const [];
    }
  }

  // ─── Cart ───────────────────────────────────────────────────────────────────

  Future<Cart?> openCart(CommerceDomain domain) async {
    try {
      var cart = await _api.openCart(
        accessToken: await _token(),
        domain: domain,
      );
      if (await _releaseForgottenCheckout(domain, cart)) {
        cart = await _api.openCart(accessToken: await _token(), domain: domain);
      }
      _carts[domain] = cart;
      _cartError = null;
      notifyListeners();
      return cart;
    } catch (error) {
      _cartError = errorMessage(error);
      notifyListeners();
      return null;
    }
  }

  /// True when adding from [branchId] would replace the current food cart.
  bool wouldReplaceFoodCart(String branchId) {
    final cart = _carts[CommerceDomain.food];
    return cart != null &&
        !cart.isEmpty &&
        cart.foodBranchId != null &&
        cart.foodBranchId != branchId;
  }

  Future<bool> addToCart(CommerceDomain domain, CartLineRequest line) =>
      _mutateCart(
        domain,
        (token, cart, key) => _api.addCartItem(
          accessToken: token,
          cart: cart,
          line: line,
          idempotencyKey: key,
        ),
      );

  Future<bool> setQuantity(
    CommerceDomain domain,
    String itemId,
    int quantity,
  ) => quantity <= 0
      ? removeItem(domain, itemId)
      : _mutateCart(
          domain,
          (token, cart, key) => _api.updateCartItem(
            accessToken: token,
            cart: cart,
            itemId: itemId,
            quantity: quantity,
            idempotencyKey: key,
          ),
        );

  Future<bool> removeItem(CommerceDomain domain, String itemId) => _mutateCart(
    domain,
    (token, cart, key) => _api.removeCartItem(
      accessToken: token,
      cart: cart,
      itemId: itemId,
      idempotencyKey: key,
    ),
  );

  Future<bool> clearCart(CommerceDomain domain) => _mutateCart(
    domain,
    (token, cart, key) =>
        _api.clearCart(accessToken: token, cart: cart, idempotencyKey: key),
  );

  Future<bool> setDeliveryAddress(
    CommerceDomain domain,
    String savedLocationId,
  ) => _mutateCart(
    domain,
    (token, cart, key) => _api.setDeliveryAddress(
      accessToken: token,
      cart: cart,
      addressRef: savedLocationId,
      idempotencyKey: key,
    ),
  );

  Future<bool> setReceiver(
    CommerceDomain domain, {
    required String name,
    required String phone,
  }) => _mutateCart(
    domain,
    (token, cart, key) => _api.setReceiver(
      accessToken: token,
      cart: cart,
      name: name,
      phone: phone,
      idempotencyKey: key,
    ),
  );

  Future<bool> clearReceiver(CommerceDomain domain) => _mutateCart(
    domain,
    (token, cart, key) =>
        _api.clearReceiver(accessToken: token, cart: cart, idempotencyKey: key),
  );

  Future<DeliveryPreview?> deliveryPreview(CommerceDomain domain) async {
    final cart = _carts[domain];
    if (cart == null || cart.isEmpty || cart.deliveryAddress == null) {
      return null;
    }
    try {
      return await _api.deliveryPreview(
        accessToken: await _token(),
        cartId: cart.id,
      );
    } catch (_) {
      return null;
    }
  }

  /// Applies one cart change. A version conflict means the cart changed
  /// elsewhere: the cart is reloaded and the change tried once more.
  Future<bool> _mutateCart(
    CommerceDomain domain,
    Future<Cart> Function(String token, Cart cart, String key) change,
  ) async {
    if (_cartBusy.contains(domain)) return false;
    _cartBusy.add(domain);
    _cartError = null;
    notifyListeners();
    try {
      final token = await _token();
      var cart =
          _carts[domain] ??
          await _api.openCart(accessToken: token, domain: domain);
      try {
        cart = await change(token, cart, CommerceApi.newIdempotencyKey());
      } on ApiException catch (error) {
        if (error.statusCode != 409 ||
            !error.message.contains('cart changed')) {
          rethrow;
        }
        cart = await _api.getCart(accessToken: token, cartId: cart.id);
        cart = await change(token, cart, CommerceApi.newIdempotencyKey());
      }
      _carts[domain] = cart;
      return true;
    } catch (error) {
      _cartError = errorMessage(error);
      return false;
    } finally {
      _cartBusy.remove(domain);
      notifyListeners();
    }
  }

  // ─── Checkout ───────────────────────────────────────────────────────────────

  void _emitCheckout(CheckoutState next) {
    _checkout = next;
    notifyListeners();
  }

  CheckoutState _with({
    CheckoutStep? step,
    DeliverySpeed? speed,
    String? couponCode,
    bool clearCoupon = false,
    CheckoutSession? session,
    FulfilmentPlan? plan,
    CommerceQuote? quote,
    bool clearQuote = false,
    ParentOrder? order,
    int? walletBalanceMinor,
    String? error,
    DateTime? scheduledFor,
    bool clearSchedule = false,
  }) {
    final c = _checkout;
    return CheckoutState(
      step: step ?? c.step,
      domain: c.domain,
      speed: speed ?? c.speed,
      couponCode: clearCoupon ? null : (couponCode ?? c.couponCode),
      session: session ?? c.session,
      plan: plan ?? c.plan,
      quote: clearQuote ? null : (quote ?? c.quote),
      order: order ?? c.order,
      walletBalanceMinor: walletBalanceMinor ?? c.walletBalanceMinor,
      error: error,
      scheduledFor: clearSchedule ? null : (scheduledFor ?? c.scheduledFor),
    );
  }

  /// Validates the cart, plans delivery and prices the order.
  Future<void> beginCheckout(CommerceDomain domain) async {
    final cart = _carts[domain];
    if (cart == null || cart.isEmpty || _checkout.busy) return;
    if (cart.receiver == null && customerPhone.isEmpty) {
      _emitCheckout(
        CheckoutState(
          step: CheckoutStep.failed,
          domain: domain,
          error: 'Add a delivery phone number in your cart before checkout.',
        ),
      );
      return;
    }
    _checkoutKey = CommerceApi.newIdempotencyKey();
    _checkout = CheckoutState(
      step: CheckoutStep.validating,
      domain: domain,
      speed: _checkout.speed,
    );
    notifyListeners();
    try {
      final token = await _token();
      final session = await _api.startCheckout(
        accessToken: token,
        cart: cart,
        idempotencyKey: _checkoutKey!,
      );
      unawaited(_rememberCheckout(domain, session.id));
      _carts[domain] = await _api.getCart(accessToken: token, cartId: cart.id);
      if (!session.validated) {
        _emitCheckout(
          _with(step: CheckoutStep.needsCartChanges, session: session),
        );
        return;
      }
      _emitCheckout(_with(session: session));
      await _planAndQuote();
    } catch (error) {
      _emitCheckout(
        _with(step: CheckoutStep.failed, error: errorMessage(error)),
      );
    }
  }

  /// Delivers at [at] instead of now; null goes back to as soon as possible.
  void setSchedule(DateTime? at) {
    if (_checkout.busy) return;
    _emitCheckout(_with(scheduledFor: at, clearSchedule: at == null));
  }

  Future<void> changeSpeed(DeliverySpeed speed) async {
    if (_checkout.session == null || _checkout.busy) return;
    _emitCheckout(_with(speed: speed));
    await _planAndQuote();
  }

  Future<void> applyCoupon(String? code) async {
    if (_checkout.plan == null || _checkout.busy) return;
    final trimmed = code?.trim();
    _emitCheckout(
      _with(
        couponCode: trimmed,
        clearCoupon: trimmed == null || trimmed.isEmpty,
      ),
    );
    await _quote();
  }

  Future<void> _planAndQuote() async {
    final session = _checkout.session!;
    _emitCheckout(_with(step: CheckoutStep.planning, clearQuote: true));
    try {
      final plan = await _api.planDelivery(
        accessToken: await _token(),
        sessionId: session.id,
        speed: _checkout.speed,
      );
      if (!plan.planned) {
        _emitCheckout(_with(step: CheckoutStep.cannotDeliver, plan: plan));
        return;
      }
      _emitCheckout(_with(plan: plan));
      await _quote();
    } catch (error) {
      _emitCheckout(
        _with(step: CheckoutStep.failed, error: errorMessage(error)),
      );
    }
  }

  Future<void> _quote() async {
    final session = _checkout.session!;
    final plan = _checkout.plan!;
    _quoteKey = CommerceApi.newIdempotencyKey();
    // A new quote is a new purchase attempt.
    _approveKey = null;
    _paymentKey = null;
    _emitCheckout(_with(step: CheckoutStep.quoting, clearQuote: true));
    try {
      final token = await _token();
      final quote = await _api.createQuote(
        accessToken: token,
        sessionId: session.id,
        planId: plan.id,
        couponCode: _checkout.couponCode,
        idempotencyKey: _quoteKey!,
      );
      final wallet = await _walletApi.getWallet(accessToken: token);
      _emitCheckout(
        _with(
          step: CheckoutStep.review,
          quote: quote,
          walletBalanceMinor: wallet.availableKobo,
        ),
      );
    } catch (error) {
      _emitCheckout(
        _with(step: CheckoutStep.failed, error: errorMessage(error)),
      );
    }
  }

  Future<void> refreshWalletBalance() async {
    try {
      final wallet = await _walletApi.getWallet(accessToken: await _token());
      _emitCheckout(
        _with(walletBalanceMinor: wallet.availableKobo, error: _checkout.error),
      );
    } catch (_) {}
  }

  /// Approves the quote and pays from the wallet, which also places the order.
  Future<void> placeOrder() async {
    final quote = _checkout.quote;
    if (quote == null || _checkout.busy) return;
    _approveKey ??= CommerceApi.newIdempotencyKey();
    _paymentKey ??= CommerceApi.newIdempotencyKey();
    _emitCheckout(_with(step: CheckoutStep.paying));
    try {
      final token = await _token();
      final approved = quote.approved
          ? quote
          : await _api.approveQuote(
              accessToken: token,
              quote: quote,
              idempotencyKey: _approveKey!,
              scheduledFor: _checkout.scheduledFor,
            );
      _emitCheckout(_with(step: CheckoutStep.paying, quote: approved));
      final placed = await _api.payQuote(
        accessToken: token,
        quote: approved,
        idempotencyKey: _paymentKey!,
      );
      var payment = placed.payment;
      for (var attempt = 0; payment.pending && attempt < 20; attempt++) {
        await Future<void>.delayed(const Duration(seconds: 2));
        payment = await _api.getOrderPayment(
          accessToken: token,
          orderId: placed.order.id,
        );
      }
      if (payment.failed) {
        _emitCheckout(
          _with(
            step: CheckoutStep.failed,
            error: _paymentFailure(payment.failureCode),
          ),
        );
        return;
      }
      final order = await _api.getOrder(
        accessToken: token,
        orderId: placed.order.id,
      );
      _resetAttemptKeys();
      final domain = _checkout.domain;
      if (domain != null) {
        await _rememberCheckout(domain, null);
        await openCart(domain);
      }
      _emitCheckout(_with(step: CheckoutStep.placed, order: order));
      unawaited(loadOrders());
    } catch (error) {
      // Closed shop or a time that is no longer allowed: stay on checkout so
      // the customer can pick another time and try again.
      if (error is ApiException &&
          (error.code.toLowerCase() == 'branch_closed' ||
              (error.statusCode == 400 && _checkout.scheduledFor != null))) {
        _approveKey = null;
        _emitCheckout(_with(step: CheckoutStep.review, error: error.message));
        return;
      }
      _emitCheckout(
        _with(step: CheckoutStep.failed, error: errorMessage(error)),
      );
    }
  }

  /// Leaves checkout. An unfinished session is cancelled so the cart and any
  /// reserved stock are released and the cart becomes editable again.
  Future<void> abandonCheckout() async {
    final session = _checkout.session;
    final domain = _checkout.domain;
    final placed = _checkout.order != null;
    _resetAttemptKeys();
    _checkout = CheckoutState(speed: _checkout.speed);
    notifyListeners();
    if (domain != null) await _rememberCheckout(domain, null);
    if (session != null && !placed) {
      try {
        await _api.cancelCheckout(
          accessToken: await _token(),
          sessionId: session.id,
          idempotencyKey: CommerceApi.newIdempotencyKey(),
        );
      } catch (_) {}
    }
    if (domain != null) await openCart(domain);
  }

  void _resetAttemptKeys() {
    _checkoutKey = null;
    _quoteKey = null;
    _approveKey = null;
    _paymentKey = null;
  }

  String _paymentFailure(String code) => switch (code) {
    'INSUFFICIENT_FUNDS' ||
    'INSUFFICIENT_BALANCE' => 'Your wallet balance is too low for this order.',
    _ => 'Payment could not be completed. You have not been charged.',
  };

  // ─── Orders ─────────────────────────────────────────────────────────────────

  Future<void> loadOrders() async {
    _ordersLoading = true;
    _ordersError = null;
    notifyListeners();
    try {
      _orders = await _api.listOrders(accessToken: await _token());
    } catch (error) {
      _ordersError = errorMessage(error);
    } finally {
      _ordersLoading = false;
      notifyListeners();
    }
  }

  /// Puts the items of a past order back into the cart, as far as they are
  /// still on sale. Returns how many lines could not be re-added.
  Future<int> orderAgain(ParentOrder order) async {
    final domain = order.domain == CommerceDomain.shop.wire
        ? CommerceDomain.shop
        : CommerceDomain.food;
    var full = order;
    if (full.vendorOrders.isEmpty) {
      try {
        full = await _api.getOrder(
          accessToken: await _token(),
          orderId: order.id,
        );
      } catch (error) {
        _cartError = errorMessage(error);
        notifyListeners();
        rethrow;
      }
    }
    await openCart(domain);
    var skipped = 0;
    for (final vendorOrder in full.vendorOrders) {
      for (final line in vendorOrder.lines) {
        final request = CartLineRequest(
          itemRef: line.itemRef,
          quantity: line.quantity,
          variantRef: line.variantRef.isEmpty ? null : line.variantRef,
          listingRef: line.listingRef.isEmpty ? null : line.listingRef,
          sellUnitRef: line.sellUnitRef.isEmpty ? null : line.sellUnitRef,
        );
        if (line.itemRef.isEmpty || !await addToCart(domain, request)) {
          skipped++;
        }
      }
    }
    return skipped;
  }

  // --- After-order delivery change ---

  /// Builds the checkout session and fulfilment plan a commercial change needs.
  ///
  /// vendor-service creates a dedicated change cart from the placed order, so
  /// the customer's active shopping cart is never touched.
  Future<({CheckoutSession session, FulfilmentPlan plan})>
  prepareDeliveryChange(
    ParentOrder order, {
    String? savedLocationId,
    required DeliverySpeed speed,
  }) async {
    final token = await _token();
    final String cartId;
    try {
      cartId = (await _api.openChangeCart(
        accessToken: token,
        orderId: order.id,
        idempotencyKey: CommerceApi.newIdempotencyKey(),
      )).cartId;
    } on ApiException catch (error) {
      if (error.statusCode == 409) {
        throw const ApiException(
          code: ApiErrorCode.conflict,
          message: 'This order can no longer be changed.',
          statusCode: 409,
        );
      }
      rethrow;
    }
    var cart = await _api.getCart(accessToken: token, cartId: cartId);
    if (savedLocationId != null &&
        savedLocationId != cart.deliveryAddress?.sourceAddressRef) {
      cart = await _api.setDeliveryAddress(
        accessToken: token,
        cart: cart,
        addressRef: savedLocationId,
        idempotencyKey: CommerceApi.newIdempotencyKey(),
      );
    }
    final session = await _api.startCheckout(
      accessToken: token,
      cart: cart,
      idempotencyKey: CommerceApi.newIdempotencyKey(),
    );
    if (!session.validated) {
      await releaseDeliveryChange(session.id);
      throw const ApiException(
        code: ApiErrorCode.conflict,
        message: 'Some items in this order can no longer be repriced.',
      );
    }
    final plan = await _api.planDelivery(
      accessToken: token,
      sessionId: session.id,
      speed: speed,
    );
    if (!plan.planned) {
      await releaseDeliveryChange(session.id);
      throw const ApiException(
        code: ApiErrorCode.conflict,
        message: 'That delivery option is not available for this order.',
      );
    }
    return (session: session, plan: plan);
  }

  /// Cancels a change's checkout session; the server retires the change cart.
  Future<void> releaseDeliveryChange(String sessionId) async {
    try {
      await _api.cancelCheckout(
        accessToken: await _token(),
        sessionId: sessionId,
        idempotencyKey: CommerceApi.newIdempotencyKey(),
      );
    } catch (_) {}
  }

  // --- Basket optimisation ---

  Future<BasketOptimization> optimizeShopCart() async =>
      _api.optimizeCart(accessToken: await _token(), speed: _checkout.speed);

  /// Applies a basket proposal (cheaper basket or recurring run) to the shop
  /// cart and reloads it. The cart is priced afresh at checkout.
  Future<bool> acceptBasket(String proposalId) async {
    try {
      final token = await _token();
      final accepted = await _api.acceptBasketProposal(
        accessToken: token,
        proposalId: proposalId,
      );
      final cartId = accepted.cartId.isNotEmpty
          ? accepted.cartId
          : _carts[CommerceDomain.shop]?.id;
      if (cartId != null) {
        _carts[CommerceDomain.shop] = await _api.getCart(
          accessToken: token,
          cartId: cartId,
        );
      }
      _cartError = null;
      notifyListeners();
      return true;
    } catch (error) {
      _cartError = errorMessage(error);
      notifyListeners();
      return false;
    }
  }

  static String errorMessage(Object error) {
    if (error is ApiException) return error.message;
    return 'Something went wrong. Please try again.';
  }
}
