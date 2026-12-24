import 'package:customer/features/home/ui/widgets/customer_home_bottom_nav.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:customer/features/commerce/ui/food/food_design.dart';
import 'package:customer/features/commerce/ui/food_store_screen.dart';
import 'package:customer/features/commerce/ui/commerce_scope.dart';
import 'package:customer/features/commerce/ui/commerce_home_screen.dart';
import 'package:customer/features/commerce/ui/commerce_search_screen.dart';
import 'package:customer/features/commerce/models/catalogue.dart';
import 'package:customer/features/hauling/state/hauling_booking_controller.dart';
import 'package:customer/features/hauling/ui/hauling_flow_screen.dart';
import 'package:flutter/services.dart';
import 'package:customer/features/home/ui/widgets/active_order_card.dart';
import 'package:flutter/material.dart';
import 'package:customer/app/customer_app.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:customer/features/mock/customer_mock_backend.dart';
import 'package:customer/features/mock/customer_mock_scope.dart';
import 'package:customer/features/auth/data/customer_auth_api.dart';
import 'package:customer/features/auth/data/customer_session_store.dart';
import 'package:customer/features/auth/state/customer_auth_controller.dart';
import 'package:customer/features/media/data/media_file_api.dart';
import 'package:customer/features/commerce/data/commerce_api.dart';
import 'package:customer/features/commerce/models/cart.dart';
import 'package:customer/features/commerce/models/storefront.dart';
import 'package:customer/features/commerce/state/commerce_controller.dart';
import 'package:customer/features/dispatch/data/dispatch_api.dart';
import 'package:customer/features/hauling/data/hauling_api.dart';
import 'package:customer/features/taxi/data/taxi_api.dart';
import 'package:customer/features/wallet/data/wallet_api.dart';
import 'package:customer/features/support/data/support_api.dart';
import 'package:customer/features/notifications/data/notification_api.dart';

const token = 'mock-access-token';
ApiCoreConfig config(String service) =>
    ApiCoreConfig(baseUrl: 'https://mock.invalid/api/v1/$service');
