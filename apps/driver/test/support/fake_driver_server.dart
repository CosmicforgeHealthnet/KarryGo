import 'dart:convert';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:karryam_driver/features/account/data/driver_api.dart';

/// An in-memory driver-service and wallet, enough to drive the account
/// controller and screens through every path.
class FakeDriverServer {
  FakeDriverServer({DateTime Function()? clock}) : clock = clock ?? DateTime.now;

  DateTime Function() clock;

  /// Every request, as "METHOD /path".
  final List<String> calls = [];
  final List<Map<String, dynamic>> bodies = [];

  int _generation = 1;
  String get accessToken => 'access-$_generation';
  String get refreshToken => 'refresh-$_generation';

  /// Seconds a driver access token lasts.
  int accessTtl = 900;
  int modeTtl = 900;

  /// Refresh tokens the server refuses.
  bool refuseRefresh = false;

  /// The next n authenticated driver calls answer 401 once each.
  int rejectNextAuthed = 0;
  bool walletFails = false;

  /// The service lines the driver has joined, with live state.
  final Map<String, Map<String, dynamic>> enrollments = {
    'taxi': {'service_line': 'taxi', 'label': 'Taxi', 'provider_id': 'tp-1', 'online': false},
  };

  static const _labels = {'taxi': 'Taxi', 'dispatch': 'Bike delivery', 'hauling': 'Haulage'};

  int count(String call) => calls.where((c) => c == call).length;

  DriverApi api() => DriverApi(
    config: const ApiCoreConfig(baseUrl: 'http://driver.test/api/v1/driver'),
    walletConfig: const ApiCoreConfig(baseUrl: 'http://wallet.test/api/v1/payment-wallet'),
    client: MockClient(_handle),
    clock: () => clock(),
  );

  Map<String, dynamic> _home() => {
    'driver': {'id': 'd-1', 'phone': '+2348011111001', 'first_name': 'Ada', 'last_name': 'Okafor'},
    'enrollments': enrollments.values.toList(),
    'can_join': [
      for (final line in const ['taxi', 'dispatch', 'hauling'])
        if (!enrollments.containsKey(line)) {'service_line': line, 'label': _labels[line]},
    ],
  };

  Map<String, dynamic> _tokens() => {
    'access_token': accessToken,
    'refresh_token': refreshToken,
    'token_type': 'Bearer',
    'expires_in': accessTtl,
  };

  Future<http.Response> _handle(http.Request request) async {
    final path = request.url.path;
    calls.add('${request.method} $path');
    final body = request.body.isEmpty
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(jsonDecode(request.body) as Map);
    bodies.add(body);

    if (path.startsWith('/api/v1/payment-wallet')) {
      if (!_authorized(request)) return _error(401, 'unauthorized');
      if (walletFails) return _error(503, 'service_unavailable');
      return _ok({'available_kobo': 1250000, 'pending_kobo': 30000});
    }
    final route = path.replaceFirst('/api/v1/driver', '');
    switch (route) {
      case '/auth/start':
        return _ok({'challenge_id': 'ch-1', 'expires_in': 300, 'debug_otp': '123456'});
      case '/auth/verify':
        if (body['otp'] != '123456') return _error(400, 'invalid_otp', message: 'That code is not right.');
        return _ok({..._tokens(), ..._home()});
      case '/auth/refresh':
        if (refuseRefresh || body['refresh_token'] != refreshToken) {
          return _error(401, 'unauthorized');
        }
        _generation++;
        return _ok(_tokens());
      case '/auth/logout':
        return _ok({});
    }
    if (!_authorized(request)) return _error(401, 'unauthorized');
    if (rejectNextAuthed > 0) {
      rejectNextAuthed--;
      return _error(401, 'unauthorized');
    }
    if (route == '/me') return _ok(_home());
    if (route == '/enrollments' && request.method == 'POST') {
      final line = body['service_line'] as String;
      enrollments[line] = {
        'service_line': line,
        'label': _labels[line],
        'provider_id': '$line-new',
      };
      return _ok({'service_line': line});
    }
    final mode = RegExp(r'^/modes/(\w+)/session$').firstMatch(route);
    if (mode != null) {
      final line = mode.group(1)!;
      final enrollment = enrollments[line];
      if (enrollment == null) return _error(404, 'not_found');
      return _ok({
        'service_line': line,
        'provider_id': enrollment['provider_id'],
        'access_token': '$line-token-${count('POST $path')}',
        'token_type': 'Bearer',
        'expires_in': modeTtl,
        'mode': {
          'provider': {'id': enrollment['provider_id'], 'phone': '+2348011111001'},
          'onboarding_status': 'complete',
        },
      });
    }
    return _error(404, 'not_found');
  }

  bool _authorized(http.Request request) =>
      request.headers['Authorization'] == 'Bearer $accessToken';

  http.Response _ok(Map<String, dynamic> data) =>
      http.Response(jsonEncode({'success': true, 'data': data}), 200);

  http.Response _error(int status, String code, {String? message}) => http.Response(
    jsonEncode({
      'success': false,
      'error': {'code': code, 'message': message ?? code, 'request_id': 'r-1', 'fields': []},
    }),
    status,
  );
}
