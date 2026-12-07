import 'dart:convert';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:customer/features/auth/data/customer_auth_api.dart';
import 'package:customer/features/auth/models/customer_auth_models.dart';
import 'package:customer/features/home/ui/widgets/home_personal_section.dart';
import 'package:customer/features/wallet/data/wallet_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets('saved destination and Manage have separate actions', (
    tester,
  ) async {
    const place = SavedLocation(
      id: 'work',
      title: 'Work',
      address: '26 Admiralty Way, Lagos',
      latitude: 6.4474,
      longitude: 3.4723,
      description: '',
    );
    final config = ApiCoreConfig(baseUrl: 'https://example.test');
    final client = MockClient(
      (_) async => http.Response(
        jsonEncode({
          'success': true,
          'data': {'currency': 'NGN', 'available_kobo': 120000},
        }),
        200,
      ),
    );
    SavedLocation? selected;
    var managed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: HomePersonalSection(
              authApi: CustomerAuthApi(config: config, client: client),
              walletApi: WalletApi(config: config, client: client),
              token: 'test-session',
              places: Future.value([place]),
              onPlaces: () => managed++,
              onPlaceSelected: (value) => selected = value,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Work'));
    expect(selected, same(place));
    expect(managed, 0);
    await tester.tap(find.text('Manage'));
    expect(managed, 1);
    expect(tester.takeException(), isNull);
  });
}
