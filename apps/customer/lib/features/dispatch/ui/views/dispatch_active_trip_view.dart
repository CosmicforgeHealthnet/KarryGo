import '../../../chat/ui/driver_contact.dart';
import '../../../../shared/design/customer_colors.dart';
import '../../../../shared/design/customer_journey.dart';
import 'package:cosmicforge_logistics_ui_kit/cosmicforge_logistics_ui_kit.dart';
import 'package:flutter/material.dart';
import '../../../../shared/trip/tracking_markers.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../../../../shared/trip/trip_safety_actions.dart';

import 'package:cosmicforge_logistics_live_tracking/cosmicforge_logistics_live_tracking.dart';

import '../../../../shared/widgets/figma_customer_widgets.dart';
import '../widgets/delivery_tracking_card.dart';
import '../../../hauling/ui/widgets/hauling_map_widget.dart';
import '../../../hauling/ui/widgets/live_trip_scope.dart';
import '../../../hauling/ui/widgets/hauling_trip_sheet_widgets.dart';
import '../../models/dispatch_models.dart';
import '../../state/dispatch_booking_controller.dart';

/// Live delivery screen: map + bottom sheet with status heading, rider block,
/// stats, progress slider and phase-specific actions.
class DispatchActiveTripView extends StatelessWidget {
  const DispatchActiveTripView({
    super.key,
    required this.controller,
    required this.state,
  });

  final DispatchBookingController controller;
  final DispatchBookingState state;

  bool get _tripStarted => [
    DispatchBookingStatus.inTransit,
    DispatchBookingStatus.delivered,
  ].contains(state.activeBooking!.status);

  @override
  Widget build(BuildContext context) {
    final booking = state.activeBooking!;
    final riderLoc = state.providerLocation;
    final riderLatLng = (riderLoc != null && riderLoc.hasFix)
        ? LatLng(riderLoc.lat, riderLoc.lng)
        : null;

    // Before the package is aboard the customer is watching the rider close in
    // on the pickup; after it, the delivery run. Each leg has its own route
    // and its own progress.
    final beforePickup = booking.status.isBeforePickup;
    final legOrigin = beforePickup
        ? (riderLatLng != null
              ? TrackLatLng(riderLatLng.latitude, riderLatLng.longitude)
              : TrackLatLng(booking.pickupLat, booking.pickupLng))
        : TrackLatLng(booking.pickupLat, booking.pickupLng);
    final legDestination = beforePickup
        ? TrackLatLng(booking.pickupLat, booking.pickupLng)
        : TrackLatLng(booking.dropoffLat, booking.dropoffLng);

    return LiveTripScope(
      vehicle: riderLoc?.asTrackPoint,
      leg: beforePickup ? TripLeg.toPickup : TripLeg.toDropoff,
      origin: legOrigin,
      destination: legDestination,
      routePolyline: booking.activeRoutePolyline,
      // Bikes move slower through city traffic than trucks on the same roads.
      speedKmh: 18,
      builder: (context, tracking) => _buildScreen(context, tracking),
    );
  }

