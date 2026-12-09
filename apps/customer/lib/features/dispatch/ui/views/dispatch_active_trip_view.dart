import '../../../chat/ui/driver_contact.dart';
import '../../../../shared/design/customer_colors.dart';
import '../../../../shared/design/customer_journey.dart';
import 'package:cosmicforge_logistics_ui_kit/cosmicforge_logistics_ui_kit.dart';
import 'package:flutter/material.dart';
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
    return Scaffold(
      backgroundColor: const Color(0xFFF4F7F6),
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        title: const Text(
          'Delivery tracking',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: Color(0xFF102D39),
          ),
        ),
      ),
      body: Column(
        children: [
          Expanded(
            flex: 6,
            child: Stack(
              children: [
                Positioned.fill(
                  child: HaulingMapWidget(
                    pickupLatLng: pickupLatLng,
                    dropoffLatLng: dropoffLatLng,
                    driverLatLng: riderLatLng,
                    liveTrack: tracking.controller,
                    routePolyline: booking.activeRoutePolyline,
                    showDirectConnection: false,
                    modernTracking: true,
                  ),
                ),
                Positioned(
                  top: 16,
                  left: 16,
                  right: 16,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 13,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(18),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: .06),
                          blurRadius: 20,
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.local_shipping_outlined,
                          color: Color(0xFF007F78),
                          size: 24,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                status,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 15,
                                  color: Color(0xFF102D39),
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                inDelivery
                                    ? 'Heading to your delivery address'
                                    : booking.status ==
                                          DispatchBookingStatus.arrivedAtPickup
                                    ? booking.isShopDelivery
                                          ? 'The shop is handing your order to the rider'
                                          : 'Your rider is ready to collect'
                                    : 'Heading to the pickup point',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF455A5C),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (booking.activeRoutePolyline == null ||
                    booking.activeRoutePolyline!.isEmpty)
                  Positioned(
                    left: 16,
                    bottom: 18,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Text(
                        'Road route unavailable',
                        style: TextStyle(
                          fontSize: 11,
                          color: Color(0xFF647778),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            flex: 6,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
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
                  const SizedBox(height: 16),
                  if (!booking.isShopDelivery &&
                      booking.status ==
                          DispatchBookingStatus.arrivedAtPickup) ...[
                    _PickupVerificationSection(
                      controller: controller,
                      verified: state.pickupVerified,
                      isLoading: state.isLoading,
                    ),
                    const SizedBox(height: 20),
                  ],

                  if (booking.status == DispatchBookingStatus.inTransit) ...[
                    CosmicforgeLogisticsVerificationCodeCard(
                      title: 'Delivery verification code',
                      subtitle:
                          'Share this code with your rider to confirm delivery.',
                      code: state.deliveryVerification?.code,
                      expiresAt: state.deliveryVerification?.expiresAt,
                      onResend: controller.resendDeliveryCode,
                      canResend: !state.isResendingCode,
                    ),
                    const SizedBox(height: 20),
                  ],

                  if (state.error != null) ...[
                    JourneyNotice(state.error!, tone: JourneyTone.error),
                    const SizedBox(height: 10),
                  ],

                  if (_tripStarted) ...[
                    // In-app Message and Call once the delivery's chat exists;
                    // the phone call only until chat is switched on.
                    DriverContact(
                      label: 'Message rider',
                      reference: booking.providerId == null
                          ? null
                          : '${booking.id}:${booking.providerId}',
                      fallback: riderPhone == null
                          ? const SizedBox.shrink()
                          : HaulingPillButton(
                              label: 'Call Rider',
                              onPressed: () => callPhone(context, riderPhone),
                            ),
                    ),
                    const SizedBox(height: 16),
                    _TripActionCircles(
                      onShare: () => _shareTrip(context, booking),
                      onReport: () => _report(context),
                      onSos: () => _sos(context),
                    ),
                  ] else
                    Row(
                      children: [
                        if (riderPhone != null || booking.providerId != null)
                          Expanded(
                            child: DriverContact(
                              label: 'Message rider',
                              reference: booking.providerId == null
                                  ? null
                                  : '${booking.id}:${booking.providerId}',
                              fallback: riderPhone == null
                                  ? const SizedBox.shrink()
                                  : HaulingPillButton(
                                      label: 'Call Rider',
                                      onPressed: () =>
                                          callPhone(context, riderPhone),
                                    ),
                            ),
                          ),
                        if ((riderPhone != null ||
                                booking.providerId != null) &&
                            canCancel)
                          const SizedBox(width: 12),
                        if (canCancel)
                          Expanded(
                            child: HaulingPillButton(
                              label: 'Cancel Delivery',
                              background: const Color(0xFFF8E5E0),
                              isLoading: state.isLoading,
                              onPressed: () => _confirmCancel(context),
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ─── Copy ───────────────────────────────────────────────────────────────────

  String _heading(DispatchBooking booking) {
    switch (booking.status) {
      case DispatchBookingStatus.accepted:
      case DispatchBookingStatus.enRoutePickup:
        final eta = _etaToPickupMinutes(booking);
        if (eta != null) {
          return 'Rider Assigned, arriving in $eta minute${eta == 1 ? '' : 's'}';
        }
        return 'Rider Assigned, arriving soon';
      case DispatchBookingStatus.arrivedAtPickup:
        return 'Rider has arrived.';
      default:
        return 'Package is on its way.';
    }
  }

  String _subtitle(DispatchBookingStatus status) => switch (status) {
    DispatchBookingStatus.accepted || DispatchBookingStatus.enRoutePickup =>
      'The rider has accepted your request, they are on their way to the pickup.',
    DispatchBookingStatus.arrivedAtPickup =>
      'Your rider is at the pickup location.',
    _ => 'Your package has been picked up and is heading to the receiver.',
  };

  /// Minutes for the rider to reach pickup, from the live location fix.
  int? _etaToPickupMinutes(DispatchBooking booking) {
    final serverEta = state.providerLocation?.pickupEta;
    if (serverEta != null) {
      return (serverEta.difference(DateTime.now()).inSeconds / 60).ceil().clamp(
        1,
        600,
      );
    }
    final loc = state.providerLocation;
    if (loc == null || !loc.hasFix) return null;
    final km = haulingHaversineKm(
      loc.lat,
      loc.lng,
      booking.pickupLat,
      booking.pickupLng,
    );
    return haulingEtaMinutes(km);
  }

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
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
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

// ─── Share / Report / SOS circles ─────────────────────────────────────────────

class _TripActionCircles extends StatelessWidget {
  const _TripActionCircles({
    required this.onShare,
    required this.onReport,
    required this.onSos,
  });

  final VoidCallback onShare;
  final VoidCallback onReport;
  final VoidCallback onSos;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceAround,
      children: [
        _ActionCircle(
          icon: Icons.shortcut,
          iconColor: customerColor(
            context,
            CustomerFigmaColors.text,
            role: CustomerColorRole.foreground,
          ),
          label: 'Share Delivery',
          onTap: onShare,
        ),
        _ActionCircle(
          icon: Icons.warning_amber_rounded,
          iconColor: customerColor(
            context,
            CustomerFigmaColors.text,
            role: CustomerColorRole.foreground,
          ),
          label: 'Report',
          onTap: onReport,
        ),
        _ActionCircle(
          icon: Icons.power_settings_new,
          iconColor: customerColor(
            context,
            const Color(0xFFA81717),
            role: CustomerColorRole.foreground,
          ),
          label: 'SOS',
          onTap: onSos,
        ),
      ],
    );
  }
}

class _ActionCircle extends StatelessWidget {
  const _ActionCircle({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final Color iconColor;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(
              color: customerColor(
                context,
                kHaulingCircleGrey,
                role: CustomerColorRole.surface,
              ),
              shape: BoxShape.circle,
            ),
            child: Icon(
              icon,
              size: 26,
              color: customerColor(
                context,
                iconColor,
                role: CustomerColorRole.foreground,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            label,
            style: TextStyle(
              color: customerColor(
                context,
                CustomerFigmaColors.text,
                role: CustomerColorRole.foreground,
              ),
              fontSize: 16,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
