import '../widgets/home_commerce_section.dart';
import '../../../mock/customer_mock_scope.dart';
import '../../../referrals/ui/invite_friends_screen.dart';
import '../../../commerce/ui/cart_access.dart';
import '../../../wallet/data/wallet_api.dart';
import '../widgets/home_personal_section.dart';
import 'package:flutter/material.dart';

import '../../../auth/data/customer_auth_api.dart';
import '../../../auth/models/customer_auth_models.dart';
import '../../../auth/state/customer_auth_controller.dart';
import '../../../commerce/models/storefront.dart';
import '../../../commerce/state/commerce_controller.dart';
import '../../../commerce/ui/commerce_home_screen.dart';
import '../../../commerce/ui/commerce_scope.dart';
import '../../../dispatch/state/dispatch_booking_controller.dart';
import '../../../dispatch/ui/dispatch_flow_screen.dart';
import '../../../hauling/data/places_api.dart';
import '../../../../shared/location_address.dart';
import '../../../hauling/state/hauling_booking_controller.dart';
import '../../../hauling/ui/hauling_flow_screen.dart';
import '../../../notifications/state/notification_controller.dart';
import '../../../taxi/state/taxi_booking_controller.dart';
import '../../../taxi/models/taxi_models.dart';
import '../../../taxi/ui/taxi_flow_screen.dart';
import '../widgets/customer_home_content.dart';

class CustomerHomeTab extends StatefulWidget {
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
    this.onSupport,
    this.notificationController,
    this.onRegisterServiceLauncher,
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
  final VoidCallback? onWallet, onSupport;
  final VoidCallback? onNotifications, onProfile, onTrips;
  final Future<void> Function()? onSavedPlaces;

  /// Drives the unread badge on the header bell.
  final NotificationController? notificationController;

  /// Hands the shell a way to open a service (0 Ride, 1 Send, 2 Truck,
  /// 3 Food, 4 Shop), for the services button in the bottom bar.
  final void Function(void Function(int index) open)? onRegisterServiceLauncher;

  @override
  State<CustomerHomeTab> createState() => _CustomerHomeTabState();
}

class _CustomerHomeTabState extends State<CustomerHomeTab> {
  Future<List<SavedLocation>>? _places;
  String? _placesToken;

  CustomerAuthController get controller => widget.controller;
  HaulingBookingController get haulingController => widget.haulingController;
  DispatchBookingController get dispatchController => widget.dispatchController;
  TaxiBookingController get taxiController => widget.taxiController;
  CommerceController get commerceController => widget.commerceController;
  CustomerAuthApi get authApi => widget.authApi;
  PlacesApi get placesApi => widget.placesApi;

  @override
  void initState() {
    super.initState();
    _loadPlaces();
    widget.onRegisterServiceLauncher?.call((index) {
      if (mounted) _onServiceTap(context, index);
    });
  }

  @override
  void didUpdateWidget(CustomerHomeTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    _loadPlaces();
  }

  /// Saved places feed both the quick destinations under "Where to?" and the
  /// "Your usual places" section, so they are fetched once per session.
  void _loadPlaces() {
    final token = widget.state.session?.accessToken;
    if (token == _placesToken) return;
    _placesToken = token;
    _places = token == null
        ? null
        : authApi.getSavedLocations(accessToken: token);
  }

  bool _openingSavedPlace = false;

  Future<void> _manageSavedPlaces() async {
    await widget.onSavedPlaces?.call();
    if (!mounted) return;
    setState(() {
      _placesToken = null;
      _loadPlaces();
    });
  }

