import 'dart:convert';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:customer/app/customer_app.dart';
import 'package:customer/features/auth/data/customer_auth_api.dart';
import 'package:customer/features/auth/data/customer_session_store.dart';
import 'package:customer/features/auth/models/customer_auth_models.dart';
import 'package:customer/features/auth/state/customer_auth_controller.dart';
import 'package:customer/features/media/data/media_file_api.dart';
import 'package:customer/features/media/data/media_upload_service.dart';
import 'package:customer/features/media/models/media_upload_result.dart';
import 'package:customer/features/mock/dev_preview_scope.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker/image_picker.dart';

/// Returns a fixed fake result without opening the image picker.
class _FakeMediaUploadService extends MediaUploadService {
  _FakeMediaUploadService()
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
    required ImageSource source,
  }) async {
    return const MediaUploadResult(
      id: 'test-asset-id',
      url: 'https://example.com/test-photo.jpg',
    );
  }
}

void main() {
  testWidgets('customer can complete Figma-style OTP and profile setup flow', (
    tester,
  ) async {
    final api = CustomerAuthApi(
      config: const ApiCoreConfig(
        baseUrl: 'http://localhost:8101/api/v1/customer',
      ),
      client: MockClient((request) async {
        if (request.url.path.endsWith('/auth/start')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {
                'challenge_id': 'challenge-123',
                'expires_in': 300,
                'debug_otp': '123456',
              },
            }),
            200,
          );
        }

        if (request.url.path.endsWith('/auth/verify')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {
                'access_token': 'access-token',
                'refresh_token': 'refresh-token',
                'expires_in': 900,
                'customer': {
                  'id': 'customer-1',
                  'phone': '+2348012345678',
                  'first_name': null,
                  'last_name': null,
                  'onboarding_status': 'profile_required',
                  'status': 'active',
                },
              },
            }),
            200,
          );
        }

        if (request.method == 'PUT' &&
            request.url.path.endsWith('/profile') &&
            !request.url.path.endsWith('/photo-url')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {
                'id': 'customer-1',
                'phone': '+2348012345678',
                'first_name': 'Ada',
                'last_name': 'Okafor',
                'onboarding_status': 'complete',
                'status': 'active',
              },
            }),
            200,
          );
        }

        if (request.url.path.endsWith('/profile/photo-url')) {
          return http.Response(jsonEncode({'success': true, 'data': {}}), 200);
        }

        return http.Response(
          jsonEncode({
            'success': false,
            'error': {'code': 'not_found', 'message': 'Endpoint not found.'},
          }),
          404,
        );
      }),
    );

    final controller = CustomerAuthController(
      api: api,
      sessionStore: MemoryCustomerSessionStore(),
      mediaUploadService: _FakeMediaUploadService(),
    );

    await tester.pumpWidget(CustomerApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.text('Life, with\nless effort.'), findsOneWidget);
    await tester.tap(find.text('See what you can do'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Explore more'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Get started'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();

    expect(find.text('Sign in to Karryam'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, '8067735987');
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.widgetWithText(FilledButton, 'Send verification code').first,
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(FilledButton, 'Send verification code').first,
    );
    await tester.pumpAndSettle();

    expect(find.text('Check your messages.'), findsOneWidget);
    expect(find.text('123456'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '123456');
    await tester.pumpAndSettle();
    expect(find.text('What should we call you?'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(0), 'Ada');
    await tester.enterText(find.byType(TextField).at(1), 'Okafor');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Continue').first);
    await tester.pumpAndSettle();

    expect(find.text('A face to your name.'), findsOneWidget);

    await tester.ensureVisible(find.text('Add photo'));
    await tester.tap(find.text('Add photo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose from photos'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(find.text('Looking good.'), findsOneWidget);

    await tester.tap(find.text('Finish setup'));
    await tester.pumpAndSettle();

    expect(find.text("You're all set."), findsOneWidget);
    await tester.tap(find.text('Go to home'));
    await tester.pumpAndSettle();

    expect(find.text('Home'), findsOneWidget);
    expect(find.byKey(const ValueKey('home-book-ride')), findsOneWidget);
  });

  testWidgets('phone continue is disabled until a number is entered', (
    tester,
  ) async {
    final controller = CustomerAuthController(
      api: CustomerAuthApi(
        config: const ApiCoreConfig(
          baseUrl: 'http://localhost:8101/api/v1/customer',
        ),
        client: MockClient((request) async => http.Response('{}', 500)),
      ),
      sessionStore: MemoryCustomerSessionStore(),
      mediaUploadService: _FakeMediaUploadService(),
    );

    await tester.pumpWidget(
      CustomerApp(controller: controller, autoInitialize: false),
    );
    controller.completeOnboarding();
    await tester.pumpAndSettle();

    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Send verification code').first,
    );

    expect(button.onPressed, isNull);
  });

  testWidgets('completed saved customer profile opens home after me check', (
    tester,
  ) async {
    final store = MemoryCustomerSessionStore();
    await store.saveSession(
      CustomerSession(
        accessToken: 'access-token',
        refreshToken: 'refresh-token',
        expiresAt: DateTime.now().add(const Duration(minutes: 15)),
        customer: const CustomerProfile(
          id: 'customer-1',
          phone: '+2348012345678',
          onboardingStatus: 'complete',
        ),
      ),
    );

    final controller = CustomerAuthController(
      api: CustomerAuthApi(
        config: const ApiCoreConfig(
          baseUrl: 'http://localhost:8101/api/v1/customer',
        ),
        client: MockClient((request) async {
          expect(request.url.path.endsWith('/me'), isTrue);
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {
                'id': 'customer-1',
                'phone': '+2348012345678',
                'first_name': 'Ada',
                'last_name': 'Okafor',
                'onboarding_status': 'complete',
                'status': 'active',
              },
            }),
            200,
          );
        }),
      ),
      sessionStore: store,
      mediaUploadService: _FakeMediaUploadService(),
    );

    await tester.pumpWidget(
      CustomerApp(controller: controller, onSourceChanged: (_) {}),
    );
    await tester.pumpAndSettle();

    expect(find.text('Home'), findsOneWidget);
    expect(find.byKey(const ValueKey('home-book-ride')), findsOneWidget);
    expect(tester.takeException(), isNull);
    // No floating switch over the screens; it lives in Profile instead.
    expect(find.bySemanticsLabel('Switch to mock data'), findsNothing);
    expect(find.byType(DevPreviewScope), findsOneWidget);
  });
}
