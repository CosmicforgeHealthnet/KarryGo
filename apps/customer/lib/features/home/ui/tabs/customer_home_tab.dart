import '../widgets/home_commerce_section.dart';
import '../../../commerce/ui/cart_access.dart';
import '../../../wallet/data/wallet_api.dart';
import '../widgets/home_personal_section.dart';
import 'package:flutter/material.dart';

import '../../../auth/data/customer_auth_api.dart';
import '../../../auth/state/customer_auth_controller.dart';
import '../../../commerce/models/storefront.dart';
import '../../../commerce/state/commerce_controller.dart';
import '../../../commerce/ui/commerce_home_screen.dart';
import '../../../commerce/ui/commerce_scope.dart';
import '../../../dispatch/state/dispatch_booking_controller.dart';
import '../../../dispatch/ui/dispatch_flow_screen.dart';
import '../../../hauling/data/places_api.dart';
import '../../../hauling/state/hauling_booking_controller.dart';
import '../../../hauling/ui/hauling_flow_screen.dart';
import '../../../taxi/state/taxi_booking_controller.dart';
import '../../../taxi/ui/taxi_flow_screen.dart';
import '../widgets/customer_home_content.dart';

class CustomerHomeTab extends StatelessWidget {
  const CustomerHomeTab({
    super.key,
    required this.state,
    required this.controller,
    required this.haulingController,
    required this.dispatchController,
    required this.taxiController,
    required this.commerceController,
    required this.authApi,
    required this.placesApi,
    this.onNotifications,
    this.onProfile,
    this.onTrips,
    this.onSavedPlaces,
    this.walletApi,
    this.onWallet,
  });

  final CustomerAuthState state;
  final CustomerAuthController controller;
  final HaulingBookingController haulingController;
  final DispatchBookingController dispatchController;
  final TaxiBookingController taxiController;
  final CommerceController commerceController;
  final CustomerAuthApi authApi;
  final PlacesApi placesApi;
  final WalletApi? walletApi;
  final VoidCallback? onWallet;
  final VoidCallback? onNotifications, onProfile, onTrips, onSavedPlaces;

  void _openCommerce(BuildContext context, CommerceDomain domain) {
    final scope = CommerceScope(
      controller: commerceController,
      authApi: authApi,
      placesApi: placesApi,
    );
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CommerceHomeScreen(scope: scope, domain: domain),
      ),
    );
  }

  void _openTaxiFlow(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) =>
            TaxiFlowScreen(controller: taxiController, placesApi: placesApi),
      ),
    );
  }

  void _openDispatchFlow(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => DispatchFlowScreen(
          controller: dispatchController,
          placesApi: placesApi,
        ),
      ),
    );
  }

  void _openHaulingFlow(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => HaulingFlowScreen(
          controller: haulingController,
          placesApi: placesApi,
        ),
      ),
    );
  }

  void _onServiceTap(BuildContext context, int index) {
    switch (index) {
      case 0:
        // Don't wipe a ride restored/in-progress from a previous session —
        // resume it instead of starting a fresh one.
        if (taxiController.state.status == TaxiFlowStatus.idle) {
          taxiController.reset();
          taxiController.startTaxiFlow();
        }
        _openTaxiFlow(context);
      case 1:
        // Don't wipe a booking restored/in-progress from a previous session —
        // resume it instead of starting a fresh one.
        if (dispatchController.state.status == DispatchFlowStatus.idle) {
          dispatchController.reset();
          dispatchController.startDispatchFlow();
        }
        _openDispatchFlow(context);
      case 2:
        if (haulingController.state.status == HaulingFlowStatus.idle) {
          haulingController.reset();
          haulingController.startHaulingFlow();
        }
        _openHaulingFlow(context);
      case 3:
        _openCommerce(context, CommerceDomain.food);
      case 4:
        _openCommerce(context, CommerceDomain.shop);
      default:
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Coming soon!'),
            duration: Duration(seconds: 2),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = CommerceScope(
      controller: commerceController,
      authApi: authApi,
      placesApi: placesApi,
    );
    return ListenableBuilder(
      listenable: commerceController,
      builder: (context, _) => CustomerHomeContent(
        commerceSection: HomeCommerceSection(scope: scope),
        onCarts: () => openCustomerCarts(context, scope),
        cartCount: CommerceDomain.values.fold<int>(
          0,
          (sum, d) => sum + (commerceController.cart(d)?.itemCount ?? 0),
        ),
        personalSection: walletApi == null || state.session == null
            ? null
            : HomePersonalSection(
                authApi: authApi,
                walletApi: walletApi!,
                token: state.session!.accessToken,
                onPlaces: onSavedPlaces,
                onWallet: onWallet,
              ),
        firstName: state.session?.customer.firstName ?? state.profileFirstName,
        onNotifications: onNotifications,
        onProfile: onProfile,
        onTrips: onTrips,
        onSavedPlaces: onSavedPlaces,
        onServiceTap: (index) => _onServiceTap(context, index),
        activeBookings: ListenableBuilder(
          listenable: Listenable.merge([
            taxiController,
            haulingController,
            dispatchController,
          ]),
          builder: (context, _) {
            final taxi = taxiController.state.activeBooking;
            final dispatch = dispatchController.state.activeBooking;
            final hauling = haulingController.state.activeBooking;
            return Column(
              children: [
                if (taxi != null && !taxi.status.isTerminal)
                  HomeBookingCard(
                    title: taxi.status.displayLabel,
                    destination: taxiController.state.dropoffAddress,
                    onTap: () => _openTaxiFlow(context),
                  ),
                if (dispatch != null && !dispatch.status.isTerminal)
                  HomeBookingCard(
                    title: dispatch.status.displayLabel,
                    destination: dispatch.dropoffAddress,
                    onTap: () => _openDispatchFlow(context),
                  ),
                if (hauling != null && !hauling.status.isTerminal)
                  HomeBookingCard(
                    title: hauling.status.displayLabel,
                    destination: hauling.dropoffAddress,
                    onTap: () => _openHaulingFlow(context),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
