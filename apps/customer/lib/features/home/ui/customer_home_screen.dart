import 'package:cosmicforge_logistics_ui_kit/cosmicforge_logistics_ui_kit.dart';
import '../../commerce/ui/orders_screen.dart';
import '../../commerce/ui/commerce_scope.dart';
import '../../../shared/design/customer_colors.dart';
import '../../wallet/ui/customer_wallet_screen.dart';
import '../../profile/ui/saved_locations/saved_locations_screen.dart';
import 'package:flutter/material.dart';
import '../../../shared/design/customer_icons.dart';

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
    this.tourController,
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

  /// Drives the first-login spotlight tour + replay. Null disables the tour
  /// (e.g. in widget tests / mock previews).
  final AppTourController? tourController;

  @override
  State<CustomerHomeScreen> createState() => _CustomerHomeScreenState();
}

class _CustomerHomeScreenState extends State<CustomerHomeScreen> {
  int _selectedIndex = 0;
  void Function(int index)? _openService;

  // Spotlight coach-mark targets on the always-mounted bottom bar.
  static const _tourTheme = TourTheme(
    tooltipBackground: Color(0xFF0B1F44),
    tooltipText: Colors.white,
    actionColor: Color(0xFF00C2A8),
    skipTextColor: Color(0xFFCBD5E1),
    overlayColor: Color(0xFF05124D),
    overlayOpacity: 0.82,
  );
  final _servicesTourKey = GlobalKey();
  final _ordersTourKey = GlobalKey();
  final _walletTourKey = GlobalKey();
  final _profileTourKey = GlobalKey();
  List<GlobalKey> get _tourKeys =>
      [_servicesTourKey, _ordersTourKey, _walletTourKey, _profileTourKey];

  @override
  void initState() {
    super.initState();
    final tour = widget.tourController;
    if (tour != null) {
      tour.register(_tourTheme);
      tour.addListener(_onTourSignal);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        tour.autoStartIfFirstTime(_tourKeys);
      });
    }
  }

  @override
  void dispose() {
    widget.tourController
      ?..removeListener(_onTourSignal)
      ..disposeScope();
    super.dispose();
  }

  void _onTourSignal() {
    final tour = widget.tourController;
    if (tour == null || !tour.takeReplayRequest()) return;
    // Replay runs on the home tab where the targets live.
    setState(() => _selectedIndex = 0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      tour.start(_tourKeys);
    });
  }

  /// The bottom bar's centre button: every service, one tap away.
  void _showServices() {
    const services = [
      (0, CustomerSymbol.car, 'Ride'),
      (1, CustomerSymbol.parcel, 'Send'),
      (4, CustomerSymbol.shop, 'Shop'),
      (3, CustomerSymbol.food, 'Food'),
      (2, CustomerSymbol.truck, 'Truck'),
    ];
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: customerColor(
        context,
        Colors.white,
        role: CustomerColorRole.surface,
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'All services',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: customerColor(
                    context,
                    const Color(0xFF0B1F44),
                    role: CustomerColorRole.foreground,
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  for (final (index, symbol, label) in services)
                    Expanded(
                      child: InkWell(
                        key: ValueKey('services-$label'),
                        borderRadius: BorderRadius.circular(16),
                        onTap: () {
                          Navigator.of(sheetContext).pop();
                          _selectTab(0);
                          _openService?.call(index);
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Column(
                            children: [
                              Container(
                                width: 56,
                                height: 56,
                                decoration: BoxDecoration(
                                  color: customerColor(
                                    context,
                                    const Color(0xFFE6F9F6),
                                    role: CustomerColorRole.brandSurface,
                                  ),
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: Center(
                                  child: CustomerIcon(
                                    symbol,
                                    size: 26,
                                    color: customerColor(
                                      context,
                                      const Color(0xFF007D6D),
                                      role: CustomerColorRole.foreground,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                label,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: customerColor(
                                    context,
                                    const Color(0xFF0B1F44),
                                    role: CustomerColorRole.foreground,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _selectTab(int index) {
    setState(() => _selectedIndex = index);
    if (index == 1) {
      widget.haulingController.loadHistory();
      widget.dispatchController.loadHistory();
      widget.taxiController.loadHistory();
    }
    if (index == 2) widget.notificationController.openFeed();
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.state.session;

    return Scaffold(
      key: const ValueKey(CustomerAppRoutes.home),
      backgroundColor: customerColor(
        context,
        CustomerFigmaColors.surface,
        role: CustomerColorRole.surface,
      ),
      body: IndexedStack(
        index: _selectedIndex,
        children: [
          CustomerHomeTab(
            walletApi: widget.walletApi,
            onWallet: () => _selectTab(3),
            notificationController: widget.notificationController,
            onNotifications: () => _selectTab(2),
            onProfile: () => _selectTab(4),
            onTrips: () => _selectTab(1),
            onRegisterServiceLauncher: (open) => _openService = open,
            onSavedPlaces: session == null
                ? null
                : () async {
                    await Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => SavedLocationsScreen(
                          session: session,
                          api: widget.authApi,
                          placesApi: widget.placesApi,
                        ),
                      ),
                    );
                  },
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
            onCommerceOrders: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => OrdersScreen(
                  scope: CommerceScope(
                    controller: widget.commerceController,
                    authApi: widget.authApi,
                    placesApi: widget.placesApi,
                  ),
                ),
              ),
            ),
            controller: widget.haulingController,
            dispatchController: widget.dispatchController,
            taxiController: widget.taxiController,
            placesApi: widget.placesApi,
          ),
          CustomerNotificationsTab(controller: widget.notificationController),
          session == null
              ? const _ProfilePlaceholder()
              : CustomerWalletScreen(
                  session: session,
                  walletApi: widget.walletApi,
                  supportApi: widget.supportApi,
                  authApi: widget.authApi,
                  onCustomerUpdated: widget.controller.applyCustomerUpdate,
                  embedded: true,
                ),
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
                  onReplayTour: widget.tourController == null
                      ? null
                      : () => widget.tourController!.requestReplay(),
                ),
        ],
      ),
      bottomNavigationBar: AnimatedBuilder(
        animation: widget.notificationController,
        builder: (context, _) => CustomerHomeBottomNav(
          selectedIndex: _selectedIndex,
          alertsBadgeCount: widget.notificationController.unreadCount,
          onTap: _selectTab,
          onServices: _showServices,
          tourTheme: widget.tourController == null ? null : _tourTheme,
          tourScope: widget.tourController?.scope,
          servicesTourKey: widget.tourController == null ? null : _servicesTourKey,
          ordersTourKey: widget.tourController == null ? null : _ordersTourKey,
          walletTourKey: widget.tourController == null ? null : _walletTourKey,
          profileTourKey: widget.tourController == null ? null : _profileTourKey,
        ),
      ),
    );
  }
}

class _ProfilePlaceholder extends StatelessWidget {
  const _ProfilePlaceholder();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: customerColor(
        context,
        CustomerFigmaColors.surface,
        role: CustomerColorRole.surface,
      ),
      body: Center(
        child: CircularProgressIndicator(
          color: customerColor(
            context,
            CustomerFigmaColors.primary,
            role: CustomerColorRole.surface,
          ),
        ),
      ),
    );
  }
}
