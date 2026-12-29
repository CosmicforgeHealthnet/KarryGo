import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:karryam_driver_host/karryam_driver_host.dart';

class _Host implements DriverModeHost {
  @override
  String get serviceLine => 'taxi';
  @override
  Future<ModeGrant> grant({bool renew = false}) => throw const DriverSignedOut();
  @override
  void leave({String? message}) {}
  @override
  Future<void> signOut() async {}
}

void main() {
  test('expiresWithin compares against the margin', () {
    final now = DateTime(2026, 1, 1, 12);
    final grant = ModeGrant(
      serviceLine: 'taxi',
      providerId: 'p',
      accessToken: 't',
      expiresAt: now.add(const Duration(minutes: 5)),
      signIn: const {},
    );
    expect(grant.expiresWithin(const Duration(minutes: 1), now: now), isFalse);
    expect(grant.expiresWithin(const Duration(minutes: 5), now: now), isTrue);
    expect(grant.expiresWithin(const Duration(minutes: 6), now: now), isTrue);
  });

  testWidgets('scope is found below it and absent elsewhere', (tester) async {
    final host = _Host();
    DriverModeHost? found;
    DriverModeHost? outside;
    await tester.pumpWidget(
      Column(
        textDirection: TextDirection.ltr,
        children: [
          Builder(builder: (c) {
            outside = DriverModeHostScope.maybeOf(c);
            return const SizedBox();
          }),
          DriverModeHostScope(
            host: host,
            child: Builder(builder: (c) {
              found = DriverModeHostScope.maybeOf(c);
              return const SizedBox();
            }),
          ),
        ],
      ),
    );
    expect(found, same(host));
    expect(outside, isNull);
  });
}
