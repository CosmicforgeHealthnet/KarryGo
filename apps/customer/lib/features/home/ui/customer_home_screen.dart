import 'package:flutter/material.dart';

import '../../../app/app_routes.dart';
import '../../../shared/widgets/figma_customer_widgets.dart';
import '../../auth/data/customer_auth_api.dart';
import '../../auth/state/customer_auth_controller.dart';
import '../../commerce/state/commerce_controller.dart';
import '../../dispatch/state/dispatch_booking_controller.dart';
import '../../hauling/data/places_api.dart';
import '../../hauling/state/hauling_booking_controller.dart';
import '../../media/data/media_upload_service.dart';
import '../../notifications/state/notification_controller.dart';
import '../../profile/ui/customer_profile_screen.dart';
import '../../taxi/state/taxi_booking_controller.dart';
import '../../support/data/support_api.dart';
import '../../wallet/data/wallet_api.dart';
import 'tabs/customer_home_tab.dart';
import 'tabs/customer_notifications_tab.dart';
import 'tabs/customer_trips_tab.dart';
import 'widgets/customer_home_bottom_nav.dart';

class CustomerHomeScreen extends StatefulWidget {
  const CustomerHomeScreen({
    super.key,
    required this.controller,
    required this.state,
    required this.authApi,
    required this.supportApi,
    required this.walletApi,
    required this.mediaUploadService,
    required this.haulingController,
    required this.dispatchController,
    required this.taxiController,
    required this.commerceController,
    required this.placesApi,
    required this.notificationController,
  });

  final CustomerAuthController controller;
  final CustomerAuthState state;
  final CustomerAuthApi authApi;
  final SupportApi supportApi;
  final WalletApi walletApi;
  final MediaUploadService mediaUploadService;
  final HaulingBookingController haulingController;
  final DispatchBookingController dispatchController;
  final TaxiBookingController taxiController;
  final CommerceController commerceController;
  final PlacesApi placesApi;
  final NotificationController notificationController;

  @override
  State<CustomerHomeScreen> createState() => _CustomerHomeScreenState();
}

class _CustomerHomeScreenState extends State<CustomerHomeScreen> {
  int _selectedIndex = 0;

  @override
  Widget build(BuildContext context) {
    final session = widget.state.session;

    return Scaffold(
      key: const ValueKey(CustomerAppRoutes.home),
      backgroundColor: CustomerFigmaColors.surface,
      body: IndexedStack(
        index: _selectedIndex,
        children: [
          CustomerHomeTab(
            state: widget.state,
            controller: widget.controller,
            haulingController: widget.haulingController,
            dispatchController: widget.dispatchController,
            taxiController: widget.taxiController,
            commerceController: widget.commerceController,
            authApi: widget.authApi,
            placesApi: widget.placesApi,
          ),
          CustomerTripsTab(
            controller: widget.haulingController,
            dispatchController: widget.dispatchController,
            taxiController: widget.taxiController,
            placesApi: widget.placesApi,
          ),
          CustomerNotificationsTab(controller: widget.notificationController),
          session == null
              ? const _ProfilePlaceholder()
              : CustomerProfileScreen(
                  session: session,
                  api: widget.authApi,
                  supportApi: widget.supportApi,
                  walletApi: widget.walletApi,
                  controller: widget.controller,
                  mediaUploadService: widget.mediaUploadService,
                  placesApi: widget.placesApi,
                  isTabView: true,
                ),
        ],
      ),
      bottomNavigationBar: AnimatedBuilder(
        animation: widget.notificationController,
        builder: (context, _) => CustomerHomeBottomNav(
          selectedIndex: _selectedIndex,
          alertsBadgeCount: widget.notificationController.unreadCount,
          onTap: (i) {
            setState(() => _selectedIndex = i);
            // Refresh the bookings list each time the Trips tab is opened.
            if (i == 1) {
              widget.haulingController.loadHistory();
              widget.dispatchController.loadHistory();
              widget.taxiController.loadHistory();
            }
            // Opening Alerts advances the read marker, clears the unread
            // badge, and refreshes the feed.
            if (i == 2) {
              widget.notificationController.openFeed();
            }
          },
        ),
      ),
    );
  }
}

class _ProfilePlaceholder extends StatelessWidget {
  const _ProfilePlaceholder();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: CustomerFigmaColors.surface,
      body: Center(
        child: CircularProgressIndicator(color: CustomerFigmaColors.primary),
      ),
    );
  }
}
