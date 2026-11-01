import 'dart:convert';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:customer/features/auth/data/customer_auth_api.dart';
import 'package:customer/features/auth/data/customer_session_store.dart';
import 'package:customer/features/auth/models/customer_auth_models.dart';
import 'package:customer/features/auth/state/customer_auth_controller.dart';
import 'package:customer/features/media/data/media_file_api.dart';
import 'package:customer/features/media/data/media_upload_service.dart';
import 'package:customer/features/taxi/data/taxi_api.dart';
import 'package:customer/features/taxi/models/taxi_models.dart';
import 'package:customer/features/taxi/state/taxi_booking_controller.dart';
import 'package:customer/features/wallet/data/wallet_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final _unusedClient = MockClient((_) async => http.Response('{}', 500));

class _StubMediaUploadService extends MediaUploadService {
  _StubMediaUploadService()
    : super(
        api: MediaFileApi(
          config: const ApiCoreConfig(
            baseUrl: 'http://localhost:8109/api/v1/media-files',
          ),
          sessionStore: MemoryCustomerSessionStore(),
          client: _unusedClient,
        ),
      );
}

/// Signed-in auth with no network: the controller only reads the token.
class _SignedInAuth extends CustomerAuthController {
  _SignedInAuth()
    : super(
        api: CustomerAuthApi(
          config: const ApiCoreConfig(baseUrl: 'http://localhost:8101'),
          client: _unusedClient,
        ),
        sessionStore: MemoryCustomerSessionStore(),
        mediaUploadService: _StubMediaUploadService(),
      );

  @override
  CustomerAuthState get state => CustomerAuthState(
    status: CustomerAuthStatus.authenticated,
    session: CustomerSession(
      accessToken: 'token',
      refreshToken: 'refresh',
      expiresAt: DateTime.now().add(const Duration(hours: 1)),
      customer: CustomerProfile.fromJson(const {'id': 'c-1'}),
    ),
  );
}

Map<String, dynamic> _bookingJson({
  required String id,
  String status = 'arrived_at_pickup',
  String pickupVerification = 'pending',
  DateTime? createdAt,
}) => {
  'id': id,
  'customer_id': 'c-1',
  'vehicle_class': 'comfort',
  'fare_estimate_kobo': 222150,
  'payment_method': 'wallet',
  'payment_status': 'held',
  'status': status,
  'pickup_verification_status': pickupVerification,
  'created_at': (createdAt ?? DateTime.now()).toUtc().toIso8601String(),
  'stops': [
    {
      'id': '$id-p',
      'sequence': 1,
      'type': 'PICKUP',
      'address': 'Pickup $id',
      'lat': 6.52,
      'lng': 3.37,
      'status': 'pending',
    },
    {
      'id': '$id-d',
      'sequence': 2,
      'type': 'DROPOFF',
      'address': 'Dropoff $id',
      'lat': 6.45,
      'lng': 3.4,
      'status': 'pending',
    },
  ],
};

http.Response _ok(Map<String, dynamic> data) => http.Response(
  jsonEncode({'success': true, 'data': data}),
  200,
  headers: {'content-type': 'application/json'},
);

TaxiBookingController _controller(
  Future<http.Response> Function(http.Request) handler,
) {
  final client = MockClient(handler);
  final controller = TaxiBookingController(
    api: TaxiApi(
      config: const ApiCoreConfig(baseUrl: 'http://localhost:8102/api/v1/taxi'),
      client: client,
    ),
    authController: _SignedInAuth(),
    walletApi: WalletApi(
      config: const ApiCoreConfig(
        baseUrl: 'http://localhost:8105/api/v1/payment-wallet',
      ),
      client: client,
    ),
  );
  addTearDown(controller.dispose);
  return controller;
}

const _tile = TaxiFareTile(
  vehicleClass: 'comfort',
  label: 'Comfort',
  fareKobo: 222150,
  distanceKm: 8.05,
  durationMin: 19,
  quoteReference: 'q-1',
);

