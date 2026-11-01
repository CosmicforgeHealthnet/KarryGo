import 'dart:convert';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:customer/features/hauling/data/hauling_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _base = 'http://host:8104/api/v1/hauling';

HaulingApi _api(http.Response Function(http.Request) handler) => HaulingApi(
  config: const ApiCoreConfig(baseUrl: _base),
  client: MockClient((r) async => handler(r)),
);

http.Response _ok(Map<String, dynamic> data) =>
    http.Response(jsonEncode({'success': true, 'data': data}), 200);

http.Response _missing() => http.Response(
  jsonEncode({
    'success': false,
    'error': {'code': 'not_found', 'message': 'Not found.'},
  }),
  404,
);

void main() {
  test('driver and truck are read through the booking', () async {
    final paths = <String>[];
    final api = _api((r) {
      paths.add(r.url.path);
      return r.url.path.endsWith('/provider')
          ? _ok({
              'id': 'p1',
              'first_name': 'Emeka',
              'last_name': 'O',
              'phone': '',
            })
          : _ok({'id': 't1', 'plate_number': 'EKY232GY'});
    });

    final p = await api.getBookingProvider(accessToken: 'a', bookingId: 'b1');
    final t = await api.getBookingTruck(accessToken: 'a', bookingId: 'b1');

    expect(p?.id, 'p1');
    expect(t?.plateNumber, 'EKY232GY');
    expect(paths, [
      '/api/v1/hauling/customer/bookings/b1/provider',
      '/api/v1/hauling/customer/bookings/b1/truck',
    ]);
  });

  test('404 means nobody is assigned yet, not an error', () async {
    final api = _api((_) => _missing());
    expect(
      await api.getBookingProvider(accessToken: 'a', bookingId: 'b'),
      isNull,
    );
    expect(await api.getBookingTruck(accessToken: 'a', bookingId: 'b'), isNull);
    expect(await api.fetchTrackToken(accessToken: 'a', bookingId: 'b'), isNull);
  });

  test('the socket carries the track token, never the access token', () async {
    final api = _api((r) {
      expect(r.method, 'POST');
      expect(r.url.path, '/api/v1/hauling/customer/bookings/b1/track-token');
      expect(r.headers['Authorization'], 'Bearer access');
      return _ok({'token': 'trk', 'expires_at': '2026-10-31T10:05:00Z'});
    });

    final token = await api.fetchTrackToken(
      accessToken: 'access',
      bookingId: 'b1',
    );
    final uri = api.bookingTrackUri(trackToken: token!, bookingId: 'b1')!;

    expect(uri.scheme, 'ws');
    expect(uri.path, '/api/v1/hauling/customer/bookings/b1/track');
    expect(uri.queryParameters, {'token': 'trk'});
  });
}
