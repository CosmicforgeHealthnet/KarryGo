import '../../../../shared/design/customer_colors.dart';
import '../../../../shared/design/customer_tab_header.dart';
import '../../../../shared/design/customer_journey.dart';
import '../../../../shared/design/customer_icons.dart';
import '../../../trips/ui/trip_history_design.dart';
import '../../../taxi/ui/views/taxi_trip_detail_screen.dart';
import 'package:flutter/material.dart';

import '../../../dispatch/models/dispatch_models.dart' as dispatch;
import '../../../dispatch/state/dispatch_booking_controller.dart';
import '../../../dispatch/ui/dispatch_flow_screen.dart';
import '../../../dispatch/ui/views/dispatch_trip_detail_screen.dart';
import '../../../hauling/data/places_api.dart';
import '../../../hauling/models/hauling_models.dart';
import '../../../hauling/state/hauling_booking_controller.dart';
import '../../../hauling/ui/hauling_flow_screen.dart';
import '../../../hauling/ui/views/hauling_trip_detail_screen.dart';
import '../../../taxi/models/taxi_models.dart' as taxi;
import '../../../taxi/state/taxi_booking_controller.dart';
import '../../../taxi/ui/taxi_flow_screen.dart';

/// "My Trips" — lists the customer's truck bookings, bike deliveries AND car
/// rides in a single feed split across four tabs (Past / Ongoing / Upcoming /
/// Cancelled). Backed by each controller's `loadHistory()` / `bookingHistory`.
class CustomerTripsTab extends StatefulWidget {
  const CustomerTripsTab({
    super.key,
    required this.controller,
    required this.dispatchController,
    required this.taxiController,
    required this.placesApi,
    this.onCommerceOrders,
  });

  final HaulingBookingController controller;
  final DispatchBookingController dispatchController;
  final TaxiBookingController taxiController;
  final PlacesApi placesApi;
  final VoidCallback? onCommerceOrders;

  @override
  State<CustomerTripsTab> createState() => _CustomerTripsTabState();
}

// ─── Merged trip entry (service discriminator) ────────────────────────────────

sealed class _TripEntry {
  DateTime get sortDate;
}

class _HaulingEntry extends _TripEntry {
  _HaulingEntry(this.booking);
  final HaulageBooking booking;
  @override
  DateTime get sortDate => booking.createdAt;
}

class _DispatchEntry extends _TripEntry {
  _DispatchEntry(this.booking);
  final dispatch.DispatchBooking booking;
  @override
  DateTime get sortDate => booking.createdAt;
}

class _TaxiEntry extends _TripEntry {
  _TaxiEntry(this.booking);
  final taxi.TaxiBooking booking;
  // A taxi booking's created_at is optional on the wire; fall back to the
  // epoch so a malformed row sorts last instead of crashing the list.
  @override
  DateTime get sortDate =>
      booking.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
}

