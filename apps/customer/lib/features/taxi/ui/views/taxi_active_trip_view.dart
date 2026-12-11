import '../../../../shared/design/customer_colors.dart';
import '../../../../shared/design/customer_journey.dart';
import 'package:cosmicforge_logistics_ui_kit/cosmicforge_logistics_ui_kit.dart';
import 'package:flutter/material.dart';

import '../../../../shared/trip/trip_safety_actions.dart';
import '../../../../shared/widgets/figma_customer_widgets.dart';
import '../../../../shared/widgets/trip_eta_row.dart';
import '../../models/taxi_models.dart';
import '../../state/taxi_booking_controller.dart';
import '../widgets/taxi_flow_helpers.dart';

/// The live ride: driver assigned through to arrival at the destination.
///
/// The redesign tracks the ride through its status ladder and ETAs rather
/// than a map; the controller still exposes the driver's position.

class TaxiActiveTripView extends StatelessWidget {
  const TaxiActiveTripView({
    super.key,
    required this.controller,
    required this.state,
  });

  final TaxiBookingController controller;
  final TaxiBookingState state;

  /// Cancelling is refused server-side once the trip is underway, so the
  /// button is hidden rather than offered and then rejected.
  bool get _canCancel {
    final status = state.activeBooking?.status;
    return status != null && status.isBeforePickup;
  }

  void _share(BuildContext context, TaxiBooking booking) {
    final what = booking.isParcel ? 'parcel' : 'ride';
    shareTrip(
      context,
      'I am on a Karryam car $what.\n'
      'From: ${booking.pickup?.address ?? state.pickupAddress}\n'
      'To: ${booking.dropoff?.address ?? state.dropoffAddress}\n'
      'Status: ${booking.status.displayLabel}\n'
      'Ref: ${booking.id}',
    );
  }

  Future<void> _confirmCancel(BuildContext context) async {
    final confirmed = await showJourneyConfirm(
      context,
      title: 'Cancel this ride?',
      message:
          'Your driver has already been assigned. Confirm to request cancellation.',
      action: 'Cancel ride',
      destructive: true,
    );
    if (confirmed == true) {
      await controller.cancelBooking();
    }
  }

