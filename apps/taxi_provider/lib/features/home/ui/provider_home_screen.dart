import '../../fuel/fuel_prompt.dart';
import '../../../core/location/driver_location.dart';
import '../../../core/location/location_gate.dart';
import '../../../core/motion/karryam_motion.dart';
import '../../../core/widgets/karryam_ui.dart';
import 'package:flutter/material.dart';

import '../../../app/driver_services.dart';
import '../../auth/data/provider_auth_api.dart';
import '../../auth/state/provider_auth_controller.dart';
import '../../earnings/models/earnings_insights.dart';
import '../../earnings/ui/provider_earnings_screen.dart';
import '../../notifications/ui/notifications_screen.dart';
import '../../support/ui/sos_sheet.dart';
import '../../trips/ui/trips_screen.dart';
import '../../profile/ui/provider_profile_screen.dart';
import '../data/provider_api.dart';
import '../models/provider_booking.dart';
import '../state/provider_home_controller.dart';
import 'screens/provider_active_trip_screen.dart';
import 'screens/provider_dashboard_screen.dart';

/// Signed-in shell. An active trip takes over the whole screen — a driver
/// mid-job should not be able to wander off into earnings and lose the one
/// button that matters.
class ProviderHomeScreen extends StatefulWidget {
  const ProviderHomeScreen({
    super.key,
    required this.controller,
    required this.authController,
    required this.api,
    required this.authApi,
    required this.services,
  });

  final ProviderHomeController controller;
  final ProviderAuthController authController;
  final ProviderApi api;
  final ProviderAuthApi authApi;
  final DriverServices services;

  @override
  State<ProviderHomeScreen> createState() => _ProviderHomeScreenState();
}

