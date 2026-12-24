import 'package:customer/features/commerce/ui/product_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (width, scale) in const [
    (390.0, 1.0),
    (320.0, 1.0),
    (320.0, 1.4),
  ]) {
    testWidgets('add bar fits a large total at $width wide, text x$scale', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width * 3, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: Size(width, 800),
              textScaler: TextScaler.linear(scale),
            ),
            child: Scaffold(
              bottomNavigationBar: ProductAddBar(
                label: 'Add to cart',
                total: '₦15,000,000',
                quantity: 12,
                max: 99,
                onQuantity: (_) {},
                busy: false,
                onAdd: () async => true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.textContaining('₦15,000,000'), findsOneWidget);
      expect(find.bySemanticsLabel('More'), findsOneWidget);
    });
  }

  testWidgets('details card handles short and very long values', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(960, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: EdgeInsets.all(20),
            child: ProductFacts([
              (Icons.straighten_rounded, 'Size', 'Regular'),
              (
                Icons.ac_unit_rounded,
                'Storage',
                'Keep frozen below minus eighteen degrees and never refreeze once thawed',
              ),
              (Icons.shopping_basket_outlined, 'Limit', 'Up to 5 per order'),
            ]),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Regular'), findsOneWidget);
  });
}
