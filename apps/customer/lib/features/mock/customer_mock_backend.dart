import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:cosmicforge_logistics_live_tracking/cosmicforge_logistics_live_tracking.dart';
import 'package:http/http.dart' as http;
import '../onboarding/data/onboarding_preview_client.dart';

/// Shared in-memory backend for the real API clients. Never delegates to a
/// network client; unsupported requests fail visibly instead of escaping Mock.
class CustomerMockBackend extends ChangeNotifier {
  final auth = OnboardingPreviewClient(
    initialPhotoUrl: 'assets/home/mock-customer-chidex.png',
  );
  bool empty = false, unavailable = false, lowBalance = false, offline = false;
  String? failNextService;
  Duration latency = const Duration(milliseconds: 450);
  int balance = 7500000, sequence = 10;
  final Map<String, Map<String, dynamic>> bookings = {};
  final Map<String, Map<String, dynamic>> carts = {};
  final Map<String, Map<String, dynamic>> orders = {};
  final Map<String, Map<String, dynamic>> recurringBaskets = {};
  final Map<String, Map<String, dynamic>> complaints = {};
  final Map<String, List<Map<String, dynamic>>> messages = {};
  final Map<String, Map<String, dynamic>> reviews = {};
  final Map<String, int> pendingTopups = {};
  final Map<String, Object> replay = {};
  final List<Map<String, dynamic>> contacts = [];
  final List<Map<String, dynamic>> locations = [
    {
      'id': 'home',
      'title': 'Home',
      'address': '12 Admiralty Way, Lekki, Lagos',
      'latitude': 6.4474,
      'longitude': 3.4723,
      'description': 'Opposite the pharmacy',
    },
    {
      'id': 'work',
      'title': 'Work',
      'address': '14 Akin Adesola Street, Victoria Island, Lagos',
      'latitude': 6.4281,
      'longitude': 3.4219,
      'description': 'Reception, ground floor',
    },
  ];
  String now() => DateTime.now().toUtc().toIso8601String();
  String id(String prefix) => '$prefix-${++sequence}';
  CustomerMockBackend() {
    for (final service in ['taxi', 'dispatch', 'hauling']) {
      final b = booking(
        service,
        {},
        status: service == 'dispatch' ? 'delivered' : 'completed',
      );
      b['created_at'] = DateTime.now()
          .subtract(const Duration(days: 1))
          .toIso8601String();
      bookings['$service/${b['id']}'] = b;
    }
    // Matches the approved home reference: "Parcel to Lekki Phase 1". The
    // rider drives real Lagos roads on a loop (see [_driveDemoParcel]).
    final parcel = booking('dispatch', {
      'pickup_address': 'Akin Adesola Street, Victoria Island, Lagos',
      'pickup_lat': 6.4281,
      'pickup_lng': 3.4219,
      'dropoff_address': 'Lekki Phase 1, Lagos',
      'dropoff_lat': 6.4474,
      'dropoff_lng': 3.4723,
    }, status: 'in_transit');
    parcel['provider_id'] = 'driver-1';
    parcel['route_pickup_polyline'] = _demoToPickup;
    parcel['route_dropoff_polyline'] = _demoToDropoff;
    _demoParcelId = parcel['id'] as String;
    bookings['dispatch/${parcel['id']}'] = parcel;
    seedHomeOrders();
    recurringBaskets['weekly-essentials'] = {
      'template_id': 'weekly-essentials',
      'name': 'Weekly essentials',
      'currency': 'NGN',
      'address_ref': 'home',
      'requirements': [
        {'ref': 'eggs', 'product_ref': 'product-3', 'quantity': 1},
        {'ref': 'bread', 'product_ref': 'product-1', 'quantity': 1},
      ],
      'cadence': 'WEEKLY',
      'timezone': 'Africa/Lagos',
      'local_hour': 9,
      'local_minute': 0,
      'weekday': 1,
      'approval_policy': 'ALWAYS_ASK',
      'objective': 'VALUE',
      'enabled': true,
      'version': 1,
    };
  }

  void seedHomeOrders() {
    for (final entry in [
      (
        'preview-food',
        'FOOD',
        'food-1',
        'Jollof Rice & Chicken',
        'food-item-0',
        'jollof-chicken',
        300000,
        'COMPLETED',
      ),
      (
        'preview-shop',
        'SHOP',
        'shop-1',
        'Bread & Milk',
        'product-1',
        'bread-milk',
        240000,
        'COMPLETED',
      ),
    ]) {
      orders.putIfAbsent(
        entry.$1,
        () => {
          'parent_order_id': entry.$1,
          'domain': entry.$2,
          'currency': 'NGN',
          'state': entry.$8,
          'customer_approved_total_minor': entry.$7 + 80000,
          'product_subtotal_minor': entry.$7,
          'delivery_subtotal_minor': 80000,
          'address_snapshot': {
            'title': 'Home',
            'address': locations.first['address'],
          },
          'created_at': DateTime.now()
              .subtract(
                Duration(
                  days: entry.$1 == 'preview-food'
                      ? 1
                      : entry.$1 == 'preview-shop'
                      ? 3
                      : 0,
                ),
              )
              .toUtc()
              .toIso8601String(),
          'vendor_orders': [
            {
              'id': 'vendor-${entry.$1}',
              'vendor_order_id': 'vendor-${entry.$1}',
              'business_id': 'business-1',
              'branch_id': entry.$3,
              'status': entry.$8 == 'COMPLETED' ? 'DELIVERED' : 'PREPARING',
              'version': 1,
              'customer_payable_minor': entry.$7 + 80000,
              'lines': [
                {
                  'id': 'line-${entry.$1}',
                  'item_name': entry.$4,
                  'item_ref': entry.$5,
                  'quantity': 1,
                  'quoted_total_minor': entry.$7,
                  'unit_price_minor': entry.$7,
                  'image_urls': ['assets/home/${entry.$6}.webp'],
                },
              ],
            },
          ],
        },
      );
    }
  }

  http.Client client(String service) => _MockClient(this, service);
  void update(void Function() change) {
    change();
    notifyListeners();
  }

