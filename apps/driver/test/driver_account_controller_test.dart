import 'package:flutter_test/flutter_test.dart';
import 'package:karryam_driver/features/account/data/driver_session_store.dart';
import 'package:karryam_driver/features/account/models/driver_models.dart';
import 'package:karryam_driver/features/account/state/driver_account_controller.dart';
import 'package:karryam_driver_host/karryam_driver_host.dart';

import 'support/fake_driver_server.dart';

void main() {
  late DateTime now;
  late FakeDriverServer server;
  late MemoryDriverSessionStore store;
  late DriverAccountController account;

  setUp(() {
    now = DateTime.utc(2026, 12, 29, 9);
    server = FakeDriverServer(clock: () => now);
    store = MemoryDriverSessionStore();
    account = DriverAccountController(api: server.api(), store: store, clock: () => now);
  });

  tearDown(() => account.dispose());

  Future<void> signIn() async {
    await account.initialize();
    await account.start('08011111001');
    await account.verify('123456');
    await pumpEventQueue();
  }

  group('sign-in', () {
    test('a new launch with nothing saved shows sign-in', () async {
      await account.initialize();
      expect(account.status, DriverAuthStatus.signedOut);
    });

    test('code, then signed in with services, wallet and saved session', () async {
      await account.initialize();
      await account.start('08011111001');
      expect(account.status, DriverAuthStatus.codeSent);
      expect(account.debugOtp, '123456');
      expect(server.bodies.last, {'phone': '08011111001'});

      await account.verify('123456');
      await pumpEventQueue();
      expect(account.status, DriverAuthStatus.signedIn);
      expect(account.home!.driver.greetingName, 'Ada');
      expect(account.home!.enrollment(DriverLine.taxi)!.providerId, 'tp-1');
      expect(account.wallet!.availableKobo, 1250000);
      expect(store.tokens!.refreshToken, server.refreshToken);
    });

    test('email sign-in sends the email, not a phone', () async {
      await account.initialize();
      account.setUseEmail(true);
      await account.start('  ada@karryam.test ');
      expect(server.bodies.last, {'email': 'ada@karryam.test'});
    });

    test('an empty identifier is refused without a request', () async {
      await account.initialize();
      await account.start('  ');
      expect(account.error, 'Enter your phone number.');
      expect(server.calls, isEmpty);
    });

    test('a wrong code stays on the code screen with the reason', () async {
      await account.initialize();
      await account.start('08011111001');
      await account.verify('000000');
      expect(account.status, DriverAuthStatus.codeSent);
      expect(account.error, 'That code is not right.');
    });

    test('a wallet failure still signs in, without a balance', () async {
      server.walletFails = true;
      await signIn();
      expect(account.status, DriverAuthStatus.signedIn);
      expect(account.home, isNotNull);
      expect(account.wallet, isNull);
    });
  });

  group('launch', () {
    test('a saved session is rotated and the last mode reopens', () async {
      await signIn();
      await store.writeLastMode(DriverLine.taxi);
      final before = server.count('POST /api/v1/driver/auth/refresh');

      final relaunched = DriverAccountController(api: server.api(), store: store, clock: () => now);
      addTearDown(relaunched.dispose);
      await relaunched.initialize();

      expect(server.count('POST /api/v1/driver/auth/refresh'), before + 1);
      expect(relaunched.status, DriverAuthStatus.signedIn);
      expect(relaunched.openMode, DriverLine.taxi);
    });

    test('a last mode the driver left is not reopened', () async {
      await signIn();
      await store.writeLastMode(DriverLine.hauling);
      final relaunched = DriverAccountController(api: server.api(), store: store, clock: () => now);
      addTearDown(relaunched.dispose);
      await relaunched.initialize();
      expect(relaunched.openMode, isNull);
    });

    test('a refused saved session signs out and is forgotten', () async {
      await signIn();
      server.refuseRefresh = true;
      final relaunched = DriverAccountController(api: server.api(), store: store, clock: () => now);
      addTearDown(relaunched.dispose);
      await relaunched.initialize();
      expect(relaunched.status, DriverAuthStatus.signedOut);
      expect(store.tokens, isNull);
    });
  });

  group('mode tokens', () {
    test('a grant is reused while good and renewed on request', () async {
      await signIn();
      final first = await account.grant(DriverLine.taxi);
      final again = await account.grant(DriverLine.taxi);
      expect(identical(first, again), isTrue);
      expect(server.count('POST /api/v1/driver/modes/taxi/session'), 1);

      final renewed = await account.grant(DriverLine.taxi, renew: true);
      expect(renewed.accessToken, isNot(first.accessToken));
      expect(server.count('POST /api/v1/driver/modes/taxi/session'), 2);
    });

    test('the grant carries the mode sign-in result with its token', () async {
      await signIn();
      final grant = await account.grant(DriverLine.taxi);
      expect(grant.providerId, 'tp-1');
      expect(grant.signIn['access_token'], grant.accessToken);
      expect(grant.signIn['provider'], {'id': 'tp-1', 'phone': '+2348011111001'});
      expect(grant.signIn['expires_in'], 900);
    });

    test('a grant near its expiry is replaced', () async {
      server.modeTtl = 120;
      await signIn();
      await account.grant(DriverLine.taxi);
      now = now.add(const Duration(seconds: 70));
      await account.grant(DriverLine.taxi);
      expect(server.count('POST /api/v1/driver/modes/taxi/session'), 2);
      expect(server.count('POST /api/v1/driver/auth/refresh'), 0,
          reason: 'only the mode token was running out');
    });

    test('a refused token is renewed once and the call retried', () async {
      await signIn();
      server.rejectNextAuthed = 1;
      final grant = await account.grant(DriverLine.taxi);
      expect(grant.accessToken, isNotEmpty);
      expect(server.count('POST /api/v1/driver/auth/refresh'), 1);
      expect(account.status, DriverAuthStatus.signedIn);
    });

    test('concurrent refusals share one renewal', () async {
      await signIn();
      server.rejectNextAuthed = 2;
      await Future.wait([
        account.grant(DriverLine.taxi),
        account.refreshHome(),
      ]);
      expect(server.count('POST /api/v1/driver/auth/refresh'), 1);
    });

    test('a refused renewal signs the driver out everywhere', () async {
      await signIn();
      server.rejectNextAuthed = 1;
      server.refuseRefresh = true;
      await expectLater(account.grant(DriverLine.taxi), throwsA(isA<DriverSignedOut>()));
      expect(account.status, DriverAuthStatus.signedOut);
      expect(account.error, 'Your session ended. Please sign in again.');
      expect(store.tokens, isNull);
    });

    test('an expiring driver session is renewed before the request', () async {
      await signIn();
      now = now.add(const Duration(seconds: 850));
      await account.refreshHome();
      expect(server.count('POST /api/v1/driver/auth/refresh'), 1);
      expect(account.homeError, isNull);
    });
  });

  group('modes', () {
    test('opening a mode bumps the generation and remembers it', () async {
      await signIn();
      expect(await account.enterMode(DriverLine.taxi), isTrue);
      expect(account.openMode, DriverLine.taxi);
      expect(account.modeGeneration, 1);
      await pumpEventQueue();
      expect(store.lastMode, DriverLine.taxi);
    });

    test('a mode cannot open while the driver is online in another', () async {
      server.enrollments['dispatch'] = {
        'service_line': 'dispatch',
        'label': 'Bike delivery',
        'provider_id': 'dp-1',
        'online': true,
      };
      await signIn();
      expect(await account.enterMode(DriverLine.taxi), isFalse);
      expect(account.openMode, isNull);
      expect(account.notice, contains('online in Bike delivery'));
    });

    test('an active job elsewhere blocks too, and says so', () async {
      server.enrollments['hauling'] = {
        'service_line': 'hauling',
        'label': 'Haulage',
        'provider_id': 'hp-1',
        'active_job': true,
      };
      await signIn();
      expect(await account.enterMode(DriverLine.taxi), isFalse);
      expect(account.notice, contains('on a job in Haulage'));
    });

    test('the busy mode itself can still be opened', () async {
      server.enrollments['taxi']!['online'] = true;
      await signIn();
      expect(await account.enterMode(DriverLine.taxi), isTrue);
    });

    test('a mode not joined does not open', () async {
      await signIn();
      expect(await account.enterMode(DriverLine.hauling), isFalse);
      expect(account.notice, isNotNull);
    });

    test('leaving returns to the picker with the message', () async {
      await signIn();
      await account.enterMode(DriverLine.taxi);
      account.leaveMode(message: 'Taxi could not open.');
      expect(account.openMode, DriverLine.taxi, reason: 'runs after the frame');
      await pumpEventQueue();
      expect(account.openMode, isNull);
      expect(account.notice, 'Taxi could not open.');
      expect(store.lastMode, isNull);
    });

    test('joining a mode enrolls and opens it', () async {
      await signIn();
      await account.join(DriverLine.hauling);
      expect(server.bodies.firstWhere((b) => b.containsKey('service_line')), {
        'service_line': 'hauling',
      });
      expect(account.openMode, DriverLine.hauling);
      expect(account.joining, isNull);
    });

    test('signing out ends the session and closes the mode', () async {
      await signIn();
      await account.enterMode(DriverLine.taxi);
      await account.signOut();
      expect(server.count('POST /api/v1/driver/auth/logout'), 1);
      expect(account.status, DriverAuthStatus.signedOut);
      expect(account.openMode, isNull);
      expect(account.error, isNull);
      expect(store.tokens, isNull);
    });
  });
}
