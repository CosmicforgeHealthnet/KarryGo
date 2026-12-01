import 'dart:convert';

import 'package:dispatch_provider/features/chat/delivery_chat_contacts.dart';
import 'package:dispatch_provider/features/chat/dispatch_chat_backend.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('a rider chat says whether it is with the customer or the vendor', () {
    final customer = DispatchChatBackend.threadFromJson({
      'thread_id': 't1',
      'kind': 'CUSTOMER_RIDER',
      'reference': 'dsp-m1',
      'state': 'OPEN',
    });
    final vendor = DispatchChatBackend.threadFromJson({
      'thread_id': 't2',
      'kind': 'VENDOR_RIDER',
      'reference': 'vo_1',
      'state': 'CLOSED',
      'counterpart_name': 'Mama Put - Lekki',
    });
    expect(customer.counterpartName, 'Customer');
    expect(customer.open, isTrue);
    expect(vendor.counterpartName, 'Mama Put - Lekki');
    expect(vendor.open, isFalse);
  });

  test(
    'a refused request shows the server message, never raw details',
    () async {
      final backend = DispatchChatBackend(
        riderId: 'r1',
        apiBaseUrl: 'https://api.example.test/',
        client: MockClient((request) async {
          expect(
            request.url.toString(),
            'https://api.example.test/api/v1/provider/chat/session',
          );
          return http.Response(
            jsonEncode({
              'error': {'message': 'Chat is not available on this account.'},
            }),
            403,
          );
        }),
      );
      expect(
        backend.issue(),
        throwsA(
          isA<ChatRequestFailed>().having(
            (e) => e.message,
            'message',
            'Chat is not available on this account.',
          ),
        ),
      );
    },
  );

  test('a fleet chat is labelled as the fleet', () {
    final fleet = DispatchChatBackend.threadFromJson({
      'thread_id': 't3',
      'kind': 'FLEET_DRIVER',
      'reference': 'asn_1',
      'state': 'OPEN',
    });
    expect(fleet.counterpartName, 'Fleet');
    expect(chatRoleLabel('FLEET_DRIVER'), 'Fleet');
    expect(chatRoleLabel('CUSTOMER_RIDER'), 'Customer');
    expect(chatRoleLabel('VENDOR_RIDER'), 'Vendor');
  });
}