void main() {
  late CustomerMockBackend backend;
  late CustomerAuthApi auth;
  late WalletApi wallet;
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({
      'customer.appearance': const bool.fromEnvironment('CUSTOMER_TEST_DARK')
          ? 'dark'
          : 'light',
    });
    backend = CustomerMockBackend()..latency = Duration.zero;
    auth = CustomerAuthApi(
      config: config('customer'),
      client: backend.client('customer'),
    );
    wallet = WalletApi(
      config: config('wallet'),
      client: backend.client('wallet'),
    );
  });
  tearDown(() => backend.dispose());
  test(
    'trip histories, quotes, empty states and failed requests use real parsers',
    () async {
      final taxi = TaxiApi(
        config: config('taxi'),
        client: backend.client('taxi'),
      );
      final dispatch = DispatchApi(
        config: config('dispatch'),
        client: backend.client('dispatch'),
      );
      final hauling = HaulingApi(
        config: config('hauling'),
        client: backend.client('hauling'),
      );
      expect(await taxi.listBookings(accessToken: token), hasLength(1));
      expect(await dispatch.listBookings(accessToken: token), hasLength(2));
      expect(await hauling.listBookings(accessToken: token), hasLength(1));
      expect(
        await taxi.estimateFare(
          pickupLat: 6.44,
          pickupLng: 3.47,
          dropoffLat: 6.42,
          dropoffLng: 3.42,
        ),
        hasLength(2),
      );
      backend.unavailable = true;
      expect(
        (await dispatch.checkAvailability(
          accessToken: token,
          lat: 6.44,
          lng: 3.47,
        )).available,
        false,
      );
      backend.failNextService = 'wallet';
      await expectLater(
        wallet.getWallet(accessToken: token),
        throwsA(isA<ApiException>()),
      );
      expect(
        (await wallet.getWallet(accessToken: token)).availableKobo,
        greaterThan(0),
      );
      backend.empty = true;
      expect(await hauling.listBookings(accessToken: token), isEmpty);
    },
  );
  test(
    'places, contacts, support, notifications and wallet changes persist locally',
    () async {
      final place = await auth.addSavedLocation(
        accessToken: token,
        title: 'Gym',
        address: 'Lekki',
        latitude: 6.44,
        longitude: 3.47,
      );
      expect(await auth.getSavedLocations(accessToken: token), hasLength(3));
      await auth.deleteSavedLocation(accessToken: token, id: place.id);
      expect(await auth.getSavedLocations(accessToken: token), hasLength(2));
      final contact = await auth.addEmergencyContact(
        accessToken: token,
        name: 'Tobi',
        phone: '+2348023456789',
        relationship: 'Sibling',
      );
      expect(
        (await auth.getEmergencyContacts(accessToken: token)).single.id,
        contact.id,
      );
      final support = SupportApi(
        config: config('support'),
        client: backend.client('support'),
      );
      final chat = await support.startSupportChat(accessToken: token);
      await support.sendMessage(
        accessToken: token,
        complaintId: chat.id,
        content: 'Please help with my delivery.',
      );
      expect(
        await support.listMessages(accessToken: token, complaintId: chat.id),
        hasLength(2),
      );
      final before = (await wallet.getWallet(accessToken: token)).availableKobo;
      final topup = await wallet.createTopUp(
        accessToken: token,
        customerEmail: 'ada@example.com',
        amountKobo: 100000,
        idempotencyKey: 'topup-test',
      );
      await wallet.verifyTopUp(accessToken: token, reference: topup.reference);
      await wallet.verifyTopUp(accessToken: token, reference: topup.reference);
      expect(
        (await wallet.getWallet(accessToken: token)).availableKobo,
        before + 100000,
      );
      final notifications = NotificationApi(
        config: config('customer'),
        client: backend.client('customer'),
      );
      expect(
        await notifications.listNotifications(accessToken: token),
        hasLength(2),
      );
    },
  );
  test(
    'food and shop run the actual cart-to-paid-order controller flow',
    () async {
      final store = MemoryCustomerSessionStore();
      final media = MockMediaUploadService(
        api: MediaFileApi(config: config('customer'), sessionStore: store),
        backend: backend,
      );
      final c = CustomerAuthController(
        api: auth,
        sessionStore: store,
        mediaUploadService: media,
        isMock: true,
      );
      await c.completeOnboarding();
      await c.startAuth(
        type: CustomerAuthIdentifierType.email,
        value: 'ada@example.com',
      );
      await c.verifyOtp('123456');
      c.completeProfileDetails(firstName: 'Ada', lastName: 'Okafor');
      c.completePhotoUpload();
      await c.finishProfileSetup();
      c.completeSetup();
      expect(c.state.status, CustomerAuthStatus.authenticated);
      final api = CommerceApi(
        config: config('commerce'),
        client: backend.client('commerce'),
      );
      final commerce = CommerceController(
        api: api,
        authController: c,
        walletApi: wallet,
      );
      final initialOrderCount = backend.orders.length;
      for (final domain in CommerceDomain.values) {
        expect(
          (await api.listStorefronts(
            accessToken: token,
            domain: domain,
            latitude: 6.44,
            longitude: 3.47,
          )).storefronts,
          hasLength(2),
        );
        if (domain == CommerceDomain.food) {
          expect(
            (await api.getFoodCatalogue(
              accessToken: token,
              branchId: 'food-1',
              capability: 'FOOD_MENU',
            )).isEmpty,
            false,
          );
        } else {
          expect(
            (await api.getShopCatalogue(
              accessToken: token,
              branchId: 'shop-1',
            )).items.first.listingRef,
            isNotEmpty,
          );
        }
        expect(
          await commerce.addToCart(
            domain,
            CartLineRequest(
              itemRef: domain == CommerceDomain.food
                  ? 'food-item-0'
                  : 'product-0',
              quantity: 1,
            ),
          ),
          true,
        );
        if (domain == CommerceDomain.food) {
          final menu = await api.getFoodCatalogue(
            accessToken: token,
            branchId: 'food-1',
            capability: 'RESTAURANT',
          );
          final items = menu.menus
              .expand((m) => m.sections)
              .expand((s) => s.items)
              .toList();
          expect(
            items.map((i) => i.name),
            containsAll([
              'Jollof Rice & Chicken',
              'Beef Shawarma',
              'Still water',
              'Fresh orange juice',
            ]),
          );
          expect(items.map((i) => i.mediaRefs.single).toSet(), hasLength(4));
          final item = commerce.cart(domain)!.items.first;
          expect(item.itemRef, 'food-item-0');
          expect(
            await commerce.foodMediaFor(item),
            contains('assets/home/jollof-chicken.webp'),
          );
          expect(
            await commerce.foodMediaForRef('food-1', 'food-item-2'),
            contains('assets/home/water.webp'),
          );
        }
        if (domain == CommerceDomain.shop) {
          final item = commerce.cart(domain)!.items.first;
          expect(
            await commerce.catalogueMediaFor(
              domain,
              item.branchId,
              item.itemRef,
              item.displayName,
            ),
            contains('assets/home/red-apples.webp'),
          );
          final drinks = await api.getShopCatalogue(
            accessToken: token,
            branchId: 'shop-1',
            categoryId: 'drinks',
          );
          expect(drinks.items.single.productName, 'Orange juice');
        }
        expect(
          await commerce.setReceiver(
            domain,
            name: 'Ada Okafor',
            phone: '+2348012345678',
          ),
          true,
        );
        await commerce.beginCheckout(domain);
        expect(commerce.checkout.step, CheckoutStep.review);
        await commerce.placeOrder();
        expect(commerce.checkout.step, CheckoutStep.placed);
      }
      expect(backend.orders.length, initialOrderCount + 2);
      backend.requestReplacement();
      final cases = await api.listSubstitutionCases(accessToken: token);
      expect(cases.single.needsDecision, true);
      final decided = await api.decideSubstitutionCase(
        accessToken: token,
        substitutionCase: cases.single,
        accept: true,
        idempotencyKey: 'accept-replacement',
      );
      expect(decided.needsDecision, false);
      commerce.dispose();
      c.dispose();
    },
  );
  test(
    'booking progress, handover errors, cancellation and reviews stay in Mock',
    () async {
      final taxi = TaxiApi(
        config: config('taxi'),
        client: backend.client('taxi'),
      );
      final ride = await taxi.createBooking(
        accessToken: token,
        vehicleClass: 'economy',
        pickupAddress: 'Lekki',
        pickupLat: 6.44,
        pickupLng: 3.47,
        dropoffAddress: 'Victoria Island',
        dropoffLat: 6.42,
        dropoffLng: 3.42,
        idempotencyKey: 'ride-one',
      );
      final replay = await taxi.createBooking(
        accessToken: token,
        vehicleClass: 'economy',
        pickupAddress: 'Lekki',
        pickupLat: 6.44,
        pickupLng: 3.47,
        dropoffAddress: 'Victoria Island',
        dropoffLat: 6.42,
        dropoffLng: 3.42,
        idempotencyKey: 'ride-one',
      );
      expect(replay.id, ride.id);
      expect(ride.pickup!.address, 'Lekki');
      backend.advanceTrips();
      expect(
        (await taxi.getBooking(
          accessToken: token,
          bookingId: ride.id,
        )).status.isActive,
        true,
      );
      final dispatch = DispatchApi(
        config: config('dispatch'),
        client: backend.client('dispatch'),
      );
      final delivery = await dispatch.createBooking(
        accessToken: token,
        pickupAddress: 'Lekki',
        pickupLat: 6.44,
        pickupLng: 3.47,
        dropoffAddress: 'VI',
        dropoffLat: 6.42,
        dropoffLng: 3.42,
        receiverName: 'Tobi',
        receiverPhone: '+2348023456789',
        packageDesc: 'Books',
      );
      await expectLater(
        dispatch.verifyDriver(
          accessToken: token,
          bookingId: delivery.id,
          code: '000000',
        ),
        throwsA(isA<ApiException>()),
      );
      expect(
        (await dispatch.verifyDriver(
          accessToken: token,
          bookingId: delivery.id,
          code: '123456',
        )).id,
        delivery.id,
      );
      await dispatch.cancelBooking(
        accessToken: token,
        bookingId: delivery.id,
        reason: 'Plans changed',
      );
      expect(
        (await dispatch.getBooking(
          accessToken: token,
          bookingId: delivery.id,
        )).status.isTerminal,
        true,
      );
      for (var i = 0; i < 6; i++) {
        backend.advanceTrips();
      }
      expect(
        (await taxi.getBooking(
          accessToken: token,
          bookingId: ride.id,
        )).status.isTerminal,
        true,
      );
    },
  );

  testWidgets(
    'Mock app has real tabs, prefilled booking and commerce navigation',
    (tester) async {
      tester.view.physicalSize = Size(
        const int.fromEnvironment(
          'CUSTOMER_TEST_WIDTH',
          defaultValue: 430,
        ).toDouble(),
        932,
      );
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.runAsync(() async {
        await (FontLoader('Inter')
              ..addFont(rootBundle.load('assets/fonts/inter-regular.ttf'))
              ..addFont(rootBundle.load('assets/fonts/inter-bold.ttf')))
            .load();
        await (FontLoader(
          'MaterialIcons',
        )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
      });
      late CustomerAuthController c;
      await tester.runAsync(() async {
        final store = MemoryCustomerSessionStore();
        c = CustomerAuthController(
          api: auth,
          sessionStore: store,
          isMock: true,
          mediaUploadService: MockMediaUploadService(
            api: MediaFileApi(config: config('customer'), sessionStore: store),
            backend: backend,
          ),
        );
        await c.completeOnboarding();
        await c.startAuth(
          type: CustomerAuthIdentifierType.email,
          value: 'ada@example.com',
        );
        await c.verifyOtp('123456');
        c.completeProfileDetails(firstName: 'Ada', lastName: 'Okafor');
        c.completePhotoUpload();
        await c.finishProfileSetup();
        c.completeSetup();
      });
      final foodCommerce = CommerceController(
        api: CommerceApi(
          config: config('commerce'),
          client: backend.client('commerce'),
        ),
        authController: c,
        walletApi: wallet,
      );
      final foodScope = CommerceScope(
        controller: foodCommerce,
        authApi: auth,
        placesApi: const MockPlacesApi(),
      );
      final restaurant = Storefront.fromJson({
        'branch_id': 'food-1',
        'business_id': 'business-1',
        'name': 'The Lunch Room',
        'is_open': true,
        'accepting_orders': true,
      });
      final dish = FoodItem.fromJson({
        'ref': 'food-item-0',
        'name': 'Smoky jollof rice',
        'price': {'effective_unit_price_minor': 100000},
        'sellability': {'sellable': true},
        'modifier_groups': [
          {
            'group': {
              'id': 'extras',
              'name': 'Add-ons',
              'required': true,
              'min_select': 1,
              'max_select': 1,
            },
            'modifiers': [
              {'id': 'egg', 'name': 'Egg', 'price_delta_minor': 50000},
            ],
          },
        ],
      }, 'menu-1');
      bool? mealAdded;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  mealAdded = await Navigator.of(context).push<bool>(
                    MaterialPageRoute<bool>(
                      builder: (_) => FoodItemSheet(
                        scope: foodScope,
                        storefront: restaurant,
                        item: dish,
                      ),
                    ),
                  );
                },
                child: const Text('Open meal'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open meal'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      await tester.ensureVisible(find.text('Egg'));
      await tester.tap(find.text('Egg'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining(RegExp(r'^Add( to cart)? · ')),
        findsOneWidget,
      );
      await tester.tap(find.textContaining(RegExp(r'^Add( to cart)? · ')));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(mealAdded, isTrue);
      expect(foodCommerce.cart(CommerceDomain.food)?.itemCount, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      foodCommerce.dispose();
      final foodPreview = GlobalKey();
      final truck = HaulingBookingController(
        api: HaulingApi(
          config: config('hauling'),
          client: backend.client('hauling'),
        ),
        authController: c,
        walletApi: wallet,
      );
      truck.startHaulingFlow();
      truck.backToDetails();
      truck.setRequiresHelpers(true);
      expect(truck.state.helperCount, 1);
      expect(truck.state.detailsReady, isTrue);
      await tester.pumpWidget(
        MaterialApp(
          home: HaulingFlowScreen(
            controller: truck,
            placesApi: MockPlacesApi(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Receiver details'), findsOneWidget);
      await tester.tap(find.text('Review delivery'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Review your move'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      truck.dispose();
      tester.platformDispatcher.textScaleFactorTestValue = double.parse(
        const String.fromEnvironment('CUSTOMER_TEST_SCALE', defaultValue: '1'),
      );
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        RepaintBoundary(
          key: foodPreview,
          child: CustomerApp(
            controller: c,
            autoInitialize: false,
            mock: true,
            mockBackend: backend,
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(CustomerHomeBottomNav), findsOneWidget);
      expect(tester.takeException(), isNull);
      // Capture the actual home with parsed Mock orders, catalogues and wallet.
      await tester.runAsync(() async {
        final context = tester.element(find.byType(CustomerApp));
        for (final file in Directory(
          'assets/home',
        ).listSync().whereType<File>()) {
          if (file.path.endsWith('.webp')) {
            await precacheImage(
              AssetImage(file.path.replaceAll('\\', '/')),
              context,
            );
          }
        }
      });
      await tester.pumpAndSettle();
      Future<void> captureHome(String name) async {
        await tester.runAsync(() async {
          final image =
              await (foodPreview.currentContext!.findRenderObject()
                      as RenderRepaintBoundary)
                  .toImage();
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          final theme = const bool.fromEnvironment('CUSTOMER_TEST_DARK')
              ? 'dark'
              : 'light';
          final suffix = const bool.fromEnvironment('CUSTOMER_HOME_ONLY')
              ? '-${tester.view.physicalSize.width.toInt()}-large-text'
              : '';
          final file = File(
            'build/design-preview/home-$theme$suffix-$name.png',
          );
          await file.parent.create(recursive: true);
          await file.writeAsBytes(data!.buffer.asUint8List());
          image.dispose();
        });
      }

      expect(find.text('Active Bookings'), findsNothing);
      // The mock's active order matches the approved home reference.
      expect(find.text('Parcel to Lekki Phase 1'), findsOneWidget);
      expect(find.byType(ActiveOrderCard), findsOneWidget);
      expect(find.text('Safety and support'), findsNothing);
      expect(find.textContaining('How was '), findsNothing);
      expect(
        c.state.session?.customer.photoUrl,
        'assets/home/mock-customer-chidex.png',
      );
      await captureHome('top');
      final navSlide = find
          .ancestor(
            of: find.byType(CustomerHomeBottomNav),
            matching: find.byType(AnimatedSlide),
          )
          .first;
      await tester.drag(
        find.byKey(const PageStorageKey('customer-home-scroll')),
        const Offset(0, -140),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.widget<AnimatedSlide>(navSlide).offset.dy, greaterThan(0));
      await tester.drag(
        find.byKey(const PageStorageKey('customer-home-scroll')),
        const Offset(0, 35),
      );
      await tester.pump();
      expect(tester.widget<AnimatedSlide>(navSlide).offset, Offset.zero);
      await tester.drag(
        find.byKey(const PageStorageKey('customer-home-scroll')),
        const Offset(0, 300),
      );
      await tester.pumpAndSettle();

      for (var page = 1; page <= 12; page++) {
        await tester.drag(
          find.byKey(const PageStorageKey('customer-home-scroll')),
          const Offset(0, -580),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await captureHome('section-$page');
        final scrollable = find
            .descendant(
              of: find.byKey(const PageStorageKey('customer-home-scroll')),
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is Scrollable &&
                    widget.axisDirection == AxisDirection.down,
              ),
            )
            .first;
        if (tester.state<ScrollableState>(scrollable).position.extentAfter < 1)
          break;
      }
      await tester.drag(
        find.byKey(const PageStorageKey('customer-home-scroll')),
        const Offset(0, 5000),
      );
      await tester.pumpAndSettle();
      if (const bool.fromEnvironment('CUSTOMER_HOME_ONLY')) {
        await tester.pumpWidget(const SizedBox.shrink());
        c.dispose();
        return;
      }
      Future<void> tapSectionAction(String title) async {
        final heading = find.text(title);
        await tester.ensureVisible(heading);
        await tester.pumpAndSettle();
        final row = find
            .ancestor(of: heading, matching: find.byType(Row))
            .first;
        final action = find.descendant(
          of: row,
          matching: find.byType(TextButton),
        );
        await tester.ensureVisible(action);
        await tester.pumpAndSettle();
        await tester.tap(action);
        await tester.pumpAndSettle();
      }

      await tapSectionAction('Nearby Grocery Stores');
      expect(find.byType(CommerceHomeScreen), findsOneWidget);
      expect(
        tester
            .widget<CommerceHomeScreen>(find.byType(CommerceHomeScreen))
            .domain,
        CommerceDomain.shop,
      );
      await tester.tap(find.byTooltip('Back').first);
      await tester.pumpAndSettle();
      await tapSectionAction('Recommended for You');
      await tester.tap(find.text('Browse food'));
      await tester.pumpAndSettle();
      expect(find.byType(CommerceSearchScreen), findsOneWidget);
      await tester.tap(find.byTooltip('Back').first);
      await tester.pumpAndSettle();
      final nav = find.byType(CustomerHomeBottomNav);
      Future<void> revealBottomTabs() async {
        if (tester.widget<AnimatedSlide>(navSlide).offset.dy > 0) {
          await tester.dragFrom(
            Offset(
              tester.view.physicalSize.width / 2,
              tester.view.physicalSize.height * .65,
            ),
            const Offset(0, 90),
          );
          await tester.pumpAndSettle();
        }
      }

      await revealBottomTabs();
      await tester.tap(find.descendant(of: nav, matching: find.text('Orders')));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Food & shop orders'));
      await tester.pumpAndSettle();
      expect(find.text('My orders'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      await revealBottomTabs();
      await tester.tap(find.descendant(of: nav, matching: find.text('Home')));
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.byKey(const ValueKey('home-alerts-button')));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Welcome to Karryam'), findsOneWidget);
      await revealBottomTabs();
      await tester.tap(find.descendant(of: nav, matching: find.text('Wallet')));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Available balance'), findsOneWidget);
      final walletHeader = find.byKey(const ValueKey('wallet-fixed-header'));
      final walletHeaderPosition = tester.getTopLeft(walletHeader);
      await tester.drag(find.text('Available balance'), const Offset(0, -240));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(walletHeader), walletHeaderPosition);
      expect(tester.takeException(), isNull);

      expect(find.byType(TabBar), findsNothing);
      await revealBottomTabs();
      await tester.tap(
        find.descendant(of: nav, matching: find.text('Profile')),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(find.byType(TabBar), findsNothing);
      final profileHeader = find.byKey(const ValueKey('profile-fixed-header'));
      final headerPosition = tester.getTopLeft(profileHeader);
      await tester.drag(
        find.text('Your everyday essentials'),
        const Offset(0, -250),
      );
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(profileHeader), headerPosition);
      expect(tester.takeException(), isNull);
      await revealBottomTabs();
      await tester.tap(find.descendant(of: nav, matching: find.text('Home')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Your carts'));
      await tester.pumpAndSettle();
      expect(find.text('Food cart'), findsOneWidget);
      expect(find.text('Shopping cart'), findsOneWidget);
      await tester.tap(find.text('Food cart'));
      await tester.pumpAndSettle();
      expect(find.text('Your cart'), findsOneWidget);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      await tester.drag(
        find.byKey(const PageStorageKey('customer-home-scroll')),
        const Offset(0, 5000),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await precacheImage(
          const AssetImage('assets/food/discovery-table.png'),
          tester.element(find.byType(CustomerApp)),
        );
      });
      await tester.ensureVisible(find.text('Food'));
      await tester.tap(find.text('Food'));
      await tester.pumpAndSettle();
      expect(find.text('Restaurants near you'), findsOneWidget);
      await tester.runAsync(() async {
        final image =
            await (foodPreview.currentContext!.findRenderObject()
                    as RenderRepaintBoundary)
                .toImage();
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File('build/design-preview/order-food-discovery.png');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(data!.buffer.asUint8List());
        image.dispose();
      });

      await tester.ensureVisible(find.byType(FoodRestaurantCard).first);
      await tester.tap(find.byType(FoodRestaurantCard).first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'not on the menu');
      await tester.pumpAndSettle();
      expect(find.text('Nothing on this menu matches yet.'), findsOneWidget);
      await tester.tap(find.text('Show the full menu'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byType(FoodMealCard).first);
      await tester.tap(find.byType(FoodMealCard).first);
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        final image =
            await (foodPreview.currentContext!.findRenderObject()
                    as RenderRepaintBoundary)
                .toImage();
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File('build/design-preview/order-food-meal.png');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(data!.buffer.asUint8List());
        image.dispose();
      });

      await tester.tap(find.textContaining(RegExp(r'^Add( to cart)? · ')));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Open cart'));
      await tester.pumpAndSettle();
      expect(find.text('Your cart'), findsOneWidget);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      await tester.drag(
        find.byKey(const PageStorageKey('customer-home-scroll')),
        const Offset(0, 2000),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('home-book-ride')));
      await tester.pumpAndSettle();
      expect(find.text('12 Admiralty Way, Lekki, Lagos'), findsWidgets);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('See available rides'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Your ride, your choice.'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Review Economy'));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Review ride'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.textContaining('Request ride'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Finding your driver'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
      c.dispose();
    },
  );
}
