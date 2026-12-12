import 'dart:convert';

import 'package:customer/features/commerce/data/commerce_delivery_handover_api.dart';
import 'package:customer/features/commerce/models/orders.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  const baseUrl = 'http://localhost:8103/api/v1/customer/dispatch';

  test('delivery code visibility is restricted to picked-up missions', () {
    OrderDelivery delivery(String status) => OrderDelivery(
      status: status,
      deliveryType: OrderDelivery.platformDelivery,
      missionRef: 'dcm_123',
    );

    expect(delivery(OrderDelivery.searching).canShowDeliveryCode, isFalse);
    expect(delivery(OrderDelivery.assigned).canShowDeliveryCode, isFalse);
    expect(delivery(OrderDelivery.atPickup).canShowDeliveryCode, isFalse);
    expect(delivery(OrderDelivery.pickedUp).canShowDeliveryCode, isTrue);
    expect(delivery(OrderDelivery.delivered).canShowDeliveryCode, isFalse);
    expect(
      OrderDelivery(
        status: OrderDelivery.pickedUp,
        deliveryType: OrderDelivery.vendorOwnedDelivery,
        missionRef: 'vendor-mission',
      ).canShowDeliveryCode,
      isTrue,
    );
  });

  test(
    'reads the delivery code through the booking the customer owns',
    () async {
      late http.Request captured;
      final api = CommerceDeliveryHandoverApi(
        dispatchApiBaseUrl: baseUrl,
        client: MockClient((request) async {
          if (request.url.path.endsWith('/booking')) {
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {'booking_id': 'bk_1'},
              }),
              200,
            );
          }
          captured = request;
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {
                'code': '123456',
                'expires_at': '2026-10-01T10:15:00Z',
                'attempts_remaining': 4,
              },
            }),
            200,
          );
        }),
      );

      final code = await api.getPlatformCode(
        missionRef: 'dcm_123',
        accessToken: 'customer-token',
      );

      expect(captured.method, 'GET');
      expect(
        captured.url.path,
        '/api/v1/customer/dispatch/bookings/bk_1/verification-code',
      );
      expect(captured.url.queryParameters, {'step': 'delivery'});
      expect(captured.headers['authorization'], 'Bearer customer-token');
      expect(code.code, '123456');
      expect(code.attemptsRemaining, 4);
      expect(code.expiresAt, DateTime.utc(2026, 10, 1, 10, 15));
    },
  );

  test(
    'resends through the same booking and parses the replacement code',
    () async {
      late http.Request captured;
      final api = CommerceDeliveryHandoverApi(
        dispatchApiBaseUrl: baseUrl,
        client: MockClient((request) async {
          if (request.url.path.endsWith('/booking')) {
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {'booking_id': 'bk_1'},
              }),
              200,
            );
          }
          captured = request;
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {'code': '654321'},
            }),
            200,
          );
        }),
      );

      final code = await api.resendPlatformCode(
        missionRef: 'dcm_123',
        accessToken: 'customer-token',
      );

      expect(captured.method, 'POST');
      expect(
        captured.url.path,
        '/api/v1/customer/dispatch/bookings/bk_1/verification-code/resend',
      );
      expect(captured.url.queryParameters, {'step': 'delivery'});
      expect(code.code, '654321');
    },
  );

  test(
    'reads a vendor-owned code using the authenticated receiver account',
    () async {
      late http.Request captured;
      final api = CommerceDeliveryHandoverApi(
        dispatchApiBaseUrl: baseUrl,
        client: MockClient((request) async {
          captured = request;
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {'otp': '987654', 'expires_at': '2026-10-01T10:15:00Z'},
            }),
            200,
          );
        }),
      );

      final code = await api.getVendorOwnedCode(
        missionRef: 'vendor-mission-1',
        accessToken: 'customer-token',
      );

      expect(captured.method, 'GET');
      expect(
        captured.url.path,
        '/api/v1/customer/vendor-owned/missions/vendor-mission-1/'
        'handover/delivery/credential',
      );
      expect(captured.headers['authorization'], startsWith('Bearer '));
      expect(code.code, '987654');
    },
  );

  test('surfaces an expired or unavailable code response', () async {
    final api = CommerceDeliveryHandoverApi(
      dispatchApiBaseUrl: baseUrl,
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'success': false,
            'error': {'message': 'This delivery code has expired.'},
          }),
          409,
        ),
      ),
    );

    await expectLater(
      api.getPlatformCode(missionRef: 'dcm_123', accessToken: 'customer-token'),
      throwsA(
        isA<CommerceDeliveryCodeException>()
            .having((error) => error.statusCode, 'statusCode', 409)
            .having(
              (error) => error.message,
              'message',
              'This delivery code has expired.',
            ),
      ),
    );
  });
}