  @override
  Widget build(BuildContext context) {
    final booking = state.activeBooking;
    final status = booking?.status ?? TaxiBookingStatus.accepted;
    final showCode = booking?.pickupVerification == PickupVerification.pending;
    final isParcel = booking?.isParcel ?? state.rideMode.isParcel;
    final showDeliveryCode =
        isParcel &&
        booking?.deliveryVerification == DeliveryVerification.pending;

    // While a code is outstanding it is the only thing on this screen the
    // passenger actually has to act on, so it comes before the ETAs and the
    // decorative vehicle art stands down. The art costs ~264px at the top of
    // a scroll view, which was enough to push the code below the fold -- the
    // passenger had to scroll to find it, and once they had, the driver card
    // identifying who they were handing it to had scrolled off the top.
    final awaitingHandover = showCode || showDeliveryCode;

    return JourneyPage(
      title: status.activeTripHeading,
      subtitle: status.activeTripSubtitle(isParcel: isParcel),
      onBack: () => Navigator.maybePop(context),
      action: _canCancel ? 'Cancel ride' : null,
      destructiveAction: true,
      onAction: _canCancel ? () => _confirmCancel(context) : null,
      busy: state.isLoading,
      children: [
        if (!awaitingHandover) ...[
          const JourneyCard(child: Center(child: JourneyVehicleArt(size: 240))),
          const SizedBox(height: 24),
        ],
        if (booking != null) ...[
          _DriverCard(driver: state.driver),
          const SizedBox(height: 18),
        ],
        // The handshake at the kerb: the passenger shows, the driver types.
        if (showCode) ...[
          CosmicforgeLogisticsVerificationCodeCard(
            title: 'Show this code to your driver',
            subtitle: isParcel
                ? 'They will scan or enter it to confirm they collected the '
                      'right package.'
                : 'They will scan or enter it to confirm they picked up the '
                      'right passenger.',
            code: state.pickupCredential?.code,
            expiresAt: state.pickupCredential?.expiresAt,
            onResend: controller.resendPickupCode,
            canResend: !state.isResendingCode,
          ),
          const SizedBox(height: 18),
        ] else if (booking?.pickupVerification ==
            PickupVerification.verified) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: customerColor(
                context,
                CustomerFigmaColors.successSoft,
                role: CustomerColorRole.surface,
              ),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.verified_rounded,
                  size: 18,
                  color: customerColor(
                    context,
                    CustomerFigmaColors.success,
                    role: CustomerColorRole.foreground,
                  ),
                ),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Pickup confirmed by your driver.',
                    style: TextStyle(
                      color: customerColor(
                        context,
                        CustomerFigmaColors.text,
                        role: CustomerColorRole.foreground,
                      ),
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
        ],

        // The receiver's drop-off code. Fetched only once the package is
        // actually moving, so its short life starts near drop-off.
        if (showDeliveryCode) ...[
          CosmicforgeLogisticsVerificationCodeCard(
            title: 'Delivery code',
            subtitle:
                'Give this to whoever receives the package — the driver '
                'scans it at drop-off.',
            code: state.deliveryCredential?.code,
            expiresAt: state.deliveryCredential?.expiresAt,
            onResend: controller.resendDeliveryCode,
            canResend: !state.isResendingDeliveryCode,
          ),
          const SizedBox(height: 18),
        ],

        if (controller.pickupEta != null || controller.dropoffEta != null) ...[
          TripEtaRow(
            pickupEta: controller.pickupEta,
            dropoffEta: controller.dropoffEta,
          ),
          const SizedBox(height: 18),
        ],

        _StatusLadder(status: status, isParcel: isParcel),
        const SizedBox(height: 18),

        if (booking != null) ...[
          _SafetyActions(
            onShare: () => _share(context, booking),
            onReport: () => reportTripProblem(
              context,
              serviceType: 'taxi',
              bookingReference: booking.id,
            ),
            onSos: () => triggerSos(
              context,
              serviceType: 'taxi',
              bookingReference: booking.id,
            ),
          ),
          const SizedBox(height: 18),
        ],

        TaxiRouteSummary(
          pickupAddress: booking?.pickup?.address ?? state.pickupAddress,
          dropoffAddress: booking?.dropoff?.address ?? state.dropoffAddress,
        ),
        const SizedBox(height: 14),

        if (booking != null)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: customerColor(
                context,
                CustomerFigmaColors.field,
                role: CustomerColorRole.surface,
              ),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: customerColor(
                  context,
                  CustomerFigmaColors.border,
                  role: CustomerColorRole.border,
                ),
              ),
            ),
            child: Column(
              children: [
                _DetailRow(
                  label: 'Fare',
                  value: formatHaulingFare(booking.displayFareKobo),
                ),
                const SizedBox(height: 8),
                const _DetailRow(label: 'Payment', value: 'Wallet'),
                if (isParcel && booking.receiverName.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _DetailRow(label: 'Receiver', value: booking.receiverName),
                ],
              ],
            ),
          ),

        if (state.error != null) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: customerColor(
                context,
                const Color(0xFFFDECEC),
                role: CustomerColorRole.surface,
              ),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: customerColor(
                  context,
                  const Color(0xFFF5B5B5),
                  role: CustomerColorRole.border,
                ),
              ),
            ),
            child: Text(
              state.error!,
              style: TextStyle(
                color: customerColor(
                  context,
                  Color(0xFFB3261E),
                  role: CustomerColorRole.foreground,
                ),
                fontSize: 15,
              ),
            ),
          ),
        ],
        const SizedBox(height: 10),
      ],
    );
  }
}

/// The ride's progress through its status ladder.
class _StatusLadder extends StatelessWidget {
  const _StatusLadder({required this.status, this.isParcel = false});

  final TaxiBookingStatus status;
  final bool isParcel;

  List<(TaxiBookingStatus, String)> get _steps => [
    (TaxiBookingStatus.accepted, 'Driver assigned'),
    (
      TaxiBookingStatus.enRoutePickup,
      isParcel ? 'On the way to collect' : 'On the way to you',
    ),
    (TaxiBookingStatus.arrivedAtPickup, 'Arrived at pickup'),
    (
      TaxiBookingStatus.inProgress,
      isParcel ? 'Package on its way' : 'On the trip',
    ),
  ];

  /// A scheduled ride has no driver yet, so no step is complete.
  int get _currentIndex {
    final i = _steps.indexWhere((s) => s.$1 == status);
    if (i >= 0) return i;
    return status == TaxiBookingStatus.scheduled ? -1 : 0;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (var i = 0; i < _steps.length; i++)
          _Step(
            label: _steps[i].$2,
            done: i <= _currentIndex,
            isLast: i == _steps.length - 1,
          ),
      ],
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.label, required this.done, required this.isLast});

  final String label;
  final bool done;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    final color = done
        ? CustomerFigmaColors.success
        : CustomerFigmaColors.primarySoft;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Column(
          children: [
            Icon(
              done ? Icons.check_circle_rounded : Icons.circle_outlined,
              size: 18,
              color: customerColor(
                context,
                color,
                role: CustomerColorRole.foreground,
              ),
            ),
            if (!isLast)
              Container(
                width: 2,
                height: 22,
                color: customerColor(
                  context,
                  color,
                  role: CustomerColorRole.surface,
                ),
              ),
          ],
        ),
        const SizedBox(width: 12),
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Text(
            label,
            style: TextStyle(
              color: customerColor(
                context,
                done ? CustomerFigmaColors.text : CustomerFigmaColors.muted,
                role: CustomerColorRole.foreground,
              ),
              fontSize: 16.5,
              fontWeight: done ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }
}

