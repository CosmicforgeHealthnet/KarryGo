import 'package:flutter/material.dart';
import '../../../journey/ui/journey_outcome_screen.dart';
import '../../state/taxi_booking_controller.dart';

class TaxiCompletedView extends StatelessWidget {
  const TaxiCompletedView({
    super.key,
    required this.controller,
    required this.state,
  });
  final TaxiBookingController controller;
  final TaxiBookingState state;
  @override
  Widget build(BuildContext context) => JourneyOutcomeScreen(
    title: 'Trip complete.',
    message: 'Thanks for riding with Karryam.',
    success: true,
    action: 'Back to home',
    onAction: () {
      controller.reset();
      Navigator.maybePop(context);
    },
    fare: state.activeBooking?.displayFareKobo,
    pickup: state.activeBooking?.pickup?.address ?? state.pickupAddress,
    dropoff: state.activeBooking?.dropoff?.address ?? state.dropoffAddress,
  );
}
