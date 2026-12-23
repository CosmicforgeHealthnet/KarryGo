import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../state/catalogue_entries.dart';

/// Sample data for the home screen, for checking its states in test builds.
/// Only the home screen reads it; every other tab stays live.
enum HomeSampleKind { busy, quiet, newStore }

extension HomeSampleLabel on HomeSampleKind {
  String get label => switch (this) {
    HomeSampleKind.busy => 'Busy day',
    HomeSampleKind.quiet => 'Quiet day',
    HomeSampleKind.newStore => 'New store',
  };
}

class HomeSample {
  HomeSample._();

  /// The scenario in use, or null for the live account.
  static final mode = ValueNotifier<HomeSampleKind?>(null);
  static const _key = 'home.sample';

  static Future<void> restore(VendorRuntime runtime) async {
    if (kReleaseMode) return;
    final saved = await runtime.preferences.read(_key);
    mode.value = HomeSampleKind.values
        .where((k) => k.name == saved)
        .firstOrNull;
  }

  static Future<void> select(
    VendorRuntime runtime,
    HomeSampleKind? next,
  ) async {
    mode.value = next;
    _cache.clear();
    _extra.clear();
    await runtime.preferences.write(_key, next?.name ?? '');
  }

  static bool get on => !kReleaseMode && mode.value != null;

  /// A sample menu: categories, photos and a couple of dishes sold out.
  static List<CatalogueItem> menu() {
    if (mode.value == null || mode.value == HomeSampleKind.newStore) {
      return const [];
    }
    const meal = 'assets/onboarding/menu-banner-meal.png';
    const dishes = [
      ('Smoky jollof rice', 'Main meals', 0, 450000, meal, true),
      ('Jollof & plantain', 'Main meals', 0, 500000, meal, true),
      (
        'Chicken burger',
        'Main meals',
        0,
        520000,
        'assets/catalogue/burger.jpg',
        true,
      ),
      (
        'Pepperoni pizza',
        'Main meals',
        0,
        680000,
        'assets/catalogue/pizza.jpg',
        false,
      ),
      ('Garden salad', 'Sides', 1, 380000, 'assets/catalogue/salad.jpg', true),
      ('Fried plantain', 'Sides', 1, 150000, null, true),
      ('Chapman', 'Drinks', 2, 150000, null, false),
      ('Zobo', 'Drinks', 2, 100000, null, true),
    ];
    return [
      for (var i = 0; i < dishes.length; i++)
        CatalogueItem(
          id: 'sample-dish-$i',
          name: dishes[i].$1,
          section: dishes[i].$2,
          sectionOrder: dishes[i].$3,
          status: dishes[i].$6 ? 'Available' : 'Unavailable',
          tone: dishes[i].$6 ? EntryTone.good : EntryTone.out,
          priceMinor: dishes[i].$4,
          food: true,
          row: {
            'id': 'sample-dish-$i',
            'name': dishes[i].$1,
            'base_price_minor': dishes[i].$4,
            'description': '',
            'sample_photo': ?dishes[i].$5,
          },
        ),
    ];
  }

  /// Sample shop products, one in each state the product page handles:
  /// counted, running low, out of stock, not counted, sold out, sizes.
  static List<CatalogueItem> shop() {
    if (mode.value == null || mode.value == HomeSampleKind.newStore) {
      return const [];
    }
    JsonObject size(String name, int price, {int? count, bool out = false}) => {
      'name': name,
      'price': price,
      'count': ?count,
      'sold_out': out,
    };
    final products = [
      (
        'Coca-Cola',
        'Drinks',
        0,
        'Coca-Cola',
        [
          size('35cl', 30000, count: 18),
          size('50cl', 40000, count: 24),
          size('1 litre', 70000, count: 8),
        ],
      ),
      (
        'Bottled water',
        'Drinks',
        0,
        'Eva',
        [size('75cl', 25000, count: 3), size('1.5 litre', 45000, count: 18)],
      ),
      ('Malt drink', 'Drinks', 0, 'Maltina', [size('33cl', 50000, count: 0)]),
      (
        'Indomie noodles',
        'Groceries',
        1,
        'Indomie',
        [size('Carton of 40', 850000)],
      ),
      (
        'Golden Penny spaghetti',
        'Groceries',
        1,
        'Golden Penny',
        [size('500g', 120000, out: true)],
      ),
      (
        'Peak milk',
        'Groceries',
        1,
        'Peak',
        [size('Tin 400g', 300000, count: 9), size('Sachet', 25000)],
      ),
    ];
    const elsewhere = [
      ('Fanta 50cl', 40000),
      ('Pringles original', 250000),
      ('Dettol soap', 90000),
    ];
    return [
      for (var i = 0; i < elsewhere.length; i++)
        CatalogueItem(
          id: 'sample-elsewhere-$i',
          name: elsewhere[i].$1,
          section: notSoldHere,
          sectionOrder: 1 << 30,
          status: 'Not sold here',
          tone: EntryTone.neutral,
          priceMinor: elsewhere[i].$2,
          food: false,
          row: {
            'id': 'sample-elsewhere-$i',
            'name': elsewhere[i].$1,
            'sample_sizes': const [],
          },
        ),
      for (var i = 0; i < products.length; i++)
        () {
          final (name, section, order, brand, sizes) = products[i];
          final counted = sizes.where((s) => s['count'] != null).toList();
          final total = counted.fold<int>(0, (n, s) => n + (s['count'] as int));
          final allOut = sizes.every((s) => s['sold_out'] == true);
          final (status, tone) = counted.isNotEmpty
              ? (
                  total == 0 ? 'Out of stock' : '$total left',
                  total == 0
                      ? EntryTone.out
                      : total <= 5
                      ? EntryTone.low
                      : EntryTone.good,
                )
              : allOut
              ? ('Sold out', EntryTone.out)
              : ('Available', EntryTone.good);
          return CatalogueItem(
            id: 'sample-product-$i',
            name: name,
            section: section,
            sectionOrder: order,
            status: status,
            tone: tone,
            priceMinor: sizes
                .map((s) => s['price'] as int)
                .reduce((a, b) => a < b ? a : b),
            food: false,
            row: {
              'id': 'sample-product-$i',
              'name': name,
              'brand': brand,
              'status': 'ACTIVE',
              'sample_sizes': sizes,
              'sample_counted': counted.isNotEmpty,
            },
          );
        }(),
    ];
  }

