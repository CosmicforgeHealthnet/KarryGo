import 'package:customer/features/hauling/data/places_api.dart';
import 'package:customer/features/mock/customer_mock_backend.dart';
import 'package:customer/features/mock/customer_mock_scope.dart';
import 'package:customer/features/profile/ui/saved_locations/saved_location_map_picker_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'a new map location can be confirmed without a hidden tap requirement',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      final backend = CustomerMockBackend();
      addTearDown(backend.dispose);
      SavedLocationPickResult? result;
      await tester.pumpWidget(
        CustomerMockScope(
          backend: backend,
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () async {
                    result = await Navigator.of(context)
                        .push<SavedLocationPickResult>(
                          MaterialPageRoute(
                            builder: (_) => const SavedLocationMapPickerScreen(
                              placesApi: PlacesApi(apiKey: ''),
                            ),
                          ),
                        );
                  },
                  child: const Text('Choose address'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Choose address'));
      await tester.pumpAndSettle();
      expect(find.text('Move the map to place the pin.'), findsOneWidget);
      expect(find.bySemanticsLabel('Selected location pin'), findsOneWidget);
      await tester.tap(find.text('Use this location'));
      await tester.pumpAndSettle();
      expect(find.text('Add the street address'), findsOneWidget);
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.enterText(find.byType(TextFormField), '6.5244, 3.3792');
      await tester.tap(find.text('Use address'));
      await tester.pumpAndSettle();
      expect(find.text('Enter a street address.'), findsOneWidget);
      await tester.enterText(
        find.byType(TextFormField),
        '12 Test Street, Lagos',
      );
      await tester.tap(find.text('Use address'));
      await tester.pumpAndSettle();
      expect(result, isNotNull);
      expect(result!.latitude, 6.5244);
      expect(result!.longitude, 3.3792);
      // Booking receives a readable address even without the lookup service.
      expect(result!.address, '12 Test Street, Lagos');
      expect(tester.takeException(), isNull);
    },
  );
}
