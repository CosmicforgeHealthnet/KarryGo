import '../../../../shared/design/customer_colors.dart';
import '../../../../shared/design/customer_icons.dart';
import 'package:flutter/material.dart';

import '../../../../shared/widgets/figma_customer_widgets.dart';
import '../../../hauling/ui/widgets/hauling_trip_widgets.dart'
    show formatTripDate;
import '../../models/dispatch_models.dart';

/// "My Trips" card for a bike delivery: mirrors the hauling TripCard layout
/// with a "Bike" service badge and rider copy.
class DispatchTripCard extends StatelessWidget {
  const DispatchTripCard({
    super.key,
    required this.booking,
    required this.onTap,
    this.rider,
  });

  final DispatchBooking booking;
  final ProviderSnapshot? rider;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dateLabel = formatTripDate(booking.createdAt);
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: customerColor(
          context,
          Colors.white,
          role: CustomerColorRole.surface,
        ),
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: customerColor(
              context,
              Colors.black.withValues(alpha: 0.06),
              role: CustomerColorRole.surface,
            ),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Material(
        color: customerColor(
          context,
          Colors.transparent,
          role: CustomerColorRole.surface,
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Header: date + service badge
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        dateLabel,
                        style: TextStyle(
                          color: customerColor(
                            context,
                            CustomerFigmaColors.text,
                            role: CustomerColorRole.foreground,
                          ),
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const DispatchServiceBadge(),
                  ],
                ),
                const SizedBox(height: 14),

                // Rider row
                _RiderRow(rider: rider),
                const SizedBox(height: 16),

                // Route
                _RouteBlock(booking: booking),
                const SizedBox(height: 14),
                Divider(
                  height: 1,
                  color: customerColor(
                    context,
                    CustomerFigmaColors.border,
                    role: CustomerColorRole.border,
                  ),
                ),
                const SizedBox(height: 12),

                // Footer: fare + status pill
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      booking.displayFareKobo > 0
                          ? '₦${booking.displayFareNaira.toStringAsFixed(2)}'
                          : '—',
                      style: TextStyle(
                        color: customerColor(
                          context,
                          CustomerFigmaColors.text,
                          role: CustomerColorRole.foreground,
                        ),
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    DispatchTripStatusPill(status: booking.status),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Small green "Bike" chip distinguishing dispatch deliveries from truck trips
/// in the merged Trips list.
class DispatchServiceBadge extends StatelessWidget {
  const DispatchServiceBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: customerColor(
          context,
          CustomerFigmaColors.primaryTint,
          role: CustomerColorRole.surface,
        ),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CustomerIcon(
            CustomerSymbol.bike,
            size: 14,
            color: customerColor(
              context,
              CustomerFigmaColors.primary,
              role: CustomerColorRole.foreground,
            ),
          ),
          SizedBox(width: 4),
          Text(
            'Bike',
            style: TextStyle(
              color: customerColor(
                context,
                CustomerFigmaColors.primary,
                role: CustomerColorRole.foreground,
              ),
              fontSize: 11,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

class _RiderRow extends StatelessWidget {
  const _RiderRow({this.rider});

  final ProviderSnapshot? rider;

  @override
  Widget build(BuildContext context) {
    final name = rider?.displayName.trim();
    final photo = rider?.profilePhotoUrl;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        CircleAvatar(
          radius: 22,
          backgroundColor: customerColor(
            context,
            CustomerFigmaColors.primaryPale,
            role: CustomerColorRole.surface,
          ),
          backgroundImage: (photo != null && photo.isNotEmpty)
              ? NetworkImage(photo)
              : null,
          child: (photo == null || photo.isEmpty)
              ? CustomerIcon(
                  CustomerSymbol.person,
                  color: customerColor(
                    context,
                    CustomerFigmaColors.primary,
                    role: CustomerColorRole.foreground,
                  ),
                  size: 24,
                )
              : null,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                (name == null || name.isEmpty) ? 'Dispatch Rider' : name,
                style: TextStyle(
                  color: customerColor(
                    context,
                    CustomerFigmaColors.text,
                    role: CustomerColorRole.foreground,
                  ),
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 3),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  Text(
                    'Riding with Karryam  ',
                    style: TextStyle(
                      color: customerColor(
                        context,
                        CustomerFigmaColors.muted,
                        role: CustomerColorRole.foreground,
                      ),
                      fontSize: 12,
                    ),
                  ),
                  Text(
                    '• ${_tripsLabel(rider?.totalTrips)} deliveries',
                    style: TextStyle(
                      color: customerColor(
                        context,
                        CustomerFigmaColors.primary,
                        role: CustomerColorRole.foreground,
                      ),
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  String _tripsLabel(int? total) {
    if (total == null || total <= 0) return '0';
    if (total >= 1000) return '1,000+';
    return '$total';
  }
}

class _RouteBlock extends StatelessWidget {
  const _RouteBlock({required this.booking});

  final DispatchBooking booking;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Column(
          children: [
            const SizedBox(height: 2),
            _ring(context, filled: false),
            SizedBox(
              height: 30,
              child: CustomPaint(
                size: const Size(2, 30),
                painter: _DottedConnectorPainter(),
              ),
            ),
            _ring(context, filled: true),
          ],
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _routeText(
                context,
                'Pick-up',
                booking.pickupAddress.isEmpty
                    ? 'Pickup location'
                    : booking.pickupAddress,
              ),
              const SizedBox(height: 18),
              _routeText(context, 'Drop off', booking.dropoffAddress),
            ],
          ),
        ),
      ],
    );
  }

  Widget _ring(BuildContext context, {required bool filled}) {
    return Container(
      width: 16,
      height: 16,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: filled ? CustomerFigmaColors.primary : Colors.transparent,
        border: Border.all(
          color: customerColor(
            context,
            CustomerFigmaColors.primary,
            role: CustomerColorRole.border,
          ),
          width: 2.5,
        ),
      ),
      child: filled
          ? Center(
              child: CircleAvatar(
                radius: 2.5,
                backgroundColor: customerColor(
                  context,
                  Colors.white,
                  role: CustomerColorRole.surface,
                ),
              ),
            )
          : null,
    );
  }

  Widget _routeText(BuildContext context, String label, String address) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            color: customerColor(
              context,
              CustomerFigmaColors.muted,
              role: CustomerColorRole.foreground,
            ),
            fontSize: 12,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          address,
          style: TextStyle(
            color: customerColor(
              context,
              CustomerFigmaColors.text,
              role: CustomerColorRole.foreground,
            ),
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }
}

class _DottedConnectorPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = CustomerFigmaColors.primary
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    const dashHeight = 3.0;
    const gap = 3.0;
    double y = 0;
    final x = size.width / 2;
    while (y < size.height) {
      canvas.drawLine(Offset(x, y), Offset(x, y + dashHeight), paint);
      y += dashHeight + gap;
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Figma status pill used on the dispatch trip card footer.
class DispatchTripStatusPill extends StatelessWidget {
  const DispatchTripStatusPill({super.key, required this.status});

  final DispatchBookingStatus status;

  @override
  Widget build(BuildContext context) {
    final label = status.tripChipLabel;
    late final Color bg;
    if (status == DispatchBookingStatus.completed ||
        status == DispatchBookingStatus.delivered ||
        status.isActive) {
      bg = CustomerFigmaColors.text; // dark pill
    } else if (status == DispatchBookingStatus.cancelled ||
        status == DispatchBookingStatus.unmatched) {
      bg = CustomerFigmaColors.primarySoft;
    } else {
      bg = CustomerFigmaColors.primary; // searching / upcoming
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
      decoration: BoxDecoration(
        color: customerColor(context, bg, role: CustomerColorRole.surface),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: customerColor(
            context,
            Colors.white,
            role: CustomerColorRole.foreground,
          ),
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