  static final Map<String, List<JsonObject>> _cache = {};

  /// Orders added by "Simulate", newest first; bumps [tick] when they land.
  static final _extra = <JsonObject>[];
  static final tick = ValueNotifier<int>(0);
  static int _simulated = 0;

  static void simulate() {
    if (mode.value == null) return;
    final now = DateTime.now();
    const dishes = [
      ('Smoky jollof rice', 450000, 'assets/onboarding/menu-banner-meal.png'),
      ('Chicken burger', 520000, 'assets/catalogue/burger.jpg'),
      ('Pepperoni pizza', 680000, 'assets/catalogue/pizza.jpg'),
    ];
    for (var i = 0; i < 2; i++) {
      _simulated++;
      final (name, price, photo) = dishes[(_simulated + i) % dishes.length];
      final qty = 1 + i;
      _extra.insert(0, {
        'vendor_order_id': 'sample-new-$_simulated',
        'domain': 'FOOD',
        'currency': 'NGN',
        'status': 'SENT_TO_VENDOR',
        'product_subtotal_minor': price * qty,
        'customer_payable_minor': price * qty + 80000,
        'vendor_payable_minor': (price * qty * .9).round(),
        'fulfilment_mode': 'DELIVERY',
        'version': 1,
        'created_at': now
            .subtract(Duration(seconds: 5 - i))
            .toUtc()
            .toIso8601String(),
        'customer_first_name': const [
          'Ngozi',
          'Ibrahim',
          'Tolu',
          'Uche',
        ][_simulated % 4],
        'lines': [
          {
            'id': 'sample-new-line-$_simulated',
            'item_name': name,
            'sample_photo': photo,
            'quantity': qty,
            'unit_price_minor': price,
            'quoted_total_minor': price * qty,
          },
        ],
      });
    }
    tick.value++;
  }

  /// Orders for the branch, dated around now so the chart is always alive.
  static List<JsonObject> orders(String? branchId) {
    final kind = mode.value;
    if (kind == null) return const [];
    final base = _cache.putIfAbsent(
      '${kind.name}/$branchId/${DateTime.now().hour}',
      () => _build(kind, branchId ?? 'sample-branch'),
    );
    return _extra.isEmpty
        ? base
        : [
            for (final o in _extra) {...o, 'branch_id': branchId},
            ...base,
          ];
  }

  /// Average rating and review count, or null for a store with no reviews.
  static (double, int)? get rating => switch (mode.value) {
    HomeSampleKind.busy => (4.6, 128),
    HomeSampleKind.quiet => (4.4, 37),
    _ => null,
  };

