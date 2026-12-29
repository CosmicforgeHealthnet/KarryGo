import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:karryam_driver_host/karryam_driver_host.dart';
import 'package:karryam_driver_host/testing.dart';
import 'package:truck_provider/features/auth/data/provider_auth_api.dart';
import 'package:truck_provider/features/auth/data/provider_session_store.dart';
import 'package:truck_provider/features/auth/state/provider_auth_controller.dart';
import 'package:truck_provider/features/media/data/media_file_api.dart';
import 'package:truck_provider/features/media/data/media_upload_service.dart';

/// Haulage inside Karryam Driver: no sign-in of its own, tokens from the host.
void main() {
  late List<String> calls;
  late FakeDriverModeHost host;
  late String onboarding;

  ProviderAuthController build() {
    final client = MockClient((request) async {
      calls.add('${request.method} ${request.url.path}');
      return http.Response('{"success":false}', 500);
    });
    return ProviderAuthController(
      api: ProviderAuthApi(
        config: const ApiCoreConfig(baseUrl: 'http://hauling.test/api/v1/hauling'),
        client: client,
      ),
      sessionStore: MemoryProviderSessionStore(),
      mediaUploadService: MediaUploadService(
        api: MediaFileApi(
          config: const ApiCoreConfig(baseUrl: 'http://media.test'),
          accessToken: () => null,
          client: client,
        ),
      ),
      host: host,
    );
  }

  setUp(() {
    calls = [];
    onboarding = 'complete';
    host = FakeDriverModeHost(
      serviceLine: 'hauling',
      signIn: (n) => {
        'provider': <String, dynamic>{
          'id': 'hp-1',
          'phone': '+2348011111001',
          'first_name': 'Emeka',
          'last_name': 'Okonkwo',
          'status': 'active',
          'onboarding_status': onboarding,
        },
      },
    );
  });

  test('opens signed in with the host token, without its own sign-in', () async {
    final auth = build();
    addTearDown(auth.dispose);
    await auth.initialize();
    expect(auth.state.status, ProviderAuthStatus.authenticated);
    expect(auth.state.session!.accessToken, FakeDriverModeHost.tokenFor(1));
    expect(auth.state.session!.provider.id, 'hp-1');
    expect(calls, isEmpty);
  });

  test('a new haulage account resumes onboarding', () async {
    onboarding = 'profile_required';
    final auth = build();
    addTearDown(auth.dispose);
    await auth.initialize();
    expect(auth.state.status, ProviderAuthStatus.serviceTypeSelection);
  });

  test('a refresh asks the host for a new token, once at a time', () async {
    final auth = build();
    addTearDown(auth.dispose);
    await auth.initialize();
    final results = await Future.wait([auth.tryRefreshSession(), auth.tryRefreshSession()]);
    expect(results, [true, true]);
    expect(host.grants, [false, true]);
    expect(auth.state.session!.accessToken, FakeDriverModeHost.tokenFor(2));
    expect(calls, isEmpty);
  });

  test('a refused mode session goes back to the picker with the reason', () async {
    host.failNextGrant = const ApiException(
      code: 'forbidden',
      message: 'Your haulage account is suspended.',
      statusCode: 403,
    );
    final auth = build();
    addTearDown(auth.dispose);
    await auth.initialize();
    expect(host.leaves, ['Your haulage account is suspended.']);
  });

  test('a driver already signed out is left to the host', () async {
    host.failNextGrant = const DriverSignedOut();
    final auth = build();
    addTearDown(auth.dispose);
    await auth.initialize();
    expect(host.leaves, isEmpty);
    expect(auth.state.status, ProviderAuthStatus.checking);
  });

  test('the sign-in screen is never shown; the driver leaves instead', () async {
    final auth = build();
    addTearDown(auth.dispose);
    await auth.initialize();
    auth.backToPhoneEntry();
    expect(host.leaves, hasLength(1));
    expect(auth.state.status, ProviderAuthStatus.authenticated);
  });

  test('signing out signs out of Karryam Driver', () async {
    final auth = build();
    addTearDown(auth.dispose);
    await auth.initialize();
    await auth.logout();
    expect(host.signOuts, 1);
    expect(calls, isEmpty);
  });
}
