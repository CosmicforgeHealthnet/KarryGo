import '../../../chat/ui/driver_contact.dart';
import '../../../../shared/design/customer_colors.dart';
import '../../../../shared/design/customer_journey.dart';
import '../../../../shared/trip/trip_safety_actions.dart';
import '../../../mock/customer_mock_scope.dart';
import 'package:cosmicforge_logistics_ui_kit/cosmicforge_logistics_ui_kit.dart';
import 'package:flutter/material.dart';
import '../../../../shared/trip/tracking_markers.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import 'package:cosmicforge_logistics_live_tracking/cosmicforge_logistics_live_tracking.dart';

import '../../../../shared/widgets/figma_customer_widgets.dart';
import '../../../../shared/widgets/trip_eta_row.dart';
import '../../models/hauling_models.dart';
import '../../state/hauling_booking_controller.dart';
import '../widgets/hauling_map_widget.dart';
import '../widgets/hauling_trip_sheet_widgets.dart';
import '../widgets/hauling_waiting_card.dart';
import '../widgets/live_trip_scope.dart';

/// Live trip screen (Figma 1772 "Driver Assigned…" / 1773 "Trip has started."):
/// map + bottom sheet with status heading, vehicle line, driver block, stats,
/// progress slider and phase-specific actions.
class HaulingActiveTripView extends StatelessWidget {
  const HaulingActiveTripView({
    super.key,
    required this.controller,
    required this.state,
  });

  final HaulingBookingController controller;
  final HaulingBookingState state;

  bool get _tripStarted => [
    HaulingBookingStatus.pickedUp,
    HaulingBookingStatus.enRouteDelivery,
    HaulingBookingStatus.delivered,
  ].contains(state.activeBooking!.status);

  @override
  Widget build(BuildContext context) {
    final booking = state.activeBooking!;
    final driverLoc = state.providerLocation;
    final driverLatLng = (driverLoc != null && driverLoc.hasFix)
        ? LatLng(driverLoc.lat, driverLoc.lng)
        : null;

    // Before the cargo is aboard the customer is watching the driver close in
    // on the pickup; after it, the cargo run to the destination. Each leg has
    // its own route and its own progress.
    final beforePickup = booking.status.isBeforePickup;
    final legOrigin = beforePickup
        ? (driverLatLng != null
              ? TrackLatLng(driverLatLng.latitude, driverLatLng.longitude)
              : TrackLatLng(booking.pickupLat, booking.pickupLng))
        : TrackLatLng(booking.pickupLat, booking.pickupLng);
    final legDestination = beforePickup
        ? TrackLatLng(booking.pickupLat, booking.pickupLng)
        : TrackLatLng(booking.dropoffLat, booking.dropoffLng);

    return LiveTripScope(
      vehicle: driverLoc?.asTrackPoint,
      leg: beforePickup ? TripLeg.toPickup : TripLeg.toDropoff,
      origin: legOrigin,
      destination: legDestination,
      routePolyline: booking.activeRoutePolyline,
      builder: (context, tracking) => _buildScreen(context, tracking),
    );
  }

