import 'dart:convert';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:customer/features/support/data/support_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test(
    'an open support screen retries with the recovered session token',
    () async {
      var token = 'expired-token';
      final seen = <String?>[];
      final api = SupportApi(
        config: const ApiCoreConfig(baseUrl: 'https://example.test/support'),
        accessTokenProvider: () => token,
        onAuthFailure: () {
          token = 'refreshed-token';
        },
        client: MockClient((request) async {
          seen.add(request.headers['Authorization']);
          if (request.headers['Authorization'] == 'Bearer expired-token') {
            return http.Response(
              jsonEncode({
                'success': false,
                'error': {'code': 'unauthorized', 'message': 'Expired'},
              }),
              401,
            );
          }
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {'id': 'complaint-1'},
            }),
            200,
          );
        }),
      );
      addTearDown(api.close);
      // The route still holds the session that existed when it was opened.
      await expectLater(
        api.startSupportChat(accessToken: 'expired-token'),
        throwsA(isA<ApiException>()),
      );
      final complaint = await api.startSupportChat(
        accessToken: 'expired-token',
      );
      expect(complaint.id, 'complaint-1');
      expect(seen, ['Bearer expired-token', 'Bearer refreshed-token']);
    },
  );
}
