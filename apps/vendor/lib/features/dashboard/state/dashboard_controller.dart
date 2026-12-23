import 'package:flutter/foundation.dart';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import '../../../app/vendor_app.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../catalogue/ui/shop_product_form.dart';
import 'catalogue_entries.dart';
import '../../../core/network/vendor_response.dart';
import '../../../core/network/vendor_command.dart';

class DashboardController extends ChangeNotifier {
  DashboardController(this.app);
  final VendorApp app;
  JsonObject business = {}, wallet = {};
  List<JsonObject> branches = [],
      capabilities = [],
      orders = [],
      transactions = [],
      menus = [],
      products = [];
  final Map<String, String> errors = {};
  final Set<String> restricted = {};
  bool loading = false,
      catalogueLoading = false,
      catalogueLoaded = false,
      _disposed = false;
  int _generation = 0;
  String? get branchId => app.scope.branchId;
  JsonObject? get branch =>
      branches.where((b) => b['id'] == branchId).firstOrNull;
  bool get food => capabilities.any(
    (c) => [
      'RESTAURANT',
      'FAST_FOOD',
      'CLOUD_KITCHEN',
      'PASTRY_BAKERY',
      'CATERING',
    ].contains(c['capability_type']),
  );
  bool get shop => capabilities.any(
    (c) =>
        ['SHOP_GROCERY', 'MARKET', 'WHOLESALE'].contains(c['capability_type']),
  );
  bool get awaitingActivation => {
    'DRAFT',
    'PENDING_VERIFICATION',
    'PENDING_REVIEW',
  }.contains(business['status']);
  int count(Set<String> statuses) =>
      orders.where((o) => statuses.contains(o['status'])).length;
  static const incoming = {'PAID', 'SENT_TO_VENDOR'};
  static const working = {
    'ACCEPTED',
    'PREPARING',
    'PICKING',
    'PACKING',
    'SUBSTITUTION_REQUIRED',
    'AWAITING_CUSTOMER',
  };
  static const ready = {'READY', 'READY_FOR_PICKUP'};
  static List<JsonObject> rows(Object? value, String key) {
    if (value is Map) value = value[key];
    if (value is! List) throw const FormatException('Incomplete response');
    return value.map(jsonObject).toList();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _read(
    String key,
    Future<VendorResponse> Function() request,
    void Function(Object?) assign,
    int generation,
  ) async {
    try {
      final response = await request();
      if (_disposed || generation != _generation) return;
      assign(response.data);
      errors.remove(key);
      restricted.remove(key);
    } catch (e) {
      if (_disposed || generation != _generation) return;
      if (e is ApiException && e.statusCode == 403) {
        restricted.add(key);
      }
      errors[key] = e is ApiException
          ? e.statusCode == 404
                ? 'This feature is not enabled on the connected server.'
                : e.message
          : e is FormatException
          ? 'The server returned incomplete information. Please try again.'
          : 'Could not reach the server. Check your connection and try again.';
    }
  }

  Future<VendorResponse> _pages(
    Future<VendorResponse> Function(Map<String, String>) fetch,
  ) async {
    final items = <JsonObject>[];
    var offset = 0;
    while (true) {
      final response = await fetch({'limit': '100', 'offset': '$offset'});
      final data = jsonObject(response.data);
      final page = rows(data, 'items');
      items.addAll(page);
      final pagination = data['pagination'];
      if (pagination is! Map || pagination['has_more'] != true) {
        return VendorResponse(
          statusCode: response.statusCode,
          headers: response.headers,
          data: {'items': items},
        );
      }
      if (page.isEmpty) throw const FormatException('Invalid pagination');
      offset += page.length;
    }
  }

  Future<void> load() async {
    final generation = ++_generation;
    loading = true;
    errors.clear();
    restricted.clear();
    business = {};
    branches = [];
    capabilities = [];
    menus = [];
    products = [];
    catalogueLoaded = false;
    catalogueLoading = false;
    wallet = {};
    orders = [];
    transactions = [];
    _notify();
    final id = app.scope.vendorId!;
    await Future.wait([
      _read(
        'business',
        () => app.businessApi.getBusinessesBusinessId(businessId: id),
        (data) => business = jsonObject(data),
        generation,
      ),
      _read(
        'branches',
        () => _pages(
          (query) => app.businessApi.getBusinessesBusinessIdBranches(
            businessId: id,
            query: query,
          ),
        ),
        (data) => branches = rows(
          data,
          'items',
        ).where((b) => b['status'] != 'CLOSED').toList(),
        generation,
      ),
      _read(
        'capabilities',
        () => _pages(
          (query) => app.businessApi.getBusinessesBusinessIdCapabilities(
            businessId: id,
            query: query,
          ),
        ),
        (data) => capabilities = rows(data, 'items'),
        generation,
      ),
      _read('wallet', () => app.financeApi.getFinanceOverview(), (data) {
        final value = jsonObject(data);
        if (value['available_kobo'] is! int ||
            value['pending_kobo'] is! int ||
            value['currency'] is! String) {
          throw const FormatException('Incomplete wallet');
        }
        wallet = value;
      }, generation),
      _read(
        'transactions',
        () => app.financeApi.getFinanceTransactions(query: {'limit': '10'}),
        (data) => transactions = rows(data, 'items'),
        generation,
      ),
    ]);
    if (_disposed || generation != _generation) return;
    if (!branches.any((b) => b['id'] == branchId)) {
      app.scope.select(vendorId: id, branchId: branches.firstOrNull?['id']);
    }
    await _read(
      'orders',
      () => app.ordersApi.getCommerceOrders(
        query: {'limit': '50', 'branch_id': ?branchId},
      ),
      (data) => orders = rows(data, 'vendor_orders'),
      generation,
    );
    if (_disposed || generation != _generation) return;
    loading = false;
    _notify();
  }

  Future<void> selectBranch(String id) async {
    if (!branches.any((b) => b['id'] == id) || id == branchId) return;
    app.scope.select(vendorId: app.scope.vendorId!, branchId: id);
    menus = [];
    products = [];
    catalogueLoaded = false;
    catalogueLoading = false;
    await load();
  }

  Future<void> loadCatalogue() async {
    if (catalogueLoading || loading || _disposed) return;
    final generation = _generation;
    catalogueLoading = true;
    _notify();
    await Future.wait([
      if (food)
        _read(
          'menus',
          () => app.foodCatalogueApi.getFoodMenus(
            query: {'limit': '50', 'branch_id': ?branchId},
          ),
          (data) => menus = rows(data, 'menus'),
          generation,
        ),
      if (shop)
        _read(
          'products',
          () => app.shopCatalogueApi.getShopProducts(query: {'limit': '50'}),
          (data) => products = rows(data, 'items'),
          generation,
        ),
      if (shop && branchId != null) _loadStock(generation),
    ]);
    if (_disposed || generation != _generation) return;
    // One combined, sectioned list per catalogue for the Products and Menu
    // screens. A failure here keeps the screens usable with the plain lists.
    await Future.wait([
      if (shop && errors['products'] == null)
        loadShopEntries(
          app,
          products: products,
          stock: stock,
          untracked: untracked,
          sizeStock: sizeStock,
        ).then((v) => shopEntries = v).catchError((_) => shopEntries = []),
      if (food && errors['menus'] == null)
        loadFoodEntries(
          app,
          menus: menus,
        ).then((v) => foodEntries = v).catchError((_) => foodEntries = []),
    ]);
    if (_disposed || generation != _generation) return;
    catalogueLoading = false;
    catalogueLoaded = true;
    _notify();
  }

  List<CatalogueItem> shopEntries = [], foodEntries = [];

  /// Stock at this branch for each product: units available, and the stock
  /// record to adjust when the product has a single size.
  Map<String, ({int available, int onHand, String? basisId})> stock = {};

  /// Counted stock per size: product id to variant id to how many left.
  Map<String, Map<String, int>> sizeStock = {};

  /// Products whose stock is not counted, and whether each is sold out.
  Map<String, bool> untracked = {};

  Future<void> _loadStock(int generation) async {
    try {
      final id = branchId!;
      final results = await Future.wait([
        app.shopCatalogueApi.request(
          'GET',
          '/api/v1/vendor/shop/branches/{branchId}/listings',
          pathParameters: {'branchId': id},
          query: {'limit': '100'},
        ),
        app.shopCatalogueApi.request(
          'GET',
          '/api/v1/vendor/shop/branches/{branchId}/inventory/balances',
          pathParameters: {'branchId': id},
        ),
        app.inventoryApi.request(
          'GET',
          '/api/v1/vendor/inventory/branches/{branchId}/balances',
          pathParameters: {'branchId': id},
        ),
      ]);
      if (_disposed || generation != _generation) return;
      final listings = rows(results[0].data, 'items');
      // Only counted sizes read from stock records: a size switched to on
      // or off keeps its old record, which no longer means anything.
      final productOf = {
        for (final l in listings)
          if (l['stock_tracking'] != 'UNTRACKED')
            l['id'].toString(): l['product_ref'].toString(),
      };
      final variantOf = {
        for (final l in listings)
          l['id'].toString(): l['variant_ref'].toString(),
      };
      sizeStock = {};
      untracked = {};
      for (final l in listings.where(
        (l) => l['stock_tracking'] == 'UNTRACKED',
      )) {
        final product = l['product_ref'].toString();
        // Sold out only when every untracked size is sold out.
        untracked[product] =
            (untracked[product] ?? true) && l['sold_out'] == true;
      }
      // Shop stock records link each item to its product; the numbers come
      // from the stock record checkout reserves from.
      final links = results[1].data;
      final live = {
        for (final b in rows(results[2].data, 'items'))
          b['inventory_item_id'].toString(): b,
      };
      final grouped = <String, List<JsonObject>>{};
      for (final b in (links is List ? links : rows(links, 'items')).map(
        jsonObject,
      )) {
        final product = productOf[b['listing_ref']];
        final basis = b['stock_basis_ref']?.toString();
        if (product == null || basis == null) continue;
        final variant = variantOf[b['listing_ref']];
        if (variant != null) {
          (sizeStock[product] ??= {})[variant] =
              (live[basis]?['available'] as num?)?.toInt() ?? 0;
        }
        (grouped[product] ??= []).add({
          'stock_basis_ref': basis,
          ...?live[basis],
        });
      }
      int sum(List<JsonObject> list, String key) => list.fold<int>(
        0,
        (total, b) => total + ((b[key] as num?)?.toInt() ?? 0),
      );
      stock = {
        for (final e in grouped.entries)
          e.key: (
            available: sum(e.value, 'available'),
            onHand: sum(e.value, 'on_hand'),
            basisId: e.value.length == 1
                ? e.value.single['stock_basis_ref'].toString()
                : null,
          ),
      };
    } catch (_) {
      stock = {};
    }
  }

  /// Add or remove units from a single-size product's stock.
  /// Marks a product whose stock is not counted as sold out, or back on
  /// sale, at this branch. Returns an error message, or null when done.
  Future<String?> setProductSoldOut(String productId, bool soldOut) async {
    final before = untracked[productId];
    untracked[productId] = soldOut;
    _notify();
    try {
      final data = (await app.shopCatalogueApi.request(
        'GET',
        '/api/v1/vendor/shop/branches/{branchId}/listings',
        pathParameters: {'branchId': branchId!},
        query: {'limit': '100'},
      )).data;
      final listings = rows(data, 'items').where(
        (l) =>
            l['product_ref'].toString() == productId &&
            l['stock_tracking'] == 'UNTRACKED',
      );
      for (final l in listings) {
        await app.shopCatalogueApi.request(
          'PATCH',
          '/api/v1/vendor/shop/listings/{listingId}',
          pathParameters: {'listingId': l['id'].toString()},
          body: VendorPayload({
            'sold_out': soldOut,
            'expected_version': l['version'],
          }),
          command: VendorCommand.create(),
        );
      }
      return null;
    } catch (e) {
      if (before == null) {
        untracked.remove(productId);
      } else {
        untracked[productId] = before;
      }
      _notify();
      return 'Couldn’t update. Check your connection and try again.';
    }
  }

  Future<String?> changeStock(String productId, int delta) async {
    final entry = stock[productId];
    if (entry == null || entry.basisId == null) return null;
    if (entry.available + delta < 0) return null;
    stock[productId] = (
      available: entry.available + delta,
      onHand: entry.onHand + delta,
      basisId: entry.basisId,
    );
    _notify();
    try {
      await setShopStock(
        app.inventoryApi,
        branchId: branchId!,
        itemId: entry.basisId!,
        quantity: entry.onHand + delta,
      );
      return null;
    } catch (e) {
      await _loadStock(_generation);
      _notify();
      return e is ApiException
          ? e.message
          : 'Stock was not changed. Check your connection and try again.';
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    super.dispose();
  }
}
