import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:customer/features/dispatch/ui/widgets/delivery_tracking_card.dart';
import 'package:customer/features/hauling/models/hauling_models.dart';

void main() {
  testWidgets(
    'small tracking card names both stops without fabricated rider rating or ETA',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: DeliveryTrackingCard(
                  provider: ProviderSnapshot(
                    id: 'rider',
                    firstName: 'David',
                    lastName: 'Micheal',
                    phone: '',
                    rating: 0,
                    totalTrips: 2,
                  ),
                  avatarUrl: null,
                  imageHeaders: {},
                  pickup: '12 Market Road, Zongon Daji',
                  dropoff:
                      'Main entrance, a long delivery address with detailed instructions',
                  inDelivery: false,
                  fareKobo: 108250,
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('PICKUP'), findsOneWidget);
      expect(find.text('DROP-OFF'), findsOneWidget);
      expect(find.text('DM'), findsOneWidget);
      expect(find.textContaining('0.0'), findsNothing);
      expect(find.textContaining('min'), findsNothing);
    },
  );
}
