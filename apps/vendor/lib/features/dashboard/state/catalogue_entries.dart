import '../../../app/vendor_app.dart';
import '../../../core/contracts/vendor_contract.dart';

/// How an item's stock or availability reads at a glance.
enum EntryTone { good, low, out, neutral }

/// One row of the Products or Menu screen, the same shape for food items and
/// shop products so both screens share one layout.
class CatalogueItem {
  const CatalogueItem({
    required this.id,
    required this.name,
    required this.section,
    required this.sectionOrder,
    required this.status,
    required this.tone,
    required this.row,
    required this.food,
    this.priceMinor,
    this.mediaRef,
    this.parameters = const {},
  });
  final String id, name, section, status;
  final int sectionOrder;
  final EntryTone tone;
  final int? priceMinor;
  final String? mediaRef;
  final JsonObject row;
  final bool food;

  /// Path context a food item needs to open (menu and section).
  final Map<String, String> parameters;

  String get mediaTarget => food ? 'FOOD_ITEM' : 'SHOP_PRODUCT';
}

List<JsonObject> _rows(Object? data, String key) {
  final list = data is List ? data : (data is Map ? data[key] : null);
  return list is List ? list.map(jsonObject).toList() : [];
}

/// What a shop product's stock reads as: from its counted stock, or for an
/// uncounted product from its sold-out switch.
(String, EntryTone) shopStockStatus(
  ({int available, int onHand, String? basisId})? count,
  bool? untrackedSoldOut,
) => switch ((count, untrackedSoldOut)) {
  (final c?, _) when c.available <= 0 => ('Out of stock', EntryTone.out),
  (final c?, _) when c.available <= 5 => ('${c.available} left', EntryTone.low),
  (final c?, _) => ('${c.available} left', EntryTone.good),
  (null, true) => ('Sold out', EntryTone.out),
  (null, false) => ('Always available', EntryTone.good),
  _ => ('Not sold here', EntryTone.neutral),
};

/// The list group for products sold only at the business's other branches.
const notSoldHere = 'Not sold at this branch';

/// Shop products, grouped by category, with their lowest price and stock.
Future<List<CatalogueItem>> loadShopEntries(
  VendorApp app, {
  required List<JsonObject> products,
  required Map<String, ({int available, int onHand, String? basisId})> stock,
  required Map<String, bool> untracked,
  Map<String, Map<String, int>> sizeStock = const {},
}) async {
  final api = app.shopCatalogueApi;
  final results = await Future.wait([
    api.request(
      'GET',
      '/api/v1/vendor/shop/categories',
      query: {'limit': '100'},
    ),
    for (final p in products)
      api.request(
        'GET',
        '/api/v1/vendor/shop/products/{productId}/variants',
        pathParameters: {'productId': p['id'].toString()},
      ),
  ]);
  final categories = _rows(results.first.data, 'items');
  final categoryName = {
    for (final c in categories) c['id'].toString(): c['name'].toString(),
  };
  final categoryOrder = {
    for (var i = 0; i < categories.length; i++)
      categories[i]['id'].toString():
          (categories[i]['position'] as num?)?.toInt() ?? i,
  };
  final entries = <CatalogueItem>[];
  for (var i = 0; i < products.length; i++) {
    final p = products[i];
    if (p['status'] == 'ARCHIVED') continue;
    final variants = _rows(
      results[i + 1].data,
      'items',
    ).where((v) => v['status'] != 'ARCHIVED').toList();
    final prices = variants
        .map((v) => (v['retail_price_minor'] as num?)?.toInt())
        .whereType<int>()
        .toList();
    final id = p['id'].toString();
    final count = stock[id];
    final notCounted = untracked[id];
    var (status, tone) = shopStockStatus(count, notCounted);
    // With several sizes, the total hides a size that is low or gone:
    // name the worst one and colour the row by it.
    String? sizeNote;
    final perSize = sizeStock[id] ?? const {};
    if (variants.length > 1 && perSize.isNotEmpty) {
      final worst = perSize.entries.reduce(
        (a, b) => a.value <= b.value ? a : b,
      );
      if (worst.value <= 5) {
        final name =
            variants
                .where((v) => '${v['id']}' == worst.key)
                .firstOrNull?['name'] ??
            'One size';
        sizeNote = worst.value == 0
            ? '$name sold out'
            : '$name: ${worst.value} left';
        if (tone == EntryTone.good) tone = EntryTone.low;
      }
    }
    final category = p['category_ref']?.toString() ?? '';
    final media = (p['media_refs'] as List? ?? []);
    // Products are the business's; a product with no listing here is sold
    // only at another branch, so it goes in its own group at the end.
    final elsewhere = count == null && notCounted == null;
    entries.add(
      CatalogueItem(
        id: id,
        name: p['name']?.toString() ?? '',
        section: elsewhere ? notSoldHere : (categoryName[category] ?? 'Other'),
        sectionOrder: elsewhere
            ? 1 << 30
            : (categoryOrder[category] ?? 1 << 20),
        priceMinor: prices.isEmpty
            ? null
            : prices.reduce((a, b) => a < b ? a : b),
        mediaRef: media.isEmpty ? null : media.first.toString(),
        status: status,
        tone: tone,
        row: {...p, 'size_count': variants.length, 'size_note': ?sizeNote},
        food: false,
      ),
    );
  }
  return entries;
}

