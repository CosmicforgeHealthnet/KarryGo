import 'package:customer/core/cosmicforge_logistics_app_theme.dart';
import 'package:customer/features/dispatch/ui/widgets/delivery_tracking_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _card(ThemeData theme) => MaterialApp(
  theme: theme,
  home: const Scaffold(
    body: DeliveryTrackingCard(
      provider: null,
      avatarUrl: null,
      imageHeaders: {},
      pickup: 'Demo pickup point',
      dropoff: 'Demo drop-off point',
      inDelivery: false,
      fareKobo: 108250,
    ),
  ),
);

Color _cardColor(WidgetTester tester) =>
    (tester.widget<Container>(find.byType(Container).first).decoration!
            as BoxDecoration)
        .color!;

Color _textColor(WidgetTester tester, String text) =>
    tester.widget<Text>(find.text(text)).style!.color!;

void main() {
  testWidgets(
    'delivery tracking card is dark with readable text in dark mode',
    (tester) async {
      await tester.pumpWidget(_card(buildCustomerDarkTheme()));

      expect(_cardColor(tester).computeLuminance(), lessThan(.1));
      expect(
        _textColor(tester, 'Demo pickup point').computeLuminance(),
        greaterThan(.6),
      );
      expect(
        _textColor(tester, 'Delivery fee').computeLuminance(),
        greaterThan(.4),
      );
    },
  );

  testWidgets('delivery tracking card keeps its light colours in light mode', (
    tester,
  ) async {
    await tester.pumpWidget(_card(ThemeData.light()));

    expect(_cardColor(tester), Colors.white);
    expect(_textColor(tester, 'Demo pickup point'), const Color(0xFF102D39));
  });
}
