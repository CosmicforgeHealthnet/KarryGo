import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:dispatch_provider/features/auth/data/dispatch_auth_api.dart';
import 'package:dispatch_provider/features/auth/state/dispatch_auth_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:karryam_driver_host/karryam_driver_host.dart';
import 'package:karryam_driver_host/testing.dart';

/// Bike delivery inside Karryam Driver: no sign-in of its own, tokens from
/// the host.
void main() {
  late List<String> calls;
  late FakeDriverModeHost host;
  late DispatchAuthController auth;

  setUp(() {
    calls = [];
    host = FakeDriverModeHost(
      serviceLine: 'dispatch',
      providerId: 'dp-1',
      signIn: (n) => {'provider_id': 'dp-1', 'providerMode': 'INDEPENDENT'},
    );
    auth = DispatchAuthController(
      api: DispatchAuthApi(
        ApiCoreConfig(baseUrl: 'https://dispatch.test'),
        client: MockClient((request) async {
          calls.add('${request.method} ${request.url.path}');
          return http.Response('{"success":false}', 500);
        }),
      ),
      host: host,
    );
  });

  tearDown(() => auth.dispose());

  test('starts signed in with the host token', () async {
    await auth.startHosted(host);
    expect(auth.status, AuthStatus.authenticated);
    expect(auth.accessToken, FakeDriverModeHost.tokenFor(1));
    expect(auth.providerId, 'dp-1');
    expect(auth.refreshToken, isNull, reason: 'a hosted mode never refreshes itself');
  });

  test('a refresh asks the host for a new token', () async {
    await auth.startHosted(host);
    final result = await auth.refreshSession();
    var token = '';
    result.when(success: (data) => token = data.accessToken, failure: (_) {});
    expect(token, FakeDriverModeHost.tokenFor(2));
    expect(auth.accessToken, FakeDriverModeHost.tokenFor(2));
    expect(host.grants, [false, true]);
    expect(calls, isEmpty, reason: 'no dispatch refresh endpoint is called');
  });

  test('a signed-out driver reads as unauthorized, like a refused refresh', () async {
    await auth.startHosted(host);
    host.failNextGrant = const DriverSignedOut();
    final result = await auth.refreshSession();
    String? code;
    result.when(success: (_) {}, failure: (error) => code = error.code);
    expect(code, ApiErrorCode.unauthorized);
  });

  test('a network failure while renewing is passed on as one', () async {
    await auth.startHosted(host);
    host.failNextGrant = const ApiException(
      code: ApiErrorCode.network,
      message: 'Offline',
    );
    final result = await auth.refreshSession();
    String? code;
    result.when(success: (_) {}, failure: (error) => code = error.code);
    expect(code, ApiErrorCode.network);
  });
}
