import 'package:flutter/material.dart';
import '../../profile/state/provider_profile_controller.dart';
import '../../../shared/widgets/dispatch_icon.dart';
import '../../../shared/widgets/async_content.dart';
import '../../offline/ui/offline_updates_screen.dart';

import '../../availability/state/availability_controller.dart';
import '../../requests/data/request_model.dart';
import '../../../core/app_mode.dart';
import '../../../core/theme/theme_extensions.dart';

import 'widgets/header_bar.dart';
import 'widgets/live_dispatch_map.dart';
import '../../missions/ui/delivery_operations_screen.dart';
import '../../trips/state/trips_controller.dart';

export '../../requests/data/request_model.dart' show RequestModel;
export 'sheets/offline_sheet.dart' show OfflineSheet;
export 'sheets/incoming_requests_sheet.dart' show IncomingRequestsSheet;
export 'sheets/trip_sheet.dart' show TripSheet;
export 'sheets/trip_started_sheet.dart' show TripStartedSheet;

enum TripState {
  offline,
  online,
  arriving,
  arrivedAtPickup,
  tripStarted,
  tripCompleted,
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.tripStateNotifier,
    required this.activeRequestNotifier,
    required this.availabilityController,
    this.onOpenNotifications,
    this.onLocateMe,
    this.onOpenAccount,
    this.onOpenTrip,
    this.tripsController,
    this.onToggleStatus,
    this.todayEarningsDisplay = '—',
    this.acceptanceRateDisplay = '—',
    this.avatarImageProvider,
    this.profileController,
  });

  final ValueNotifier<TripState> tripStateNotifier;
  final ValueNotifier<RequestModel?> activeRequestNotifier;
  final AvailabilityController availabilityController;
  final VoidCallback? onOpenNotifications;
  final VoidCallback? onLocateMe;
  final VoidCallback? onOpenAccount;
  final VoidCallback? onOpenTrip;
  final TripsController? tripsController;

  /// Called when the status pill in the header is tapped. Parent decides
  /// whether that means "go online" or "go offline" based on current state.
  final VoidCallback? onToggleStatus;

  final String todayEarningsDisplay;
  final String acceptanceRateDisplay;
  final ImageProvider? avatarImageProvider;
  final ProviderProfileController? profileController;

  @override
  HomeScreenState createState() => HomeScreenState();
}

class HomeScreenState extends State<HomeScreen> {
  String? _availabilityError;
  TripState get _tripState => widget.tripStateNotifier.value;

  @override
  void initState() {
    super.initState();
    widget.tripStateNotifier.addListener(_onNotifierChanged);
    widget.activeRequestNotifier.addListener(_onNotifierChanged);
    widget.availabilityController.addListener(_onNotifierChanged);
    widget.tripsController?.addListener(_onNotifierChanged);
    widget.profileController?.addListener(_onNotifierChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _loadInitialAvailability();
        widget.availabilityController.refreshLocation();
      }
    });
  }

  @override
  void dispose() {
    widget.tripStateNotifier.removeListener(_onNotifierChanged);
    widget.activeRequestNotifier.removeListener(_onNotifierChanged);
    widget.availabilityController.removeListener(_onNotifierChanged);
    widget.tripsController?.removeListener(_onNotifierChanged);
    widget.profileController?.removeListener(_onNotifierChanged);
    super.dispose();
  }

  void _onNotifierChanged() => setState(() {});

  void _update(
    TripState newState, {
    RequestModel? request,
    bool clearRequest = false,
  }) {
    if (clearRequest) widget.activeRequestNotifier.value = null;
    if (request != null) widget.activeRequestNotifier.value = request;
    widget.tripStateNotifier.value = newState;
  }

  Future<void> _loadInitialAvailability() async {
    setState(() => _availabilityError = null);
    final result = await widget.availabilityController.loadAvailability();
    if (!mounted) return;
    result.when(
      success: (avail) {
        if (avail.isOnline && _tripState == TripState.offline) {
          _update(TripState.online);
        }
        if (avail.isOffline && _tripState != TripState.offline) {
          _update(TripState.offline, clearRequest: true);
        }
      },
      failure: (error) => setState(() => _availabilityError = error.message),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.palette;
    final state = _tripState;
    final online = state != TripState.offline;
    final onDelivery = state != TripState.offline && state != TripState.online;
    final changing = widget.availabilityController.isChangingStatus;
    return SafeArea(
      bottom: false,
      child: LayoutBuilder(
        builder: (context, constraints) => Column(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: constraints.maxHeight * .55,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    HomeHeaderBar(
                      onOpenAccount: widget.onOpenAccount,
                      onOpenNotifications: widget.onOpenNotifications,
                      riderName: widget.profileController?.profile?.fullName,
                      avatarImageProvider:
                          widget.profileController?.avatarImageProvider ??
                          widget.avatarImageProvider,
                      onOpenDelivery: widget.tripsController?.activeTrip == null
                          ? null
                          : widget.onOpenTrip ??
                                () async {
                                  await Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => DeliveryOperationsScreen(
                                        tripId: widget
                                            .tripsController!
                                            .activeTrip!
                                            .id,
                                      ),
                                    ),
                                  );
                                  if (mounted)
                                    await widget.tripsController
                                        ?.loadActiveTrip();
                                },
                    ),
                    if (online)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Row(
                          children: [
                            Semantics(
                              label: 'Online',
                              child: DispatchIcon(
                                DispatchSymbol.broadcast,
                                size: 22,
                                color: c.success,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: onDelivery
                                  ? Text(
                                      'Delivery in progress',
                                      style: Theme.of(
                                        context,
                                      ).textTheme.bodyMedium,
                                    )
                                  : const SizedBox.shrink(),
                            ),
                            if (!onDelivery)
                              TextButton(
                                onPressed: changing
                                    ? null
                                    : widget.onToggleStatus,
                                style: TextButton.styleFrom(
                                  foregroundColor: c.danger,
                                ),
                                child: const Text('Go offline'),
                              ),
                          ],
                        ),
                      ),
                    if (widget.tripsController?.activeTripError != null)
                      ActionNotice(
                        message: widget.tripsController!.activeTripError!,
                        isError: true,
                        onRetry: () => widget.tripsController!.loadActiveTrip(),
                      ),
                    if (_availabilityError != null)
                      ActionNotice(
                        message: _availabilityError!,
                        isError: true,
                        onRetry: _loadInitialAvailability,
                      ),
                    const OfflineSyncNotice(),
                  ],
                ),
              ),
            ),
            Expanded(
              child: LiveDispatchMap(
                demo: AppModeConfig.instance.isMock,
                online: online,
                location: widget.availabilityController.lastLocation,
                trip: widget.tripsController?.activeTrip,
                stale: widget.availabilityController.hasStaleLocation,
                onRefreshLocation:
                    widget.availabilityController.refreshLocation,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
