import 'package:vendor/features/dashboard/ui/vendor_tab_bar.dart';
import 'package:vendor/features/catalogue/ui/catalogue_editor.dart';
import 'package:vendor/features/dashboard/ui/home_v2.dart';
import 'package:vendor/features/catalogue/ui/catalogue_screen.dart';
import 'support/mock_vendor_runtime.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/mock/mock_vendor_client.dart';
import 'support/mock/mock_onboarding_store.dart';
import 'support/mock/mock_dashboard_data.dart';
import 'package:vendor/app/data/vendor_preferences.dart';
import 'package:vendor/app/vendor_runtime.dart';
import 'package:vendor/core/theme/vendor_theme.dart';
import 'package:vendor/features/dashboard/state/dashboard_controller.dart';
import 'package:vendor/features/dashboard/ui/vendor_dashboard_screen.dart';
import 'package:vendor/features/dashboard/ui/vendor_workspace_screen.dart';
import 'package:vendor/features/orders/ui/order_detail_screen.dart';

Future<VendorRuntime> dashboardRuntime({
  MockDashboardScenario scenario = MockDashboardScenario.populated,
  bool activated = true,
}) async {
  final r =
      MockVendorRuntime(
          preferences: VendorPreferences(inMemory: true),
          mockLatency: Duration.zero,
        )
        ..scenario = MockAuthScenario.singleVendor
        ..onboardingScenario = activated
            ? MockOnboardingScenario.activated
            : MockOnboardingScenario.draft
        ..dashboardScenario = scenario;
  await r.initialize();
  await r.start('owner@example.com', email: true);
  await r.verify(MockVendorClient.code);
  return r;
}

