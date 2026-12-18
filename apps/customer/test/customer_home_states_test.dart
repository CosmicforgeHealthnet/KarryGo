import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:customer/core/cosmicforge_logistics_app_theme.dart';
import 'package:customer/features/auth/data/customer_auth_api.dart';
import 'package:customer/features/auth/data/customer_session_store.dart';
import 'package:customer/features/auth/state/customer_auth_controller.dart';
import 'package:customer/features/commerce/data/commerce_api.dart';
import 'package:customer/features/commerce/state/commerce_controller.dart';
import 'package:customer/features/commerce/ui/commerce_scope.dart';
import 'package:customer/features/home/ui/widgets/customer_home_content.dart';
import 'package:customer/features/home/ui/widgets/home_commerce_section.dart';
import 'package:customer/features/media/data/media_file_api.dart';
import 'package:customer/features/mock/customer_mock_backend.dart';
import 'package:customer/features/mock/customer_mock_scope.dart';
import 'package:customer/features/wallet/data/wallet_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final scenario in ['empty', 'offline', 'loading']) {
    testWidgets('Home handles $scenario without invented content', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final backend = CustomerMockBackend()..latency = Duration.zero;
      ApiCoreConfig config(String service) =>
          ApiCoreConfig(baseUrl: 'https://mock.invalid/api/v1/$service');
      final auth = CustomerAuthApi(
        config: config('customer'),
        client: backend.client('customer'),
      );
      final store = MemoryCustomerSessionStore();
      final controller = CustomerAuthController(
        api: auth,
        sessionStore: store,
        isMock: true,
        mediaUploadService: MockMediaUploadService(
          api: MediaFileApi(config: config('customer'), sessionStore: store),
          backend: backend,
        ),
      );
      await tester.runAsync(() async {
        await controller.completeOnboarding();
        await controller.startAuth(
          type: CustomerAuthIdentifierType.email,
          value: 'ada@example.com',
        );
        await controller.verifyOtp('123456');
        controller.completeProfileDetails(firstName: 'Ada', lastName: 'Okafor');
        controller.completePhotoUpload();
        await controller.finishProfileSetup();
        controller.completeSetup();
      });
      final commerce = CommerceController(
        api: CommerceApi(
          config: config('commerce'),
          client: backend.client('commerce'),
        ),
        savedLocationsLoader: () => auth.getSavedLocations(
          accessToken: controller.state.session!.accessToken,
        ),
        authController: controller,
        walletApi: WalletApi(
          config: config('wallet'),
          client: backend.client('wallet'),
        ),
      );
      final scope = CommerceScope(
        controller: commerce,
        authApi: auth,
        placesApi: const MockPlacesApi(),
      );
      backend.empty = scenario == 'empty';
      backend.offline = scenario == 'offline';
      backend.latency = scenario == 'loading'
          ? const Duration(seconds: 1)
          : Duration.zero;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildCosmicforgeLogisticsAppTheme(),
          home: Scaffold(
            body: CustomerHomeContent(
              firstName: 'Ada',
              onServiceTap: (_) {},
              commerceSection: HomeCommerceSection(scope: scope),
            ),
          ),
        ),
      );
      if (scenario == 'loading') {
        await tester.pump();
        expect(find.byType(CircularProgressIndicator), findsWidgets);
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
      }
      await tester.pumpAndSettle();
      if (scenario == 'empty') {
        expect(commerce.orders, isEmpty);
        expect(
          find.text('Your completed orders will appear here.'),
          findsOneWidget,
        );
        expect(find.text('No products to recommend yet.'), findsOneWidget);
        expect(find.text('Jollof Rice & Chicken'), findsNothing);
      } else if (scenario == 'offline') {
        expect(find.text('Could not load order history.'), findsOneWidget);
        final message = find.text('Could not load recommendations.');
        await tester.scrollUntilVisible(
          message,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(message, findsOneWidget);
        backend.offline = false;
        await tester.ensureVisible(message);
        final row = find
            .ancestor(of: message, matching: find.byType(Row))
            .first;
        final retry = find.descendant(of: row, matching: find.text('Retry'));
        await tester.ensureVisible(retry);
        await tester.pumpAndSettle();
        await tester.tap(retry);
        await tester.pumpAndSettle();
        expect(find.text('Could not load recommendations.'), findsNothing);
        expect(commerce.orders, isNotEmpty);
      } else {
        expect(commerce.orders, isNotEmpty);
        expect(find.text('Loading orders...'), findsNothing);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      commerce.dispose();
      controller.dispose();
      backend.dispose();
    });
  }
}
