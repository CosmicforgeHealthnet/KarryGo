import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vendor/core/theme/vendor_theme.dart';
import 'package:vendor/features/delivery/ui/rider_workspace_screen.dart';
import 'finance_test.dart' show financeApp;
import 'order_support_test.dart' show SupportRuntime;
import 'dashboard_test.dart' show flush;
import 'rider_delivery_test.dart' show RiderTransport;

void main() {
  testWidgets('a rider opens "Your name" from Account without an error', (
    tester,
  ) async {
    final app = (await tester.runAsync(() => financeApp(RiderTransport())))!;
    addTearDown(app.dispose);
    final runtime = SupportRuntime(app);
    await tester.pumpWidget(
      MaterialApp(
        theme: vendorTheme(),
        home: RiderWorkspaceScreen(runtime: runtime, onSignOut: () async {}),
      ),
    );
    await flush(tester);
    await tester.tap(find.text('Account'));
    await flush(tester);
    await tester.tap(find.text('Add your name'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Full name'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