class _ProviderHomeScreenState extends State<ProviderHomeScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _transition = AnimationController(
    vsync: this,
    duration: KarryamMotion.emphasis,
    value: 1,
  );

  /// +1 when moving to a tab on the right, -1 to the left: the new tab
  /// glides in from that side.
  double _direction = 1;
  @override
  void dispose() {
    if (widget.controller.onWentOnline == _promptFuelPrice) {
      widget.controller.onWentOnline = null;
    }
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_observeTripCompletion);
    _transition.dispose();
    _driverLocation.dispose();
    super.dispose();
  }

  int _tab = 0;
  final _trips = GlobalKey<TripsScreenState>();
  int? _todayEarningsKobo;
  EarningsInsights? _todayInsights;
  final _locationGate = const LocationGate();
  final _driverLocation = DriverLocation();
  LocationIssue _locationIssue = LocationIssue.none;

  /// Issues already sent to settings automatically this session. Each is
  /// opened for the driver once; after that the home banner offers it, so
  /// coming back without fixing it never bounces them straight out again.
  final _autoFixed = <LocationIssue>{};
  bool _todayEarningsLoading = true;
  String? _lastActiveBookingId;

  void _openNotifications() => Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => NotificationsScreen(taxi: widget.services.taxi),
    ),
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lastActiveBookingId = widget.controller.state.activeBooking?.id;
    widget.controller.addListener(_observeTripCompletion);
    widget.controller.initialize();
    widget.controller.onWentOnline = _promptFuelPrice;
    _loadTodayEarnings();
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkLocation());
  }

  /// Rechecks location and, the first time each problem is seen, takes the
  /// driver straight to the screen that fixes it.
  Future<void> _checkLocation({bool auto = true}) async {
    var issue = await _locationGate.check();
    while (mounted && auto && issue != LocationIssue.none) {
      if (!_autoFixed.add(issue)) break;
      setState(() => _locationIssue = issue);
      await _locationGate.fix(issue);
      // Settings screens return when the driver comes back (handled on
      // resume); the permission dialog returns its answer right here.
      if (issue != LocationIssue.permissionDenied) return;
      issue = await _locationGate.check();
    }
    if (mounted) setState(() => _locationIssue = issue);
  }

  Future<void> _fixLocation() async {
    await _locationGate.fix(_locationIssue);
    if (_locationIssue == LocationIssue.permissionDenied) {
      await _checkLocation(auto: false);
    }
  }

  void _observeTripCompletion() {
    final activeId = widget.controller.state.activeBooking?.id;
    if (_lastActiveBookingId != null && activeId == null) {
      _loadTodayEarnings(silent: true);
    }
    _lastActiveBookingId = activeId;
  }

  Future<void> _loadTodayEarnings({bool silent = false}) async {
    final token = widget.authController.state.accessToken;
    if (token == null) return;
    if (!silent && mounted) setState(() => _todayEarningsLoading = true);
    try {
      final now = DateTime.now();
      final start = DateTime(now.year, now.month, now.day);
      final data = await widget.api.getEarningsInsights(
        accessToken: token,
        from: start,
        until: now,
      );
      if (!mounted) return;
      setState(() {
        final insights = EarningsInsights.fromJson(data);
        _todayInsights = insights;
        _todayEarningsKobo = insights.grossEarningsKobo;
        _todayEarningsLoading = false;
      });
    } catch (_) {
      // Reporting must never block availability or trip actions.
      if (!mounted) return;
      setState(() {
        _todayEarningsKobo = null;
        _todayInsights = null;
        _todayEarningsLoading = false;
      });
    }
  }

  Future<void> _refreshHome() async {
    await Future.wait([
      widget.controller.refreshBookings(),
      _loadTodayEarnings(silent: true),
    ]);
  }

  void _selectTab(int index) {
    if (index == _tab) return;
    setState(() {
      _direction = index > _tab ? 1 : -1;
      _tab = index;
    });
    if (index == 1) _trips.currentState?.reload();
    if (!KarryamMotion.reduced(context)) _transition.forward(from: 0);
  }

  /// The first time each day the driver goes online, ask what they paid for
  /// fuel. Skipped while a trip is on screen.
  Future<void> _promptFuelPrice() async {
    if (!mounted || widget.controller.state.activeBooking != null) return;
    if (!await FuelPromptSchedule.claimToday() || !mounted) return;
    await showFuelPriceSheet(
      context,
      report: widget.controller.reportFuelPrice,
      prompted: true,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The server expires a driver's online status if heartbeats stop while
    // the app is in the background; reconcile as soon as it comes back.
    if (state == AppLifecycleState.resumed) {
      widget.controller.resync();
      _checkLocation();
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([widget.controller, widget.authController]),
      builder: (context, _) {
        final active = widget.controller.state.activeBooking;
        // Accepting a job grows the trip screen up out of the home screen;
        // finishing one settles the home screen back in.
        return AnimatedSwitcher(
          duration: KarryamMotion.of(context, KarryamMotion.emphasis),
          switchInCurve: KarryamMotion.enter,
          switchOutCurve: KarryamMotion.exit,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: Tween(begin: .94, end: 1.0).animate(animation),
              child: child,
            ),
          ),
          child: active != null
              ? KeyedSubtree(
                  key: const ValueKey('trip'),
                  child: _tripScreen(context, active),
                )
              : KeyedSubtree(
                  key: const ValueKey('home'),
                  child: _homeShell(context),
                ),
        );
      },
    );
  }

  Widget _tripScreen(BuildContext context, ProviderBooking active) =>
      ProviderActiveTripScreen(
        controller: widget.controller,
        booking: active,
        onSos: () => showSosSheet(
          context,
          api: widget.services.support,
          tripId: active.id,
        ),
      );

  Widget _homeShell(BuildContext context) => KarryamBackdrop(
    child: Scaffold(
      backgroundColor: Colors.transparent,
      body: AnimatedBuilder(
        animation: _transition,
        builder: (context, child) {
          final t = KarryamMotion.enter.transform(_transition.value);
          return Opacity(
            opacity: (.2 + .8 * t).clamp(0.0, 1.0),
            child: Transform.translate(
              offset: Offset(28 * _direction * (1 - t), 0),
              child: child,
            ),
          );
        },
        child: IndexedStack(
          index: _tab,
          children: [
            ProviderDashboardScreen(
              controller: widget.controller,
              authController: widget.authController,
              onOpenNotifications: _openNotifications,
              todayEarningsKobo: _todayEarningsKobo,
              todayEarningsLoading: _todayEarningsLoading,
              onOpenEarnings: () => _selectTab(2),
              onOpenTrips: () => _selectTab(1),
              onRefresh: _refreshHome,
              todayInsights: _todayInsights,
              locationIssue: _locationIssue,
              location: _driverLocation,
              onFixLocation: _fixLocation,
            ),
            TripsScreen(key: _trips, api: widget.services.trips),
            ProviderEarningsScreen(
              api: widget.api,
              authController: widget.authController,
              loadTrips: widget.services.trips.listHistory,
            ),
            ProviderProfileScreen(
              authApi: widget.authApi,
              authController: widget.authController,
              homeController: widget.controller,
              services: widget.services,
            ),
          ],
        ),
      ),
      bottomNavigationBar: KarryamNavBar(
        selectedIndex: _tab,
        onSelected: _selectTab,
        items: const [
          KarryamNavItem(
            icon: Icons.home_outlined,
            selectedIcon: Icons.home_rounded,
            label: 'Home',
          ),
          KarryamNavItem(
            icon: Icons.local_taxi_outlined,
            selectedIcon: Icons.local_taxi_rounded,
            label: 'Trips',
          ),
          KarryamNavItem(
            icon: Icons.account_balance_wallet_outlined,
            selectedIcon: Icons.account_balance_wallet_rounded,
            label: 'Earnings',
          ),
          KarryamNavItem(
            icon: Icons.account_circle_outlined,
            selectedIcon: Icons.account_circle_rounded,
            label: 'Profile',
          ),
        ],
      ),
    ),
  );
}