  static List<JsonObject> reviews(String? branchId) {
    if (mode.value == null || mode.value == HomeSampleKind.newStore) {
      return const [];
    }
    final done = orders(
      branchId,
    ).where((o) => o['status'] == 'DELIVERED').toList();
    final now = DateTime.now();
    JsonObject review(
      String name,
      String photo,
      int stars,
      String comment,
      int hoursAgo,
    ) => {
      'reviewer_name': name,
      'reviewer_photo_url': photo,
      'rating': stars,
      'comment': comment,
      'created_at': now
          .subtract(Duration(hours: hoursAgo))
          .toUtc()
          .toIso8601String(),
      if (done.isNotEmpty) 'vendor_order_id': done.first['vendor_order_id'],
    };
    return [
      review(
        'Adaeze',
        'https://randomuser.me/api/portraits/women/68.jpg',
        5,
        'The jollof was smoky and hot when it arrived. Will order again.',
        2,
      ),
      review(
        'Tunde',
        'https://randomuser.me/api/portraits/men/32.jpg',
        4,
        'Great portion for the price. The burger could be a bit warmer.',
        6,
      ),
    ];
  }

  static const _menu = [
    ('Smoky jollof rice', 450000, 'assets/onboarding/menu-banner-meal.png'),
    ('Chicken burger', 520000, 'assets/catalogue/burger.jpg'),
    ('Pepperoni pizza', 680000, 'assets/catalogue/pizza.jpg'),
    ('Garden salad', 380000, 'assets/catalogue/salad.jpg'),
    ('Jollof & plantain', 500000, 'assets/onboarding/menu-banner-meal.png'),
  ];

  static List<JsonObject> _build(HomeSampleKind kind, String branch) {
    if (kind == HomeSampleKind.newStore) return const [];
    final busy = kind == HomeSampleKind.busy;
    final rnd = Random(busy ? 7 : 3);
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day);
    var n = 0;
    const people = [
      'Adaeze',
      'Tunde',
      'Bisi',
      'Chidi',
      'Amaka',
      'Femi',
      'Zainab',
      'Emeka',
      'Kemi',
      'Musa',
    ];
    JsonObject order(
      DateTime at,
      String status, [
      Map<String, dynamic> extra = const {},
    ]) {
      n++;
      final lines = [
        for (var i = 0; i < 1 + rnd.nextInt(3); i++)
          () {
            final (name, price, photo) = _menu[rnd.nextInt(_menu.length)];
            final qty = 1 + rnd.nextInt(2);
            return {
              'id': 'sample-line-$n-$i',
              'item_name': name,
              'sample_photo': photo,
              'quantity': qty,
              'unit_price_minor': price,
              'quoted_total_minor': price * qty,
            };
          }(),
      ];
      final total = lines.fold<int>(
        0,
        (s, l) => s + (l['quoted_total_minor'] as int),
      );
      return {
        'vendor_order_id': 'sample-${1000 + n}',
        'branch_id': branch,
        'domain': 'FOOD',
        'currency': 'NGN',
        'status': status,
        'product_subtotal_minor': total,
        'customer_payable_minor': total + 80000,
        'vendor_payable_minor': (total * .9).round(),
        'fulfilment_mode': 'DELIVERY',
        'version': 1,
        'created_at': at.toUtc().toIso8601String(),
        'customer_first_name': people[n % people.length],
        'customer_photo_url':
            'https://randomuser.me/api/portraits/${n.isEven ? 'women' : 'men'}/${(n * 7) % 90}.jpg',
        'delivery_area': 'Lokoja',
        if (n % 6 == 0) 'fulfilment_mode': 'PICKUP',
        'lines': lines,
        ...extra,
      };
    }

    // A trading day: orders from 8 am, busier at lunch and dinner.
    List<DateTime> times(DateTime date, int count, DateTime until) {
      // Hours available: 8 am up to [until], at most 9:30 pm.
      final last = min(21.5, until.difference(date).inMinutes / 60);
      if (last <= 8) return [];
      return [
        for (var i = 0; i < count; i++)
          () {
            final peak = rnd.nextBool() ? 13.0 : 19.0;
            final h = (peak + (rnd.nextDouble() - .5) * 7).clamp(8.0, last);
            return date.add(Duration(minutes: (h * 60).floor()));
          }(),
      ]..sort();
    }

