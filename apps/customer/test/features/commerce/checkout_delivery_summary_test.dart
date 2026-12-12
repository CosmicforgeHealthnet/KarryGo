import 'package:customer/features/commerce/models/checkout.dart';
import 'package:customer/features/commerce/ui/widgets/checkout_delivery_summary.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> show(
    WidgetTester tester,
    List<Map<String, dynamic>> data,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CheckoutDeliverySummary(
            missions: data.map(PlanMission.fromJson).toList(),
          ),
        ),
      ),
    );
  }

  testWidgets('vendor quote clearly identifies shop delivery', (tester) async {
    await show(tester, [
      {'authority': 'VENDOR_OWN_DELIVERY', 'service': 'VENDOR_OWN_DELIVERY'},
    ]);
    expect(find.text('Delivered by the shop'), findsOneWidget);
    expect(find.textContaining('own delivery person'), findsOneWidget);
    expect(find.text('Delivered by KarryGo'), findsNothing);
  });
  testWidgets('platform quote identifies KarryGo and pickup at shop', (
    tester,
  ) async {
    await show(tester, [
      {'authority': 'PLATFORM_LOGISTICS', 'service': 'DISPATCH'},
    ]);
    expect(find.text('Delivered by KarryGo'), findsOneWidget);
    expect(find.textContaining('collects from the shop'), findsOneWidget);
  });
  testWidgets('mixed basket identifies both providers', (tester) async {
    await show(tester, [
      {'authority': 'VENDOR_OWN_DELIVERY', 'service': 'VENDOR_OWN_DELIVERY'},
      {'authority': 'PLATFORM_LOGISTICS', 'service': 'DISPATCH'},
    ]);
    expect(find.text('Delivered by shops and KarryGo'), findsOneWidget);
  });
  testWidgets(
    'missing provider is never presented as confirmed KarryGo delivery',
    (tester) async {
      await show(tester, []);
      expect(find.text('Delivery provider not confirmed'), findsOneWidget);
    },
  );
}
