import '../../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import '../../../../shared/design/customer_journey.dart';
import '../../../../shared/design/customer_icons.dart';
import '../../models/taxi_models.dart';
import '../../state/taxi_booking_controller.dart';

class TaxiModeSelectionView extends StatelessWidget {
  const TaxiModeSelectionView({
    super.key,
    required this.controller,
    required this.state,
  });
  final TaxiBookingController controller;
  final TaxiBookingState state;
  @override
  Widget build(BuildContext context) => JourneyPage(
    title: 'A seat. Or a little space.',
    subtitle: 'Book a car for yourself or send a parcel across town.',
    onBack: () {
      controller.reset();
      Navigator.maybePop(context);
    },
    children: [
      for (final mode in TaxiRideMode.values)
        Padding(
          padding: const EdgeInsets.only(bottom: 22),
          child: JourneyCard(
            tint: customerColor(
              context,
              mode.isParcel ? const Color(0xFFF5EDDF) : const Color(0xFFE4F1E8),
              role: CustomerColorRole.surface,
            ),
            onTap: () => controller.selectMode(mode),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        mode.title,
                        style: customerTextStyle(
                          context,
                          journeyTitle,
                        ).copyWith(fontSize: 27),
                      ),
                    ),
                    const CustomerIcon(CustomerSymbol.arrow, size: 28),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  mode.isParcel
                      ? 'For parcels that need a little more room.'
                      : 'A comfortable ride to your next stop.',
                  style: customerTextStyle(context, journeyBody),
                ),
                const SizedBox(height: 20),
                Center(
                  child: mode.isParcel
                      ? const Padding(
                          padding: EdgeInsets.all(20),
                          child: CustomerIcon(CustomerSymbol.parcel, size: 105),
                        )
                      : const JourneyVehicleArt(size: 245),
                ),
              ],
            ),
          ),
        ),
      const JourneyNotice(
        'Choose your stops next. You will see the fare before making a request.',
      ),
    ],
  );
}