    final out = <JsonObject>[];
    // The last seven days, for the usual-day line.
    for (var d = 1; d <= 7; d++) {
      final date = day.subtract(Duration(days: d));
      final count = busy ? 18 + rnd.nextInt(10) : 6 + rnd.nextInt(5);
      for (final at in times(date, count, date.add(const Duration(days: 1)))) {
        out.add(order(at, n % 9 == 4 ? 'CANCELLED' : 'DELIVERED'));
      }
    }
    // Today so far, finished.
    final early = now.subtract(const Duration(minutes: 30));
    for (final at in times(day, busy ? 24 : 3, early)) {
      out.add(order(at, 'DELIVERED'));
    }
    // Live work.
    Duration m(int minutes) => Duration(minutes: minutes);
    // Two shop orders: one being picked, one already out with a rider.
    JsonObject shopOrder(
      DateTime at,
      String status,
      List<(String, int, int, String)> items,
    ) {
      n++;
      final lines = [
        for (var i = 0; i < items.length; i++)
          {
            'id': 'sample-shop-line-$n-$i',
            'item_name': items[i].$1,
            'sample_photo': items[i].$4,
            'quantity': items[i].$2,
            'unit_price_minor': items[i].$3,
            'quoted_total_minor': items[i].$2 * items[i].$3,
          },
      ];
      final total = lines.fold<int>(
        0,
        (s, l) => s + (l['quoted_total_minor'] as int),
      );
      return {
        'vendor_order_id': 'sample-${1000 + n}',
        'branch_id': branch,
        'domain': 'SHOP',
        'currency': 'NGN',
        'status': status,
        'product_subtotal_minor': total,
        'delivery_customer_minor': 127450,
        'customer_payable_minor': total + 127450,
        'vendor_payable_minor': total,
        'fulfilment_mode': 'DELIVERY',
        'delivery_responsibility': 'PLATFORM_LOGISTICS',
        'version': 1,
        'created_at': at.toUtc().toIso8601String(),
        'customer_first_name': people[n % people.length],
        'delivery_area': 'Lokoja',
        'lines': lines,
        'sample_picking': [
          for (var i = 0; i < lines.length; i++)
            {
              'OrderLineID': lines[i]['id'],
              'OrderedQuantity': lines[i]['quantity'],
              'QuantityFound': status == 'PICKING'
                  ? (i == 0 ? lines[i]['quantity'] : 0)
                  : lines[i]['quantity'],
              'State': status == 'PICKING' && i > 0 ? 'PENDING' : 'COMPLETE',
              'HasOutcome': !(status == 'PICKING' && i > 0),
              'MeasurementMode': 'FIXED_UNIT',
              'SubstitutionPolicy': 'EXACT_ONLY',
              'Version': 1,
            },
        ],
      };
    }

    const salad = 'assets/catalogue/salad.jpg';
    out
      ..add(
        shopOrder(now.subtract(m(11)), 'PICKING', [
          ('Fresh salad pack', 2, 180000, salad),
          ('Tomatoes 1kg', 1, 120000, salad),
          ('Bell peppers', 3, 60000, salad),
        ]),
      )
      ..add(
        shopOrder(now.subtract(m(48)), 'DELIVERING', [
          ('Garden salad bowl', 1, 240000, salad),
          ('Mixed greens', 2, 90000, salad),
        ]),
      );
    if (busy) {
      out
        ..add(order(now.subtract(m(2)), 'SENT_TO_VENDOR'))
        ..add(order(now.subtract(m(6)), 'SENT_TO_VENDOR'))
        ..add(order(now.subtract(m(12)), 'PREPARING'))
        ..add(order(now.subtract(m(19)), 'PREPARING'))
        ..add(
          order(now.subtract(m(26)), 'READY', {
            'rider_name': 'Femi',
            'rider_eta_minutes': 3,
            'delivery_responsibility': 'PLATFORM_LOGISTICS',
            'delivery': {
              'status': 'assigned',
              'rider': {
                'first_name': 'Femi',
                'vehicle': 'Red Bajaj Boxer',
                'photo_url': 'https://randomuser.me/api/portraits/men/75.jpg',
              },
            },
          }),
        )
        ..add(order(now.subtract(m(9)), 'ACCEPTED'))
        ..add(
          order(now.subtract(m(41)), 'DELIVERING', {
            'rider_name': 'Musa',
            'delivery_responsibility': 'PLATFORM_LOGISTICS',
            'delivery': {
              'status': 'picked_up',
              'rider': {
                'first_name': 'Musa',
                'vehicle': 'Blue TVS Apache',
                'photo_url': 'https://randomuser.me/api/portraits/men/41.jpg',
              },
            },
          }),
        )
        // Booked for later.
        ..add(
          order(now.subtract(m(50)), 'PAID', {
            'scheduled_for': now
                .add(const Duration(hours: 5))
                .toUtc()
                .toIso8601String(),
          }),
        )
        ..add(
          order(now.subtract(m(90)), 'PAID', {
            'scheduled_for': DateTime(
              now.year,
              now.month,
              now.day + 1,
              12,
              30,
            ).toUtc().toIso8601String(),
          }),
        )
        // One left unfinished from yesterday, for checking.
        ..add(order(now.subtract(const Duration(hours: 30)), 'PREPARING'));
    } else {
      out
        ..add(order(now.subtract(m(15)), 'PREPARING'))
        ..add(
          order(now.subtract(m(30)), 'PAID', {
            'scheduled_for': DateTime(
              now.year,
              now.month,
              now.day + 1,
              13,
            ).toUtc().toIso8601String(),
          }),
        );
    }
    return out
      ..sort((a, b) => '${b['created_at']}'.compareTo('${a['created_at']}'));
  }
}
