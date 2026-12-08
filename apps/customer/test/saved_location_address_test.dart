import 'package:customer/features/profile/ui/saved_locations/saved_location_map_picker_screen.dart';
import 'dart:convert';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:customer/features/auth/data/customer_auth_api.dart';
import 'package:customer/features/auth/models/customer_auth_models.dart';
import 'package:customer/features/hauling/data/places_api.dart';
import 'package:customer/features/profile/ui/saved_locations/saved_location_form_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  Future<void> openForm(
    WidgetTester tester,
    List<http.Request> requests, {
    SavedLocation? existing,
    SavedLocationPickResult? initialLocation,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SavedLocationFormScreen(
          session: CustomerSession(
            accessToken: 'test-access',
            refreshToken: 'test-refresh',
            expiresAt: DateTime.now().add(const Duration(hours: 1)),
            customer: const CustomerProfile(
              id: 'customer-test',
              phone: '+2348000000000',
              onboardingStatus: 'complete',
            ),
          ),
          api: CustomerAuthApi(
            config: const ApiCoreConfig(
              baseUrl: 'https://api.test/api/v1/customer',
            ),
            client: MockClient((request) async {
              requests.add(request);
              return http.Response(
                jsonEncode({
                  'success': true,
                  'data': {
                    'id': 'saved-test',
                    ...jsonDecode(request.body) as Map<String, dynamic>,
                  },
                }),
                200,
              );
            }),
          ),
          placesApi: const PlacesApi(apiKey: ''),
          existing: existing,
          initialLocation: initialLocation,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'confirmed current address saves the real GPS pin as a new place',
    (tester) async {
      final requests = <http.Request>[];
      await openForm(
        tester,
        requests,
        initialLocation: const SavedLocationPickResult(
          address: '12 Market Road, Ibadan',
          latitude: 7.401,
          longitude: 3.901,
        ),
      );
      expect(find.text('Confirm delivery address'), findsOneWidget);
      final save = find.widgetWithText(FilledButton, 'Save place');
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(requests, hasLength(1));
      expect(requests.single.method, 'POST');
      final body = jsonDecode(requests.single.body);
      expect(body['latitude'], 7.401);
      expect(body['longitude'], 3.901);
      expect(body['address'], '12 Market Road, Ibadan');
    },
  );

  testWidgets(
    'coordinate-only saved place needs a street address and keeps its pin',
    (tester) async {
      final requests = <http.Request>[];
      await openForm(
        tester,
        requests,
        existing: const SavedLocation(
          id: 'saved-test',
          title: 'Test delivery',
          address: '6.52440, 3.37920',
          latitude: 6.5244,
          longitude: 3.3792,
          description: '',
        ),
      );
      final save = find.widgetWithText(FilledButton, 'Save changes');
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      expect(find.text('6.52440, 3.37920'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('Street address'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      final address = find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.hintText == 'House number, street and area',
      );
      await tester.ensureVisible(address);
      await tester.enterText(address, '23');
      await tester.pump();
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      await tester.enterText(address, '12 Test Street, Lagos');
      await tester.pump();
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
      tester.testTextInput.hide();
      await tester.pump();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(requests, hasLength(1));
      expect(requests.single.method, 'PUT');
      final body = jsonDecode(requests.single.body);
      expect(body, containsPair('address', '12 Test Street, Lagos'));
      expect(body, containsPair('latitude', 6.5244));
      expect(body, containsPair('longitude', 3.3792));
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'street text alone cannot save a new place without a routing pin',
    (tester) async {
      final requests = <http.Request>[];
      await openForm(tester, requests);
      await tester.enterText(
        find.widgetWithText(TextField, 'Home, work or your favourite stop'),
        'Test delivery',
      );
      await tester.scrollUntilVisible(
        find.text('Street address'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      final address = find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.hintText == 'House number, street and area',
      );
      await tester.ensureVisible(address);
      await tester.enterText(address, '12 Test Street, Lagos');
      await tester.pump();
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Save place'),
            )
            .onPressed,
        isNull,
      );
      expect(requests, isEmpty);
    },
  );
}
