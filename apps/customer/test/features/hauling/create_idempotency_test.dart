import 'dart:convert';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:customer/features/auth/data/customer_auth_api.dart';
import 'package:customer/features/auth/data/customer_session_store.dart';
import 'package:customer/features/auth/models/customer_auth_models.dart';
import 'package:customer/features/auth/state/customer_auth_controller.dart';
import 'package:customer/features/hauling/data/hauling_api.dart';
import 'package:customer/features/hauling/state/hauling_booking_controller.dart';
import 'package:customer/features/media/data/media_file_api.dart';
import 'package:customer/features/media/data/media_upload_service.dart';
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

class _SignedInAuth extends CustomerAuthController {
  _SignedInAuth()
    : super(
        api: CustomerAuthApi(
          config: const ApiCoreConfig(baseUrl: 'http://localhost:8101'),
          client: _unusedClient,
        ),
        sessionStore: MemoryCustomerSessionStore(),
        mediaUploadService: _StubMediaUploadService(),
        isMock: true,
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
  String id = 'b-1',
  String status = 'pending_match',
}) => {
  'id': id,
  'customer_id': 'c-1',
  'pickup_address': 'Surulere',
  'pickup_lat': 6.5,
  'pickup_lng': 3.35,
  'dropoff_address': 'Ikeja',
  'dropoff_lat': 6.6,
  'dropoff_lng': 3.35,
  'cargo_weight_kg': 100,
  'status': status,
  'created_at': DateTime.now().toUtc().toIso8601String(),
};

http.Response _json(Object data, [int status = 200]) => http.Response(
  jsonEncode({'success': true, 'data': data}),
  status,
  headers: {'content-type': 'application/json'},
);

http.Response _error(int status, String code) => http.Response(
  jsonEncode({
    'success': false,
    'error': {'code': code, 'message': 'Refused.'},
  }),
  status,
  headers: {'content-type': 'application/json'},
);

bool _isCreate(http.Request r) =>
    r.method == 'POST' && r.url.path.endsWith('/customer/bookings');

HaulingBookingController _controller(
  Future<http.Response> Function(http.Request) handler,
) {
  final client = MockClient(handler);
  final c = HaulingBookingController(
    api: HaulingApi(
      config: const ApiCoreConfig(
        baseUrl: 'http://localhost:8104/api/v1/hauling',
      ),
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
  c.setPickupLocation('Surulere', 6.5, 3.35);
  c.setDropoffLocation('Ikeja', 6.6, 3.35);
  return c;
}

final _uuidV4 = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);

void main() {
  group('hauling booking create idempotency', () {
    test('retry after a network failure reuses the same UUID v4 key', () async {
      final keys = <String?>[];
      var attempt = 0;
      final c = _controller((r) async {
        if (_isCreate(r)) {
          keys.add(r.headers['Idempotency-Key']);
          if (++attempt == 1) throw http.ClientException('connection reset');
          return _json(_bookingJson(), 201);
        }
        return http.Response('{}', 404);
      });
      addTearDown(c.dispose);

      await c.confirmPayment();
      expect(c.state.status, HaulingFlowStatus.payment);
      expect(c.pendingIdempotencyKey, isNotNull);

      await c.confirmPayment();
      expect(keys, hasLength(2));
      expect(keys[0], matches(_uuidV4));
      expect(keys[1], keys[0]);
      expect(c.state.status, HaulingFlowStatus.searching);
      expect(c.pendingIdempotencyKey, isNull);
    });

    for (final status in [500, 503, 408, 429]) {
      test('keeps the key after a $status', () async {
        final keys = <String?>[];
        final c = _controller((r) async {
          if (_isCreate(r)) {
            keys.add(r.headers['Idempotency-Key']);
            return _error(status, 'x');
          }
          return http.Response('{}', 404);
        });
        addTearDown(c.dispose);
        await c.confirmPayment();
        await c.confirmPayment();
        expect(keys[1], keys[0]);
      });
    }

    test('a definitive 4xx clears the key so the next try is new', () async {
      final keys = <String?>[];
      final c = _controller((r) async {
        if (_isCreate(r)) {
          keys.add(r.headers['Idempotency-Key']);
          return _error(422, 'validation_failed');
        }
        return http.Response('{}', 404);
      });
      addTearDown(c.dispose);
      await c.confirmPayment();
      expect(c.pendingIdempotencyKey, isNull);
      await c.confirmPayment();
      expect(keys[1], isNot(keys[0]));
    });

    test('changed inputs mint a new key', () async {
      final keys = <String?>[];
      final c = _controller((r) async {
        if (_isCreate(r)) {
          keys.add(r.headers['Idempotency-Key']);
          return _error(503, 'service_unavailable');
        }
        return http.Response('{}', 404);
      });
      addTearDown(c.dispose);
      await c.confirmPayment();
      c.setCargoDescription('Fridge');
      await c.confirmPayment();
      expect(keys[1], isNot(keys[0]));
    });

    test('reset clears the pending key', () async {
      final c = _controller((r) async => _error(503, 'service_unavailable'));
      addTearDown(c.dispose);
      await c.confirmPayment();
      expect(c.pendingIdempotencyKey, isNotNull);
      c.reset();
      expect(c.pendingIdempotencyKey, isNull);
    });

    test('409 idempotency_conflict opens the active booking', () async {
      final c = _controller((r) async {
        if (_isCreate(r)) return _error(409, 'idempotency_conflict');
        if (r.method == 'GET' && r.url.path.endsWith('/customer/bookings')) {
          return _json([
            _bookingJson(id: 'old', status: 'completed'),
            _bookingJson(id: 'live', status: 'pending_match'),
          ]);
        }
        return http.Response('{}', 404);
      });
      addTearDown(c.dispose);
      await c.confirmPayment();
      expect(c.state.error, isNull);
      expect(c.state.activeBooking?.id, 'live');
      expect(c.state.status, HaulingFlowStatus.searching);
      expect(c.pendingIdempotencyKey, isNull);
    });
  });
}
