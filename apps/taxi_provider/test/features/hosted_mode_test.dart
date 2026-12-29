import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:karryam_driver_host/karryam_driver_host.dart';
import 'package:karryam_driver_host/testing.dart';
import 'package:taxi_provider/features/auth/data/provider_auth_api.dart';
import 'package:taxi_provider/features/auth/data/provider_session_store.dart';
import 'package:taxi_provider/features/auth/state/provider_auth_controller.dart';

/// Taxi inside Karryam Driver: no sign-in of its own, tokens from the host.
void main() {
  late List<String> calls;
  late FakeDriverModeHost host;
  late MemoryProviderSessionStore store;
  late ProviderAuthController auth;

  setUp(() {
    calls = [];
    host = FakeDriverModeHost(
      serviceLine: 'taxi',
      signIn: (n) => {
        'provider': {'id': 'tp-1', 'phone': '+2348011111001', 'first_name': 'Ada'},
      },
    );
    store = MemoryProviderSessionStore();
    auth = ProviderAuthController(
      api: ProviderAuthApi(
        config: const ApiCoreConfig(baseUrl: 'http://taxi.test/api/v1/taxi'),
        client: MockClient((request) async {
          calls.add('${request.method} ${request.url.path}');
          return http.Response('{"success":false}', 500);
        }),
      ),
      sessionStore: store,
      host: host,
    );
  });

  tearDown(() => auth.dispose());

  test('opens signed in with the host token, without its own sign-in', () async {
    await auth.initialize();
    expect(auth.state.status, ProviderAuthStatus.authenticated);
    expect(auth.state.session!.accessToken, FakeDriverModeHost.tokenFor(1));
    expect(auth.state.session!.provider.id, 'tp-1');
    expect(host.grants, [false]);
    expect(calls, isEmpty, reason: 'no taxi auth endpoint is called');
  });

  test('a refresh asks the host for a new token', () async {
    await auth.initialize();
    expect(await auth.tryRefreshSession(), isTrue);
    expect(host.grants, [false, true]);
    expect(auth.state.session!.accessToken, FakeDriverModeHost.tokenFor(2));
    expect(calls, isEmpty);
  });

  test('a driver already signed out is left to the host', () async {
    host.failNextGrant = const DriverSignedOut();
    await auth.initialize();
    expect(auth.state.status, ProviderAuthStatus.checking);
    expect(host.leaves, isEmpty);
  });

  test('a refused mode session goes back to the picker with the reason', () async {
    host.failNextGrant = const ApiException(
      code: 'forbidden',
      message: 'Your taxi account is suspended.',
      statusCode: 403,
    );
    await auth.initialize();
    expect(host.leaves, ['Your taxi account is suspended.']);
  });

  test('anything that would show the sign-in screen leaves instead', () async {
    await auth.initialize();
    auth.backToPhoneEntry();
    expect(host.leaves, hasLength(1));
    expect(auth.state.status, ProviderAuthStatus.authenticated);
  });

  test('signing out signs out of Karryam Driver', () async {
    await auth.initialize();
    await auth.logout();
    expect(host.signOuts, 1);
    expect(calls, isEmpty);
  });

  test('a lost session that cannot be renewed signs out of Karryam Driver', () async {
    await auth.initialize();
    host.failNextGrant = const DriverSignedOut();
    await auth.handleAuthFailure();
    expect(host.signOuts, 1);
  });
}
