import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:customer/core/cosmicforge_logistics_app_theme.dart';
import 'package:customer/features/auth/data/customer_auth_api.dart';
import 'package:customer/features/home/ui/widgets/home_personal_section.dart';
import 'package:customer/features/mock/customer_mock_backend.dart';
import 'package:customer/features/wallet/data/wallet_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('wallet eye matches visibility and hides the amount', (
    tester,
  ) async {
    final backend = CustomerMockBackend()..latency = Duration.zero;
    addTearDown(backend.dispose);
    ApiCoreConfig config(String service) =>
        ApiCoreConfig(baseUrl: 'https://mock.invalid/api/v1/$service');
    await tester.pumpWidget(
      MaterialApp(
        theme: buildCosmicforgeLogisticsAppTheme(),
        home: Scaffold(
          body: HomePersonalSection(
            authApi: CustomerAuthApi(
              config: config('customer'),
              client: backend.client('customer'),
            ),
            walletApi: WalletApi(
              config: config('wallet'),
              client: backend.client('wallet'),
            ),
            token: 'mock-access-token',
            places: Future.value([]),
            showPlaces: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('75,000'), findsOneWidget);
    expect(find.byIcon(Icons.visibility_outlined), findsOneWidget);
    await tester.tap(find.byTooltip('Hide balance'));
    await tester.pumpAndSettle();
    expect(find.textContaining('75,000'), findsNothing);
    expect(find.byIcon(Icons.visibility_off_outlined), findsOneWidget);
    await tester.tap(find.byTooltip('Show balance'));
    await tester.pumpAndSettle();
    expect(find.textContaining('75,000'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