  void advanceTrips() {
    for (final entry in bookings.entries) {
      final taxi = entry.key.startsWith('taxi/');
      final stages = taxi
          ? [
              'pending_match',
              'accepted',
              'en_route_pickup',
              'arrived_at_pickup',
              'in_progress',
              'completed',
            ]
          : entry.key.startsWith('dispatch/')
          ? [
              'searching',
              'accepted',
              'en_route_pickup',
              'arrived_at_pickup',
              'in_transit',
              'delivered',
              'completed',
            ]
          : [
              'pending_match',
              'accepted',
              'en_route_pickup',
              'arrived_at_pickup',
              'picked_up',
              'en_route_delivery',
              'delivered',
              'completed',
            ];
      final b = entry.value;
      if (b['status'] == 'scheduled') b['status'] = 'pending_match';
      final index = stages.indexOf(b['status'] as String);
      if (index >= 0 && index < stages.length - 1) {
        b['status'] = stages[index + 1];
        b['provider_id'] = 'driver-1';
        b['truck_id'] = 'truck-1';
        b['pickup_verification_status'] = index >= 2 ? 'verified' : 'pending';
        if (index == stages.length - 2) {
          b['completed_at'] = now();
          b['payment_status'] = 'paid';
        }
      }
    }
    for (final order in orders.values) {
      final stages = ['CREATED', 'IN_PROGRESS', 'COMPLETED'];
      final i = stages.indexOf(order['state'] as String);
      if (i >= 0 && i < 2) order['state'] = stages[i + 1];
      for (final vendor in order['vendor_orders'] as List) {
        vendor['status'] = order['state'] == 'COMPLETED'
            ? 'DELIVERED'
            : 'PREPARING';
      }
    }
    notifyListeners();
  }

  Map<String, dynamic> booking(
    String service,
    Map<String, dynamic> b, {
    String? status,
  }) => {
    ...b,
    'id': id(service),
    'customer_id': '00000000-0000-4000-8000-000000000001',
    'pickup_address': b['pickup_address'] ?? locations.first['address'],
    'pickup_lat': b['pickup_lat'] ?? 6.4474,
    'pickup_lng': b['pickup_lng'] ?? 3.4723,
    'dropoff_address': b['dropoff_address'] ?? locations.last['address'],
    'dropoff_lat': b['dropoff_lat'] ?? 6.4281,
    'dropoff_lng': b['dropoff_lng'] ?? 3.4219,
    'cargo_weight_kg': b['cargo_weight_kg'] ?? 100,
    'distance_km': 8.4,
    'fare_amount_kobo': 250000,
    'fare_estimate_kobo': service == 'hauling' ? 1500000 : 350000,
    'payment_method': 'wallet',
    'payment_status': 'held',
    'vehicle_class': b['vehicle_class'] ?? 'economy',
    'status':
        status ??
        (b['scheduled_at'] != null && service == 'taxi'
            ? 'scheduled'
            : service == 'dispatch'
            ? 'searching'
            : 'pending_match'),
    'created_at': now(),
    'receiver_name': b['receiver_name'] ?? 'Tobi Adeyemi',
    'receiver_phone': b['receiver_phone'] ?? '+2348023456789',
    'stops':
        b['stops'] ??
        [
          {
            'id': 'pickup',
            'sequence': 0,
            'type': 'PICKUP',
            'address': locations.first['address'],
            'lat': 6.4474,
            'lng': 3.4723,
            'status': 'PENDING',
          },
          {
            'id': 'dropoff',
            'sequence': 1,
            'type': 'DROPOFF',
            'address': locations.last['address'],
            'lat': 6.4281,
            'lng': 3.4219,
            'status': 'PENDING',
          },
        ],
  };
  Map<String, dynamic> get wallet => {
    'owner_type': 'customer',
    'owner_id': 'mock-customer',
    'currency': 'NGN',
    'available_kobo': empty
        ? 0
        : lowBalance
        ? 10000
        : balance,
    'escrow_kobo': 0,
    'pending_kobo': 0,
  };

  // ─── Demo rider ───────────────────────────────────────────────────────────
  // Road routes from OpenStreetMap (OSRM), stored so Mock works offline.
  static const _demoToPickup =
      r'ozgf@wdyS?gBzB?D?lDCN?|AAjA?|D?tBCF?DATARCd@If@GVGNCSsAOw@Is@Eg@EoB?[?}BAgB?cB?Q?sADoB?_AHcBNqAHw@r@eEFi@Jm@@QF]j@wDX_B^oBPiAL}@lD?';
  static const _demoToDropoff =
      r'opff@oj{SmD?Di@BW@M@a@De@@_@?y@?eC?SQ?iD?e@?Q?e@?qB?_@?yS@_A?s@Cu@Ee@Ag@E[Ec@Eq@Ku@OYYEKCGAK?I?IXaAEUiA[uBq@aAOk@Ge@AI?E?KCMAC?ICIEEGIMUo@[iBKaAI_AGiAGkBGqCCaAC}AEu@OsBAQMs@QoAWyASeAe@mB_@}AU_AG[Ic@C]CYAa@?U@UB]B_@H[Ja@Na@Pa@Va@l@y@tBoCV]P[l@oAzC_Hb@_AJSP]FMJOb@s@BEj@_A~@yAp@kAf@_AtBqEd@iADKFUTu@Ni@Fc@Hm@Ds@?SD_A?c@Ag@Ai@c@wC{@mFiAgHk@mDu@eC[{@oDgIQg@Kc@Ea@Ac@?g@Dg@He@Pk@Ra@Va@VYjBiBPOFGH[^_@VYZ]BQDY@S[YSOOOQQWWm@g@WUUQWUSGUI]Kc@G_@Cc@CE?]@W@]D[FWFa@NYNQJYRONEDQTU\k@~@]f@KNg@v@ORUXONUPYPYJ[HWBUBc@?c@A_ESgAE_@EYE]IYKWOYSSUOSOWO]_JaU_A_CQk@Qk@AKUeAYwACWAU?IBODK@M?MEKIIKWEMAICQE{@IiAOwBe@iF?g@q@mJGs@a@kFEc@SiCEu@E_AAw@CaA?e@Aq@?S@eD@eGnA?';
  String? _demoParcelId;
  // Starts on the way to the drop-off, so Home opens on "In Transit" as in
  // the reference; the loop then runs through collection again.
  final _demoStart = DateTime.now().subtract(const Duration(seconds: 70));
  late final _demoLegs = [
    TrackGeo.decodePolyline(_demoToPickup),
    TrackGeo.decodePolyline(_demoToDropoff),
  ];