class _CustomerTripsTabState extends State<CustomerTripsTab>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  bool _loadedOnce = false;
  int _service = 0;

  // Lazily-loaded provider snapshots, keyed by provider id, so trip cards can
  // show the driver/rider name without an N+1 fetch blocking the first render.
  // Hauling and dispatch providers live in different services, so two caches.
  final Map<String, ProviderSnapshot> _providers = {};
  final Set<String> _providerInFlight = {};
  final Map<String, ProviderSnapshot> _riders = {};
  final Set<String> _riderInFlight = {};

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    await Future.wait([
      widget.controller.loadHistory(),
      widget.dispatchController.loadHistory(),
      widget.taxiController.loadHistory(),
    ]);
    if (!mounted) return;
    setState(() => _loadedOnce = true);
    _prefetchProviders();
    _prefetchRiders();
  }

  void _prefetchProviders() {
    final token = widget.controller.accessTokenForWallet;
    if (token == null) return;
    for (final b in widget.controller.state.bookingHistory) {
      final id = b.providerId;
      if (id == null || id.isEmpty) continue;
      if (_providers.containsKey(id) || _providerInFlight.contains(id)) {
        continue;
      }
      _providerInFlight.add(id);
      widget.controller.api
          .getBookingProvider(accessToken: token, bookingId: b.id)
          .then((p) {
            if (!mounted) return;
            setState(() {
              if (p != null) _providers[id] = p;
              _providerInFlight.remove(id);
            });
          })
          .catchError((_) {
            _providerInFlight.remove(id);
          });
    }
  }

  void _prefetchRiders() {
    final token = widget.dispatchController.accessTokenForWallet;
    if (token == null) return;
    for (final b in widget.dispatchController.state.bookingHistory) {
      final id = b.providerId;
      if (id == null || id.isEmpty) continue;
      if (_riders.containsKey(id) || _riderInFlight.contains(id)) continue;
      _riderInFlight.add(id);
      widget.dispatchController.api
          .getProvider(accessToken: token, providerId: id)
          .then((p) {
            if (!mounted) return;
            setState(() {
              _riders[id] = p;
              _riderInFlight.remove(id);
            });
          })
          .catchError((_) {
            _riderInFlight.remove(id);
          });
    }
  }

  void _onHaulingTap(HaulageBooking booking) {
    final status = booking.status;
    if (status.isActive || status.isSearching) {
      widget.controller.openActiveBooking(booking);
      Navigator.of(context).push(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => HaulingFlowScreen(
            controller: widget.controller,
            placesApi: widget.placesApi,
          ),
        ),
      );
    } else {
      Navigator.of(context)
          .push(
            MaterialPageRoute(
              builder: (_) => HaulingTripDetailScreen(
                booking: booking,
                controller: widget.controller,
                placesApi: widget.placesApi,
              ),
            ),
          )
          .then((_) => _load());
    }
  }

  /// Finished rides open their receipt; active rides resume live status updates.
  void _onTaxiTap(taxi.TaxiBooking booking) {
    if (booking.status.isTerminal) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => TaxiTripDetailScreen(
            booking: booking,
            controller: widget.taxiController,
            placesApi: widget.placesApi,
          ),
        ),
      ).then((_) {
        if (mounted) _load();
      });
      return;
    }
    widget.taxiController.openActiveBooking(booking);
    Navigator.of(context)
        .push(
          MaterialPageRoute(
            fullscreenDialog: true,
            builder: (_) => TaxiFlowScreen(
              controller: widget.taxiController,
              placesApi: widget.placesApi,
            ),
          ),
        )
        .then((_) {
          if (mounted) _load();
        });
  }

  void _onDispatchTap(dispatch.DispatchBooking booking) {
    final status = booking.status;
    if (status.isActive ||
        status.isSearching ||
        status == dispatch.DispatchBookingStatus.delivered) {
      widget.dispatchController.openActiveBooking(booking);
      Navigator.of(context).push(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => DispatchFlowScreen(
            controller: widget.dispatchController,
            placesApi: widget.placesApi,
          ),
        ),
      );
    } else {
      Navigator.of(context)
          .push(
            MaterialPageRoute(
              builder: (_) => DispatchTripDetailScreen(
                booking: booking,
                controller: widget.dispatchController,
                placesApi: widget.placesApi,
              ),
            ),
          )
          .then((_) => _load());
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: customerColor(
        context,
        journeyPaper,
        role: CustomerColorRole.surface,
      ),
      body: SafeArea(
        bottom: false,
        child: AnimatedBuilder(
          animation: Listenable.merge([
            widget.controller,
            widget.dispatchController,
            widget.taxiController,
          ]),
          builder: (context, _) {
            final hauling = widget.controller.state.bookingHistory;
            final dispatchAll = widget.dispatchController.state.bookingHistory;
            final taxiAll = widget.taxiController.state.bookingHistory;

            // A delivered trip is treated as completed here: the driver/rider has
            // dropped off the cargo; it only awaits the customer review (or the
            // provider-side completion) to flip to `completed` server-side.
            final past = <_TripEntry>[
              ...hauling
                  .where(
                    (b) =>
                        b.status == HaulingBookingStatus.completed ||
                        b.status == HaulingBookingStatus.delivered,
                  )
                  .map(_HaulingEntry.new),
              ...dispatchAll
                  .where(
                    (b) =>
                        b.status == dispatch.DispatchBookingStatus.completed ||
                        b.status == dispatch.DispatchBookingStatus.delivered,
                  )
                  .map(_DispatchEntry.new),
              ...taxiAll
                  .where((b) => b.status == taxi.TaxiBookingStatus.completed)
                  .map(_TaxiEntry.new),
            ];
            final ongoing = <_TripEntry>[
              ...hauling
                  .where(
                    (b) =>
                        !b.isUpcoming &&
                        (b.status.isSearching || b.status.isActive),
                  )
                  .map(_HaulingEntry.new),
              ...dispatchAll
                  .where((b) => b.status.isSearching || b.status.isActive)
                  .map(_DispatchEntry.new),
              ...taxiAll
                  .where(
                    (b) =>
                        !b.isUpcoming &&
                        (b.status.isSearching || b.status.isActive),
                  )
                  .map(_TaxiEntry.new),
            ];
            // Dispatch deliveries have no scheduling; hauling and taxi both do.
            final upcoming = <_TripEntry>[
              ...hauling.where((b) => b.isUpcoming).map(_HaulingEntry.new),
              ...taxiAll.where((b) => b.isUpcoming).map(_TaxiEntry.new),
            ];
            final cancelled = <_TripEntry>[
              ...hauling
                  .where(
                    (b) =>
                        b.status == HaulingBookingStatus.cancelled ||
                        b.status == HaulingBookingStatus.unmatched,
                  )
                  .map(_HaulingEntry.new),
              ...dispatchAll
                  .where(
                    (b) =>
                        b.status == dispatch.DispatchBookingStatus.cancelled ||
                        b.status == dispatch.DispatchBookingStatus.unmatched,
                  )
                  .map(_DispatchEntry.new),
              ...taxiAll
                  .where(
                    (b) =>
                        b.status == taxi.TaxiBookingStatus.cancelled ||
                        b.status == taxi.TaxiBookingStatus.unmatched,
                  )
                  .map(_TaxiEntry.new),
            ];
            for (final list in [past, ongoing, upcoming, cancelled]) {
              list.sort((a, b) => b.sortDate.compareTo(a.sortDate));
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if ([
                  widget.controller.historyError,
                  widget.dispatchController.historyError,
                  widget.taxiController.historyError,
                ].any((e) => e != null))
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 22),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Some trips could not be refreshed.',
                            style: TextStyle(
                              fontSize: 13,
                              color: customerColor(
                                context,
                                Color(0xFF985445),
                                role: CustomerColorRole.foreground,
                              ),
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: _load,
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                const CustomerTabHeader(
                  title: 'Orders',
                  subtitle: 'Your rides, deliveries and purchases.',
                ),
                if (widget.onCommerceOrders != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 0, 22, 16),
                    child: OutlinedButton.icon(
                      onPressed: widget.onCommerceOrders,
                      icon: const Icon(Icons.shopping_bag_outlined),
                      label: const Text('Food & shop orders'),
                    ),
                  ),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 22),
                  child: Row(
                    children: [
                      for (final entry in [
                        (0, 'All services'),
                        (1, 'Car'),
                        (2, 'Bike'),
                        (3, 'Truck'),
                      ])
                        Padding(
                          padding: const EdgeInsets.only(right: 9),
                          child: ChoiceChip(
                            label: Text(entry.$2),
                            selected: _service == entry.$1,
                            selectedColor: customerColor(
                              context,
                              const Color(0xFFE6F2E8),
                              role: CustomerColorRole.surface,
                            ),
                            checkmarkColor: customerColor(
                              context,
                              const Color(0xFF326F60),
                              role: CustomerColorRole.surface,
                            ),
                            labelStyle: TextStyle(
                              fontSize: 14,
                              color: customerColor(
                                context,
                                journeyInk,
                                role: CustomerColorRole.foreground,
                              ),
                            ),
                            onSelected: (_) =>
                                setState(() => _service = entry.$1),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                TabBar(
                  controller: _tabController,
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  labelColor: customerColor(
                    context,
                    journeyInk,
                    role: CustomerColorRole.foreground,
                  ),
                  unselectedLabelColor: customerColor(
                    context,
                    journeyMuted,
                    role: CustomerColorRole.foreground,
                  ),
                  indicatorColor: customerColor(
                    context,
                    const Color(0xFF438773),
                    role: CustomerColorRole.surface,
                  ),
                  dividerColor: customerColor(
                    context,
                    const Color(0xFFE8EDE7),
                    role: CustomerColorRole.surface,
                  ),
                  labelStyle: const TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                  tabs: const [
                    Tab(text: 'Past'),
                    Tab(text: 'Ongoing'),
                    Tab(text: 'Upcoming'),
                    Tab(text: 'Cancelled'),
                  ],
                ),
                Expanded(
                  child: TabBarView(
                    controller: _tabController,
                    children: [
                      _tripList(past, 'No completed trips yet.'),
                      _tripList(ongoing, 'No ongoing trips.'),
                      _tripList(upcoming, 'No upcoming trips.'),
                      _tripList(cancelled, 'No cancelled trips.'),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _tripList(List<_TripEntry> entries, String emptyText) {
    final filtered = entries
        .where(
          (e) =>
              _service == 0 ||
              (_service == 1 && e is _TaxiEntry) ||
              (_service == 2 && e is _DispatchEntry) ||
              (_service == 3 && e is _HaulingEntry),
        )
        .toList();
    return RefreshIndicator(
      color: customerColor(
        context,
        const Color(0xFF438773),
        role: CustomerColorRole.surface,
      ),
      onRefresh: _load,
      child: filtered.isEmpty
          ? _EmptyOrLoading(loaded: _loadedOnce, message: emptyText)
          : ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                22,
                20,
                22,
                MediaQuery.paddingOf(context).bottom + 28,
              ),
              itemCount: filtered.length,
              itemBuilder: (context, i) => switch (filtered[i]) {
                _HaulingEntry(booking: final b) => TripHistoryCard(
                  service: 'Truck delivery',
                  kind: 'truck',
                  status: b.status.name,
                  statusLabel: b.status.displayLabel,
                  pickup: b.pickupAddress,
                  dropoff: b.dropoffAddress,
                  fare: b.displayFareKobo,
                  date: b.scheduledAt ?? b.createdAt,
                  provider: b.providerId == null
                      ? null
                      : _providers[b.providerId]?.displayName,
                  onTap: () => _onHaulingTap(b),
                ),
                _DispatchEntry(booking: final b) => TripHistoryCard(
                  service: 'Bike delivery',
                  kind: 'parcel',
                  status: b.status.name,
                  statusLabel: b.status.displayLabel,
                  pickup: b.pickupAddress,
                  dropoff: b.dropoffAddress,
                  fare: b.displayFareKobo,
                  date: b.createdAt,
                  provider: b.providerId == null
                      ? null
                      : _riders[b.providerId]?.displayName,
                  onTap: () => _onDispatchTap(b),
                ),
                _TaxiEntry(booking: final b) => TripHistoryCard(
                  service: b.isParcel ? 'Parcel by car' : 'Car ride',
                  kind: 'car',
                  status: b.status.name,
                  statusLabel: b.status.displayLabel,
                  pickup: b.pickup?.address ?? '',
                  dropoff: b.dropoff?.address ?? '',
                  fare: b.displayFareKobo,
                  date: b.scheduledAt ?? b.createdAt,
                  onTap: () => _onTaxiTap(b),
                ),
              },
            ),
    );
  }
}

class _EmptyOrLoading extends StatelessWidget {
  const _EmptyOrLoading({required this.loaded, required this.message});
  final bool loaded;
  final String message;
  @override
  Widget build(BuildContext context) => ListView(
    physics: const AlwaysScrollableScrollPhysics(),
    padding: EdgeInsets.fromLTRB(
      30,
      30,
      30,
      MediaQuery.paddingOf(context).bottom + 30,
    ),
    children: [
      const SizedBox(height: 55),
      if (!loaded)
        const Center(child: CircularProgressIndicator())
      else ...[
        Center(
          child: CustomerIcon(
            CustomerSymbol.trips,
            size: 62,
            color: customerColor(
              context,
              Color(0xFF789787),
              role: CustomerColorRole.foreground,
            ),
          ),
        ),
        const SizedBox(height: 25),
        Text(
          message,
          style: customerTextStyle(
            context,
            journeyTitle,
          ).copyWith(fontSize: 24),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        Text(
          'Your trips will appear here. Pull down to refresh or choose another filter.',
          style: customerTextStyle(context, journeyBody),
          textAlign: TextAlign.center,
        ),
      ],
    ],
  );
}
