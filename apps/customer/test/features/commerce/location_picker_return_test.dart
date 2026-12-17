import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:customer/features/auth/data/customer_auth_api.dart';
import 'package:customer/features/commerce/ui/commerce_scope.dart';
import 'package:customer/features/commerce/ui/location_picker_sheet.dart';
import 'package:customer/features/hauling/data/places_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'commerce_fixes_test.dart' as fixture;

void main() {
  testWidgets(
    'returning without saving refreshes the address sheet without an async setState error',
    (tester) async {
      final requests = <http.Request>[];
      final controller = await fixture.buildController((_) => null, requests);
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
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showLocationPicker(context, scope),
                child: const Text('Select delivery address'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Select delivery address'));
      await tester.pumpAndSettle();
      expect(find.text('No saved addresses yet.'), findsOneWidget);
      await tester.tap(find.text('Add a new address'));
      await tester.pumpAndSettle();
      expect(find.text('Somewhere you know.'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Deliver to'), findsOneWidget);
      expect(find.text('No saved addresses yet.'), findsOneWidget);
    },
  );
}