  /// Moves the demo parcel along its route: about a minute to the pickup,
  /// ten seconds collecting, a minute and a half to the drop-off, then again.
  /// Returns the rider's position and heading for the location endpoint.
  ({TrackLatLng at, double heading}) _driveDemoParcel() {
    final parcel = bookings['dispatch/$_demoParcelId'];
    final t = DateTime.now().difference(_demoStart).inMilliseconds / 1000 % 170;
    final String status;
    final List<TrackLatLng> leg;
    final double f;
    if (t < 60) {
      (status, leg, f) = ('en_route_pickup', _demoLegs[0], t / 60);
    } else if (t < 70) {
      (status, leg, f) = ('arrived_at_pickup', _demoLegs[0], 1.0);
    } else {
      (status, leg, f) = ('in_transit', _demoLegs[1], (t - 70) / 100);
    }
    if (parcel != null) parcel['status'] = status;
    // Walk the polyline to fraction f of its length.
    final steps = [
      for (var i = 1; i < leg.length; i++)
        TrackGeo.haversineKm(leg[i - 1], leg[i]),
    ];
    var left = steps.fold<double>(0, (a, b) => a + b) * f;
    for (var i = 0; i < steps.length; i++) {
      if (left <= steps[i] || i == steps.length - 1) {
        final r = steps[i] == 0 ? 0.0 : (left / steps[i]).clamp(0.0, 1.0);
        final a = leg[i], b = leg[i + 1];
        return (
          at: TrackLatLng(
            a.lat + (b.lat - a.lat) * r,
            a.lng + (b.lng - a.lng) * r,
          ),
          heading: TrackGeo.bearingDegrees(a, b),
        );
      }
      left -= steps[i];
    }
    return (at: leg.last, heading: 0);
  }