  Widget _buildScreen(BuildContext context, LiveTripTracking tracking) {
    final booking = state.activeBooking!;
    final pickupLatLng = LatLng(booking.pickupLat, booking.pickupLng);
    final dropoffLatLng = LatLng(booking.dropoffLat, booking.dropoffLng);
    final driverLoc = state.providerLocation;
    final driverLatLng = (driverLoc != null && driverLoc.hasFix)
        ? LatLng(driverLoc.lat, driverLoc.lng)
        : null;
    final canCancel = [
      HaulingBookingStatus.accepted,
      HaulingBookingStatus.enRoutePickup,
    ].contains(booking.status);

    return JourneyPage(
      title: _heading(booking),
      subtitle: _subtitle(booking.status),
      onBack: () => Navigator.maybePop(context),
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(28),
          child: SizedBox(
            height: 240,
            child: HaulingMapWidget(
              pickupLatLng: pickupLatLng,
              dropoffLatLng: dropoffLatLng,
              driverLatLng: driverLatLng,
              liveTrack: tracking.controller,
              routePolyline: booking.activeRoutePolyline,
              modernTracking: true,
              vehicle: TrackingVehicle.truck,
              beforePickup: booking.status.isBeforePickup,
              nextLegPolyline: booking.routeDropoffPolyline,
            ),
          ),
        ),
        const SizedBox(height: 24),
        JourneyCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (state.providerSnapshot != null)
                HaulingDriverProfileBlock(provider: state.providerSnapshot!)
              else
                const SizedBox(height: 64),
              const SizedBox(height: 18),

              HaulingTripStatsRow(
                distanceKm: booking.distanceKm,
                fareKobo: booking.displayFareKobo > 0
                    ? booking.displayFareKobo
                    : null,
              ),
              const SizedBox(height: 18),

              HaulingTripProgressSlider(
                progress: tracking.progress.legFraction,
                showTruck: _tripStarted,
              ),
              const SizedBox(height: 20),
              if (state.providerLocation?.pickupEta != null ||
                  state.providerLocation?.dropoffEta != null) ...[
                TripEtaRow(
                  pickupEta: state.providerLocation?.pickupEta,
                  dropoffEta: state.providerLocation?.dropoffEta,
                ),
                const SizedBox(height: 16),
              ],
              if (booking.status == HaulingBookingStatus.arrivedAtPickup ||
                  booking.status == HaulingBookingStatus.enRouteDelivery) ...[
                HaulingWaitingCard(
                  status: booking.status,
                  load: controller.loadWaiting,
                ),
                const SizedBox(height: 16),
              ],

              if (booking.status == HaulingBookingStatus.arrivedAtPickup) ...[
                _PickupVerificationSection(
                  controller: controller,
                  verified: state.pickupVerifiedLocally,
                  isLoading: state.isLoading,
                ),
                const SizedBox(height: 20),
              ],

              if (booking.status == HaulingBookingStatus.enRouteDelivery) ...[
                CosmicforgeLogisticsVerificationCodeCard(
                  title: 'Delivery verification code',
                  subtitle:
                      'Share this code with your driver to confirm delivery.',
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

              // The goods travel without the customer: in-app Message and
              // Call until delivery; the phone call only until chat is on.
              if (_tripStarted && booking.providerId != null) ...[
                DriverContact(
                  reference: '${booking.id}:${booking.providerId}',
                  fallback: HaulingPillButton(
                    label: 'Call Driver',
                    onPressed: () =>
                        _callDriver(context, state.providerSnapshot?.phone),
                  ),
                ),
                const SizedBox(height: 16),
              ],
              if (_tripStarted)
                _TripActionCircles(
                  onShare: () => _shareTrip(context, booking),
                  onReport: () => _report(context, booking),
                  onSos: () => _sos(context, booking),
                )
              else
                Row(
                  children: [
                    Expanded(
                      // In-app Message and Call once the haul's chat exists
                      // (no numbers on either side); the phone call only
                      // until chat is switched on.
                      child: DriverContact(
                        reference: booking.providerId == null
                            ? null
                            : '${booking.id}:${booking.providerId}',
                        fallback: HaulingPillButton(
                          label: 'Call Driver',
                          onPressed: () => _callDriver(
                            context,
                            state.providerSnapshot?.phone,
                          ),
                        ),
                      ),
                    ),
                    if (canCancel) ...[
                      const SizedBox(width: 12),
                      Expanded(
                        child: HaulingPillButton(
                          label: 'Cancel Truck',
                          background: const Color(0xFFF8E5E0),
                          isLoading: state.isLoading,
                          onPressed: () => _confirmCancel(context),
                        ),
                      ),
                    ],
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }

  // ─── Copy ───────────────────────────────────────────────────────────────────

  String _heading(HaulageBooking booking) {
    switch (booking.status) {
      case HaulingBookingStatus.accepted:
      case HaulingBookingStatus.enRoutePickup:
        final eta = _etaToPickupMinutes(booking);
        if (eta != null) {
          return 'Driver Assigned, arriving in $eta minute${eta == 1 ? '' : 's'}';
        }
        return 'Driver Assigned, arriving soon';
      case HaulingBookingStatus.arrivedAtPickup:
        return 'Driver has arrived.';
      default:
        return 'Trip has started.';
    }
  }

  String _subtitle(HaulingBookingStatus status) => switch (status) {
    HaulingBookingStatus.accepted || HaulingBookingStatus.enRoutePickup =>
      'The driver has accepted your request, they are on their way to you.',
    HaulingBookingStatus.arrivedAtPickup =>
      'Your driver is at the pickup location.',
    _ => 'Your trip has started, enjoy your ride.',
  };

  /// Minutes for the driver to reach pickup, from the live location fix.
  int? _etaToPickupMinutes(HaulageBooking booking) {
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

  bool _isMock(BuildContext context) =>
      CustomerMockScope.maybeOf(context) != null;

  Future<void> _callDriver(BuildContext context, String? phone) async {
    if (_isMock(context)) {
      showJourneyToast(
        context,
        'Mock call connected. No phone call has been placed.',
      );
      return;
    }
    await callPhone(context, phone);
  }

  Future<void> _shareTrip(BuildContext context, HaulageBooking booking) {
    final driver = state.providerSnapshot?.displayName ?? 'a Karryam driver';
    final plate = state.truckSnapshot?.plateNumber ?? '';
    return shareTrip(
      context,
      'I am on a Karryam truck trip with $driver'
      '${plate.isNotEmpty ? ' ($plate)' : ''}.\n'
      'From: ${booking.pickupAddress}\n'
      'To: ${booking.dropoffAddress}\n'
      'Trip ref: ${booking.id}',
    );
  }

  Future<void> _report(BuildContext context, HaulageBooking booking) =>
      reportTripProblem(
        context,
        serviceType: 'hauling',
        bookingReference: booking.id,
      );

  Future<void> _sos(BuildContext context, HaulageBooking booking) async {
    if (_isMock(context)) {
      showJourneyToast(context, 'Mock SOS. No emergency call has been placed.');
      return;
    }
    await triggerSos(
      context,
      serviceType: 'hauling',
      bookingReference: booking.id,
    );
  }

  Future<void> _confirmCancel(BuildContext context) async {
    final confirmed = await showJourneyConfirm(
      context,
      title: 'Cancel this truck booking?',
      message:
          'Your driver has already been assigned. Confirm to request cancellation.',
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

// ─── Pickup handover verification (customer verifies the driver) ─────────────

class _PickupVerificationSection extends StatelessWidget {
  const _PickupVerificationSection({
    required this.controller,
    required this.verified,
    required this.isLoading,
  });

  final HaulingBookingController controller;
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
                'Driver verified. Waiting for them to start the trip.',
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
      label: 'Verify your driver',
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
        title: 'Verify your driver',
        subtitle:
            'Scan the QR code on your driver\'s screen, or enter the code they read out.',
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

// ─── Share Trip / Report / SOS circles (Figma 1773) ───────────────────────────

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
          label: 'Share Trip',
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
