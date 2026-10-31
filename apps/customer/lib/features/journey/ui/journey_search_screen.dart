import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../../../../shared/design/customer_journey.dart';
import '../../hauling/ui/widgets/hauling_map_widget.dart';

class JourneySearchScreen extends StatelessWidget {
  const JourneySearchScreen({
    super.key,
    required this.pickup,
    required this.dropoff,
    required this.pickupLat,
    required this.pickupLng,
    required this.dropoffLat,
    required this.dropoffLng,
    required this.onCancel,
    this.onEdit,
    this.busy = false,
    this.error,
    this.truck = false,
    this.delivery = false,
  });
  final String pickup, dropoff;
  final double pickupLat, pickupLng, dropoffLat, dropoffLng;
  final Future<void> Function() onCancel;
  final Future<void> Function()? onEdit;
  final bool busy, truck, delivery;
  final String? error;
  Future<void> _cancel(BuildContext context) async {
    final confirmed = await showJourneyConfirm(
      context,
      title: delivery ? 'Cancel this delivery?' : 'Cancel this ride?',
      message:
          'We will stop looking for a ${truck
              ? 'truck driver'
              : delivery
              ? 'rider'
              : 'driver'}.',
      action: 'Cancel request',
      destructive: true,
    );
    if (confirmed) await onCancel();
  }

  Future<void> _edit(BuildContext context) async {
    final confirmed = await showJourneyConfirm(
      context,
      title: 'Change your stops?',
      message:
          'This will cancel the current search so you can update your addresses.',
      action: 'Change stops',
    );
    if (confirmed) await onEdit?.call();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    child: JourneyPage(
      title: truck
          ? 'Finding your truck.'
          : delivery
          ? 'Finding your rider.'
          : 'Finding your driver.',
      subtitle:
          'Your request is being offered to nearby ${truck
              ? 'truck drivers'
              : delivery
              ? 'riders'
              : 'drivers'}. We will let you know when someone accepts.',
      onBack: () => _cancel(context),
      busy: busy,
      destructiveAction: true,
      action: 'Cancel request',
      onAction: () => _cancel(context),
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(28),
          child: SizedBox(
            height: 300,
            child: HaulingMapWidget(
              pickupLatLng: LatLng(pickupLat, pickupLng),
              dropoffLatLng: LatLng(dropoffLat, dropoffLng),
            ),
          ),
        ),
        const SizedBox(height: 22),
        const LinearProgressIndicator(minHeight: 3),
        const SizedBox(height: 16),
        Text(
          'Request sent. Waiting for someone to accept.',
          style: TextStyle(
            fontSize: 14,
            height: 1.5,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 22),
        JourneyRoute(
          pickup: pickup,
          dropoff: dropoff,
          onEdit: onEdit == null || busy ? null : () => _edit(context),
        ),
        if (error != null) ...[
          const SizedBox(height: 18),
          JourneyNotice(error!, tone: JourneyTone.error),
        ],
      ],
    ),
  );
}
