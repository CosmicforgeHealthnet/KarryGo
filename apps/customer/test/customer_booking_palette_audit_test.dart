import 'package:customer/features/wallet/ui/customer_wallet_screen.dart'
    as extra0;
import 'package:customer/features/wallet/ui/disputes/wallet_dispute_flow_screen.dart'
    as extra1;
import 'package:customer/features/wallet/ui/funding/wallet_checkout_view.dart'
    as extra2;
import 'package:customer/features/wallet/ui/funding/wallet_funding_flow_screen.dart'
    as extra3;
import 'package:customer/features/wallet/ui/funding/wallet_funding_result_view.dart'
    as extra4;
import 'package:customer/features/wallet/ui/funding/wallet_fund_amount_view.dart'
    as extra5;
import 'package:customer/features/wallet/ui/screens/all_transactions_screen.dart'
    as extra6;
import 'package:customer/features/wallet/ui/screens/transaction_details_screen.dart'
    as extra7;
import 'package:customer/features/wallet/ui/withdrawal/wallet_withdrawal_flow_screen.dart'
    as extra8;
import 'package:customer/features/wallet/ui/withdrawal/wallet_withdraw_account_view.dart'
    as extra9;
import 'package:customer/features/wallet/ui/withdrawal/wallet_withdraw_amount_view.dart'
    as extra10;
import 'package:customer/features/wallet/ui/withdrawal/wallet_withdraw_authorize_view.dart'
    as extra11;
import 'package:customer/features/wallet/ui/withdrawal/wallet_withdraw_result_view.dart'
    as extra12;
import 'package:customer/features/profile/ui/customer_appearance_screen.dart'
    as extra13;
import 'package:customer/features/profile/ui/customer_profile_edit_screen.dart'
    as extra14;
import 'package:customer/features/profile/ui/customer_profile_screen.dart'
    as extra15;
import 'package:customer/features/profile/ui/emergency_contact_screen.dart'
    as extra16;
import 'package:customer/features/profile/ui/saved_locations/saved_locations_screen.dart'
    as extra17;
import 'package:customer/features/profile/ui/saved_locations/saved_location_form_screen.dart'
    as extra18;
import 'package:customer/features/profile/ui/saved_locations/saved_location_map_picker_screen.dart'
    as extra19;
import 'package:customer/features/support/ui/complaints_list_screen.dart'
    as extra20;
import 'package:customer/features/support/ui/complaint_detail_screen.dart'
    as extra21;
import 'package:customer/features/support/ui/new_complaint_screen.dart'
    as extra22;
import 'package:customer/features/support/ui/support_chat_screen.dart'
    as extra23;
import 'package:customer/features/commerce/ui/cart_screen.dart' as extra24;
import 'package:customer/features/commerce/ui/checkout_screen.dart' as extra25;
import 'package:customer/features/commerce/ui/commerce_home_screen.dart'
    as extra26;
import 'package:customer/features/commerce/ui/commerce_search_screen.dart'
    as extra27;
import 'package:customer/features/commerce/ui/food_store_screen.dart'
    as extra28;
import 'package:customer/features/commerce/ui/orders_screen.dart' as extra29;
import 'package:customer/features/commerce/ui/order_tracking_screen.dart'
    as extra30;
import 'package:customer/features/commerce/ui/report_problem_screen.dart'
    as extra31;
import 'package:customer/features/commerce/ui/shop_store_screen.dart'
    as extra32;
import 'package:customer/features/support/data/support_api.dart';
import 'package:customer/features/wallet/state/wallet_funding_controller.dart';
import 'package:customer/features/wallet/data/wallet_withdrawal_gateway.dart';
import 'package:customer/features/wallet/state/wallet_withdrawal_controller.dart';
import 'package:customer/features/commerce/data/commerce_api.dart';
import 'package:customer/features/commerce/state/commerce_controller.dart';
import 'package:customer/features/commerce/state/commerce_order_controller.dart';
import 'package:customer/features/commerce/models/cart.dart';
import 'package:customer/features/commerce/models/storefront.dart';
import 'package:customer/features/commerce/ui/commerce_scope.dart';
import 'package:customer/features/commerce/ui/location_picker_sheet.dart';
import 'package:customer/features/commerce/ui/cart_access.dart';
import 'package:customer/shared/design/customer_journey.dart';
import 'dart:io';
import 'package:customer/features/commerce/ui/food/food_design.dart'
    show FoodPhoto;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:customer/core/cosmicforge_logistics_app_theme.dart';