/// Food items across the branch's menus, grouped by food category.
Future<List<CatalogueItem>> loadFoodEntries(
  VendorApp app, {
  required List<JsonObject> menus,
}) async {
  final api = app.foodCatalogueApi;
  final live = menus.where((m) => m['status'] != 'ARCHIVED').toList();
  final sectionLists = await Future.wait([
    for (final m in live)
      api.request(
        'GET',
        '/api/v1/vendor/food/menus/{menuId}/sections',
        pathParameters: {'menuId': m['id'].toString()},
      ),
  ]);
  final sections = <(JsonObject menu, JsonObject section, int order)>[];
  for (var i = 0; i < live.length; i++) {
    final list = _rows(
      sectionLists[i].data,
      'sections',
    ).where((s) => s['status'] != 'ARCHIVED').toList();
    for (var j = 0; j < list.length; j++) {
      sections.add((live[i], list[j], i * 1000 + j));
    }
  }
  final itemLists = await Future.wait([
    for (final (menu, section, _) in sections)
      api.request(
        'GET',
        '/api/v1/vendor/food/menus/{menuId}/sections/{sectionId}/items',
        pathParameters: {
          'menuId': menu['id'].toString(),
          'sectionId': section['id'].toString(),
        },
        query: {'limit': '50'},
      ),
  ]);
  final items = <(JsonObject, JsonObject, JsonObject, int)>[];
  for (var i = 0; i < sections.length; i++) {
    final (menu, section, order) = sections[i];
    for (final item in _rows(itemLists[i].data, 'items')) {
      if (item['status'] != 'ARCHIVED') items.add((menu, section, item, order));
    }
  }
  final availability = await Future.wait([
    for (final (_, _, item, _) in items)
      api
          .request(
            'GET',
            '/api/v1/vendor/food/items/{itemId}/availability',
            pathParameters: {'itemId': item['id'].toString()},
          )
          .then((r) => r.object['effective_status']?.toString())
          .catchError((_) => null),
  ]);
  return [
    for (var i = 0; i < items.length; i++)
      () {
        final (menu, section, item, order) = items[i];
        final media = (item['media'] as List? ?? []).map(jsonObject).toList();
        final primary =
            media.where((m) => m['is_primary'] == true).firstOrNull ??
            media.firstOrNull;
        final available =
            item['status'] == 'ACTIVE' && availability[i] != 'UNAVAILABLE';
        return CatalogueItem(
          id: item['id'].toString(),
          name: item['name']?.toString() ?? '',
          section: live.length > 1
              ? '${section['name']} · ${menu['name']}'
              : section['name'].toString(),
          sectionOrder: order,
          priceMinor: (item['base_price_minor'] as num?)?.toInt(),
          mediaRef: primary?['media_ref']?.toString(),
          status: available ? 'Available' : 'Unavailable',
          tone: available ? EntryTone.good : EntryTone.out,
          row: item,
          food: true,
          parameters: {
            'menuId': menu['id'].toString(),
            'sectionId': section['id'].toString(),
          },
        );
      }(),
  ];
}
