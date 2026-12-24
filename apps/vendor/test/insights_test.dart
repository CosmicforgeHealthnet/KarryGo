import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vendor/core/contracts/vendor_contract.dart';
import 'package:vendor/core/theme/vendor_theme.dart';
import 'package:vendor/features/finance/state/finance_workspace_controller.dart';
import 'package:vendor/features/finance/ui/insights_screen.dart';

import 'finance_test.dart' show FinanceTransport, financeApp;

void main() {
  List<JsonObject> earnings() {
    final now = DateTime.now();
    return [
      for (var i = 0; i < 12; i++)
        {
          'vendor_order_id': 'cvo_$i',
          'created_at': now
              .subtract(Duration(hours: i * 9))
              .toUtc()
              .toIso8601String(),
          'sales_minor': 250000 + i * 10000,
          'earned_minor': 220000 + i * 9000,
          'commission_minor': 30000,
        },
    ];
  }

  for (final (width, scale) in const [(390.0, 1.0), (320.0, 1.3)]) {
    testWidgets('Insights lays out at $width wide, text x$scale', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width * 3, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final app = (await tester.runAsync(
        () => financeApp(FinanceTransport()),
      ))!;
      addTearDown(app.dispose);
      final c = FinanceWorkspaceController(app);
      addTearDown(c.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: vendorTheme(),
          home: MediaQuery(
            data: MediaQueryData(
              size: Size(width, 800),
              textScaler: TextScaler.linear(scale),
            ),
            child: InsightsScreen(
              controller: c,
              earnings: earnings(),
              show: true,
              sample: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Sales'), findsOneWidget);
      expect(find.text('Busiest hours'), findsOneWidget);
      await tester.tap(find.text('30 days'));
      await tester.pumpAndSettle();
      await tester.dragUntilVisible(
        find.text('Busiest days'),
        find.byType(ListView).first,
        const Offset(0, -300),
      );
      expect(find.text('Busiest days'), findsOneWidget);
      await tester.tap(find.text('Today'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