/// Who is coming and in what car, with a call button once the service
/// releases the driver's number (active trips only).
class _DriverCard extends StatelessWidget {
  const _DriverCard({required this.driver});

  final TaxiDriverInfo? driver;

  @override
  Widget build(BuildContext context) {
    final d = driver;
    final ink = customerColor(
      context,
      CustomerFigmaColors.text,
      role: CustomerColorRole.foreground,
    );
    final muted = customerColor(
      context,
      CustomerFigmaColors.muted,
      role: CustomerColorRole.foreground,
    );
    // The service sends no rating until a passenger has actually given one,
    // so an unrated driver is described as new rather than silently dropping
    // the line -- an absent rating next to a plate reads as missing data.
    final details = d == null
        ? 'Finding your driver...'
        : [
            d.vehicleLine,
            d.plate,
            if (d.rating != null)
              d.ratingsCount == null
                  ? '${d.rating!.toStringAsFixed(1)} ★'
                  : '${d.rating!.toStringAsFixed(1)} ★ (${d.ratingsCount})'
            else
              'New driver',
          ].where((v) => v.isNotEmpty).join(' · ');

    return JourneyCard(
      child: Row(
        children: [
          CircleAvatar(
            radius: 24,
            backgroundColor: customerColor(
              context,
              CustomerFigmaColors.primarySoft,
              role: CustomerColorRole.surface,
            ),
            backgroundImage: (d?.photoUrl.isNotEmpty ?? false)
                ? NetworkImage(d!.photoUrl)
                : null,
            child: (d?.photoUrl.isNotEmpty ?? false)
                ? null
                : Icon(Icons.person_rounded, color: ink),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  d?.displayName.isNotEmpty ?? false
                      ? d!.displayName
                      : 'Your driver',
                  style: TextStyle(
                    color: ink,
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (details.isNotEmpty)
                  Text(details, style: TextStyle(color: muted, fontSize: 14)),
              ],
            ),
          ),
          if (d != null && d.phone.isNotEmpty)
            IconButton(
              tooltip: 'Call driver',
              icon: Icon(
                Icons.call_rounded,
                color: customerColor(
                  context,
                  CustomerFigmaColors.success,
                  role: CustomerColorRole.foreground,
                ),
              ),
              onPressed: () => callPhone(context, d.phone),
            ),
        ],
      ),
    );
  }
}

class _SafetyActions extends StatelessWidget {
  const _SafetyActions({
    required this.onShare,
    required this.onReport,
    required this.onSos,
  });

  final VoidCallback onShare;
  final VoidCallback onReport;
  final VoidCallback onSos;

  @override
  Widget build(BuildContext context) {
    final ink = customerColor(
      context,
      CustomerFigmaColors.text,
      role: CustomerColorRole.foreground,
    );
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceAround,
      children: [
        _SafetyAction(
          icon: Icons.shortcut,
          color: ink,
          label: 'Share trip',
          onTap: onShare,
        ),
        _SafetyAction(
          icon: Icons.warning_amber_rounded,
          color: ink,
          label: 'Report',
          onTap: onReport,
        ),
        _SafetyAction(
          icon: Icons.power_settings_new,
          color: customerColor(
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

class _SafetyAction extends StatelessWidget {
  const _SafetyAction({
    required this.icon,
    required this.color,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: customerColor(
                  context,
                  CustomerFigmaColors.field,
                  role: CustomerColorRole.surface,
                ),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: color, size: 24),
            ),
            const SizedBox(height: 8),
            Text(
              label,
              style: TextStyle(
                color: customerColor(
                  context,
                  CustomerFigmaColors.muted,
                  role: CustomerColorRole.foreground,
                ),
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            color: customerColor(
              context,
              CustomerFigmaColors.muted,
              role: CustomerColorRole.foreground,
            ),
            fontSize: 16,
          ),
        ),
        Text(
          value,
          style: TextStyle(
            color: customerColor(
              context,
              CustomerFigmaColors.text,
              role: CustomerColorRole.foreground,
            ),
            fontSize: 16.5,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }
}
