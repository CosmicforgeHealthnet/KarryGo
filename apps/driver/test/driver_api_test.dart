import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:karryam_driver/features/account/models/driver_models.dart';

import 'support/fake_driver_server.dart';

void main() {
  test('verify returns tokens and the driver with their services', () async {
    final server = FakeDriverServer(clock: () => DateTime.utc(2026, 12, 29));
    final api = server.api();
    final result = await api.verify(phone: '08011111001', challengeId: 'ch-1', code: '123456');
    expect(server.bodies.last, {'phone': '08011111001', 'challenge_id': 'ch-1', 'otp': '123456'});
    expect(result.tokens.accessToken, 'access-1');
    expect(result.tokens.expiresAt, DateTime.utc(2026, 12, 29, 0, 15));
    expect(result.home.enrollments.single.line, DriverLine.taxi);
    expect(result.home.canJoin.map((o) => o.line), [DriverLine.dispatch, DriverLine.hauling]);
  });

  test('services from a newer server that this app does not know are skipped', () {
    final home = DriverHome.fromJson({
      'driver': {'id': 'd-1'},
      'enrollments': [
        {'service_line': 'taxi', 'provider_id': 'tp-1'},
        {'service_line': 'ferry', 'provider_id': 'fp-1'},
      ],
      'can_join': [
        {'service_line': 'ferry'},
      ],
    });
    expect(home.enrollments.map((e) => e.line), [DriverLine.taxi]);
    expect(home.enrollments.single.label, 'Taxi');
    expect(home.canJoin, isEmpty);
  });

  test('a refused call is an ApiException with the status', () async {
    final server = FakeDriverServer();
    await expectLater(
      server.api().me('wrong-token'),
      throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 401)),
    );
  });

  test('saved tokens survive a round trip and bad ones are dropped', () {
    final tokens = DriverTokens(
      accessToken: 'a',
      refreshToken: 'r',
      expiresAt: DateTime.utc(2026, 12, 29, 10),
    );
    final back = DriverTokens.fromStorage(tokens.toStorage())!;
    expect(back.refreshToken, 'r');
    expect(back.expiresAt, tokens.expiresAt);
    expect(DriverTokens.fromStorage({'access_token': 'a', 'refresh_token': ''}), isNull);
  });
}
