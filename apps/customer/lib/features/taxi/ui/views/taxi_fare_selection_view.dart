import '../../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import '../../../../shared/design/customer_journey.dart';
import '../../../../shared/design/customer_icons.dart';
import '../../../wallet/models/wallet_models.dart';
import '../../models/taxi_models.dart';
import '../../state/taxi_booking_controller.dart';

class TaxiFareSelectionView extends StatelessWidget {
  const TaxiFareSelectionView({
    super.key,
    required this.controller,
    required this.state,
  });
  final TaxiBookingController controller;
  final TaxiBookingState state;
  @override
  Widget build(BuildContext context) {
    final selected = state.selectedClass;
    return JourneyPage(
      title: 'Your ride, your choice.',
      subtitle: 'Compare the fares. Choose the car that works for you.',
      step: 2,
      onBack: controller.backToLocationEntry,
      action: selected == null || !selected.available
          ? 'Choose a ride'
          : 'Review ${selected.label}',
      onAction: selected == null || !selected.available
          ? null
          : controller.proceedToRideOptions,
      children: [
        JourneyRoute(
          pickup: state.pickupAddress,
          dropoff: state.dropoffAddress,
          onEdit: controller.backToLocationEntry,
        ),
        const SizedBox(height: 25),
        for (final tile in state.fareTiles)
          _RideOption(
            tile: tile,
            selected: selected?.vehicleClass == tile.vehicleClass,
            onTap: () => controller.selectClass(tile),
          ),
        if (state.fareTiles.isNotEmpty &&
            !state.fareTiles.any((tile) => tile.available))
          const JourneyNotice(
            'No drivers are nearby for this pickup right now. The fares below '
            'are what each ride would cost once one is.',
            tone: JourneyTone.error,
          ),
        if (state.error != null)
          JourneyNotice(state.error!, tone: JourneyTone.error),
        const JourneyNotice(
          'These are trip estimates, not driver arrival times. You will see your driver details after a match.',
        ),
      ],
    );
  }
}

class _RideOption extends StatelessWidget {
  const _RideOption({
    required this.tile,
    required this.selected,
    required this.onTap,
  });
  final TaxiFareTile tile;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 17),
    child: Semantics(
      button: tile.available,
      enabled: tile.available,
      selected: selected,
      child: Opacity(
        // Shown but clearly out of reach: the price is still useful
        // information, the ride itself is not currently bookable.
        opacity: tile.available ? 1 : .55,
        child: AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 200),
          decoration: BoxDecoration(
            color: customerColor(
              context,
              selected ? const Color(0xFFE1F2F2) : Colors.white,
              role: CustomerColorRole.surface,
            ),
            borderRadius: BorderRadius.circular(25),
            border: Border.all(
              color: customerColor(
                context,
                selected ? const Color(0xFF3DADAD) : const Color(0xFFDBE5E5),
                role: CustomerColorRole.border,
              ),
              width: selected ? 1.8 : 1,
            ),
          ),
          child: Material(
            color: customerColor(
              context,
              Colors.transparent,
              role: CustomerColorRole.surface,
            ),
            child: InkWell(
              onTap: tile.available ? onTap : null,
              borderRadius: BorderRadius.circular(25),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                tile.label,
                                style: TextStyle(
                                  fontSize: 23,
                                  fontWeight: FontWeight.w700,
                                  color: customerColor(
                                    context,
                                    journeyInk,
                                    role: CustomerColorRole.foreground,
                                  ),
                                  letterSpacing: -.6,
                                ),
                              ),
                              const SizedBox(height: 9),
                              Text(
                                formatKobo(tile.fareKobo),
                                style: TextStyle(
                                  fontSize: 23,
                                  fontWeight: FontWeight.w700,
                                  color: customerColor(
                                    context,
                                    journeyInk,
                                    role: CustomerColorRole.foreground,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        JourneyVehicleArt(size: 140),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        const CustomerIcon(CustomerSymbol.trips, size: 19),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            '${tile.distanceKm.toStringAsFixed(1)} km trip',
                            style: TextStyle(
                              fontSize: 14,
                              color: customerColor(
                                context,
                                journeyMuted,
                                role: CustomerColorRole.foreground,
                              ),
                            ),
                          ),
                        ),
                        const CustomerIcon(CustomerSymbol.clock, size: 18),
                        const SizedBox(width: 6),
                        Text(
                          '${tile.durationMin} min',
                          style: TextStyle(
                            fontSize: 14,
                            color: customerColor(
                              context,
                              journeyMuted,
                              role: CustomerColorRole.foreground,
                            ),
                          ),
                        ),
                        if (selected && tile.available) ...[
                          const SizedBox(width: 14),
                          CustomerIcon(
                            CustomerSymbol.check,
                            size: 22,
                            color: customerColor(
                              context,
                              Color(0xFF009595),
                              role: CustomerColorRole.foreground,
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (!tile.available) ...[
                      const SizedBox(height: 12),
                      Text(
                        'No drivers nearby right now',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: customerColor(
                            context,
                            journeyMuted,
                            role: CustomerColorRole.foreground,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
