import 'package:karryam_chat/karryam_chat.dart';
import '../../../../core/widgets/driver_map.dart';
import '../../../../core/widgets/driver_state_art.dart';
import '../../../../core/motion/karryam_celebration.dart';
import '../../../../core/motion/karryam_motion.dart';
import '../../../../core/theme/karryam_theme.dart';
import '../../../../core/widgets/driver_code_sheet.dart';
import '../../../../core/widgets/karryam_ui.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/format/money_format.dart';
import '../../models/provider_booking.dart';
import '../../state/provider_home_controller.dart';
import '../widgets/provider_widgets.dart';

/// The committed ride, from accept through to complete.
///
/// The two handovers are scans, not typing: the customer's app renders the
/// code as a QR precisely so the driver never has to read six digits aloud at
/// the kerb. Manual entry stays available in the same sheet as a fallback.
class ProviderActiveTripScreen extends StatelessWidget {
  const ProviderActiveTripScreen({
    super.key,
    required this.controller,
    required this.booking,
    this.onSos,
  });

  final ProviderHomeController controller;
  final ProviderBooking booking;

  /// Opens the emergency options; the SOS button is hidden when null.
  final VoidCallback? onSos;

  Future<void> _scanAndVerify(
    BuildContext context, {
    required bool delivery,
  }) async {
    final code = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: KarryamColors.of(context).card,
      builder: (_) => DriverCodeSheet(
        title: delivery ? 'Scan the delivery code' : 'Scan the pickup code',
        subtitle: delivery
            ? 'Ask the person receiving the package to show their code.'
            : booking.isParcel
            ? 'Ask the sender to show their code before you take the package.'
            : 'Ask your passenger to show their code before you set off.',
      ),
    );
    if (code == null || code.isEmpty) return;

