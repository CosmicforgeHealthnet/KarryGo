import 'dart:convert';
import 'package:customer/features/commerce/models/storefront.dart';
import 'package:customer/features/commerce/state/commerce_controller.dart';
import 'package:customer/features/commerce/ui/cart_screen.dart';
import 'package:customer/features/commerce/ui/commerce_scope.dart';
import 'package:customer/features/auth/data/customer_auth_api.dart';
import 'package:customer/features/hauling/data/places_api.dart';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'commerce_fixes_test.dart' as fixture;

void main() {
  testWidgets(
    'cart replaces an old destination with the selected saved GPS address',
    (tester) async {
      final requests = <http.Request>[];
      var changed = false;
      final controller = await fixture.buildController((request) {
        if (request.url.path.endsWith('/delivery-address')) {
          expect(jsonDecode(request.body)['address_ref'], 'current-gps');
          changed = true;
          return fixture.ok({
            ...fixture.cartJson(),
            'version': 2,
            'delivery_address': {
              'source_address_ref': 'current-gps',
              'title': 'Current location',
              'address': '12 Market Road, Ibadan',
            },
          });
        }
        if (request.url.path.endsWith('/carts'))
          return fixture.ok(fixture.cartJson());
        return null;
      }, requests);
      addTearDown(controller.dispose);
      await controller.openCart(CommerceDomain.shop);
      controller.setLocation(
        const BrowseLocation(
          latitude: 7.4,
          longitude: 3.9,
          label: '12 Market Road, Ibadan',
          savedLocationId: 'current-gps',
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: CartScreen(
            domain: CommerceDomain.shop,
            scope: CommerceScope(
              controller: controller,
              authApi: CustomerAuthApi(
                config: const ApiCoreConfig(
                  baseUrl: 'https://api.test/api/v1/customer',
                ),
              ),
              placesApi: const PlacesApi(apiKey: ''),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(changed, isTrue);
      expect(
        controller.cart(CommerceDomain.shop)!.deliveryAddress!.sourceAddressRef,
        'current-gps',
      );
    },
  );
}
