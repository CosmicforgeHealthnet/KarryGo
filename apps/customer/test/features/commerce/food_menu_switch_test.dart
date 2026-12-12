import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:customer/features/auth/data/customer_auth_api.dart';
import 'package:customer/features/commerce/models/storefront.dart';
import 'package:customer/features/commerce/ui/commerce_scope.dart';
import 'package:customer/features/commerce/ui/food_store_screen.dart';
import 'package:customer/features/hauling/data/places_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'commerce_fixes_test.dart' as fixture;

void main() {
  testWidgets(
    'opening a store skips an empty category to show its populated menu',
    (tester) async {
      final requests = <http.Request>[];
      final controller = await fixture.buildController((request) {
        if (!request.url.path.endsWith('/catalogue')) return null;
        final restaurant =
            request.url.queryParameters['capability'] == 'RESTAURANT';
        return fixture.ok({
          'menus': [
            if (restaurant)
              {
                'ref': 'menu-1',
                'name': 'Lunch',
                'sections': [
                  {
                    'ref': 'section-1',
                    'name': 'Meals',
                    'items': [
                      {
                        'ref': 'item-1',
                        'name': 'Regression Jollof',
                        'price': {
                          'effective_unit_price_minor': 350000,
                          'currency': 'NGN',
                        },
                        'sellability': {'sellable': true},
                      },
                    ],
                  },
                ],
              },
          ],
        });
      }, requests);
      addTearDown(controller.dispose);
      final scope = CommerceScope(
        controller: controller,
        authApi: CustomerAuthApi(
          config: const ApiCoreConfig(
            baseUrl: 'https://api.test/api/v1/customer',
          ),
        ),
        placesApi: const PlacesApi(apiKey: ''),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: FoodStoreScreen(
            scope: scope,
            storefront: Storefront.fromJson({
              'branch_id': 'branch-1',
              'brand_name': 'Test kitchen',
              'capabilities': ['FAST_FOOD', 'RESTAURANT'],
              'is_open': true,
              'accepting_orders': true,
            }),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        requests
            .where((r) => r.url.path.endsWith('/catalogue'))
            .map((r) => r.url.queryParameters['capability']),
        ['FAST_FOOD', 'RESTAURANT'],
      );
      expect(find.text('Regression Jollof'), findsOneWidget);
      expect(find.text('Nothing on the menu right now'), findsNothing);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Fast food'));
      await tester.pumpAndSettle();
      expect(find.text('Nothing on the menu right now'), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Restaurant menu'));
      await tester.pumpAndSettle();
      expect(find.text('Regression Jollof'), findsOneWidget);
    },
  );
}