Future<void> flush(WidgetTester tester) async {
  for (var i = 0; i < 25; i++) {
    await tester.pump(const Duration(milliseconds: 10));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1)),
    );
  }
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Add food saves from one form without extra catalogue screens', (
    tester,
  ) async {
    final r = (await tester.runAsync(dashboardRuntime))!;
    addTearDown(r.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: vendorTheme(),
        home: VendorWorkspaceScreen(runtime: r, onSettings: () {}),
      ),
    );
    await flush(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(VendorTabBar),
        matching: find.text('Menu'),
      ),
    );
    await flush(tester);
    // The Menu screen's header Add pill opens the one-form food editor.
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await flush(tester);
    expect(find.byType(CatalogueEditor), findsOneWidget);
    expect(find.byType(CatalogueScreen), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Add food'), findsOneWidget);
    expect(find.text('Make it yours.'), findsNothing);
    await tester.enterText(find.byType(TextFormField).at(0), 'Test lunch');
    await tester.enterText(find.byType(TextFormField).at(2), '100');
    await flush(tester);
    final save = find.widgetWithText(FilledButton, 'Add food');
    expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
    await tester.ensureVisible(save);
    await tester.tap(save);
    await flush(tester);
    expect(find.byType(CatalogueEditor), findsNothing);
    expect(find.text('Food added to your menu'), findsOneWidget);

    expect(tester.takeException(), isNull);
  });

  test('wallet money preserves integer minor units', () {
    expect(dashboardMoney(28465000, 'NGN'), 'NGN 284,650.00');
    expect(dashboardMoney(-125, 'NGN'), '-NGN 1.25');
    expect(dashboardMoney(null, 'NGN'), 'Unavailable');
  });
  test('branch scope changes the order queue and clears catalogue', () async {
    final r = await dashboardRuntime();
    addTearDown(r.dispose);
    final c = DashboardController(r.backend);
    addTearDown(c.dispose);
    await c.load();
    expect(c.errors, isEmpty);
    expect(c.wallet['available_kobo'], 28465000);
    expect(c.branches, hasLength(2));
    expect(c.orders.every((o) => o['branch_id'] == 'mock-branch'), isTrue);
    await c.loadCatalogue();
    expect(c.menus, hasLength(1));
    expect(c.products, hasLength(1));
    await c.selectBranch('mock-branch-east');
    expect(c.orders.every((o) => o['branch_id'] == 'mock-branch-east'), isTrue);
    expect(c.menus, isEmpty);
    expect(c.catalogueLoaded, isFalse);
    await c.selectBranch('foreign-branch');
    expect(c.branchId, 'mock-branch-east');
  });
  for (final scenario in [
    MockDashboardScenario.empty,
    MockDashboardScenario.restricted,
    MockDashboardScenario.unavailable,
  ]) {
    test(
      '${scenario.name} keeps independent dashboard resource states',
      () async {
        final r = await dashboardRuntime(scenario: scenario);
        addTearDown(r.dispose);
        final c = DashboardController(r.backend);
        addTearDown(c.dispose);
        await c.load();
        if (scenario == MockDashboardScenario.empty) {
          expect(c.orders, isEmpty);
          expect(c.wallet['available_kobo'], 0);
        } else if (scenario == MockDashboardScenario.restricted) {
          expect(c.errors['wallet'], isNotNull);
          expect(c.wallet, isEmpty);
          expect(c.orders, isNotEmpty);
        } else {
          expect(c.errors['orders'], isNotNull);
          expect(c.orders, isEmpty);
          expect(c.wallet, isNotEmpty);
        }
      },
    );
  }
  testWidgets('five tabs, branch sheet and order details fit a small phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final r = (await tester.runAsync(() => dashboardRuntime()))!;
    addTearDown(r.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: vendorTheme(),
        home: VendorWorkspaceScreen(runtime: r, onSettings: () {}),
      ),
    );
    await flush(tester);
    expect(find.byType(VendorTabItem), findsNWidgets(4));
    // Home leads with today's sales and the quick actions; the balance
    // lives on Earnings.
    expect(find.text('Net sales'), findsOneWidget);
    expect(find.text('Add item'), findsOneWidget);
    await tester.dragUntilVisible(
      find.text('Recent orders'),
      find.byKey(const PageStorageKey<String>('home')),
      const Offset(0, -300),
    );
    expect(tester.takeException(), isNull);
    Future<void> tab(String label) async {
      // The tab bar slides away while reading down a page; a small scroll
      // up brings it back, as on a phone.
      await tester.dragFrom(const Offset(180, 300), const Offset(0, 120));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(VendorTabBar),
          matching: find.text(label),
        ),
      );
      await flush(tester);
    }

    await tab('Earnings');
    expect(find.text('NGN 284,650.00'), findsOneWidget);
    await tester.tap(find.byTooltip('Hide balances'));
    await tester.pumpAndSettle();
    expect(find.text('NGN 284,650.00'), findsNothing);
    await tester.tap(find.byTooltip('Show balances'));
    await tester.pumpAndSettle();
    expect(find.text('NGN 284,650.00'), findsOneWidget);
    await tab('Home');

    await tab('Orders');
    await tester.tap(find.textContaining('Jollof rice meal').first);
    await flush(tester);
    // One calm page: the next step and a quiet Decline; Cancel lives in
    // the menu.
    expect(find.byType(OrderDetailScreen), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('Accept order'), findsOneWidget);
    expect(find.text('Decline'), findsOneWidget);
    expect(find.text('Cancel order'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('Jollof rice meal'),
      180,
      scrollable: find
          .descendant(
            of: find.byType(OrderDetailScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(find.text('Jollof rice meal'), findsOneWidget);
    Navigator.of(tester.element(find.byType(OrderDetailScreen))).pop();
    await tester.pumpAndSettle();
    await tab('Menu');
    // Food and shop share one layout: items grouped by category.
    expect(find.text('Menu'), findsWidgets);
    expect(find.text('MAIN MEALS'), findsOneWidget);
    await tester.ensureVisible(find.text('Smoky jollof rice'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Smoky jollof rice'));
    await flush(tester);
    expect(find.byType(CatalogueDetailScreen), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    Navigator.of(tester.element(find.byType(CatalogueDetailScreen))).pop();
    await flush(tester);
    await tester.tap(find.text('Shop'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Everyday grocery pack'));
    await flush(tester);
    // Product details are longer than a small phone, so scroll to the link.
    await tester.scrollUntilVisible(
      find.text('Sizes & prices'),
      220,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Sizes & prices'), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    Navigator.of(tester.element(find.text('Sizes & prices'))).pop();
    await flush(tester);
    expect(tester.takeException(), isNull);
    await tab('Earnings');
    expect(find.text('Earnings'), findsWidgets);
    expect(tester.takeException(), isNull);
    // Account and settings open from the logo, not a tab.
    await tab('Home');
    await tester.tap(find.byTooltip('Account'));
    await flush(tester);
    expect(find.text('Verification & payouts'), findsOneWidget);
    await tester.ensureVisible(find.text('Switch branch'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Switch branch'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lekki branch'));
    await flush(tester);
    Navigator.of(tester.element(find.text('Account'))).pop();
    await flush(tester);
    await tab('Home');
    await tester.dragUntilVisible(
      find.byType(V2OpenCard),
      find.byKey(const PageStorageKey<String>('home')),
      const Offset(0, 300),
    );
    expect(find.byType(V2OpenCard), findsOneWidget);
    await tester.tap(find.byTooltip('Order activity'));
    await tester.pumpAndSettle();
    expect(find.text('Order activity'), findsOneWidget);
    expect(find.text('Lekki branch / Recent order states'), findsOneWidget);
    Navigator.of(tester.element(find.text('Order activity'))).pop();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await flush(tester);
  });
  testWidgets('unactivated businesses remain in onboarding', (tester) async {
    final r = (await tester.runAsync(
      () => dashboardRuntime(activated: false),
    ))!;
    addTearDown(r.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: vendorTheme(),
        home: VendorWorkspaceScreen(runtime: r, onSettings: () {}),
      ),
    );
    await flush(tester);
    expect(find.text('Set up your business'), findsOneWidget);
    expect(find.byType(VendorTabBar), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await flush(tester);
  });
}
