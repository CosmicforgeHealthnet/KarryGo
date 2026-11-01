import 'dart:convert';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:customer/features/auth/data/customer_auth_api.dart';
import 'package:customer/features/auth/data/customer_session_store.dart';
import 'package:customer/features/auth/models/customer_auth_models.dart';
import 'package:customer/features/auth/state/customer_auth_controller.dart';
import 'package:customer/features/dispatch/data/dispatch_api.dart';
import 'package:customer/features/dispatch/models/dispatch_models.dart';
import 'package:customer/features/dispatch/state/dispatch_booking_controller.dart';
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

/// Signed-in auth with no network: the controller only reads the token.
/// Mock mode keeps the live-location websocket from dialling out.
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
  String status = 'searching',
  String providerId = '',
  String? pickupVerifiedAt,
}) => {
  'pickup_verified_at': pickupVerifiedAt,
  'id': id,
  'customer_id': 'c-1',
  'provider_id': providerId,
  'pickup_address': 'Surulere',
  'pickup_lat': 6.5,
  'pickup_lng': 3.35,
  'dropoff_address': 'Ikeja',
  'dropoff_lat': 6.6,
  'dropoff_lng': 3.35,
  'distance_km': 11.2,
  'fare_amount_kobo': 281600,
  'currency': 'NGN',
  'payment_method': 'wallet',
  'payment_status': 'held',
  'receiver_name': 'Ada',
  'receiver_phone': '+2348011111111',
  'package_desc': 'Documents',
  'package_size': 'small',
  'is_fragile': false,
  'service_tier': 'standard',
  'status': status,
  'created_at': DateTime.now().toUtc().toIso8601String(),
};

http.Response _ok(Map<String, dynamic> data) => http.Response(
  jsonEncode({'success': true, 'data': data}),
  200,
  headers: {'content-type': 'application/json'},
);

