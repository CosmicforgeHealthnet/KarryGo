import 'dart:async';
import 'dart:convert';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:customer/features/auth/data/customer_auth_api.dart';
import 'package:customer/features/auth/data/customer_session_store.dart';
import 'package:customer/features/auth/models/customer_auth_models.dart';
import 'package:customer/features/auth/state/customer_auth_controller.dart';
import 'package:customer/features/media/data/media_file_api.dart';
import 'package:customer/features/media/data/media_upload_service.dart';
import 'package:customer/features/notifications/data/notification_api.dart';
import 'package:customer/features/notifications/state/notification_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Future<NotificationController> notifications(
  List<Completer<http.Response>> responses,
) async {
  final store = MemoryCustomerSessionStore();
  await store.saveSession(
    CustomerSession(
      accessToken: 'test-access',
      refreshToken: 'test-refresh',
      expiresAt: DateTime.now().add(const Duration(minutes: 15)),
      customer: const CustomerProfile(
        id: 'customer-test',
        phone: '',
        onboardingStatus: 'complete',
      ),
    ),
  );
  final authApi = CustomerAuthApi(
    config: const ApiCoreConfig(baseUrl: 'https://customer.test'),
    client: MockClient(
      (_) async => http.Response(
        jsonEncode({
          'success': true,
          'data': {
            'id': 'customer-test',
            'onboarding_status': 'complete',
            'status': 'active',
          },
        }),
        200,
      ),
    ),
  );
  final media = MediaFileApi(
    config: const ApiCoreConfig(baseUrl: 'https://media.test'),
    sessionStore: store,
  );
  final auth = CustomerAuthController(
    api: authApi,
    sessionStore: store,
    mediaUploadService: MediaUploadService(api: media),
    isMock: true,
  );
  addTearDown(auth.dispose);
  addTearDown(authApi.close);
  addTearDown(media.close);
  await auth.initialize();
  var index = 0;
  final api = NotificationApi(
    config: const ApiCoreConfig(baseUrl: 'https://customer.test'),
    client: MockClient((_) => responses[index++].future),
  );
  addTearDown(api.close);
  return NotificationController(
    api: api,
    authController: auth,
    wsUrl: 'wss://notifications.test/ws',
  );
}

http.Response feed(String id) => http.Response(
  jsonEncode({
    'success': true,
    'data': [
      {
        'ID': id,
        'Title': 'Test order update',
        'Body': 'Test notification',
        'EventType': 'commerce.order.updated',
        'CreatedAt': '2026-12-06T08:00:00Z',
      },
    ],
  }),
  200,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a feed response after disposal is ignored without notifying', () async {
    final response = Completer<http.Response>();
    final controller = await notifications([response]);
    final pending = controller.loadFeed();
    controller.dispose();
    response.complete(feed('old'));
    await pending;
    expect(controller.notifications, isEmpty);
  });

  test('stopping notifications discards an in-flight feed response', () async {
    final response = Completer<http.Response>();
    final controller = await notifications([response]);
    addTearDown(controller.dispose);
    final pending = controller.loadFeed();
    controller.stop();
    response.complete(feed('old-account'));
    await pending;
    expect(controller.notifications, isEmpty);
    expect(controller.isLoading, isFalse);
  });

  test('an older feed response cannot overwrite the newest refresh', () async {
    final first = Completer<http.Response>(),
        second = Completer<http.Response>();
    final controller = await notifications([first, second]);
    addTearDown(controller.dispose);
    final older = controller.loadFeed();
    final newer = controller.loadFeed();
    second.complete(feed('newest'));
    await newer;
    first.complete(feed('older'));
    await older;
    expect(controller.notifications.single.id, 'newest');
  });
}
