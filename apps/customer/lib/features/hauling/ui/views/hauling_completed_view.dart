import 'package:flutter/material.dart';
import '../../../journey/ui/journey_outcome_screen.dart';
import '../../state/hauling_booking_controller.dart';

class HaulingCompletedView extends StatelessWidget {
  const HaulingCompletedView({
    super.key,
    required this.controller,
    required this.state,
  });
  final HaulingBookingController controller;
  final HaulingBookingState state;
  @override
  Widget build(BuildContext context) => JourneyOutcomeScreen(
    title: 'Delivery complete.',
    message: 'Everything is at its next stop. Thanks for choosing Karryam.',
    success: true,
    action: 'Back to home',
    onAction: () {
      controller.reset();
      Navigator.maybePop(context);
    },
    fare: state.activeBooking?.displayFareKobo,
    pickup: state.pickupAddress,
    dropoff: state.dropoffAddress,
  );
}
