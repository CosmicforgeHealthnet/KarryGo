import 'dart:convert';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:customer/features/auth/data/customer_auth_api.dart';
import 'package:customer/features/auth/data/customer_session_store.dart';
import 'package:customer/features/auth/models/customer_auth_models.dart';
import 'package:customer/features/auth/state/customer_auth_controller.dart';
import 'package:customer/features/media/data/media_file_api.dart';
import 'package:customer/features/media/data/media_upload_service.dart';
import 'package:customer/features/media/models/media_upload_result.dart';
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

  @override
  Future<MediaUploadResult?> pickAndUpload({
    required String ownerId,
    required String purpose,
    dynamic source,
  }) async => null;
}

const _base = 'http://localhost:8101/api/v1/customer';

Map<String, dynamic> _customer({String email = ''}) => {
  'id': 'c1',
  'phone': '+2348011111111',
  'email': email,
  'first_name': 'Ada',
  'last_name': 'Okafor',
  'onboarding_status': 'complete',
  'status': 'active',
};

http.Response _ok(Map<String, dynamic> data, [int status = 200]) =>
    http.Response(jsonEncode({'success': true, 'data': data}), status);

void main() {
  group('CustomerAuthApi email link', () {
    test(
      'startEmailLink posts a normalized email with the bearer token',
      () async {
        late http.Request sent;
        final api = CustomerAuthApi(
          config: const ApiCoreConfig(baseUrl: _base),
          client: MockClient((request) async {
            sent = request;
            return _ok({
              'challenge_id': 'ch-1',
              'expires_at': '2026-11-01T10:05:00Z',
              'expires_in': 300,
              'debug_otp': '123456',
            }, 201);
          }),
        );

        final result = await api.startEmailLink(
          accessToken: 'access',
          email: '  Ada@Example.COM ',
        );

        expect(sent.method, 'POST');
        expect(sent.url.path, '/api/v1/customer/profile/email/start');
        expect(sent.headers['Authorization'], 'Bearer access');
        expect(jsonDecode(sent.body), {'email': 'ada@example.com'});
        expect(result.challengeId, 'ch-1');
        expect(result.debugOtp, '123456');
      },
    );

    test('verifyEmailLink returns the updated customer', () async {
      late http.Request sent;
      final api = CustomerAuthApi(
        config: const ApiCoreConfig(baseUrl: _base),
        client: MockClient((request) async {
          sent = request;
          return _ok(_customer(email: 'ada@example.com'));
        }),
      );

      final customer = await api.verifyEmailLink(
        accessToken: 'access',
        email: 'Ada@example.com',
        challengeId: 'ch-1',
        otp: ' 123456 ',
      );

      expect(sent.url.path, '/api/v1/customer/profile/email/verify');
      expect(jsonDecode(sent.body), {
        'email': 'ada@example.com',
        'challenge_id': 'ch-1',
        'otp': '123456',
      });
      expect(customer.email, 'ada@example.com');
      expect(customer.phone, '+2348011111111');
    });

    test('a wrong code is a validation error, not a logout', () async {
      var authFailures = 0;
      final api = CustomerAuthApi(
        config: const ApiCoreConfig(baseUrl: _base),
        onAuthFailure: () => authFailures++,
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'success': false,
              'error': {
                'code': 'validation_failed',
                'message': 'Check your details.',
                'fields': [
                  {
                    'field': 'otp',
                    'message':
                        'This code is invalid or has expired. Request a new one.',
                  },
                ],
              },
            }),
            422,
          ),
        ),
      );

      await expectLater(
        api.verifyEmailLink(
          accessToken: 'access',
          email: 'ada@example.com',
          challengeId: 'ch-1',
          otp: '000000',
        ),
        throwsA(
          isA<ApiException>().having(
            (e) => e.code,
            'code',
            ApiErrorCode.validationFailed,
          ),
        ),
      );
      expect(authFailures, 0);
    });

    test(
      'an email owned by someone else surfaces the friendly conflict',
      () async {
        final api = CustomerAuthApi(
          config: const ApiCoreConfig(baseUrl: _base),
          client: MockClient(
            (_) async => http.Response(
              jsonEncode({
                'success': false,
                'error': {
                  'code': 'conflict',
                  'message':
                      'That email address is already linked to another account.',
                },
              }),
              409,
            ),
          ),
        );

        await expectLater(
          api.startEmailLink(accessToken: 'access', email: 'taken@example.com'),
          throwsA(
            isA<ApiException>().having(
              (e) => e.message,
              'message',
              'That email address is already linked to another account.',
            ),
          ),
        );
      },
    );
  });

  group('CustomerAuthController.applyCustomerUpdate', () {
    Future<(CustomerAuthController, MemoryCustomerSessionStore)>
    signedIn() async {
      final store = MemoryCustomerSessionStore();
      await store.saveSession(
        CustomerSession(
          accessToken: 'access',
          refreshToken: 'refresh',
          expiresAt: DateTime.now().add(const Duration(minutes: 15)),
          customer: CustomerProfile.fromJson(_customer()),
        ),
      );
      final controller = CustomerAuthController(
        api: CustomerAuthApi(
          config: const ApiCoreConfig(baseUrl: _base),
          client: MockClient((_) async => _ok(_customer())),
        ),
        sessionStore: store,
        mediaUploadService: _StubMediaUploadService(),
      );
      await controller.initialize();
      return (controller, store);
    }

    test('puts the verified email on the live and stored session', () async {
      final (controller, store) = await signedIn();
      expect(controller.state.session?.customer.email, isEmpty);

      await controller.applyCustomerUpdate(
        CustomerProfile.fromJson(_customer(email: 'ada@example.com')),
      );

      expect(controller.state.session?.customer.email, 'ada@example.com');
      expect(controller.state.session?.accessToken, 'access');
      expect(controller.state.customer?.email, 'ada@example.com');
      expect(controller.state.profileEmail, 'ada@example.com');
      final saved = await store.readSession();
      expect(saved?.customer.email, 'ada@example.com');
    });

    test('ignores a record for a different customer', () async {
      final (controller, _) = await signedIn();
      await controller.applyCustomerUpdate(
        const CustomerProfile(
          id: 'someone-else',
          phone: '',
          email: 'x@example.com',
          onboardingStatus: 'complete',
        ),
      );
      expect(controller.state.session?.customer.email, isEmpty);
    });
  });
}