  Future<http.StreamedResponse> handle(
    String service,
    http.BaseRequest request,
  ) async {
    if (service == 'dispatch' && _demoParcelId != null) _driveDemoParcel();
    // Auth uses the existing tested challenge/profile adapter.
    final path = request.url.path;
    if (service == 'customer' &&
        (path.contains('/auth/') ||
            path.endsWith('/me') ||
            path.contains('/profile/email/') ||
            path.endsWith('/profile') ||
            path.endsWith('/photo-url'))) {
      if (failNextService == service) {
        failNextService = null;
        return error(
          request,
          503,
          'temporarily_unavailable',
          'We could not save your changes. Please try again.',
        );
      }
      return auth.send(request);
    }
    final bytes = await request.finalize().toBytes();
    final b = bytes.isEmpty
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(jsonDecode(utf8.decode(bytes)) as Map);
    await Future<void>.delayed(latency);
    if (offline)
      throw http.ClientException('Simulated offline connection', request.url);
    if (failNextService == service) {
      failNextService = null;
      notifyListeners();
      return error(
        request,
        503,
        'temporarily_unavailable',
        'We could not complete that request. Please try again.',
      );
    }
    final method = request.method;
    final key =
        request.headers['Idempotency-Key'] ??
        request.headers['idempotency-key'] ??
        b['idempotency_key']?.toString();
    final replayKey = '$service:$method:$path:$key';
    if (key != null && replay.containsKey(replayKey)) {
      return ok(request, replay[replayKey]);
    }
    Object? data;
    if (path.endsWith('/realtime-token')) {
      return error(request, 404, 'not_found', 'Mock uses local updates.');
    }
    if (service == 'customer') {
      final contactsPath = path.contains('/emergency-contacts');
      final list = contactsPath ? contacts : locations;
      final listKey = contactsPath ? 'contacts' : 'locations';
      if (path.contains('/saved-locations') || contactsPath) {
        final last = path.split('/').last;
        final root = last == 'saved-locations' || last == 'emergency-contacts';
        if (method == 'GET') {
          data = {listKey: empty ? [] : list};
        } else if (method == 'POST') {
          final item = {
            ...b,
            'id': id(listKey),
            'customer_id': 'mock-customer',
          };
          list.add(item);
          data = item;
        } else if (method == 'DELETE') {
          list.removeWhere((e) => e['id'] == last);
          data = {};
        } else if (!root) {
          final item = list.firstWhere((e) => e['id'] == last);
          item.addAll(b);
          data = item;
        }
      } else if (path.endsWith('/notifications')) {
        data = empty
            ? []
            : [
                {
                  'id': 'welcome',
                  'title': 'Welcome to Karryam',
                  'body': 'Your next ride, delivery or order starts here.',
                  'event_type': 'customer.welcome',
                  'created_at': now(),
                },
                {
                  'id': 'delivery',
                  'title': 'Your parcel was delivered',
                  'body': 'Your delivery to Victoria Island is complete.',
                  'event_type': 'dispatch.delivered',
                  'created_at': DateTime.now()
                      .subtract(const Duration(hours: 2))
                      .toIso8601String(),
                },
              ];
      } else if (path.endsWith('/devices')) {
        data = {};
      }
    } else if (service == 'referrals' &&
        method == 'GET' &&
        path.endsWith('/me/dashboard')) {
      data = {
        'code': 'PREVIEW-KARRYAM',
        'share_link': '',
        'status': 'active',
        'qualified_customer_referrals': empty ? 0 : 1,
        'power_user': false,
        'earnings': {
          'net_kobo': empty ? 0 : 50000,
          'pending_kobo': empty ? 0 : 50000,
        },
        'rules': {'customer_referral_bonus_kobo': 50000},
        'referrals': empty
            ? []
            : [
                {
                  'kind': 'customer',
                  'stage': 'qualified',
                  'joined_at': now(),
                  'earned_kobo': 50000,
                },
                {
                  'kind': 'customer',
                  'stage': 'signed_up',
                  'joined_at': now(),
                  'earned_kobo': 0,
                },
              ],
      };
    } else if (service == 'wallet') {
      if (path.endsWith('/wallets/me')) {
        data = wallet;
      } else if (path.endsWith('/transactions')) {
        data = {
          'transactions': empty
              ? []
              : [
                  {
                    'reference': 'txn-1',
                    'type': 'paystack_charge_success',
                    'side': 'credit',
                    'amount_kobo': 5000000,
                    'currency': 'NGN',
                    'description': 'Wallet top-up',
                    'created_at': now(),
                  },
                ],
        };
      } else if (path.endsWith('/topups')) {
        final ref = id('topup');
        pendingTopups[ref] = (b['amount_kobo'] as num).toInt();
        data = {
          'reference': ref,
          'authorization_url': 'https://mock.karryam.invalid/payment/$ref',
          'access_code': 'mock',
        };
      } else if (path.endsWith('/verify')) {
        final ref = path.split('/')[path.split('/').length - 2];
        balance += pendingTopups.remove(ref) ?? 0;
        data = wallet;
      }
    } else if (service == 'support') {
      if (path.endsWith('/messages')) {
        final parts = path.split('/');
        final cid = parts[parts.length - 2];
        final list = messages.putIfAbsent(cid, () => []);
        if (method == 'POST') {
          final msg = {
            'id': id('message'),
            'complaint_id': cid,
            'sender_type': 'customer',
            'sender_id': 'mock-customer',
            'content': b['content'],
            'is_read': true,
            'created_at': now(),
          };
          list.add(msg);
          list.add({
            'id': id('reply'),
            'complaint_id': cid,
            'sender_type': 'admin',
            'content':
                'Thanks for getting in touch. We are looking into this for you.',
            'created_at': now(),
          });
          data = msg;
        } else {
          data = {'messages': empty ? [] : list};
        }
      } else if (path.endsWith('/complaints') ||
          path.endsWith('/support-chat/start')) {
        if (method == 'GET') {
          data = {'complaints': empty ? [] : complaints.values.toList()};
        } else {
          final c = {
            ...b,
            'id': id('case'),
            'subject': b['subject'] ?? 'Support chat',
            'status': 'open',
            'created_at': now(),
            'updated_at': now(),
          };
          complaints[c['id'] as String] = c;
          data = c;
        }
      } else {
        data = complaints[path.split('/').last];
      }
    } else if (service == 'commerce') {
      data = commerce(path, method, b, request.url.queryParameters);
    } else if (['taxi', 'dispatch', 'hauling'].contains(service)) {
      if (path.endsWith('/availability')) {
        data = {'available': !unavailable, 'count': unavailable ? 0 : 5};
      } else if (path.endsWith('/vehicle-classes')) {
        data = {
          'classes': [
            {
              'vehicle_class': 'economy',
              'label': 'Economy',
              'max_passengers': 4,
            },
            {
              'vehicle_class': 'comfort',
              'label': 'Comfort',
              'max_passengers': 4,
            },
          ],
        };
      } else if (path.endsWith('/parcel-options')) {
        data = {
          'options': [
            {
              'mode': 'bike',
              'label': 'Bike',
              'fits': true,
              'available': true,
              'fare_kobo': 250000,
              'distance_km': 8.4,
              'eta': '25 min',
            },
            {
              'mode': 'car',
              'vehicle_class': 'economy',
              'label': 'Economy',
              'fits': true,
              'available': true,
              'fare_kobo': 420000,
              'distance_km': 8.4,
              'duration_min': 22,
            },
            {
              'mode': 'car',
              'vehicle_class': 'comfort',
              'label': 'Comfort',
              'fits': true,
              'available': true,
              'fare_kobo': 560000,
              'distance_km': 8.4,
              'duration_min': 22,
            },
          ],
          'recommended': 0,
        };
      } else if (path.endsWith('/estimate')) {
        data = {
          'distance_km': 8.4,
          'fare_estimate_kobo': service == 'hauling' ? 1500000 : 250000,
          'eta': '25 min',
          'breakdown': {
            'base_fare_kobo': 100000,
            'per_km_fare_kobo': 150000,
            'distance_fare_kobo': 150000,
          },
          'fares': [
            for (final c in ['economy', 'comfort'])
              {
                'vehicle_class': c,
                'label': c == 'economy' ? 'Economy' : 'Comfort',
                'fare_kobo': c == 'economy' ? 350000 : 480000,
                'distance_km': 8.4,
                'duration_min': 25,
                'quote_reference': 'mock-$c',
              },
          ],
        };
      } else if (path.contains('/providers/') || path.contains('/riders/')) {
        data = {
          'id': 'driver-1',
          'provider_id': 'driver-1',
          'full_name': 'Emeka Okafor',
          'first_name': 'Emeka',
          'last_name': 'Okafor',
          'phone': '+2348012345678',
          'rating': 4.9,
          'avg_rating': 4.9,
          'total_trips': 284,
        };
      } else if (path.contains('/trucks/')) {
        data = {
          'id': 'truck-1',
          'make': 'Toyota',
          'model': 'Dyna',
          'color': 'White',
          'plate_number': 'LAG 482 XY',
          'truck_type': 'box',
        };
      } else if (path.endsWith('/bookings')) {
        if (method == 'GET') {
          data = {
            'bookings': empty
                ? []
                : bookings.entries
                      .where((e) => e.key.startsWith('$service/'))
                      .map((e) => e.value)
                      .toList(),
          };
        } else {
          if (lowBalance) {
            return error(
              request,
              409,
              'insufficient_funds',
              'Your wallet balance is too low. Add money and try again.',
            );
          }
          final bookingData = booking(service, b);
          if (service == 'taxi') {
            final stops = b['stops'] as List? ?? [];
            bookingData['stops'] = [
              for (var i = 0; i < stops.length; i++)
                {
                  ...Map<String, dynamic>.from(stops[i] as Map),
                  'id': 'stop-$i',
                  'sequence': i,
                  'type': i == 0 ? 'PICKUP' : 'DROPOFF',
                  'status': 'PENDING',
                },
            ];
          }
          bookings['$service/${bookingData['id']}'] = bookingData;
          data = bookingData;
        }
      } else if (path.contains('/bookings/')) {
        final segments = path.split('/');
        final n = segments.indexOf('bookings');
        final bid = segments[n + 1];
        final item = bookings['$service/$bid'];
        if (item == null) {
          return error(
            request,
            404,
            'not_found',
            'This booking could not be found.',
          );
        }
        final action = segments.last;
        if (action == 'cancel') {
          item['status'] = 'cancelled';
          item['cancelled_at'] = now();
          item['cancel_reason'] = b['reason'] ?? '';
          data = item;
        } else if (action == 'review') {
          if (method == 'POST') {
            reviews[bid] = {
              'id': id('review'),
              'booking_id': bid,
              'rating': b['rating'] ?? 5,
              'review_text': b['review_text'] ?? '',
              'created_at': now(),
            };
          }
          data = service == 'taxi'
              ? {
                  'mine': {
                    'submitted': reviews.containsKey(bid),
                    'visible': true,
                    ...?reviews[bid],
                  },
                  'theirs': {'submitted': true, 'visible': true, 'rating': 5},
                }
              : reviews[bid];
          if (data == null) {
            return error(request, 404, 'not_found', 'No review yet.');
          }
        } else if (action == 'verify-driver') {
          if (b['code'] != '123456') {
            return error(
              request,
              422,
              'validation_failed',
              'That code does not match. Use 123456 in Mock.',
            );
          }
          item['pickup_verification_status'] = 'verified';
          data = item;
        } else if (path.contains('code') || path.contains('credential')) {
          data = {
            'code': '123456',
            'expires_at': DateTime.now()
                .add(const Duration(minutes: 10))
                .toIso8601String(),
          };
        } else if (action == 'location') {
          final demo = bid == _demoParcelId ? _driveDemoParcel() : null;
          final lat = demo?.at.lat ?? 6.439, lng = demo?.at.lng ?? 3.448;
          data = {
            'lat': lat,
            'lng': lng,
            'latitude': lat,
            'longitude': lng,
            'heading': demo?.heading ?? 240,
            'available': true,
            'updated_at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
          };
        } else {
          data = item;
        }
      }
    }
    if (service == 'hauling' &&
        path.endsWith('/bookings') &&
        method == 'GET' &&
        data is Map) {
      data = data['bookings'];
    }
    if (data == null) {
      return error(
        request,
        404,
        'mock_route_missing',
        'This Mock response has not been defined: $method $path',
      );
    }
    if (key != null && method != 'GET') {
      replay[replayKey] = jsonDecode(jsonEncode(data)) as Object;
    }
    return ok(request, data);
  }

