import 'package:dispatch_provider/core/theme/theme_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:karryam_driver/app/driver_app.dart';
import 'package:karryam_driver/features/account/data/driver_session_store.dart';
import 'package:karryam_driver/features/account/state/driver_account_controller.dart';

import 'support/fake_driver_server.dart';

void main() {
  late FakeDriverServer server;
  late DriverAccountController account;

  setUp(() {
    server = FakeDriverServer();
    account = DriverAccountController(api: server.api(), store: MemoryDriverSessionStore());
  });

  tearDown(() => account.dispose());

  Future<void> pumpApp(WidgetTester tester) async {
    // A phone screen (411 x 891 logical pixels), like the test device.
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(DriverApp(dispatchTheme: ThemeController(), account: account));
    await tester.runAsync(account.initialize);
    await tester.pumpAndSettle();
  }

  testWidgets('sign in with a code and land on the mode picker', (tester) async {
    await pumpApp(tester);
    expect(find.byKey(const Key('sign-in-field')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('sign-in-field')), '08011111001');
    await tester.tap(find.byKey(const Key('sign-in-submit')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('code-field')), findsOneWidget);
    expect(find.text('Development code: 123456'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('code-field')), '123456');
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('service-taxi')), findsOneWidget);
    expect(find.byKey(const Key('join-dispatch')), findsOneWidget);
    expect(find.byKey(const Key('join-hauling')), findsOneWidget);
    expect(find.byKey(const Key('wallet-card')), findsOneWidget);
  });

  testWidgets('a mode that is busy elsewhere shows why it did not open', (tester) async {
    server.enrollments['dispatch'] = {
      'service_line': 'dispatch',
      'label': 'Bike delivery',
      'provider_id': 'dp-1',
      'online': true,
    };
    await pumpApp(tester);
    await tester.runAsync(() async {
      await account.start('08011111001');
      await account.verify('123456');
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('service-taxi')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pumpAndSettle();

    expect(account.openMode, isNull);
    expect(find.byKey(const Key('home-notice')), findsOneWidget);
    expect(find.textContaining('online in Bike delivery'), findsOneWidget);
  });
}
