import '../../../chat/ui/driver_contact.dart';
import '../../../../shared/design/customer_colors.dart';
import '../../../../shared/design/customer_journey.dart';
import 'package:cosmicforge_logistics_ui_kit/cosmicforge_logistics_ui_kit.dart';
import 'package:flutter/material.dart';
import '../../../../shared/trip/tracking_markers.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../../../../shared/trip/trip_safety_actions.dart';
import '../../../../shared/trip/tracking_layout.dart';

import 'package:cosmicforge_logistics_live_tracking/cosmicforge_logistics_live_tracking.dart';

import '../../../../shared/widgets/figma_customer_widgets.dart';
import '../../../hauling/ui/widgets/hauling_map_widget.dart';
import '../../../hauling/ui/widgets/live_trip_scope.dart';
import '../../../hauling/ui/widgets/hauling_trip_sheet_widgets.dart';
import '../../models/dispatch_models.dart';
import '../../state/dispatch_booking_controller.dart';

/// Live delivery screen on the shared tracking layout: map, then a sheet with
/// status, progress, rider, delivery code and the delivery details.
class DispatchActiveTripView extends StatelessWidget {
  const DispatchActiveTripView({
    super.key,
    required this.controller,
    required this.state,
  });

  final DispatchBookingController controller;
  final DispatchBookingState state;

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

    final provider = state.providerSnapshot;
    final riderName = provider?.displayName.trim().isNotEmpty == true
        ? provider!.displayName.trim()
        : 'Your rider';
    final photoUrl = provider?.profilePhotoUrl;
    final publicPhoto =
        photoUrl != null && Uri.tryParse(photoUrl)?.scheme == 'https';
    final imageUrl = publicPhoto ? photoUrl : controller.riderAvatarUrl;
    final chatReference = booking.providerId == null
        ? null
        : '${booking.id}:${booking.providerId}';

    return TrackingScaffold(
      map: HaulingMapWidget(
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
      banner: noRoute
          ? Container(
              margin: const EdgeInsets.only(top: 6),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(20),
                boxShadow: trackingShadow,
              ),
              child: Text(
                'Road route unavailable',
                style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
              ),
            )
          : null,
      menu: [
        TrackingMenuItem(
          Icons.ios_share_rounded,
          'Share tracking',
          () => _shareTrip(context, booking),
        ),
        TrackingMenuItem(
          Icons.help_outline_rounded,
          'Get help',
          () => _report(context),
        ),
      ],
      children: [
        TrackingStatusHeader(
          title: status,
          detail: detail,
          etaMinutes: etaMinutes,
        ),
        const SizedBox(height: 14),
        TrackingProgress(step: step),
        const SizedBox(height: 20),
        TrackingRiderTile(
          name: riderName,
          subtitle: provider != null && provider.rating > 0
              ? '★ ${provider.rating.toStringAsFixed(1)} · ${provider.totalTrips} deliveries'
              : 'Your Karryam rider',
          photo: imageUrl == null
              ? null
              : Image.network(
                  imageUrl,
                  headers: publicPhoto ? null : controller.riderImageHeaders,
                  fit: BoxFit.cover,
                  errorBuilder: (context, error, stack) =>
                      TrackingInitials(name: riderName),
                ),
          chat: chatReference == null
              ? null
              : DriverContact(
                  label: null,
                  reference: chatReference,
                  fallback: const SizedBox.shrink(),
                ),
          onCall: riderPhone == null
              ? null
              : () => callPhone(context, riderPhone),
        ),
        if (!booking.isShopDelivery &&
            booking.status == DispatchBookingStatus.arrivedAtPickup) ...[
          const SizedBox(height: 18),
          _PickupVerificationSection(
            controller: controller,
            verified: state.pickupVerified,
            isLoading: state.isLoading,
          ),
        ],
        if (booking.status == DispatchBookingStatus.inTransit) ...[
          const SizedBox(height: 18),
          CosmicforgeLogisticsVerificationCodeCard(
            title: 'Delivery code',
            subtitle: 'Give it to your rider once you have the package.',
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
        TrackingSection(
          title: 'Delivery details',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TrackingStops(
                pickup: booking.pickupAddress,
                dropoff: booking.dropoffAddress,
              ),
              if (booking.displayFareKobo > 0) ...[
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Delivery fee',
                        style: TextStyle(
                          fontSize: 14,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                    Text(
                      '₦${(booking.displayFareKobo / 100).toStringAsFixed(2)}',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: colors.onSurface,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        if (canCancel) ...[
          const SizedBox(height: 14),
          Center(
            child: TextButton(
              onPressed: state.isLoading ? null : () => _confirmCancel(context),
              style: TextButton.styleFrom(foregroundColor: colors.error),
              child: const Text('Cancel delivery'),
            ),
          ),
        ],
      ],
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