import 'package:customer/features/mock/customer_mock_backend.dart';
import 'package:customer/features/mock/customer_mock_scope.dart';
import 'package:customer/features/auth/data/customer_auth_api.dart';
import 'package:customer/features/auth/data/customer_session_store.dart';
import 'package:customer/features/auth/state/customer_auth_controller.dart';
import 'package:customer/features/media/data/media_file_api.dart';
import 'package:customer/features/wallet/data/wallet_api.dart';
import 'package:customer/features/taxi/data/taxi_api.dart';
import 'package:customer/features/dispatch/data/dispatch_api.dart';
import 'package:customer/features/hauling/data/hauling_api.dart';
import 'package:customer/features/taxi/state/taxi_booking_controller.dart';
import 'package:customer/features/dispatch/state/dispatch_booking_controller.dart';
import 'package:customer/features/hauling/state/hauling_booking_controller.dart';
import 'package:customer/features/taxi/models/taxi_models.dart';
import 'package:customer/features/dispatch/models/dispatch_models.dart';
import 'package:customer/features/hauling/models/hauling_models.dart';
import 'support/customer_visual_audit.dart';
import 'package:customer/features/taxi/ui/views/taxi_active_trip_view.dart'
    as v0;
import 'package:customer/features/taxi/ui/views/taxi_cancelled_view.dart' as v1;
import 'package:customer/features/taxi/ui/views/taxi_completed_view.dart' as v2;
import 'package:customer/features/taxi/ui/views/taxi_error_view.dart' as v3;
import 'package:customer/features/taxi/ui/views/taxi_fare_selection_view.dart'
    as v4;
import 'package:customer/features/taxi/ui/views/taxi_location_entry_view.dart'
    as v5;
import 'package:customer/features/taxi/ui/views/taxi_mode_selection_view.dart'
    as v6;
import 'package:customer/features/taxi/ui/views/taxi_parcel_details_view.dart'
    as v7;
import 'package:customer/features/taxi/ui/views/taxi_review_view.dart' as v8;
import 'package:customer/features/taxi/ui/views/taxi_ride_options_view.dart'
    as v9;
import 'package:customer/features/taxi/ui/views/taxi_searching_view.dart'
    as v10;
import 'package:customer/features/taxi/ui/views/taxi_trip_detail_screen.dart'
    as v11;
import 'package:customer/features/taxi/ui/views/taxi_unavailable_view.dart'
    as v12;
import 'package:customer/features/dispatch/ui/views/dispatch_active_trip_view.dart'
    as v13;
import 'package:customer/features/dispatch/ui/views/dispatch_cancelled_view.dart'
    as v14;
import 'package:customer/features/dispatch/ui/views/dispatch_completed_view.dart'
    as v15;
import 'package:customer/features/dispatch/ui/views/dispatch_error_view.dart'
    as v16;
import 'package:customer/features/dispatch/ui/views/dispatch_location_entry_view.dart'
    as v17;
import 'package:customer/features/dispatch/ui/views/dispatch_package_info_view.dart'
    as v18;
import 'package:customer/features/dispatch/ui/views/dispatch_payment_processing_view.dart'
    as v19;
import 'package:customer/features/dispatch/ui/views/dispatch_payment_view.dart'
    as v20;
import 'package:customer/features/dispatch/ui/views/dispatch_review_view.dart'
    as v21;
import 'package:customer/features/dispatch/ui/views/dispatch_searching_view.dart'
    as v22;
import 'package:customer/features/dispatch/ui/views/dispatch_trip_detail_screen.dart'
    as v23;
import 'package:customer/features/dispatch/ui/views/dispatch_unavailable_view.dart'
    as v24;
import 'package:customer/features/hauling/ui/views/hauling_active_trip_view.dart'
    as v25;
import 'package:customer/features/hauling/ui/views/hauling_cancelled_view.dart'
    as v26;
import 'package:customer/features/hauling/ui/views/hauling_completed_view.dart'
    as v27;
import 'package:customer/features/hauling/ui/views/hauling_details_view.dart'
    as v28;
import 'package:customer/features/hauling/ui/views/hauling_error_view.dart'
    as v29;
import 'package:customer/features/hauling/ui/views/hauling_location_entry_view.dart'
    as v30;
import 'package:customer/features/hauling/ui/views/hauling_package_info_view.dart'
    as v31;
import 'package:customer/features/hauling/ui/views/hauling_payment_processing_view.dart'
    as v32;
import 'package:customer/features/hauling/ui/views/hauling_payment_view.dart'
    as v33;
import 'package:customer/features/hauling/ui/views/hauling_review_view.dart'
    as v34;
import 'package:customer/features/hauling/ui/views/hauling_searching_view.dart'
    as v35;