  http.StreamedResponse ok(http.BaseRequest request, Object? data) =>
      response(request, 200, {'success': true, 'data': data});
  http.StreamedResponse error(
    http.BaseRequest request,
    int status,
    String code,
    String message,
  ) => response(request, status, {
    'success': false,
    'error': {'code': code, 'message': message, 'retryable': status >= 500},
  });
  http.StreamedResponse response(
    http.BaseRequest request,
    int status,
    Object body,
  ) => http.StreamedResponse(
    Stream.value(utf8.encode(jsonEncode(body))),
    status,
    headers: {'content-type': 'application/json'},
    request: request,
  );

  final Map<String, Map<String, dynamic>> substitutionCases = {};
  final Map<String, Map<String, dynamic>> commercialChanges = {};
  final Map<String, List<Map<String, dynamic>>> orderCases = {};
  void requestReplacement() {
    if (orders.isEmpty) return;
    final order = orders.values.last;
    final vendors = order['vendor_orders'] as List;
    if (vendors.isEmpty) return;
    final vendor = vendors.first;
    final lines = vendor['lines'] as List;
    if (lines.isEmpty) return;
    final cid = id('replacement');
    substitutionCases[cid] = {
      'id': cid,
      'case_id': cid,
      'parent_order_id': order['parent_order_id'],
      'vendor_order_id': vendor['id'],
      'order_line_id': lines.first['id'],
      'unavailable_quantity': 1,
      'state': 'AWAITING_CUSTOMER',
      'reason':
          'This item is unavailable. Would you like the shop to offer an alternative?',
      'deadline_at': DateTime.now()
          .add(const Duration(minutes: 10))
          .toIso8601String(),
      'version': 1,
      'proposal_ids': <String>[],
    };
    vendor['status'] = 'SUBSTITUTION_REQUIRED';
    notifyListeners();
  }

