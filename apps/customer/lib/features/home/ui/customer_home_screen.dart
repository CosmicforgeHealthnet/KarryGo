import 'package:cosmicforge_logistics_ui_kit/cosmicforge_logistics_ui_kit.dart';
import '../../commerce/ui/orders_screen.dart';
import '../../commerce/ui/commerce_scope.dart';
import '../../../shared/design/customer_colors.dart';
import '../../wallet/ui/customer_wallet_screen.dart';
import '../../profile/ui/saved_locations/saved_locations_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import '../../support/ui/support_chat_screen.dart';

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

class _CustomerHomeScreenState extends State<CustomerHomeScreen>
    with WidgetsBindingObserver {
  int _selectedIndex = 0;
  final _navigationVisible = ValueNotifier<bool>(true);

  bool _onScroll(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    if (notification.metrics.pixels <=
        notification.metrics.minScrollExtent + 2) {
      _navigationVisible.value = true;
    } else if (notification is UserScrollNotification &&
        notification.direction != ScrollDirection.idle) {
      _navigationVisible.value =
          notification.direction == ScrollDirection.forward;
    } else if (notification is ScrollUpdateNotification &&
        notification.dragDetails != null) {
      final delta = notification.scrollDelta ?? 0;
      if (delta < 0) _navigationVisible.value = true;
      if (delta > 0 && notification.metrics.pixels > 8)
        _navigationVisible.value = false;
    }
    return false;
  }

  // Spotlight coach-mark targets on the always-mounted bottom bar: a white
  // card with the app's ink and teal over a neutral dim; in dark mode a deep
  // neutral card with light text and the bright teal.
  static const _lightTourTheme = TourTheme(
    tooltipBackground: Colors.white,
    tooltipText: CustomerFigmaColors.text,
    actionColor: CustomerFigmaColors.darkGreenAlt,
    skipTextColor: CustomerFigmaColors.muted,
    overlayColor: Colors.black,
    overlayOpacity: 0.66,
  );
  static const _darkTourTheme = TourTheme(
    tooltipBackground: Color(0xFF1F2624),
    tooltipText: Color(0xFFF2F5F4),
    actionColor: CustomerFigmaColors.primary,
    skipTextColor: Color(0xFFA3AFAC),
    overlayColor: Colors.black,
    overlayOpacity: 0.72,
  );
  TourTheme _tourTheme = _lightTourTheme;
  final _ordersTourKey = GlobalKey();
  final _walletTourKey = GlobalKey();
  final _profileTourKey = GlobalKey();
  List<GlobalKey> get _tourKeys => [
    _ordersTourKey,
    _walletTourKey,
    _profileTourKey,
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final tour = widget.tourController;
    if (tour != null) {
      tour.register(_tourTheme);
      tour.addListener(_onTourSignal);
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        await _showTabsForTour();
        if (mounted) tour.autoStartIfFirstTime(_tourKeys);
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final theme = Theme.of(context).brightness == Brightness.dark
        ? _darkTourTheme
        : _lightTourTheme;
    if (!identical(theme, _tourTheme)) {
      _tourTheme = theme;
      widget.tourController?.updateTheme(theme);
    }
  }

  @override
  void dispose() {
    _navigationVisible.dispose();
    WidgetsBinding.instance.removeObserver(this);
    widget.tourController
      ?..removeListener(_onTourSignal)
      ..disposeScope();
    super.dispose();
  }

  // Coming back to the app refreshes stores and orders, so a restaurant
  // that just closed or an order that just moved shows without a restart.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      widget.commerceController.refreshStorefronts();
      widget.commerceController.loadOrders();
    }
  }

  void _onTourSignal() {
    final tour = widget.tourController;
    if (tour == null || !tour.takeReplayRequest()) return;
    // Replay runs on the home tab where the targets live.
    setState(() => _selectedIndex = 0);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await _showTabsForTour();
      if (mounted) tour.start(_tourKeys);
    });
  }

  /// The tour points at the bottom tabs, which hide while scrolling: bring
  /// them back and let the slide finish before the spotlight measures them.
  Future<void> _showTabsForTour() async {
    if (_navigationVisible.value) return;
    _navigationVisible.value = true;
    await Future<void>.delayed(const Duration(milliseconds: 260));
  }

  void _selectTab(int index) {
    _navigationVisible.value = true;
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
      extendBody: true,
      body: NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: IndexedStack(
          index: _selectedIndex,
          children: [
            CustomerHomeTab(
              walletApi: widget.walletApi,
              onWallet: () => _selectTab(3),
              notificationController: widget.notificationController,
              onNotifications: () => _selectTab(2),
              onProfile: () => _selectTab(4),
              onSupport: session == null
                  ? null
                  : () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => SupportChatScreen(
                          session: session,
                          supportApi: widget.supportApi,
                        ),
                      ),
                    ),
              onTrips: () => _selectTab(1),
              onRegisterServiceLauncher: (_) {},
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
      ),
      bottomNavigationBar: ValueListenableBuilder<bool>(
        valueListenable: _navigationVisible,
        builder: (context, visible, child) => IgnorePointer(
          ignoring: !visible,
          child: AnimatedSlide(
            offset: visible ? Offset.zero : const Offset(0, 1.1),
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            child: child,
          ),
        ),
        child: AnimatedBuilder(
          animation: widget.notificationController,
          builder: (context, _) => CustomerHomeBottomNav(
            selectedIndex: _selectedIndex,
            alertsBadgeCount: widget.notificationController.unreadCount,
            onTap: _selectTab,
            tourTheme: widget.tourController == null ? null : _tourTheme,
            tourScope: widget.tourController?.scope,
            ordersTourKey: widget.tourController == null
                ? null
                : _ordersTourKey,
            walletTourKey: widget.tourController == null
                ? null
                : _walletTourKey,
            profileTourKey: widget.tourController == null
                ? null
                : _profileTourKey,
          ),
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