  Future<void> _rideTo(BuildContext context, SavedLocation place) async {
    if (_openingSavedPlace) return;
    _openingSavedPlace = true;
    try {
      var address = place.address;
      final booking = taxiController.state.activeBooking;
      if (booking == null || booking.status.isTerminal) {
        if (!isReadableAddress(address)) {
          try {
            address =
                await widget.placesApi
                    .reverseGeocode(place.latitude, place.longitude)
                    .timeout(const Duration(seconds: 6)) ??
                '';
          } catch (_) {
            address = '';
          }
          if (!mounted || !context.mounted) return;
          if (!isReadableAddress(address)) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Update this saved address using Manage, then try again.',
                ),
              ),
            );
            return;
          }
        }
        if (!mounted || !context.mounted) return;
        final current = taxiController.state.activeBooking;
        if (current == null || current.status.isTerminal) {
          taxiController.reset();
          taxiController.startTaxiFlow();
          taxiController.selectMode(TaxiRideMode.ride);
          taxiController.setDropoff(
            address: address,
            lat: place.latitude,
            lng: place.longitude,
          );
        }
      }
      if (mounted && context.mounted) _openTaxiFlow(context);
    } finally {
      _openingSavedPlace = false;
    }
  }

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
        dispatchController.resetIfFinished();
        if (dispatchController.state.status == DispatchFlowStatus.idle) {
          dispatchController.reset();
          dispatchController.startDispatchFlow();
        }
        _openDispatchFlow(context);
      case 2:
        haulingController.resetIfFinished();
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
        break;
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
      listenable: Listenable.merge([
        commerceController,
        controller,
        ?widget.notificationController,
      ]),
      builder: (context, _) => FutureBuilder<List<SavedLocation>>(
        future: _places,
        builder: (context, places) => _content(context, scope, places.data),
      ),
    );
  }

  Widget _content(
    BuildContext context,
    CommerceScope scope,
    List<SavedLocation>? places,
  ) {
    final state = widget.state;
    final walletApi = widget.walletApi;
    final authState = controller.state;
    final mock = CustomerMockScope.maybeOf(context);
    return CustomerHomeContent(
      preview: mock != null,
      onPreviewSettings: mock == null ? null : () => showCustomerMockControls(context, mock, onRefresh: () { if (mounted) setState(() { _placesToken = null; _loadPlaces(); }); commerceController.refreshStorefronts(); commerceController.loadOrders(); }),
      locationLabel: places?.firstOrNull?.address.replaceFirst(RegExp(r',\s*Nigeria
      onInvite: state.session == null || mock != null ? null : () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => InviteFriendsScreen(session: state.session!))),
      onSupport: widget.onSupport,
      onCarts: () => openCustomerCarts(context, scope),
      cartCount: CommerceDomain.values.fold<int>(
        0,
        (sum, d) => sum + (commerceController.cart(d)?.itemCount ?? 0),
      ),
      personalSection: walletApi == null || state.session == null
          ? null
          : HomePersonalSection(
              authApi: authApi,
              walletApi: walletApi,
              token: state.session!.accessToken,
              places: _places,
              onPlaces: _manageSavedPlaces,
              onPlaceSelected: (place) => _rideTo(context, place),
              onWallet: widget.onWallet,
            ),
      firstName: state.session?.customer.firstName ?? state.profileFirstName,
      alertCount: widget.notificationController?.unreadCount ?? 0,
      profilePhotoUrl:
          authState.session?.customer.photoUrl ?? authState.profilePhotoUrl,
      quickPlaces: [
        for (final place in (places ?? const <SavedLocation>[]).take(3))
          HomeQuickPlace(
            label: place.title,
            isHome: place.title.trim().toLowerCase() == 'home',
            onTap: () => _rideTo(context, place),
          ),
      ],
      onNotifications: widget.onNotifications,
      onProfile: widget.onProfile,
      onTrips: widget.onTrips,
      onSavedPlaces: _manageSavedPlaces,
      onServiceTap: (index) => _onServiceTap(context, index),
      onRefresh: () async {
        await commerceController.refreshStorefronts();
        await commerceController.loadOrders();
      },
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
    );
  }
}
, caseSensitive: false), ''),
      commerceSection: mock == null ? HomeCommerceSection(scope: scope) : AnimatedBuilder(animation: mock, builder: (_, _) => HomeCommerceSection(key: ValueKey((mock.empty, mock.unavailable, mock.latency, mock.lowBalance)), scope: scope)),
      onInvite: state.session == null ? null : () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => InviteFriendsScreen(session: state.session!))),
      onSupport: widget.onProfile,
      onCarts: () => openCustomerCarts(context, scope),
      cartCount: CommerceDomain.values.fold<int>(
        0,
        (sum, d) => sum + (commerceController.cart(d)?.itemCount ?? 0),
      ),
      personalSection: walletApi == null || state.session == null
          ? null
          : HomePersonalSection(
              authApi: authApi,
              walletApi: walletApi,
              token: state.session!.accessToken,
              places: _places,
              onPlaces: _manageSavedPlaces,
              onPlaceSelected: (place) => _rideTo(context, place),
              onWallet: widget.onWallet,
            ),
      firstName: state.session?.customer.firstName ?? state.profileFirstName,
      alertCount: widget.notificationController?.unreadCount ?? 0,
      profilePhotoUrl:
          authState.session?.customer.photoUrl ?? authState.profilePhotoUrl,
      quickPlaces: [
        for (final place in (places ?? const <SavedLocation>[]).take(3))
          HomeQuickPlace(
            label: place.title,
            isHome: place.title.trim().toLowerCase() == 'home',
            onTap: () => _rideTo(context, place),
          ),
      ],
      onNotifications: widget.onNotifications,
      onProfile: widget.onProfile,
      onTrips: widget.onTrips,
      onSavedPlaces: _manageSavedPlaces,
      onServiceTap: (index) => _onServiceTap(context, index),
      onRefresh: () async {
        await commerceController.refreshStorefronts();
        await commerceController.loadOrders();
      },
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
    );
  }
}