  String? checkoutCartId;
  final Map<String, String> checkoutCarts = {};
  int get subtotal =>
      ((carts[checkoutCartId]?['items'] as List?) ?? []).fold<int>(
        0,
        (sum, e) =>
            sum +
            (e['unit_price_minor_snapshot'] as int) * (e['quantity'] as int),
      );
  Map<String, dynamic> get quote => {
    'quote_id': 'quote-$checkoutCartId',
    'quote_fingerprint': 'fingerprint-$checkoutCartId',
    'address_snapshot': {
      'address':
          (carts[checkoutCartId]?['delivery_address'] as Map?)?['address'] ??
          '12 Admiralty Way, Lekki, Lagos',
    },
    'state': 'QUOTED',
    'currency': 'NGN',
    'product_subtotal_minor': subtotal,
    'delivery_subtotal_minor': 80000,
    'final_payable_minor': subtotal + 80000,
    'max_authorized_total_minor': subtotal + 80000,
    'expires_at': DateTime.now()
        .add(const Duration(minutes: 10))
        .toIso8601String(),
  };
  static const foodNames = [
    'Jollof Rice & Chicken',
    'Beef Shawarma',
    'Still water',
    'Fresh orange juice',
  ];
  static const shopNames = [
    'Red Apples',
    'Bread & Milk',
    'Orange juice',
    'Fresh eggs',
  ];
  Object? commerce(
    String path,
    String method,
    Map<String, dynamic> b,
    Map<String, String> query,
  ) {
    if (path.endsWith('/basket/recurring')) {
      if (method == 'GET')
        return {'templates': empty ? [] : recurringBaskets.values.toList()};
      if (method == 'POST') {
        final key = id('basket');
        return recurringBaskets[key] = {...b, 'template_id': key, 'version': 1};
      }
    }
    if (path.contains('/basket/recurring/')) {
      final parts = path.split('/');
      final key = parts[parts.indexOf('recurring') + 1];
      final basket = recurringBaskets[key];
      if (basket == null) return null;
      if (path.endsWith('/occurrences')) return {'occurrences': []};
      if (path.endsWith('/generate'))
        return {
          'generation_id': id('run'),
          'state': 'UNFULFILLABLE',
          'reason': 'Preview only: no real scheduled order was created.',
        };
      if (method == 'PUT') {
        basket.addAll(b);
        basket['version'] = (basket['version'] as int) + 1;
      }
      return basket;
    }
    final food = path.contains('/food/');
    if (path.contains('/substitution-cases/')) {
      final parts = path.split('/');
      final cid = parts[parts.indexOf('substitution-cases') + 1];
      final c = substitutionCases[cid];
      if (c == null) return null;
      c['state'] = path.endsWith('/accept') ? 'ACCEPTED' : 'REJECTED';
      c['version'] = (c['version'] as int) + 1;
      return c;
    }
    if (path.contains('/substitutions/')) {
      return {
        'id': path.split('/').last,
        'proposal_id': path.split('/').last,
        'vendor_order_id': 'vendor-order',
        'proposed_quantity': 1,
        'proposed_price_minor': 300000,
        'price_difference_minor': 0,
        'reason': 'A similar item is available.',
        'status': path.endsWith('/approve')
            ? 'APPROVED'
            : path.endsWith('/reject')
            ? 'REJECTED'
            : 'PENDING',
        'expires_at': DateTime.now()
            .add(const Duration(minutes: 10))
            .toIso8601String(),
        'version': 1,
        'replacement': {'product_name': 'Suggested alternative'},
        'replacement_name': 'Suggested alternative',
      };
    }
    if (path.contains('/commercial-changes/')) {
      final parts = path.split('/');
      final cid = parts[parts.indexOf('commercial-changes') + 1];
      final change = commercialChanges[cid];
      if (change != null && method == 'POST') {
        change['state'] = path.endsWith('/approve') ? 'APPLIED' : 'REJECTED';
      }
      return change;
    }

    if (path.endsWith('/substitution-cases')) {
      return empty ? <Object>[] : substitutionCases.values.toList();
    }
    if (path.endsWith('/branch-ratings')) {
      return {
        'items': empty
            ? <Object>[]
            : [
                for (final branch
                    in (query['branch_ids'] ?? '')
                        .split(',')
                        .where((id) => id.isNotEmpty))
                  {
                    'branch_id': branch,
                    'average': branch.endsWith('1') ? 4.8 : 4.6,
                    'count': branch.endsWith('1') ? 120 : 84,
                  },
              ],
      };
    }
    if (path.endsWith('/branches')) {
      return {
        'storefronts': empty
            ? []
            : [
                for (final i in [1, 2])
                  {
                    'branch_id': '${food ? 'food' : 'shop'}-$i',
                    'business_id': 'business-$i',
                    'name': food ? 'The Lunch Room' : 'Neighbourhood Market',
                    'brand_name': food
                        ? (i == 1 ? 'The Lunch Room' : 'Mama T Kitchen')
                        : (i == 1 ? 'Neighbourhood Market' : 'Daily Basket'),
                    if (!food)
                      'media_refs': [
                        i == 1
                            ? 'assets/home/grocery-store.webp'
                            : 'assets/home/daily-basket.webp',
                      ],
                    'description': food
                        ? 'Freshly cooked favourites.'
                        : 'Fresh produce and everyday essentials.',
                    if (food)
                      'media_refs': [
                        i == 1
                            ? 'assets/home/restaurant-lunch-room.webp'
                            : 'assets/home/restaurant-mama-t.webp',
                      ],
                    'capabilities': food ? ['RESTAURANT'] : ['SHOP_RETAIL'],
                    'address_line1': 'Admiralty Way',
                    'city': 'Lagos',
                    'region': 'Lagos',
                    'latitude': 6.4474,
                    'longitude': 3.4723,
                    'distance_meters': i * 600,
                    'is_open': !unavailable,
                    'accepting_orders': !unavailable,
                    'pickup_enabled': true,
                    'verified_brand': true,
                  },
              ],
        'has_more': false,
        'limit': 20,
        'offset': 0,
      };
    }
    if (path.endsWith('/catalogue') || path.contains('/products/')) {
      if (food) {
        return {
          'branch_ref': path.split(
            '/',
          )[path.split('/').indexOf('branches') + 1],
          'capability': 'RESTAURANT',
          'menus': [
            {
              'ref': 'menu-1',
              'name': 'All day',
              'sections': [
                {
                  'ref': 'favourites',
                  'name': 'House favourites',
                  'items': empty
                      ? []
                      : [
                          for (final i in [0, 1])
                            {
                              'ref': 'food-item-$i',
                              'name': foodNames[i],
                              'media_refs': [
                                'assets/home/${['jollof-chicken', 'beef-shawarma', 'water', 'orange-juice'][i]}.webp',
                              ],
                              'description': [
                                'Firewood-style rice, grilled chicken & sweet plantain.',
                                'Grilled beef, fresh vegetables and creamy shawarma sauce.',
                                'Chilled bottled water · 75 cl',
                                'Freshly squeezed · 35 cl',
                              ][i],
                              'price': {
                                'effective_unit_price_minor': [
                                  300000,
                                  450000,
                                  50000,
                                  150000,
                                ][i],
                                'currency': 'NGN',
                              },
                              'sellability': {'sellable': !unavailable},
                              'prep_min_minutes': 15,
                              'prep_max_minutes': 25,
                              'variants': [],
                              'modifier_groups': [],
                            },
                        ],
                },
                {
                  'ref': 'drinks',
                  'name': 'Drinks',
                  'items': empty
                      ? []
                      : [
                          for (final i in [2, 3])
                            {
                              'ref': 'food-item-$i',
                              'name': foodNames[i],
                              'media_refs': [
                                'assets/home/${['jollof-chicken', 'beef-shawarma', 'water', 'orange-juice'][i]}.webp',
                              ],
                              'description': [
                                'Firewood-style rice, grilled chicken & sweet plantain.',
                                'Pepper-glazed wings with a little heat.',
                                'Chilled bottled water · 75 cl',
                                'Freshly squeezed · 35 cl',
                              ][i],
                              'price': {
                                'effective_unit_price_minor': [
                                  300000,
                                  450000,
                                  50000,
                                  150000,
                                ][i],
                                'currency': 'NGN',
                              },
                              'sellability': {'sellable': !unavailable},
                              'prep_min_minutes': 15,
                              'prep_max_minutes': 25,
                              'variants': [],
                              'modifier_groups': [],
                            },
                        ],
                },
              ],
            },
          ],
        };
      }
      return {
        'items': empty
            ? []
            : [
                for (var i = 0; i < shopNames.length; i++)
                  if ((query['q'] == null ||
                          shopNames[i].toLowerCase().contains(
                            query['q']!.toLowerCase(),
                          )) &&
                      (query['category_id'] == null ||
                          query['category_id'] ==
                              ['produce', 'bakery', 'drinks', 'dairy'][i]))
                    {
                      'media_refs': [
                        'assets/home/${['red-apples', 'bread-milk', 'orange-juice', 'fresh-eggs'][i]}.webp',
                      ],
                      'category_ref': i == 0
                          ? 'produce'
                          : i == 1
                          ? 'bakery'
                          : i == 2
                          ? 'drinks'
                          : 'dairy',
                      'category_name': [
                        'Produce',
                        'Bakery',
                        'Drinks',
                        'Eggs & dairy',
                      ][i],
                      'product_ref': 'product-$i',
                      'product_name': shopNames[i],
                      'variant_ref': 'variant-$i',
                      'listing_ref': 'listing-$i',
                      'starting_price_minor': (i + 1) * 120000,
                      'brand': 'Daily Basket',
                      'sku_name': shopNames[i],
                      'brand_name': 'Daily Basket',
                      'description': 'Selected fresh for your order.',
                      'sellability': {'sellable': !unavailable},
                      'sell_units': [
                        {
                          'id': 'unit-$i',
                          'display_name': 'Pack',
                          'measurement_mode': 'FIXED',
                          'retail_enabled': true,
                          'retail_price_minor': (i + 1) * 120000,
                          'minimum_order_quantity': 1,
                          'order_multiple': 1,
                        },
                      ],
                    },
              ],
        'has_more': false,
      };
    }
    if (path.endsWith('/suggestions')) {
      return {
        'suggestions': [
          {'text': 'Jollof rice'},
          {'text': 'Chicken'},
          {'text': 'Bread'},
        ],
      };
    }
    if (path.endsWith('/search')) {
      final names = food ? foodNames : shopNames;
      final term = (query['q'] ?? query['query'] ?? '').toLowerCase();
      return {
        'hits': empty
            ? []
            : [
                for (var i = 0; i < names.length; i++)
                  if (names[i].toLowerCase().contains(term))
                    {
                      'branch_ref': food ? 'food-1' : 'shop-1',
                      if (food) 'food_item_ref': 'food-item-$i',
                      if (!food) 'product_ref': 'product-$i',
                      'name': names[i],
                      'brand': food ? 'The Lunch Room' : 'Neighbourhood Market',
                      'price_minor': food
                          ? [300000, 450000, 50000, 150000][i]
                          : (i + 1) * 120000,
                      'distance_meters': 600,
                      'availability_status': unavailable
                          ? 'UNAVAILABLE'
                          : 'AVAILABLE',
                      'image_urls': [
                        'assets/home/${(food ? ['jollof-chicken', 'beef-shawarma', 'water', 'orange-juice'] : ['red-apples', 'bread-milk', 'orange-juice', 'fresh-eggs'])[i]}.webp',
                      ],
                    },
              ],
      };
    }
    if (path.endsWith('/carts') && method == 'POST') {
      final domain = b['domain'] as String;
      final cartId = 'cart-$domain';
      if (carts[cartId]?['status'] == 'CONVERTED') carts.remove(cartId);
      return carts.putIfAbsent(
        cartId,
        () => {
          'id': cartId,
          'domain': domain,
          'status': 'ACTIVE',
          'version': 1,
          'items': <Map<String, dynamic>>[],
          'delivery_address': {
            'source_address_ref': 'home',
            'title': 'Home',
            'address': locations.first['address'],
          },
        },
      );
    }
    if (path.contains('/carts/')) {
      final parts = path.split('/');
      final cartId = parts[parts.indexOf('carts') + 1];
      final cart = carts[cartId];
      if (cart == null) return null;
      final items = cart['items'] as List;
      final action = parts.last;
      if (path.contains('/items') && method != 'GET') {
        if (method == 'POST') {
          final isFood = cart['domain'] == 'FOOD';
          final ref =
              (b['food_item_ref'] ?? b['item_ref'] ?? b['product_ref'] ?? '0')
                  .toString();
          final n = int.tryParse(ref.split('-').last) ?? 0;
          items.add({
            'id': id('line'),
            'business_id': 'business-1',
            'branch_id': b['branch_ref'] ?? (isFood ? 'food-1' : 'shop-1'),
            'display_name': isFood
                ? foodNames[n % foodNames.length]
                : shopNames[n % shopNames.length],
            'item_ref': ref,
            'quantity': b['quantity'] ?? 1,
            'unit_price_minor_snapshot': isFood
                ? [300000, 450000, 50000, 150000][n % foodNames.length]
                : (n + 1) * 120000,
            'pricing_basis': 'FIXED',
            'options': [],
          });
          if (isFood) cart['food_branch_id'] = b['branch_ref'] ?? 'food-1';
        } else if (action == 'items') {
          items.clear();
        } else if (method == 'DELETE') {
          items.removeWhere((e) => e['id'] == action);
        } else {
          for (final e in items) {
            if (e['id'] == action) e['quantity'] = b['quantity'];
          }
        }
        cart['version'] = (cart['version'] as int) + 1;
      }
      if (action == 'delivery-address') {
        final loc = locations.firstWhere(
          (e) => e['id'] == b['address_ref'],
          orElse: () => locations.first,
        );
        cart['delivery_address'] = {
          'source_address_ref': loc['id'],
          'title': loc['title'],
          'address': loc['address'],
        };
      }
      if (action == 'receiver') {
        cart['receiver'] = method == 'DELETE' ? null : b;
      }
      if (action == 'delivery-preview') {
        return {
          'serviceable': !unavailable,
          'delivery_customer_minor': 80000,
          'completion_minutes': 35,
        };
      }
      return cart;
    }
    if (path.endsWith('/checkout-sessions') && method == 'POST') {
      checkoutCartId = b['cart_id'] as String;
      final sid = id('checkout');
      checkoutCarts[sid] = checkoutCartId!;
      return {
        'id': sid,
        'cart_id': checkoutCartId,
        'status': unavailable ? 'FAILED' : 'VALIDATED',
        'failure_code': unavailable ? 'STOCK_UNAVAILABLE' : '',
        'groups': [],
      };
    }
    if (path.contains('/checkout-sessions/')) {
      return {
        'id': path.split('/').last,
        'cart_id': checkoutCartId,
        'status': path.endsWith('/cancel') ? 'CANCELLED' : 'VALIDATED',
      };
    }
    if (path.endsWith('/fulfilment-plan')) {
      return {
        'id': 'plan-1',
        'status': unavailable ? 'UNSERVICEABLE' : 'PLANNED',
        'groups': [
          {
            'business_id': 'business-1',
            'branch_id': carts[checkoutCartId]?['food_branch_id'] ?? 'shop-1',
            'serviceable': !unavailable,
            'reason_code': unavailable ? 'OUT_OF_SERVICE_AREA' : 'SERVICEABLE',
          },
        ],
        'missions': [],
      };
    }
    if (path.endsWith('/quotes')) return quote;
    if (path.contains('/quotes/') && path.endsWith('/approve')) {
      return {...quote, 'state': 'APPROVED'};
    }
    if (path.contains('/quotes/') && path.endsWith('/payment')) {
      if (lowBalance) {
        return {
          'order': {},
          'payment': {'state': 'FAILED', 'failure_code': 'INSUFFICIENT_FUNDS'},
        };
      }
      final cart = carts[checkoutCartId]!;
      final orderId = id('order');
      final order = {
        'parent_order_id': orderId,
        'domain': cart['domain'],
        'currency': 'NGN',
        'state': 'CREATED',
        'customer_approved_total_minor': subtotal + 80000,
        'product_subtotal_minor': subtotal,
        'delivery_subtotal_minor': 80000,
        'address_snapshot': cart['delivery_address'],
        'created_at': now(),
        'vendor_orders': [
          {
            'id': 'vendor-$orderId',
            'vendor_order_id': 'vendor-$orderId',
            'business_id': 'business-1',
            'branch_id': cart['food_branch_id'] ?? 'shop-1',
            'status': 'SENT_TO_VENDOR',
            'version': 1,
            'customer_payable_minor': subtotal + 80000,
            'lines': [
              for (final item in cart['items'] as List)
                {
                  'id': item['id'],
                  'item_name': item['display_name'],
                  'item_ref': item['item_ref'] ?? 'food-item-0',
                  'quoted_total_minor':
                      (item['unit_price_minor_snapshot'] as int) *
                      (item['quantity'] as int),
                  'quantity': item['quantity'],
                  'unit_price_minor': item['unit_price_minor_snapshot'],
                },
            ],
          },
        ],
      };
      orders[orderId] = order;
      balance -= subtotal + 80000;
      cart['status'] = 'CONVERTED';
      return {
        'order': order,
        'payment': {'parent_order_id': orderId, 'state': 'HELD'},
      };
    }
    if (path.endsWith('/orders')) {
      return {'orders': empty ? [] : orders.values.toList()};
    }
    if (path.contains('/orders/')) {
      final parts = path.split('/');
      final oid = parts[parts.indexOf('orders') + 1];
      final order = orders[oid];
      if (path.endsWith('/payment')) {
        return {'parent_order_id': oid, 'state': 'HELD'};
      }
      if (path.endsWith('/eta')) {
        return {
          'missions': [
            {
              'status': 'ACTIVE',
              'earliest_at': DateTime.now()
                  .add(const Duration(minutes: 25))
                  .toIso8601String(),
              'latest_at': DateTime.now()
                  .add(const Duration(minutes: 35))
                  .toIso8601String(),
              'delay_state': 'ON_TIME',
            },
          ],
        };
      }
      if (path.endsWith('/commercial-changes')) {
        final cid = id('change');
        final change = {
          'change_id': cid,
          'state': 'AWAITING_CUSTOMER_APPROVAL',
          'delta_minor': 0,
          'replacement_quote': {'Fingerprint': 'mock-replacement-$cid'},
        };
        commercialChanges[cid] = change;
        return change;
      }
      if (path.endsWith('/support-cases')) {
        final cases = orderCases.putIfAbsent(oid, () => []);
        if (method == 'GET') return {'cases': cases};
        final c = {
          'link_ref': id('order-case'),
          'status': 'OPEN',
          'created_at': now(),
          ...b,
        };
        cases.add(c);
        return c;
      }
      if (path.endsWith('/substitutions')) return {'cases': []};
      return order;
    }
    if (path.contains('/vendor-orders/') && path.endsWith('/cancel')) {
      final parts = path.split('/');
      final vid = parts[parts.indexOf('vendor-orders') + 1];
      for (final order in orders.values) {
        for (final vendor in order['vendor_orders'] as List) {
          if (vendor['id'] == vid) {
            vendor['status'] = 'CANCELLED';
            vendor['cancelled_by'] = 'CUSTOMER';
            order['state'] = 'CANCELLED';
          }
        }
      }
      return {};
    }
    return null;
  }
}

class _MockClient extends http.BaseClient {
  _MockClient(this.backend, this.service);
  final CustomerMockBackend backend;
  final String service;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      backend.handle(service, request);
  @override
  void close() {} // Clients share a backend, not an underlying socket.
}
