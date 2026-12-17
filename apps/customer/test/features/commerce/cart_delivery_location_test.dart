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
    'email customer must add a real delivery contact before checkout',
    (tester) async {
      final requests = <http.Request>[];
      final items = [
        {
          'id': 'line-1',
          'branch_id': 'branch-1',
          'display_name': 'Rice',
          'quantity': 1,
          'unit_price_minor_snapshot': 350000,
        },
      ];
      final controller = await fixture.buildController(
        (request) {
          if (request.url.path.endsWith('/receiver')) {
            final body = jsonDecode(request.body);
            return fixture.ok({
              ...fixture.cartJson(items: items),
              'version': 2,
              'receiver': {'name': body['name'], 'phone': body['phone']},
            });
          }
          if (request.url.path.endsWith('/carts'))
            return fixture.ok(fixture.cartJson(items: items));
          return null;
        },
        requests,
        phone: '',
      );
      addTearDown(controller.dispose);
      await controller.openCart(CommerceDomain.shop);
      await controller.beginCheckout(CommerceDomain.shop);
      expect(requests.any((r) => r.url.path.contains('/checkout')), isFalse);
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
      expect(find.text('Add delivery contact'), findsOneWidget);
      await tester.tap(find.text('Add delivery contact'));
      await tester.pumpAndSettle();
      expect(find.text('Your delivery phone number'), findsOneWidget);
      final save = find.widgetWithText(FilledButton, 'Save');
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      await tester.enterText(find.byType(TextField).at(0), 'David');
      await tester.enterText(find.byType(TextField).at(1), '08012345678');
      await tester.pump();
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
      tester.testTextInput.hide();
      await tester.pump();
      await tester.tap(save);
      await tester.pumpAndSettle();
      final contactRequest = requests.singleWhere(
        (r) => r.url.path.endsWith('/receiver'),
      );
      expect(jsonDecode(contactRequest.body), {
        'name': 'David',
        'phone': '08012345678',
      });
      expect(
        controller.cart(CommerceDomain.shop)!.receiver!.phone,
        '08012345678',
      );
      expect(find.text('Checkout'), findsOneWidget);
    },
  );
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