DispatchBookingController _controller(
  Future<http.Response> Function(http.Request) handler,
) {
  final client = MockClient(handler);
  return DispatchBookingController(
    api: DispatchApi(
      config: const ApiCoreConfig(
        baseUrl: 'http://localhost:8103/api/v1/customer/dispatch',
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
}

Future<http.Response> _quiet(http.Request request) async =>
    http.Response('{}', 404);

void main() {
  group('booking create idempotency', () {
    test('a retry after a lost response reuses the same key', () async {
      final keys = <String?>[];
      var attempt = 0;
      final c = _controller((request) async {
        if (request.method == 'POST' &&
            request.url.path.endsWith('/bookings')) {
          keys.add(request.headers['Idempotency-Key']);
          attempt++;
          if (attempt == 1) throw http.ClientException('connection reset');
          return _ok(_bookingJson());
        }
        return _quiet(request);
      });
      addTearDown(c.dispose);

      await c.confirmPayment();
      expect(c.state.status, DispatchFlowStatus.payment);
      expect(c.pendingIdempotencyKey, isNotNull);

      await c.confirmPayment();
      expect(c.state.status, DispatchFlowStatus.searching);
      expect(keys, hasLength(2));
      expect(keys.first, isNotEmpty);
      expect(keys.last, keys.first);
      expect(c.pendingIdempotencyKey, isNull);
    });

    test(
      'a validation rejection surfaces the field message and frees the key',
      () async {
        final c = _controller((request) async {
          if (request.method == 'POST' &&
              request.url.path.endsWith('/bookings')) {
            return http.Response(
              jsonEncode({
                'success': false,
                'error': {
                  'code': 'validation_failed',
                  'message': 'Check your details.',
                  'fields': [
                    {
                      'field': 'receiver_phone',
                      'message': 'Enter a valid receiver phone number.',
                    },
                  ],
                },
              }),
              422,
            );
          }
          return _quiet(request);
        });
        addTearDown(c.dispose);

        await c.confirmPayment();
        expect(c.state.error, 'Enter a valid receiver phone number.');
        expect(c.pendingIdempotencyKey, isNull);
      },
    );

    test('a new draft starts with a fresh key', () async {
      final c = _controller((request) async {
        throw http.ClientException('offline');
      });
      addTearDown(c.dispose);

      await c.confirmPayment();
      final first = c.pendingIdempotencyKey;
      expect(first, isNotNull);
      expect(c.state.error, isNot(contains('ClientException')));

      c.reset();
      expect(c.pendingIdempotencyKey, isNull);
    });
  });

  group('reopening a booking', () {
    test('a still-searching booking reopens on the searching screen', () async {
      final c = _controller(_quiet);
      addTearDown(c.dispose);

      c.openActiveBooking(DispatchBooking.fromJson(_bookingJson()));
      await Future<void>.delayed(Duration.zero);
      expect(c.state.status, DispatchFlowStatus.searching);
    });

    test(
      'an unrecognised status does not fall back to location entry',
      () async {
        final c = _controller(_quiet);
        addTearDown(c.dispose);

        c.openActiveBooking(
          DispatchBooking.fromJson(_bookingJson(status: 'rider_reassigning')),
        );
        await Future<void>.delayed(Duration.zero);
        expect(c.state.status, DispatchFlowStatus.searching);
      },
    );

    test('switching bookings drops the previous trip state', () async {
      final c = _controller((request) async {
        if (request.url.path.endsWith('/verify-driver')) {
          return _ok(_bookingJson(status: 'arrived_at_pickup'));
        }
        return _quiet(request);
      });
      addTearDown(c.dispose);

      c.openActiveBooking(
        DispatchBooking.fromJson(
          _bookingJson(id: 'b-1', status: 'arrived_at_pickup'),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(await c.verifyDriver('123456'), isTrue);
      c.setReviewRating(4);
      c.setReviewText('Great');
      c.setRecommendsRider(true);
      expect(c.state.pickupVerifiedLocally, isTrue);

      c.openActiveBooking(DispatchBooking.fromJson(_bookingJson(id: 'b-2')));
      await Future<void>.delayed(Duration.zero);

      expect(c.state.activeBooking?.id, 'b-2');
      expect(c.state.pickupVerifiedLocally, isFalse);
      expect(c.state.deliveryVerification, isNull);
      expect(c.state.providerLocation, isNull);
      expect(c.state.tripProgress, 0);
      expect(c.state.tripStartedAt, isNull);
      expect(c.state.reviewRating, 0);
      expect(c.state.reviewText, isEmpty);
      expect(c.state.recommendsRider, isNull);
    });
  });

  test(
    'a 409 on a retried create resumes the booking it already made',
    () async {
      var attempt = 0;
      final c = _controller((request) async {
        final path = request.url.path;
        if (request.method == 'POST' && path.endsWith('/bookings')) {
          attempt++;
          if (attempt == 1) throw http.ClientException('timeout');
          return http.Response(
            jsonEncode({
              'success': false,
              'error': {'code': 'conflict', 'message': 'Key reused.'},
            }),
            409,
          );
        }
        if (request.method == 'GET' && path.endsWith('/bookings')) {
          return _ok({
            'bookings': [_bookingJson(id: 'b-9')],
          });
        }
        return _quiet(request);
      });
      addTearDown(c.dispose);

      await c.confirmPayment();
      await c.confirmPayment();
      await Future<void>.delayed(Duration.zero);

      expect(c.state.status, DispatchFlowStatus.searching);
      expect(c.state.activeBooking?.id, 'b-9');
      expect(c.state.error, isNull);
      expect(c.pendingIdempotencyKey, isNull);
    },
  );

  test(
    'pickup verification comes from the server and the rider contact loads',
    () async {
      final c = _controller((request) async {
        if (request.url.path.endsWith('/rider-contact')) {
          return _ok({'name': 'Emeka', 'phone': '+2348077770001'});
        }
        return _quiet(request);
      });
      addTearDown(c.dispose);

      c.openActiveBooking(
        DispatchBooking.fromJson(
          _bookingJson(
            status: 'arrived_at_pickup',
            providerId: 'r-1',
            pickupVerifiedAt: '2026-10-31T10:00:00Z',
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(c.state.pickupVerifiedLocally, isFalse);
      expect(c.state.pickupVerified, isTrue);
      expect(c.state.riderContact?.phone, '+2348077770001');
    },
  );

  test('rider contact 409 is treated as not available', () async {
    final c = _controller((request) async {
      if (request.url.path.endsWith('/rider-contact')) {
        return http.Response(
          jsonEncode({
            'success': false,
            'error': {'code': 'conflict', 'message': 'Not active.'},
          }),
          409,
        );
      }
      return _quiet(request);
    });
    addTearDown(c.dispose);

    c.openActiveBooking(
      DispatchBooking.fromJson(_bookingJson(status: 'accepted')),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(c.state.riderContact, isNull);
    expect(c.state.error, isNull);
    expect(c.state.pickupVerified, isFalse);
  });

  test('resetIfFinished leaves a live booking alone', () async {
    final c = _controller(_quiet);
    addTearDown(c.dispose);

    c.openActiveBooking(DispatchBooking.fromJson(_bookingJson()));
    await Future<void>.delayed(Duration.zero);
    c.resetIfFinished();
    expect(c.state.status, DispatchFlowStatus.searching);

    c.openActiveBooking(
      DispatchBooking.fromJson(_bookingJson(status: 'cancelled')),
    );
    await Future<void>.delayed(Duration.zero);
    expect(c.state.status, DispatchFlowStatus.cancelled);
    c.resetIfFinished();
    expect(c.state.status, DispatchFlowStatus.idle);
  });
}
