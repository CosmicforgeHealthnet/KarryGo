import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:dispatch_provider/features/availability/data/availability_api.dart';

void main() {
  test(
    'minimal GPS acknowledgement preserves the submitted position',
    () async {
      final api = AvailabilityApi(
        const ApiCoreConfig(baseUrl: 'https://example.test'),
        client: MockClient((request) async {
          expect(request.method, 'POST');
          final body = jsonDecode(request.body) as Map;
          expect(body['lat'], 6.5);
          expect(body['lng'], 3.3);
          return http.Response('{"success":true,"data":{"updated":true}}', 200);
        }),
      );
      final result = await api.updateLocation(
        accessToken: 'test',
        lat: 6.5,
        lng: 3.3,
        accuracy: 12,
      );
      result.when(
        success: (location) {
          expect(location.lat, 6.5);
          expect(location.lng, 3.3);
          expect(location.accuracy, 12);
        },
        failure: (error) => fail(error.message),
      );
    },
  );
}