void main() {
  test('a new booking never shows the previous booking\'s codes', () async {
    final codes = {'b-1': '111111', 'b-2': '222222'};
    final c = _controller((req) async {
      final path = req.url.path;
      for (final id in codes.keys) {
        if (path.endsWith('/customer/bookings/$id')) {
          return _ok(_bookingJson(id: id));
        }
        if (path.endsWith('/customer/bookings/$id/pickup-code')) {
          return _ok({
            'code': codes[id],
            'expires_at': DateTime.now()
                .add(const Duration(minutes: 10))
                .toUtc()
                .toIso8601String(),
          });
        }
      }
      return http.Response('{"success":false}', 404);
    });

    c.openActiveBooking(TaxiBooking.fromJson(_bookingJson(id: 'b-1')));
    await pumpEventQueue();
    expect(c.state.pickupCredential?.code, '111111');

    c.setReviewRating(4);
    c.openActiveBooking(TaxiBooking.fromJson(_bookingJson(id: 'b-2')));
    expect(c.state.pickupCredential, isNull);
    expect(c.state.reviewRating, 0);

    await pumpEventQueue();
    expect(c.state.activeBooking?.id, 'b-2');
    expect(c.state.pickupCredential?.code, '222222');
  });

  test('restore adopts the newest in-flight ride, once per session', () async {
    var listCalls = 0;
    final now = DateTime.now();
    final c = _controller((req) async {
      final path = req.url.path;
      if (path.endsWith('/customer/bookings')) {
        listCalls++;
        return _ok({
          'bookings': [
            _bookingJson(id: 'done', status: 'completed', createdAt: now),
            _bookingJson(
              id: 'older',
              status: 'pending_match',
              createdAt: now.subtract(const Duration(hours: 2)),
            ),
            _bookingJson(
              id: 'newer',
              status: 'in_progress',
              pickupVerification: 'verified',
              createdAt: now.subtract(const Duration(minutes: 5)),
            ),
          ],
        });
      }
      if (path.endsWith('/customer/bookings/newer')) {
        return _ok(
          _bookingJson(
            id: 'newer',
            status: 'in_progress',
            pickupVerification: 'verified',
          ),
        );
      }
      return http.Response('{"success":false}', 404);
    });

    await c.restoreActiveBookingIfAny();
    expect(c.state.activeBooking?.id, 'newer');
    expect(c.state.status, TaxiFlowStatus.activeTrip);
    expect(c.state.pickupAddress, 'Pickup newer');

    await c.restoreActiveBookingIfAny();
    expect(listCalls, 1);
  });

  test(
    'a retried confirm reuses its key; an edited request does not',
    () async {
      final keys = <String?>[];
      var fail = true;
      final c = _controller((req) async {
        if (req.method == 'POST' &&
            req.url.path.endsWith('/customer/bookings')) {
          keys.add(req.headers['Idempotency-Key']);
          if (fail) return http.Response('{"success":false}', 503);
          return _ok(_bookingJson(id: 'b-9', status: 'pending_match'));
        }
        return http.Response('{"success":false}', 404);
      });

      c
        ..startTaxiFlow()
        ..selectMode(TaxiRideMode.ride)
        ..selectClass(_tile);

      await c.confirmBooking();
      await c.confirmBooking();
      expect(keys, hasLength(2));
      expect(keys[0], isNotNull);
      expect(keys[1], keys[0]);

      c.setRideNotes('By the blue gate');
      fail = false;
      await c.confirmBooking();
      expect(keys[2], isNot(keys[0]));
      expect(c.state.confirmKey, isNull);
      expect(c.state.activeBooking?.id, 'b-9');
    },
  );

  test('a scheduled ride is not described as in progress', () {
    expect(TaxiBookingStatus.scheduled.activeTripHeading, 'Ride scheduled');
    expect(TaxiBookingStatus.scheduled.tripChipLabel, 'Upcoming');
  });
}
