import '../widgets/home_commerce_section.dart';
import '../../../mock/customer_mock_scope.dart';
import '../../../referrals/ui/invite_friends_screen.dart';
import '../../../commerce/ui/cart_access.dart';
import '../../../wallet/data/wallet_api.dart';
import '../widgets/home_personal_section.dart';
import '../widgets/home_symbols.dart';
import 'package:flutter/material.dart';

import '../../../auth/data/customer_auth_api.dart';
import '../../../auth/models/customer_auth_models.dart';
import '../../../auth/state/customer_auth_controller.dart';
import '../../../commerce/models/storefront.dart';
import '../../../commerce/state/commerce_controller.dart';
import '../../../commerce/ui/commerce_home_screen.dart';
import '../../../commerce/ui/commerce_search_screen.dart';
import '../../../commerce/ui/commerce_scope.dart';
import '../../../dispatch/models/dispatch_models.dart' show ParcelOption;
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
import '../widgets/active_order_card.dart';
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
  /// True while ride, parcel or truck bookings show "Active Orders".
  final _bookingsActive = ValueNotifier(false);

  @override
  void dispose() {
    _bookingsActive.dispose();
    super.dispose();
  }

  /// "Parcel to Lekki Phase 1": the first part of the address.
  static String _toPlace(String what, String address) {
    final place = address.split(',').first.trim();
    return place.isEmpty ? what : '$what to $place';
  }

  /// What is happening now, in words. No times are invented.
  static String _rideDetail(String status, {bool parcel = false}) =>
      switch (status) {
        'scheduled' => 'Booked for later',
        'searching' || 'pendingMatch' || 'awaitingAcceptance' =>
          parcel ? 'Finding a rider near you' : 'Finding a driver near you',
        'accepted' || 'enRoutePickup' =>
          parcel ? 'Rider on the way to pickup' : 'Driver on the way to you',
        'arrivedAtPickup' =>
          parcel ? 'Rider at the pickup' : 'Your driver has arrived',
        'inTransit' ||
        'pickedUp' ||
        'enRouteDelivery' => 'On the way to the drop-off',
        'inProgress' => 'On your way',
        _ => 'Tap to see your trip',
      };

  /// Short pill labels for the home card, as in the reference.
  static String _shortStatus(String status, {bool rider = false}) =>
      switch (status) {
        'scheduled' => 'Scheduled',
        'searching' ||
        'pendingMatch' ||
        'awaitingAcceptance' => rider ? 'Finding Rider' : 'Finding Driver',
        'accepted' => 'Accepted',
        'enRoutePickup' => 'On the Way',
        'arrivedAtPickup' => rider ? 'At Pickup' : 'Driver Arrived',
        'pickedUp' => 'Picked Up',
        'inTransit' || 'enRouteDelivery' => 'In Transit',
        'inProgress' => 'On Trip',
        'delivered' => 'Delivered',
        _ => 'Active',
      };

  static double? _rideProgress(String status) => switch (status) {
    'scheduled' || 'searching' || 'pendingMatch' || 'awaitingAcceptance' => .08,
    'accepted' || 'enRoutePickup' => .3,
    'arrivedAtPickup' => .5,
    'inTransit' || 'pickedUp' || 'enRouteDelivery' || 'inProgress' => .78,
    _ => null,
  };

  Future<List<SavedLocation>>? _places;
  String? _placesToken;
  int _refreshGeneration = 0;

  Future<void> _refreshHome() async {
    if (!mounted) return;
    setState(() {
      _placesToken = null;
      _loadPlaces();
      _refreshGeneration++;
    });
    await Future.wait([
      commerceController.refreshStorefronts(),
      commerceController.loadOrders(),
    ]);
  }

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
          onSendByCar: (option) => _sendParcelByCar(context, option),
        ),
      ),
    );
  }

  /// Send parcel chose a car: close the bike flow and continue the same
  /// parcel as a Taxi parcel ride in the chosen class.
  void _sendParcelByCar(BuildContext context, ParcelOption option) {
    final ride = taxiController.state.activeBooking;
    if (ride != null && !ride.status.isTerminal) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'You already have a taxi trip in progress. Finish it first, or choose Bike.',
          ),
        ),
      );
      return;
    }
    final s = dispatchController.state;
    Navigator.of(context).pop();
    dispatchController.reset();
    taxiController.startParcelByCar(
      pickupAddress: s.pickupAddress,
      pickupLat: s.pickupLat,
      pickupLng: s.pickupLng,
      dropoffAddress: s.dropoffAddress,
      dropoffLat: s.dropoffLat,
      dropoffLng: s.dropoffLng,
      packageDesc: s.packageDesc,
      packageType: s.packageType,
      packageSize: s.packageSize?.wire ?? '',
      isFragile: s.isFragile,
      receiverName: s.receiverName,
      receiverPhone: s.receiverPhone,
      vehicleClass: option.vehicleClass,
    );
    _openTaxiFlow(context);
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
    final savedPlaces = walletApi == null || state.session == null
        ? null
        : HomePersonalSection(
            authApi: authApi,
            walletApi: walletApi,
            token: state.session!.accessToken,
            places: _places,
            onPlaces: _manageSavedPlaces,
            onPlaceSelected: (place) => _rideTo(context, place),
            onWallet: widget.onWallet,
            showWallet: false,
          );
    return CustomerHomeContent(
      preview: mock != null,
      onPreviewSettings: mock == null
          ? null
          : () => showCustomerMockControls(
              context,
              mock,
              onRefresh: () {
                _refreshHome();
              },
            ),
      locationLabel: places?.firstOrNull?.address
          .split(',')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty && s.toLowerCase() != 'nigeria')
          .lastOrNull,
      commerceSection: mock == null
          ? HomeCommerceSection(
              key: ValueKey(_refreshGeneration),
              scope: scope,
              savedPlaces: savedPlaces,
              onTrips: widget.onTrips,
              bookingsActive: _bookingsActive,
            )
          : AnimatedBuilder(
              animation: mock,
              builder: (_, _) => HomeCommerceSection(
                key: ValueKey((
                  _refreshGeneration,
                  mock.empty,
                  mock.unavailable,
                  mock.latency,
                  mock.lowBalance,
                  mock.offline,
                )),
                scope: scope,
                savedPlaces: savedPlaces,
                onTrips: widget.onTrips,
              ),
            ),
      onInvite: state.session == null
          ? null
          : () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => InviteFriendsScreen(session: state.session!),
              ),
            ),
      onMockMessages: widget.controller.isMock
          ? () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const _MockMessagesScreen()),
            )
          : null,
      onSupport: widget.onSupport,
      onSearch: () async {
        final domain = await showModalBottomSheet<CommerceDomain>(
          context: context,
          builder: (context) => SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const ListTile(title: Text('Search Karryam')),
                ListTile(
                  leading: const Icon(Icons.restaurant_outlined),
                  title: const Text('Food'),
                  onTap: () => Navigator.pop(context, CommerceDomain.food),
                ),
                ListTile(
                  leading: const Icon(Icons.shopping_basket_outlined),
                  title: const Text('Groceries'),
                  onTap: () => Navigator.pop(context, CommerceDomain.shop),
                ),
              ],
            ),
          ),
        );
        if (domain != null && context.mounted)
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) =>
                  CommerceSearchScreen(scope: scope, domain: domain),
            ),
          );
      },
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
              showPlaces: false,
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
      onRefresh: _refreshHome,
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
          final taxiOn = taxi != null && !taxi.status.isTerminal;
          final dispatchOn =
              dispatch != null &&
              (dispatch.status.isActive || dispatch.status.isSearching);
          final haulingOn = hauling != null && !hauling.status.isTerminal;
          final shown = taxiOn || dispatchOn || haulingOn;
          // The orders section below hides its own title while this one shows.
          if (_bookingsActive.value != shown) {
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => _bookingsActive.value = shown,
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (shown) ActiveOrdersHeader(onViewAll: widget.onTrips),
              if (taxiOn)
                ActiveOrderCard(
                  // A parcel sent by car shows as a parcel, not a ride.
                  image: taxi.isParcel
                      ? const ActiveOrderPicture.asset(
                          'assets/home/parcel-box.webp',
                        )
                      : const ActiveOrderPicture.icon(Icons.directions_car),
                  status: _shortStatus(taxi.status.name),
                  title: _toPlace(
                    taxi.isParcel ? 'Parcel' : 'Ride',
                    taxiController.state.dropoffAddress,
                  ),
                  subtitle: _rideDetail(taxi.status.name),
                  progress: _rideProgress(taxi.status.name),
                  endIcon: Icons.directions_car,
                  onTap: () => _openTaxiFlow(context),
                ),
              if (dispatchOn)
                ActiveOrderCard(
                  image: const ActiveOrderPicture.asset(
                    'assets/home/parcel-box.webp',
                  ),
                  status: _shortStatus(dispatch.status.name, rider: true),
                  title: _toPlace('Parcel', dispatch.dropoffAddress),
                  subtitle: _rideDetail(dispatch.status.name, parcel: true),
                  progress: _rideProgress(dispatch.status.name),
                  endIcon: Icons.two_wheeler,
                  onTap: () => _openDispatchFlow(context),
                ),
              if (haulingOn)
                ActiveOrderCard(
                  image: const ActiveOrderPicture.icon(Icons.local_shipping),
                  status: _shortStatus(hauling.status.name),
                  title: _toPlace('Truck', hauling.dropoffAddress),
                  subtitle: _rideDetail(hauling.status.name, parcel: true),
                  progress: _rideProgress(hauling.status.name),
                  onTap: () => _openHaulingFlow(context),
                ),
              if (shown) const SizedBox(height: 10),
            ],
          );
        },
      ),
    );
  }
}

class _MockMessagesScreen extends StatelessWidget {
  const _MockMessagesScreen();
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Messages')),
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const HomeEmptyArtwork(kind: 2),
            const SizedBox(height: 18),
            const Text(
              'No conversations yet',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Text(
              'Messages from shops and riders will appear here when you have an active order.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                height: 1.5,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