    final ok = delivery
        ? await controller.verifyDelivery(code)
        : await controller.verifyPickup(code);
    if (!ok || !context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(delivery ? 'Delivery confirmed.' : 'Pickup confirmed.'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  Future<void> _complete(BuildContext context) async {
    final navigator = Navigator.of(context);
    final success = await controller.completeTrip();
    if (!success ||
        !navigator.mounted ||
        controller.state.activeBooking != null) {
      return;
    }
    await showModalBottomSheet<void>(
      context: navigator.context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const KarryamSuccessBurst(),
              KarryamReveal(
                index: 4,
                child: Text(
                  booking.isParcel ? 'Delivery complete' : 'Trip complete',
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (booking.displayFareKobo > 0) ...[
                const SizedBox(height: 10),
                KarryamReveal(
                  index: 6,
                  child: Builder(
                    builder: (context) {
                      final tokens = KarryamDesignTokens.of(context);
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: tokens.accentSurface,
                          borderRadius: BorderRadius.circular(
                            tokens.radiusAction,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '+ ',
                              style: TextStyle(
                                color: tokens.accentText,
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            KarryamCountUp(
                              value: booking.displayFareKobo,
                              format: formatNaira,
                              duration: const Duration(milliseconds: 1300),
                              style: TextStyle(
                                color: tokens.accentText,
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
              const SizedBox(height: 12),
              const KarryamReveal(
                index: 8,
                child: Text(
                  'Another connection made. Ready for the next one?',
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.pop(sheetContext),
                  child: const Text('Back to Home'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmCancel(BuildContext context) async {
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: KarryamColors.of(context).card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Cancel this trip?',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: KarryamColors.of(context).text,
                ),
              ),
              SizedBox(height: 8),
              Text(
                'The customer will be told, and it counts against your '
                'cancellation rate.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: KarryamColors.of(context).textMuted,
                  fontSize: 13,
                ),
              ),
              SizedBox(height: 18),
              PrimaryActionButton(
                label: 'Yes, cancel',
                color: KarryamColors.of(context).danger,
                onPressed: () => Navigator.of(sheetContext).pop(true),
              ),
              SizedBox(height: 8),
              TextButton(
                onPressed: () => Navigator.of(sheetContext).pop(false),
                child: Text('Keep the trip'),
              ),
            ],
          ),
        ),
      ),
    );
    if (confirmed == true) await controller.cancelTrip();
  }

  /// The single next action for the current status. Returning a disabled
  /// placeholder for an unexpected status is deliberate: re-firing the first
  /// step would be worse than a driver waiting a beat for the poll.
  ({String label, VoidCallback? onTap, Color? color}) _action(
    BuildContext context,
    ProviderHomeState state,
  ) {
    switch (booking.status) {
      case BookingStatus.accepted:
        return (
          label: 'Start driving to pickup',
          onTap: controller.markEnRoutePickup,
          color: null,
        );
      case BookingStatus.enRoutePickup:
        return (
          label: "I've arrived",
          onTap: controller.markArrived,
          color: null,
        );
      case BookingStatus.arrivedAtPickup:
        if (booking.awaitingPickupVerification) {
          return (
            label: booking.isParcel
                ? 'Scan sender code'
                : 'Scan passenger code',
            onTap: () => _scanAndVerify(context, delivery: false),
            color: null,
          );
        }
        return (label: 'Start trip', onTap: controller.startTrip, color: null);
      case BookingStatus.inProgress:
        if (booking.awaitingDeliveryVerification) {
          return (
            label: 'Scan receiver code',
            onTap: () => _scanAndVerify(context, delivery: true),
            color: null,
          );
        }
        return (
          label: booking.isParcel ? 'Complete delivery' : 'End trip',
          onTap: () => _complete(context),
          color: null,
        );
      default:
        return (label: 'Updating trip...', onTap: null, color: null);
    }
  }

  String get _heading => switch (booking.status) {
    BookingStatus.accepted => 'Trip accepted',
    BookingStatus.enRoutePickup => 'Heading to pickup',
    BookingStatus.arrivedAtPickup =>
      booking.awaitingPickupVerification
          ? 'Confirm before you set off'
          : 'Ready to start',
    BookingStatus.inProgress =>
      booking.awaitingDeliveryVerification
          ? 'Confirm the hand-over'
          : (booking.isParcel ? 'Delivering' : 'Trip in progress'),
    _ => 'Trip',
  };

  String get _subheading => switch (booking.status) {
    BookingStatus.accepted =>
      booking.isParcel
          ? 'Head to the sender to collect the package.'
          : 'Head to your passenger.',
    BookingStatus.enRoutePickup => 'Let them know when you get there.',
    BookingStatus.arrivedAtPickup =>
      booking.awaitingPickupVerification
          ? 'Scan the code on their screen to unlock the trip.'
          : 'You can set off now.',
    BookingStatus.inProgress =>
      booking.awaitingDeliveryVerification
          ? 'Scan the receiver\'s code to complete the delivery.'
          : (booking.isParcel
                ? 'Take the package to the drop-off.'
                : 'Drive safely.'),
    _ => '',
  };

  String get _statusLabel => switch (booking.status) {
    BookingStatus.accepted => 'Accepted',
    BookingStatus.enRoutePickup => 'To pickup',
    BookingStatus.arrivedAtPickup => 'At pickup',
    BookingStatus.inProgress => booking.isParcel ? 'Delivering' : 'On trip',
    _ => 'Updating',
  };

  KarryamTone get _statusTone => switch (booking.status) {
    BookingStatus.arrivedAtPickup ||
    BookingStatus.inProgress => KarryamTone.warning,
    BookingStatus.accepted || BookingStatus.enRoutePickup => KarryamTone.good,
    _ => KarryamTone.neutral,
  };

  /// "12 min · 3.4 km", or whichever half the service gave us.
  String get _tripLength {
    final parts = [
      if (booking.durationMinutes != null) '${booking.durationMinutes} min',
      if (booking.distanceKm != null)
        '${booking.distanceKm!.toStringAsFixed(1)} km',
    ];
    return parts.isEmpty ? '--' : parts.join(' · ');
  }

  Future<void> _navigate(BuildContext context, ProviderBooking booking) async {
    final stop = booking.status == BookingStatus.inProgress
        ? booking.dropoff
        : booking.pickup;
    if (stop == null) return;
    final uri = Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'destination': '${stop.lat},${stop.lng}',
      'travelmode': 'driving',
    });
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open navigation. Try again.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = controller.state;
    final action = _action(context, state);
    // Cancelling is refused server-side once a passenger is aboard, so the
    // option disappears rather than being offered and then rejected.
    final canCancel = booking.status != BookingStatus.inProgress;

    final tokens = KarryamDesignTokens.of(context);
    final topInset = MediaQuery.paddingOf(context).top;
    return Scaffold(
      backgroundColor: tokens.canvas,
      body: Stack(
        children: [
          Positioned.fill(child: DriverMap(booking: booking, online: true)),
          Positioned(
            top: topInset + 12,
            left: 20,
            right: 20,
            child: Row(
              children: [
                KarryamGlass(
                  blur: true,
                  tint: tokens.mapOverlay,
                  radius: BorderRadius.circular(24),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    child: JobTypeBadge(isParcel: booking.isParcel),
                  ),
                ),
                const Spacer(),
                KarryamIconButton(
                  icon: Icons.navigation_rounded,
                  tooltip: booking.status == BookingStatus.inProgress
                      ? 'Navigate to destination'
                      : 'Navigate to pickup',
                  onPressed: () => _navigate(context, booking),
                ),
                if (onSos != null) ...[
                  const SizedBox(width: 8),
                  KarryamGlass(
                    shape: BoxShape.circle,
                    blur: true,
                    tint: tokens.mapOverlay,
                    child: IconButton(
                      tooltip: 'Emergency options',
                      onPressed: onSos,
                      icon: Text(
                        'SOS',
                        style: TextStyle(
                          color: tokens.danger,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          DraggableScrollableSheet(
            initialChildSize: .57,
            minChildSize: .48,
            maxChildSize: .94,
            builder: (context, scrollController) => KarryamGlass(
              blur: true,
              tint: tokens.mapOverlay,
              radius: BorderRadius.vertical(
                top: Radius.circular(tokens.radiusSheet),
              ),
              child: Column(
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      tokens.space20,
                      tokens.space12,
                      tokens.space20,
                      tokens.space8,
                    ),
                    child: const KarryamSheetHandle(),
                  ),
                  Expanded(
                    child: ListView(
                      controller: scrollController,
                      padding: EdgeInsets.fromLTRB(
                        tokens.space20,
                        tokens.space8,
                        tokens.space20,
                        tokens.space24,
                      ),
                      children: [
                        // Each stage rolls its heading in rather than
                        // snapping, so progress is felt, not just read.
                        AnimatedSwitcher(
                          duration: KarryamMotion.of(
                            context,
                            KarryamMotion.emphasis,
                          ),
                          transitionBuilder: KarryamMotion.fadeThrough,
                          layoutBuilder: KarryamMotion.topLayout,
                          child: Column(
                            key: ValueKey(_heading + _subheading),
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: Text(
                                      _heading,
                                      style: Theme.of(
                                        context,
                                      ).textTheme.headlineSmall,
                                    ),
                                  ),
                                  SizedBox(width: tokens.space12),
                                  KarryamChip(_statusLabel, tone: _statusTone),
                                ],
                              ),
                              SizedBox(height: tokens.space4),
                              Text(
                                _subheading,
                                style: Theme.of(context).textTheme.bodyMedium
                                    ?.copyWith(color: tokens.textSecondary),
                              ),
                            ],
                          ),
                        ),
                        SizedBox(height: tokens.space20),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: KarryamStat(
                                label: 'Tariff',
                                value: humanize(booking.vehicleClass),
                              ),
                            ),
                            SizedBox(width: tokens.space12),
                            Expanded(
                              child: KarryamStat(
                                label: 'Fare',
                                value: booking.displayFareKobo > 0
                                    ? formatNaira(booking.displayFareKobo)
                                    : '--',
                              ),
                            ),
                            SizedBox(width: tokens.space12),
                            Expanded(
                              child: KarryamStat(
                                label: 'Trip',
                                value: _tripLength,
                              ),
                            ),
                          ],
                        ),
                        SizedBox(height: tokens.space20),
                        _TripProgress(booking: booking),
                        if (state.error != null) ...[
                          SizedBox(height: tokens.space16),
                          InlineBanner(
                            message: state.error!,
                            onDismiss: controller.clearError,
                          ),
                        ],
                        if (booking.awaitingPickupVerification ||
                            booking.awaitingDeliveryVerification) ...[
                          SizedBox(height: tokens.space12),
                          const DriverStateArt(
                            kind: DriverArt.verifying,
                            height: 92,
                          ),
                        ],
                        SizedBox(height: tokens.space16),
                        const ChatContactsCard(),
                        SizedBox(height: tokens.space12),
                        _Card(child: RouteSummary(booking: booking)),
                        if (booking.isParcel) ...[
                          SizedBox(height: tokens.space12),
                          _Card(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Package',
                                  style: Theme.of(
                                    context,
                                  ).textTheme.titleMedium,
                                ),
                                SizedBox(height: tokens.space8),
                                _row(context, 'What', booking.packageDesc),
                                if (booking.packageSize.isNotEmpty)
                                  _row(context, 'Size', booking.packageSize),
                                _row(context, 'Receiver', booking.receiverName),
                                _row(context, 'Phone', booking.receiverPhone),
                                if (booking.isFragile)
                                  Padding(
                                    padding: EdgeInsets.only(
                                      top: tokens.space8,
                                    ),
                                    child: Text(
                                      'Handle with care — marked fragile.',
                                      style: TextStyle(
                                        color: tokens.warning,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                        if (booking.rideNotes.isNotEmpty) ...[
                          SizedBox(height: tokens.space12),
                          _Card(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(
                                  Icons.sticky_note_2_rounded,
                                  size: 17,
                                  color: tokens.textSecondary,
                                ),
                                SizedBox(width: tokens.space8),
                                Expanded(
                                  child: Text(
                                    booking.rideNotes,
                                    style: Theme.of(
                                      context,
                                    ).textTheme.bodyMedium,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border(
                        top: BorderSide(color: tokens.glassBorder),
                      ),
                    ),
                    child: SafeArea(
                      top: false,
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          tokens.space20,
                          tokens.space12,
                          tokens.space20,
                          tokens.space12,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            PrimaryActionButton(
                              label: action.label,
                              onPressed: action.onTap,
                              isLoading: state.isActionLoading,
                              color: action.color,
                            ),
                            if (canCancel)
                              TextButton(
                                onPressed: state.isActionLoading
                                    ? null
                                    : () => _confirmCancel(context),
                                child: Text(
                                  'Cancel trip',
                                  style: TextStyle(
                                    color: tokens.danger,
                                    fontWeight: FontWeight.w700,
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
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, String label, String value) {
    if (value.trim().isEmpty) return SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(top: 4),
      child: Row(
        children: [
          SizedBox(
            width: 78,
            child: Text(
              label,
              style: TextStyle(
                color: KarryamColors.of(context).textMuted,
                fontSize: 12.5,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                color: KarryamColors.of(context).text,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TripProgress extends StatelessWidget {
  const _TripProgress({required this.booking});

  final ProviderBooking booking;

  int get _stage => switch (booking.status) {
    BookingStatus.accepted => 0,
    BookingStatus.enRoutePickup => 1,
    BookingStatus.arrivedAtPickup when booking.awaitingPickupVerification => 2,
    BookingStatus.arrivedAtPickup => 3,
    BookingStatus.inProgress when booking.awaitingDeliveryVerification => 5,
    BookingStatus.inProgress
        when booking.isParcel &&
            booking.deliveryVerification == DeliveryVerification.verified =>
      6,
    BookingStatus.inProgress => 4,
    _ => 0,
  };

  @override
  Widget build(BuildContext context) {
    final count = booking.isParcel ? 7 : 5;
    return Semantics(
      label: 'Trip progress, step ${(_stage + 1).clamp(1, count)} of $count',
      excludeSemantics: true,
      child: KarryamRouteProgress(value: _stage / (count - 1)),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return KarryamGlass(padding: EdgeInsets.all(tokens.space16), child: child);
  }
}