  Widget _buildScreen(BuildContext context, LiveTripTracking tracking) {
    final booking = state.activeBooking!;
    final colors = Theme.of(context).colorScheme;
    final pickupLatLng = LatLng(booking.pickupLat, booking.pickupLng);
    final dropoffLatLng = LatLng(booking.dropoffLat, booking.dropoffLng);
    final riderLoc = state.providerLocation;
    final riderLatLng = (riderLoc != null && riderLoc.hasFix)
        ? LatLng(riderLoc.lat, riderLoc.lng)
        : null;
    final contactPhone = state.riderContact?.phone ?? '';
    final riderPhone = contactPhone.isEmpty ? null : contactPhone;
    final canCancel = [
      DispatchBookingStatus.accepted,
      DispatchBookingStatus.enRoutePickup,
      DispatchBookingStatus.arrivedAtPickup,
    ].contains(booking.status);

    final inDelivery = !booking.status.isBeforePickup;
    final status = booking.status == DispatchBookingStatus.arrivedAtPickup
        ? 'Your rider is at pickup'
        : inDelivery
        ? 'Your delivery is on the way'
        : 'Your rider is on the way';
    final etaAt = inDelivery
        ? state.providerLocation?.dropoffEta
        : state.providerLocation?.pickupEta;
    final etaMinutes = etaAt == null
        ? null
        : (etaAt.difference(DateTime.now()).inSeconds / 60).ceil().clamp(
            1,
            600,
          );
    final detail = inDelivery
        ? 'Heading to the delivery address'
        : booking.status == DispatchBookingStatus.arrivedAtPickup
        ? booking.isShopDelivery
              ? 'The shop is handing your order to the rider'
              : 'Your rider is ready to collect'
        : 'Heading to the pickup point';
    final step = switch (booking.status) {
      DispatchBookingStatus.arrivedAtPickup => 1,
      DispatchBookingStatus.inTransit => 2,
      DispatchBookingStatus.delivered => 3,
      _ => 0,
    };
    final noRoute = booking.activeRoutePolyline.isEmpty;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: Stack(
        children: [
          // The map fills the screen; the trip lives in a sheet over it.
          Positioned.fill(
            bottom: MediaQuery.sizeOf(context).height * .38,
            child: HaulingMapWidget(
              pickupLatLng: pickupLatLng,
              dropoffLatLng: dropoffLatLng,
              driverLatLng: riderLatLng,
              liveTrack: tracking.controller,
              routePolyline: booking.activeRoutePolyline,
              showDirectConnection: false,
              modernTracking: true,
              vehicle: TrackingVehicle.bike,
              beforePickup: booking.status.isBeforePickup,
              nextLegPolyline: booking.routeDropoffPolyline,
              // Below the back-button row; above the trip sheet's top edge.
              controlsInset: EdgeInsets.only(
                top: MediaQuery.paddingOf(context).top + 56,
                bottom: MediaQuery.sizeOf(context).height * .08,
              ),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Row(
                children: [
                  _MapButton(
                    icon: Icons.arrow_back_rounded,
                    tooltip: 'Back',
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                  const Spacer(),
                  if (noRoute)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: colors.surface,
                        borderRadius: BorderRadius.circular(20),
                        boxShadow: _shadow,
                      ),
                      child: Text(
                        'Road route unavailable',
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          DraggableScrollableSheet(
            initialChildSize: .46,
            minChildSize: .3,
            maxChildSize: .92,
            builder: (context, scroll) => Container(
              decoration: BoxDecoration(
                color: Theme.of(context).scaffoldBackgroundColor,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(28),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: .10),
                    blurRadius: 24,
                    offset: const Offset(0, -4),
                  ),
                ],
              ),
              child: ListView(
                controller: scroll,
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: colors.outlineVariant,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  _StatusHeader(
                    title: status,
                    detail: detail,
                    etaMinutes: etaMinutes,
                  ),
                  const SizedBox(height: 14),
                  _TripProgress(step: step),
                  const SizedBox(height: 18),
                  DeliveryTrackingCard(
                    provider: state.providerSnapshot,
                    avatarUrl: controller.riderAvatarUrl,
                    imageHeaders: controller.riderImageHeaders,
                    pickup: booking.pickupAddress,
                    dropoff: booking.dropoffAddress,
                    inDelivery: inDelivery,
                    fareKobo: booking.displayFareKobo,
                    pickupEta: state.providerLocation?.pickupEta,
                    dropoffEta: state.providerLocation?.dropoffEta,
                  ),
                  if (riderPhone != null || booking.providerId != null) ...[
                    const SizedBox(height: 14),
                    DriverContact(
                      label: 'Message rider',
                      reference: booking.providerId == null
                          ? null
                          : '${booking.id}:${booking.providerId}',
                      fallback: riderPhone == null
                          ? const SizedBox.shrink()
                          : FilledButton.icon(
                              onPressed: () => callPhone(context, riderPhone),
                              icon: const Icon(Icons.call_rounded),
                              label: const Text('Call rider'),
                              style: FilledButton.styleFrom(
                                minimumSize: const Size.fromHeight(52),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                              ),
                            ),
                    ),
                  ],
                  if (!booking.isShopDelivery &&
                      booking.status ==
                          DispatchBookingStatus.arrivedAtPickup) ...[
                    const SizedBox(height: 16),
                    _PickupVerificationSection(
                      controller: controller,
                      verified: state.pickupVerified,
                      isLoading: state.isLoading,
                    ),
                  ],
                  if (booking.status == DispatchBookingStatus.inTransit) ...[
                    const SizedBox(height: 16),
                    CosmicforgeLogisticsVerificationCodeCard(
                      title: 'Delivery code',
                      subtitle: 'Give this to your rider when they arrive.',
                      code: state.deliveryVerification?.code,
                      expiresAt: state.deliveryVerification?.expiresAt,
                      onResend: controller.resendDeliveryCode,
                      canResend: !state.isResendingCode,
                    ),
                  ],
                  if (state.error != null) ...[
                    const SizedBox(height: 14),
                    JourneyNotice(state.error!, tone: JourneyTone.error),
                  ],
                  const SizedBox(height: 18),
                  _SafetyRow(
                    onShare: () => _shareTrip(context, booking),
                    onReport: () => _report(context),
                    onSos: _tripStarted ? () => _sos(context) : null,
                  ),
                  if (canCancel) ...[
                    const SizedBox(height: 6),
                    Center(
                      child: TextButton(
                        onPressed: state.isLoading
                            ? null
                            : () => _confirmCancel(context),
                        style: TextButton.styleFrom(
                          foregroundColor: colors.error,
                        ),
                        child: const Text('Cancel delivery'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ─── Copy ───────────────────────────────────────────────────────────────────

  // ─── Actions ────────────────────────────────────────────────────────────────

  Future<void> _shareTrip(BuildContext context, DispatchBooking booking) {
    final rider = state.providerSnapshot?.displayName ?? 'a Karryam rider';
    return shareTrip(
      context,
      'My package is on a Karryam bike delivery with $rider.\n'
      'From: ${booking.pickupAddress}\n'
      'To: ${booking.dropoffAddress}\n'
      'Delivery ref: ${booking.id}',
    );
  }

  void _report(BuildContext context) {
    final bookingId = state.activeBooking?.id;
    if (bookingId == null) return;
    reportTripProblem(
      context,
      serviceType: 'dispatch',
      bookingReference: bookingId,
    );
  }

  void _sos(BuildContext context) {
    triggerSos(
      context,
      serviceType: 'dispatch',
      bookingReference: state.activeBooking?.id,
    );
  }

  Future<void> _confirmCancel(BuildContext context) async {
    final confirmed = await showJourneyConfirm(
      context,
      title: 'Cancel this delivery?',
      message:
          'Your rider has already been assigned. Confirm to request cancellation.',
      action: 'Cancel booking',
      destructive: true,
    );
    if (confirmed) {
      await controller.cancelBooking(
        reason: 'Customer cancelled active booking',
      );
    }
  }
}

// ─── Pickup handover verification (customer verifies the rider) ──────────────

class _PickupVerificationSection extends StatelessWidget {
  const _PickupVerificationSection({
    required this.controller,
    required this.verified,
    required this.isLoading,
  });

  final DispatchBookingController controller;
  final bool verified;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    if (verified) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: customerColor(
            context,
            CustomerFigmaColors.primaryTint,
            role: CustomerColorRole.surface,
          ),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Icon(
              Icons.check_circle,
              color: customerColor(
                context,
                CustomerFigmaColors.primary,
                role: CustomerColorRole.foreground,
              ),
            ),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'Rider verified. Waiting for them to start the trip.',
                style: TextStyle(
                  color: customerColor(
                    context,
                    CustomerFigmaColors.text,
                    role: CustomerColorRole.foreground,
                  ),
                  fontSize: 16,
                ),
              ),
            ),
          ],
        ),
      );
    }
    return HaulingPillButton(
      label: 'Verify your rider',
      isLoading: isLoading,
      onPressed: () => _openVerifySheet(context),
    );
  }

  Future<void> _openVerifySheet(BuildContext context) async {
    final code = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      // The sheet draws its own handle.
      showDragHandle: false,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => const CosmicforgeLogisticsCodeEntrySheet(
        title: 'Verify your rider',
        subtitle:
            'Scan the QR code on your rider\'s screen, or enter the code they read out.',
      ),
    );
    if (code == null || code.isEmpty) return;
    final ok = await controller.verifyDriver(code);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            controller.state.error ?? 'Incorrect code. Please try again.',
          ),
        ),
      );
    }
  }
}