import 'package:customer/features/hauling/ui/views/hauling_trip_detail_screen.dart'
    as v36;
import 'package:customer/features/hauling/ui/views/hauling_unavailable_view.dart'
    as v37;

void main() {
  testWidgets('render every customer route in dark mode for palette audit', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final backend = CustomerMockBackend()..latency = Duration.zero;
    ApiCoreConfig config(String service) =>
        ApiCoreConfig(baseUrl: 'https://mock.invalid/api/v1/$service');
    final authApi = CustomerAuthApi(
      config: config('customer'),
      client: backend.client('customer'),
    );
    final store = MemoryCustomerSessionStore();
    final auth = CustomerAuthController(
      api: authApi,
      sessionStore: store,
      isMock: true,
      mediaUploadService: MockMediaUploadService(
        api: MediaFileApi(config: config('customer'), sessionStore: store),
        backend: backend,
      ),
    );
    await tester.runAsync(() async {
      await (FontLoader('Inter')
            ..addFont(rootBundle.load('assets/fonts/inter-regular.ttf'))
            ..addFont(rootBundle.load('assets/fonts/inter-bold.ttf')))
          .load();
      await (FontLoader(
        'MaterialIcons',
      )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
      await auth.completeOnboarding();
      await auth.startAuth(
        type: CustomerAuthIdentifierType.email,
        value: 'ada@example.com',
      );
      await auth.verifyOtp('123456');
      auth.completeProfileDetails(firstName: 'Ada', lastName: 'Okafor');
      auth.completePhotoUpload();
      await auth.finishProfileSetup();
      auth.completeSetup();
    });
    final wallet = WalletApi(
      config: config('wallet'),
      client: backend.client('wallet'),
    );
    final taxi = TaxiBookingController(
      api: TaxiApi(config: config('taxi'), client: backend.client('taxi')),
      authController: auth,
      walletApi: wallet,
    );
    final dispatch = DispatchBookingController(
      api: DispatchApi(
        config: config('dispatch'),
        client: backend.client('dispatch'),
      ),
      authController: auth,
      walletApi: wallet,
    );
    final hauling = HaulingBookingController(
      api: HaulingApi(
        config: config('hauling'),
        client: backend.client('hauling'),
      ),
      authController: auth,
      walletApi: wallet,
    );
    const places = MockPlacesApi();
    Map<String, dynamic> booking(String service) => {
      ...backend.bookings.entries
          .firstWhere((e) => e.key.startsWith('$service/'))
          .value,
      'status': 'accepted',
    };
    final tBooking = TaxiBooking.fromJson(booking('taxi'));
    final dBooking = DispatchBooking.fromJson(booking('dispatch'));
    final hBooking = HaulageBooking.fromJson(booking('hauling'));
    const tile = TaxiFareTile(
      vehicleClass: 'economy',
      label: 'Economy',
      fareKobo: 250000,
      distanceKm: 8.5,
      durationMin: 24,
      quoteReference: 'quote-audit',
    );
    final taxiState = TaxiBookingState(
      status: TaxiFlowStatus.activeTrip,
      pickupAddress: '12 Admiralty Way, Lekki',
      pickupLat: 6.4474,
      pickupLng: 3.4723,
      dropoffAddress: '14 Akin Adesola Street, Victoria Island',
      dropoffLat: 6.4281,
      dropoffLng: 3.4219,
      activeBooking: tBooking,
      fareTiles: const [tile],
      selectedClass: tile,
      receiverName: 'Tobi',
      receiverPhone: '+2348023456789',
      packageDesc: 'A small parcel',
    );
    final dispatchState = DispatchBookingState(
      status: DispatchFlowStatus.activeTrip,
      pickupAddress: '12 Admiralty Way, Lekki',
      pickupLat: 6.4474,
      pickupLng: 3.4723,
      dropoffAddress: '14 Akin Adesola Street, Victoria Island',
      dropoffLat: 6.4281,
      dropoffLng: 3.4219,
      activeBooking: dBooking,
      receiverName: 'Tobi',
      receiverPhone: '+2348023456789',
      packageDesc: 'A small parcel',
    );
    final haulingState = HaulingBookingState(
      status: HaulingFlowStatus.activeTrip,
      pickupAddress: '12 Admiralty Way, Lekki',
      pickupLat: 6.4474,
      pickupLng: 3.4723,
      dropoffAddress: '14 Akin Adesola Street, Victoria Island',
      dropoffLat: 6.4281,
      dropoffLng: 3.4219,
      activeBooking: hBooking,
      receiverName: 'Tobi',
      receiverPhone: '+2348023456789',
      cargoDescription: 'Furniture and home essentials',
    );
    final session = auth.state.session!;
    final media = MockMediaUploadService(
      api: MediaFileApi(config: config('customer'), sessionStore: store),
      backend: backend,
    );
    final support = SupportApi(
      config: config('support'),
      client: backend.client('support'),
    );
    final funding = WalletFundingController(
      walletApi: wallet,
      accessToken: session.accessToken,
      customerEmail: session.customer.email,
    )..setAmountNaira(5000);
    final withdrawal = WalletWithdrawalController(
      gateway: MockWalletWithdrawalGateway(latency: Duration.zero),
      availableKobo: 7500000,
    );
    for (final digit in '1000'.split('')) {
      withdrawal.appendAmount(digit);
    }
    withdrawal.confirmAmount();
    withdrawal.selectAccount(MockWalletWithdrawalGateway.demoAccounts.first);
    final commerce = CommerceController(
      api: CommerceApi(
        config: config('commerce'),
        client: backend.client('commerce'),
      ),
      authController: auth,
      walletApi: wallet,
      savedLocationsLoader: () =>
          authApi.getSavedLocations(accessToken: session.accessToken),
    );
    final scope = CommerceScope(
      controller: commerce,
      authApi: authApi,
      placesApi: places,
    );
    late final dynamic transactions;
    late final dynamic complaint;
    late final String orderId;
    await tester.runAsync(() async {
      transactions = await wallet.getTransactions(
        accessToken: session.accessToken,
      );
      complaint = await support.startSupportChat(
        accessToken: session.accessToken,
      );
      await funding.startCheckout();
      await commerce.addToCart(
        CommerceDomain.food,
        const CartLineRequest(itemRef: 'food-item-0', quantity: 1),
      );
      await commerce.setReceiver(
        CommerceDomain.food,
        name: 'Ada Okafor',
        phone: '+2348012345678',
      );
      await commerce.beginCheckout(CommerceDomain.food);
      await commerce.placeOrder();
      orderId = commerce.checkout.order!.id;
      await commerce.addToCart(
        CommerceDomain.food,
        const CartLineRequest(itemRef: 'food-item-0', quantity: 2),
      );
      await commerce.addToCart(
        CommerceDomain.shop,
        const CartLineRequest(itemRef: 'product-0', quantity: 1),
      );
      for (final ref in ['food-item-1', 'food-item-2', 'food-item-3']) {
        await commerce.addToCart(
          CommerceDomain.food,
          CartLineRequest(itemRef: ref, quantity: 1),
        );
      }
      for (final ref in ['product-1', 'product-2', 'product-3']) {
        await commerce.addToCart(
          CommerceDomain.shop,
          CartLineRequest(itemRef: ref, quantity: 1),
        );
      }
      await commerce.beginCheckout(CommerceDomain.food);
    });
    final orderController = CommerceOrderController(
      commerce: commerce,
      orderId: orderId,
    );
    final foodStore = Storefront.fromJson({
      'branch_id': 'food-1',
      'business_id': 'business-1',
      'name': 'The Lunch Room',
      'media_refs': ['assets/food/discovery-table.png'],
      'distance_meters': 600,
      'is_open': true,
      'accepting_orders': true,
    });
    final shopStore = Storefront.fromJson({
      'branch_id': 'shop-1',
      'business_id': 'business-1',
      'name': 'Everyday Market',
      'is_open': true,
      'accepting_orders': true,
    });
    final screens = <(String, Widget Function())>[
      (
        'wallet-ui-customer_wallet_screen',
        () => extra0.CustomerWalletScreen(
          session: session,
          walletApi: wallet,
          supportApi: support,
        ),
      ),
      (
        'wallet-ui-disputes-wallet_dispute_flow_screen',
        () => extra1.WalletDisputeFlowScreen(
          session: session,
          supportApi: support,
          transaction: transactions.first,
        ),
      ),
      (
        'wallet-ui-funding-wallet_checkout_view',
        () => extra2.WalletCheckoutView(controller: funding),
      ),
      (
        'wallet-ui-funding-wallet_funding_flow_screen',
        () => extra3.WalletFundingFlowScreen(
          walletApi: wallet,
          accessToken: session.accessToken,
          customerEmail: session.customer.email,
        ),
      ),
      (
        'wallet-ui-funding-wallet_funding_result_view',
        () => extra4.WalletFundingResultView(onDone: () {}),
      ),
      (
        'wallet-ui-funding-wallet_fund_amount_view',
        () => extra5.WalletFundAmountView(controller: funding),
      ),
      (
        'wallet-ui-screens-all_transactions_screen',
        () => extra6.AllTransactionsScreen(
          transactions: transactions,
          session: session,
          supportApi: support,
        ),
      ),
      (
        'wallet-ui-screens-transaction_details_screen',
        () => extra7.TransactionDetailsScreen(
          txn: transactions.first,
          session: session,
          supportApi: support,
        ),
      ),
      (
        'wallet-ui-withdrawal-wallet_withdrawal_flow_screen',
        () => extra8.WalletWithdrawalFlowScreen(availableKobo: 7500000),
      ),
      (
        'wallet-ui-withdrawal-wallet_withdraw_account_view',
        () => extra9.WalletWithdrawAccountView(controller: withdrawal),
      ),
      (
        'wallet-ui-withdrawal-wallet_withdraw_amount_view',
        () => extra10.WalletWithdrawAmountView(controller: withdrawal),
      ),
      (
        'wallet-ui-withdrawal-wallet_withdraw_authorize_view',
        () => extra11.WalletWithdrawAuthorizeView(controller: withdrawal),
      ),
      (
        'wallet-ui-withdrawal-wallet_withdraw_result_view',
        () => extra12.WalletWithdrawResultView(onGoToHistory: () {}),
      ),
      (
        'profile-ui-customer_appearance_screen',
        () => extra13.CustomerAppearanceScreen(),
      ),
      (
        'profile-ui-customer_profile_edit_screen',
        () => extra14.CustomerProfileEditScreen(
          profile: session.customer,
          session: session,
          api: authApi,
          mediaUploadService: media,
          onSaved: (_) {},
        ),
      ),
      (
        'profile-ui-customer_profile_screen',
        () => extra15.CustomerProfileScreen(
          session: session,
          api: authApi,
          supportApi: support,
          walletApi: wallet,
          controller: auth,
          mediaUploadService: media,
          placesApi: places,
        ),
      ),
      (
        'profile-ui-emergency_contact_screen',
        () => extra16.EmergencyContactScreen(session: session, api: authApi),
      ),
      (
        'profile-ui-saved_locations-saved_locations_screen',
        () => extra17.SavedLocationsScreen(
          session: session,
          api: authApi,
          placesApi: places,
        ),
      ),
      (
        'profile-ui-saved_locations-saved_location_form_screen',
        () => extra18.SavedLocationFormScreen(
          session: session,
          api: authApi,
          placesApi: places,
        ),
      ),
      (
        'profile-ui-saved_locations-saved_location_map_picker_screen',
        () => extra19.SavedLocationMapPickerScreen(placesApi: places),
      ),
      (
        'support-ui-complaints_list_screen',
        () =>
            extra20.ComplaintsListScreen(session: session, supportApi: support),
      ),
      (
        'support-ui-complaint_detail_screen',
        () => extra21.ComplaintDetailScreen(
          complaint: complaint,
          session: session,
          supportApi: support,
        ),
      ),
      (
        'support-ui-new_complaint_screen',
        () => extra22.NewComplaintScreen(session: session, supportApi: support),
      ),
      (
        'support-ui-support_chat_screen',
        () => extra23.SupportChatScreen(session: session, supportApi: support),
      ),
      (
        'commerce-ui-cart_screen',
        () => extra24.CartScreen(scope: scope, domain: CommerceDomain.food),
      ),
      (
        'commerce-ui-cart_screen-shop',
        () => extra24.CartScreen(scope: scope, domain: CommerceDomain.shop),
      ),
      (
        'commerce-ui-checkout_screen',
        () => extra25.CheckoutScreen(scope: scope, domain: CommerceDomain.food),
      ),
      (
        'commerce-ui-checkout_screen-shop',
        () => extra25.CheckoutScreen(scope: scope, domain: CommerceDomain.shop),
      ),
      (
        'commerce-ui-commerce_home_screen',
        () => extra26.CommerceHomeScreen(
          scope: scope,
          domain: CommerceDomain.food,
        ),
      ),
      (
        'commerce-ui-commerce_home_screen-shop',
        () => extra26.CommerceHomeScreen(
          scope: scope,
          domain: CommerceDomain.shop,
        ),
      ),
      (
        'commerce-ui-commerce_search_screen',
        () => extra27.CommerceSearchScreen(
          scope: scope,
          domain: CommerceDomain.food,
        ),
      ),
      (
        'commerce-ui-commerce_search_screen-shop',
        () => extra27.CommerceSearchScreen(
          scope: scope,
          domain: CommerceDomain.shop,
        ),
      ),
      (
        'commerce-ui-food_store_screen',
        () => extra28.FoodStoreScreen(scope: scope, storefront: foodStore),
      ),
      ('commerce-ui-orders_screen', () => extra29.OrdersScreen(scope: scope)),
      (
        'commerce-ui-order_tracking_screen',
        () => extra30.OrderTrackingScreen(scope: scope, orderId: orderId),
      ),
      (
        'commerce-ui-report_problem_screen',
        () => extra31.ReportProblemScreen(
          orderController: orderController,
          storeName: (_) => 'The Lunch Room',
        ),
      ),
      (
        'commerce-ui-shop_store_screen',
        () => extra32.ShopStoreScreen(scope: scope, storefront: shopStore),
      ),
      (
        'sheet-location-picker',
        () => AuditOverlay(
          open: (context) {
            showLocationPicker(context, scope);
          },
        ),
      ),
      (
        'sheet-cart-switcher',
        () => AuditOverlay(
          open: (context) {
            openCustomerCarts(context, scope);
          },
        ),
      ),
      (
        'sheet-confirmation',
        () => AuditOverlay(
          open: (context) {
            showJourneyConfirm(
              context,
              title: 'Remove this place?',
              message: 'This will remove the saved address from your account.',
              action: 'Remove place',
              destructive: true,
            );
          },
        ),
      ),

      (
        'taxi-taxi_active_trip_view',
        () => v0.TaxiActiveTripView(controller: taxi, state: taxiState),
      ),
      (
        'taxi-taxi_cancelled_view',
        () => v1.TaxiCancelledView(controller: taxi, state: taxiState),
      ),
      (
        'taxi-taxi_completed_view',
        () => v2.TaxiCompletedView(controller: taxi, state: taxiState),
      ),
      (
        'taxi-taxi_error_view',
        () => v3.TaxiErrorView(
          controller: taxi,
          message: 'We could not complete that request. Please try again.',
        ),
      ),
      (
        'taxi-taxi_fare_selection_view',
        () => v4.TaxiFareSelectionView(controller: taxi, state: taxiState),
      ),
      (
        'taxi-taxi_location_entry_view',
        () => v5.TaxiLocationEntryView(controller: taxi, placesApi: places),
      ),
      (
        'taxi-taxi_mode_selection_view',
        () => v6.TaxiModeSelectionView(controller: taxi, state: taxiState),
      ),
      (
        'taxi-taxi_parcel_details_view',
        () => v7.TaxiParcelDetailsView(controller: taxi, state: taxiState),
      ),
      (
        'taxi-taxi_review_view',
        () => v8.TaxiReviewView(controller: taxi, state: taxiState),
      ),
      (
        'taxi-taxi_ride_options_view',
        () => v9.TaxiRideOptionsView(controller: taxi, state: taxiState),
      ),
      (
        'taxi-taxi_searching_view',
        () => v10.TaxiSearchingView(controller: taxi, state: taxiState),
      ),
      (
        'taxi-taxi_trip_detail_screen',
        () => v11.TaxiTripDetailScreen(
          booking: tBooking,
          controller: taxi,
          placesApi: places,
        ),
      ),
      (
        'taxi-taxi_unavailable_view',
        () => v12.TaxiUnavailableView(controller: taxi),
      ),
      (
        'dispatch-dispatch_active_trip_view',
        () => v13.DispatchActiveTripView(
          controller: dispatch,
          state: dispatchState,
        ),
      ),
      (
        'dispatch-dispatch_cancelled_view',
        () => v14.DispatchCancelledView(
          controller: dispatch,
          state: dispatchState,
        ),
      ),
      (
        'dispatch-dispatch_completed_view',
        () => v15.DispatchCompletedView(
          controller: dispatch,
          state: dispatchState,
        ),
      ),
      (
        'dispatch-dispatch_error_view',
        () => v16.DispatchErrorView(
          controller: dispatch,
          message: 'We could not complete that request. Please try again.',
        ),
      ),
      (
        'dispatch-dispatch_location_entry_view',
        () => v17.DispatchLocationEntryView(
          controller: dispatch,
          placesApi: places,
        ),
      ),
      (
        'dispatch-dispatch_package_info_view',
        () => v18.DispatchPackageInfoView(
          controller: dispatch,
          state: dispatchState,
        ),
      ),
      (
        'dispatch-dispatch_payment_processing_view',
        () => v19.DispatchPaymentProcessingView(controller: dispatch),
      ),
      (
        'dispatch-dispatch_payment_view',
        () => v20.DispatchPaymentView(controller: dispatch),
      ),
      (
        'dispatch-dispatch_review_view',
        () =>
            v21.DispatchReviewView(controller: dispatch, state: dispatchState),
      ),
      (
        'dispatch-dispatch_searching_view',
        () => v22.DispatchSearchingView(
          controller: dispatch,
          state: dispatchState,
        ),
      ),
      (
        'dispatch-dispatch_trip_detail_screen',
        () => v23.DispatchTripDetailScreen(
          booking: dBooking,
          controller: dispatch,
          placesApi: places,
        ),
      ),
      (
        'dispatch-dispatch_unavailable_view',
        () => v24.DispatchUnavailableView(controller: dispatch, count: 0),
      ),
      (
        'hauling-hauling_active_trip_view',
        () =>
            v25.HaulingActiveTripView(controller: hauling, state: haulingState),
      ),
      (
        'hauling-hauling_cancelled_view',
        () =>
            v26.HaulingCancelledView(controller: hauling, state: haulingState),
      ),
      (
        'hauling-hauling_completed_view',
        () =>
            v27.HaulingCompletedView(controller: hauling, state: haulingState),
      ),
      (
        'hauling-hauling_details_view',
        () => v28.HaulingDetailsView(controller: hauling, state: haulingState),
      ),
      (
        'hauling-hauling_error_view',
        () => v29.HaulingErrorView(
          controller: hauling,
          message: 'We could not complete that request. Please try again.',
        ),
      ),
      (
        'hauling-hauling_location_entry_view',
        () => v30.HaulingLocationEntryView(
          controller: hauling,
          placesApi: places,
        ),
      ),
      (
        'hauling-hauling_package_info_view',
        () => v31.HaulingPackageInfoView(
          controller: hauling,
          state: haulingState,
        ),
      ),
      (
        'hauling-hauling_payment_processing_view',
        () => v32.HaulingPaymentProcessingView(controller: hauling),
      ),
      (
        'hauling-hauling_payment_view',
        () => v33.HaulingPaymentView(controller: hauling),
      ),
      (
        'hauling-hauling_review_view',
        () => v34.HaulingReviewView(controller: hauling, state: haulingState),
      ),
      (
        'hauling-hauling_searching_view',
        () =>
            v35.HaulingSearchingView(controller: hauling, state: haulingState),
      ),
      (
        'hauling-hauling_trip_detail_screen',
        () => v36.HaulingTripDetailScreen(
          booking: hBooking,
          controller: hauling,
          placesApi: places,
        ),
      ),
      (
        'hauling-hauling_unavailable_view',
        () => v37.HaulingUnavailableView(controller: hauling, count: 0),
      ),
    ];
    screens.addAll([
      (
        'wallet-error',
        () {
          backend.failNextService = 'wallet';
          return extra0.CustomerWalletScreen(
            session: session,
            walletApi: wallet,
            supportApi: support,
          );
        },
      ),
      (
        'saved-places-error',
        () {
          backend.failNextService = 'customer';
          return extra17.SavedLocationsScreen(
            session: session,
            api: authApi,
            placesApi: places,
          );
        },
      ),
      (
        'saved-places-empty',
        () {
          backend.locations.clear();
          return extra17.SavedLocationsScreen(
            session: session,
            api: authApi,
            placesApi: places,
          );
        },
      ),
    ]);
    const light = bool.fromEnvironment('CUSTOMER_AUDIT_LIGHT');
    const foodOnly = bool.fromEnvironment('CUSTOMER_AUDIT_FOOD_ONLY');
    final previewRoot = light
        ? 'build/design-preview/food-light'
        : 'build/design-preview/audit';
    if (foodOnly) {
      screens.removeWhere(
        (screen) =>
            !screen.$1.startsWith('commerce-') &&
            !screen.$1.startsWith('sheet-'),
      );
    }
    final report = <String>[];
    for (final screen in screens) {
      final boundary = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            theme: light
                ? buildCosmicforgeLogisticsAppTheme()
                : buildCustomerDarkTheme(),
            builder: (context, child) =>
                CustomerMockScope(backend: backend, child: child!),
            home: KeyedSubtree(key: ValueKey(screen.$1), child: screen.$2()),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull, reason: screen.$1);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      await tester.pump();
      await tester.runAsync(() async {
        await precacheImage(
          const AssetImage('assets/food/menu-photography.png'),
          boundary.currentContext!,
        );
        await precacheImage(
          const AssetImage('assets/food/discovery-table.png'),
          boundary.currentContext!,
        );
      });
      await tester.pump();
      await tester.runAsync(() async {
        await precacheImage(
          const AssetImage('assets/food/grocery-photography.png'),
          boundary.currentContext!,
        );
        await precacheImage(
          const AssetImage('assets/services/delivery-photography.png'),
          boundary.currentContext!,
        );
      });
      await tester.pump();
      if (screen.$1 == 'commerce-ui-cart_screen-shop') {
        // The cart photo loads from the shop catalogue in the background.
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pump();
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is FoodPhoto &&
                w.refs.contains('assets/home/red-apples.webp'),
          ),
          findsOneWidget,
          reason:
              'Cart must use the grocery catalogue rather than the food catalogue.',
        );
      }
      final warnings = auditTextContrast(tester);
      report.add('## ${screen.$1}\n${warnings.join('\n')}');
      await tester.runAsync(() async {
        final image =
            await (boundary.currentContext!.findRenderObject()
                    as RenderRepaintBoundary)
                .toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File('$previewRoot/${screen.$1}.png');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
      final scrollables = find.byType(Scrollable).evaluate().where((e) {
        final state = (e as StatefulElement).state as ScrollableState;
        return (state.axisDirection == AxisDirection.down ||
                state.axisDirection == AxisDirection.up) &&
            state.position.maxScrollExtent > 20;
      }).toList();
      if (scrollables.isNotEmpty) {
        final scrollState =
            (scrollables.first as StatefulElement).state as ScrollableState;
        for (final fraction in [.5, 1.0]) {
          scrollState.position.jumpTo(
            scrollState.position.maxScrollExtent * fraction,
          );
          await tester.pump(const Duration(milliseconds: 350));
          report.add(
            '## ${screen.$1}-scroll-$fraction\n${auditTextContrast(tester).join('\n')}',
          );
        }
        await tester.runAsync(() async {
          final image =
              await (boundary.currentContext!.findRenderObject()
                      as RenderRepaintBoundary)
                  .toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File(
            '$previewRoot/${screen.$1}-bottom.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
      if (screen.$1 == 'commerce-ui-order_tracking_screen') {
        Future<void> cancelAttempt({required bool fail}) async {
          await tester.ensureVisible(find.text('Cancel this order').first);
          await tester.tap(find.text('Cancel this order').first);
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text('Cancel order'));
          if (fail) backend.failNextService = 'commerce';
          await tester.tap(find.text('Cancel order'));
          await tester.pump(const Duration(seconds: 1));
          await tester.pump(const Duration(seconds: 1));
          expect(
            find.text(fail ? 'Could not cancel order' : 'Order cancelled'),
            findsOneWidget,
          );
          report.add(
            '## cancellation-${fail ? 'error' : 'success'}\n${auditTextContrast(tester).join('\n')}',
          );
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text('Got it'));
          await tester.tap(find.text('Got it'));
          await tester.pump(const Duration(milliseconds: 400));
        }

        await cancelAttempt(fail: true);
        await cancelAttempt(fail: false);
      }
      final target = switch (screen.$1) {
        'profile-ui-emergency_contact_screen' => 'Add contact',
        'support-ui-support_chat_screen' => 'Start a conversation',
        'commerce-ui-food_store_screen' => 'Choose',
        'commerce-ui-shop_store_screen' => 'Fresh tomatoes',
        'hauling-hauling_details_view' => 'Choose a truck',
        _ => null,
      };
      if (target != null && find.text(target).evaluate().isNotEmpty) {
        await tester.ensureVisible(find.text(target).first);
        await tester.tap(find.text(target).first);
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(milliseconds: 500));
        expect(
          tester.takeException(),
          isNull,
          reason: '${screen.$1}-interaction',
        );
        report.add(
          '## ${screen.$1}-interaction\n${auditTextContrast(tester).join('\n')}',
        );
        await tester.runAsync(() async {
          final image =
              await (boundary.currentContext!.findRenderObject()
                      as RenderRepaintBoundary)
                  .toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File(
            '$previewRoot/${screen.$1}-interaction.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
    }
    await tester.runAsync(
      () => File(
        'build/design-preview/booking-contrast-audit.txt',
      ).writeAsString(report.join('\n\n')),
    );
    expect(
      report.where(
        (section) =>
            section.split("\n").skip(1).any((line) => line.trim().isNotEmpty),
      ),
      isEmpty,
      reason: "Rendered text must retain readable dark-mode contrast.",
    );
    await tester.pumpWidget(const SizedBox.shrink());
    taxi.dispose();
    dispatch.dispose();
    hauling.dispose();
    funding.dispose();
    withdrawal.dispose();
    commerce.dispose();
    orderController.dispose();
    auth.dispose();
    backend.dispose();
  });
}

class AuditOverlay extends StatefulWidget {
  const AuditOverlay({super.key, required this.open});
  final void Function(BuildContext) open;
  @override
  State<AuditOverlay> createState() => _AuditOverlayState();
}

class _AuditOverlayState extends State<AuditOverlay> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.open(context);
    });
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: SizedBox.expand());
}