// ─── Small building blocks ──────────────────────────────────────────────────

final _shadow = [
  BoxShadow(
    color: Colors.black.withValues(alpha: .10),
    blurRadius: 16,
    offset: const Offset(0, 4),
  ),
];

class _MapButton extends StatelessWidget {
  const _MapButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      shape: BoxShape.circle,
      boxShadow: _shadow,
    ),
    child: IconButton(tooltip: tooltip, onPressed: onTap, icon: Icon(icon)),
  );
}

class _StatusHeader extends StatelessWidget {
  const _StatusHeader({
    required this.title,
    required this.detail,
    required this.etaMinutes,
  });
  final String title, detail;
  final int? etaMinutes;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 20,
                  height: 1.2,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -.3,
                  color: colors.onSurface,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                detail,
                style: TextStyle(fontSize: 14, color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
        if (etaMinutes != null) ...[
          const SizedBox(width: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: colors.primary.withValues(alpha: .12),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              children: [
                Text(
                  '$etaMinutes',
                  style: TextStyle(
                    fontSize: 20,
                    height: 1,
                    fontWeight: FontWeight.w800,
                    color: colors.primary,
                  ),
                ),
                Text(
                  'min',
                  style: TextStyle(fontSize: 11, color: colors.primary),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// Four steps: rider assigned, at pickup, on the way, delivered.
class _TripProgress extends StatelessWidget {
  const _TripProgress({required this.step});
  final int step;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      children: [
        for (var i = 0; i < 4; i++) ...[
          if (i > 0) const SizedBox(width: 6),
          Expanded(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              height: 5,
              decoration: BoxDecoration(
                color: i <= step ? colors.primary : colors.outlineVariant,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _SafetyRow extends StatelessWidget {
  const _SafetyRow({
    required this.onShare,
    required this.onReport,
    required this.onSos,
  });
  final VoidCallback onShare, onReport;
  final VoidCallback? onSos;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget chip(IconData icon, String label, VoidCallback onTap, Color tint) =>
        Expanded(
          child: Material(
            color: colors.surface,
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Column(
                  children: [
                    Icon(icon, size: 22, color: tint),
                    const SizedBox(height: 4),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: colors.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
    return Row(
      children: [
        chip(Icons.ios_share_rounded, 'Share', onShare, colors.primary),
        const SizedBox(width: 10),
        chip(Icons.flag_outlined, 'Report', onReport, colors.onSurfaceVariant),
        if (onSos != null) ...[
          const SizedBox(width: 10),
          chip(Icons.sos_rounded, 'SOS', onSos!, colors.error),
        ],
      ],
    );
  }
}
